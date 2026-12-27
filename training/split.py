"""Session-level dataset splitter and perceptual-hash leakage checker.

Converts a Label Studio YOLO export into deterministic 70/15/15 train/val/test
splits grouped strictly by capture session (filename prefix before ``_``),
remaps class IDs to canonical order, writes ``data.yaml`` and a manifest, and
checks cross-split session overlap and dHash near-duplicate leakage.
"""

from __future__ import annotations

import argparse
import json
import random
import re
import shutil
from collections import Counter, defaultdict
from pathlib import Path
from typing import Dict, Iterable, List, Sequence, Tuple

import numpy as np
import yaml
from PIL import Image

CLASS_NAMES: List[str] = ["bottle", "cup", "cell phone"]
CLASS_ALIASES: Dict[str, int] = {
    "bottle": 0,
    "cup": 1,
    "cell phone": 2,
    "cell_phone": 2,
    "cellphone": 2,
}
IMAGE_EXTENSIONS = {".jpg", ".jpeg", ".png", ".bmp", ".webp"}
SPLIT_NAMES = ("train", "val", "test")
_LS_HEX_PREFIX_RE = re.compile(r"^[0-9a-fA-F]{8}-")
_ENV_SESSION_RE = re.compile(r"^([A-Za-z][A-Za-z0-9]*_s\d+)_", re.IGNORECASE)


def extract_session_id(filename: str) -> str:
    """Extract capture session identifier from an image filename.

    Strips an optional Label Studio 8-hex-character prefix (``a1b2c3d4-``).
    Recognizes ``<env>_s<NN>_<frame>`` (returning ``<env>_s<NN>``) as well as
    ``<session>_<frame>`` (returning ``<session>``).
    """
    stem = Path(filename).stem
    cleaned = _LS_HEX_PREFIX_RE.sub("", stem).lstrip("_")
    if not cleaned:
        return stem
    env_match = _ENV_SESSION_RE.match(cleaned)
    if env_match:
        return env_match.group(1)
    if "_" in cleaned:
        prefix = cleaned.split("_", 1)[0]
        return prefix if prefix else cleaned
    return cleaned


def compute_dhash(image_path: str | Path, hash_size: int = 8) -> int:
    """Compute a difference perceptual hash (dHash) as a Python integer."""
    if hash_size <= 0:
        raise ValueError("hash_size must be positive")
    resampling = getattr(Image, "Resampling", Image).LANCZOS
    with Image.open(image_path) as img:
        gray = img.convert("L").resize((hash_size + 1, hash_size), resampling)
        pixels = np.asarray(gray, dtype=np.int16)
    diff = pixels[:, 1:] > pixels[:, :-1]
    value = 0
    for bit in diff.flat:
        value = (value << 1) | int(bool(bit))
    return value


def hamming_distance(h1: int, h2: int) -> int:
    """Return the Hamming distance between two integer perceptual hashes."""
    return int((int(h1) ^ int(h2)).bit_count())


def _iter_images(directory: Path) -> List[Path]:
    if not directory.exists():
        return []
    return sorted(
        p for p in directory.iterdir()
        if p.is_file() and p.suffix.lower() in IMAGE_EXTENSIONS
    )


def check_split_leakage(
    splits_dir: str | Path,
    phash_threshold: int = 6,
    hash_size: int = 8,
) -> Dict[str, object]:
    """Check train/val/test splits for session overlaps and near-duplicate images.

    Returns a JSON-serializable report containing ``passed``,
    ``session_overlaps``, ``near_duplicates``, and per-split counts.
    """
    splits_root = Path(splits_dir)
    split_files: Dict[str, List[Path]] = {}
    split_sessions: Dict[str, set[str]] = {}
    split_hashes: Dict[str, List[Tuple[str, int]]] = {}

    for split in SPLIT_NAMES:
        img_dir = splits_root / split / "images"
        if not img_dir.exists():
            img_dir = splits_root / split
        imgs = _iter_images(img_dir)
        split_files[split] = imgs
        split_sessions[split] = {extract_session_id(p.name) for p in imgs}
        split_hashes[split] = [(p.name, compute_dhash(p, hash_size=hash_size)) for p in imgs]

    session_to_splits: Dict[str, List[str]] = defaultdict(list)
    for split in SPLIT_NAMES:
        for sess in sorted(split_sessions[split]):
            session_to_splits[sess].append(split)

    session_overlaps = [
        {"session": sess, "splits": splits}
        for sess, splits in sorted(session_to_splits.items())
        if len(splits) > 1
    ]

    near_duplicates: List[Dict[str, object]] = []
    for i, split_a in enumerate(SPLIT_NAMES):
        for split_b in SPLIT_NAMES[i + 1 :]:
            for file_a, hash_a in split_hashes[split_a]:
                for file_b, hash_b in split_hashes[split_b]:
                    dist = hamming_distance(hash_a, hash_b)
                    if dist <= phash_threshold:
                        near_duplicates.append(
                            {
                                "split_a": split_a,
                                "file_a": file_a,
                                "split_b": split_b,
                                "file_b": file_b,
                                "distance": dist,
                            }
                        )

    return {
        "passed": len(session_overlaps) == 0 and len(near_duplicates) == 0,
        "phash_threshold": int(phash_threshold),
        "splits_checked": list(SPLIT_NAMES),
        "image_counts": {s: len(split_files[s]) for s in SPLIT_NAMES},
        "session_counts": {s: len(split_sessions[s]) for s in SPLIT_NAMES},
        "session_overlaps": session_overlaps,
        "near_duplicates": near_duplicates,
    }


def load_class_remap(raw_dir: Path) -> Dict[int, int]:
    """Load optional ``classes.txt`` and build a source->canonical class ID map."""
    classes_file = raw_dir / "classes.txt"
    if not classes_file.exists():
        return {i: i for i in range(len(CLASS_NAMES))}

    raw_names = [
        line.strip()
        for line in classes_file.read_text(encoding="utf-8").splitlines()
        if line.strip()
    ]
    if not raw_names:
        return {i: i for i in range(len(CLASS_NAMES))}

    remap: Dict[int, int] = {}
    for src_id, name in enumerate(raw_names):
        key = " ".join(name.lower().split())
        if key not in CLASS_ALIASES:
            raise ValueError(
                f"Unknown class '{name}' in {classes_file}; expected subset of {CLASS_NAMES}"
            )
        remap[src_id] = CLASS_ALIASES[key]
    return remap


def discover_raw_samples(raw_dir: Path) -> List[Tuple[Path, Path | None]]:
    """Discover (image_path, label_path_or_None) pairs from Label Studio export.

    Supports ``raw/images/`` + ``raw/labels/``, flat ``raw/`` images paired with
    ``raw/labels/`` (common with Label Studio Local Files YOLO exports where the
    zip's ``images/`` directory is empty), and optional 8-hex Label Studio stem
    prefixes on either side.
    """
    images_dir = raw_dir / "images"
    labels_dir = raw_dir / "labels"

    sub_images = _iter_images(images_dir) if images_dir.is_dir() else []
    if sub_images:
        image_paths = sub_images
        label_search_dir = labels_dir if labels_dir.is_dir() else images_dir
    else:
        image_paths = _iter_images(raw_dir)
        label_search_dir = labels_dir if labels_dir.is_dir() else raw_dir

    # Index label files both by exact stem and by hex-prefix-stripped stem.
    exact_labels: Dict[str, Path] = {}
    stripped_labels: Dict[str, List[Path]] = defaultdict(list)
    if label_search_dir.is_dir():
        for lbl in sorted(label_search_dir.glob("*.txt")):
            if lbl.name.lower() == "classes.txt" or not lbl.is_file():
                continue
            exact_labels[lbl.stem] = lbl
            stripped = _LS_HEX_PREFIX_RE.sub("", lbl.stem)
            stripped_labels[stripped].append(lbl)

    samples: List[Tuple[Path, Path | None]] = []
    for img_path in image_paths:
        matched: Path | None = exact_labels.get(img_path.stem)
        if matched is None:
            stripped_stem = _LS_HEX_PREFIX_RE.sub("", img_path.stem)
            candidates = stripped_labels.get(stripped_stem, [])
            if len(candidates) == 1:
                matched = candidates[0]
        samples.append((img_path, matched))
    return samples


def remap_yolo_label_text(
    label_text: str,
    class_remap: Dict[int, int],
    source_name: str = "<label>",
) -> Tuple[str, Counter]:
    """Remap class IDs in a YOLO label file and validate bounding boxes."""
    out_lines: List[str] = []
    class_counts: Counter = Counter()

    for line_no, raw_line in enumerate(label_text.splitlines(), start=1):
        stripped = raw_line.strip()
        if not stripped:
            continue
        parts = stripped.split()
        if len(parts) < 5:
            raise ValueError(f"Malformed YOLO label in {source_name}:{line_no}: '{stripped}'")
        src_cls = int(float(parts[0]))
        if src_cls not in class_remap:
            raise ValueError(
                f"Class ID {src_cls} in {source_name}:{line_no} not in remap {class_remap}"
            )
        dst_cls = class_remap[src_cls]
        coords = [float(v) for v in parts[1:5]]
        if any(not np.isfinite(v) or v < 0.0 or v > 1.0 for v in coords):
            raise ValueError(
                f"Out-of-range YOLO box in {source_name}:{line_no}: {coords}"
            )
        class_counts[dst_cls] += 1
        out_lines.append(
            f"{dst_cls} {coords[0]:.6f} {coords[1]:.6f} {coords[2]:.6f} {coords[3]:.6f}"
        )

    formatted = "\n".join(out_lines) + ("\n" if out_lines else "")
    return formatted, class_counts


def assign_sessions_to_splits(
    session_sizes: Dict[str, int],
    ratios: Sequence[float] = (0.70, 0.15, 0.15),
    seed: int = 42,
) -> Dict[str, List[str]]:
    """Assign entire capture sessions deterministically to train/val/test.

    Never splits a session across subsets and guarantees each positive-ratio
    split receives at least one session when enough sessions exist.
    """
    if len(ratios) != 3:
        raise ValueError("ratios must contain exactly 3 values for train, val, test")
    if any(r < 0 for r in ratios) or sum(ratios) <= 0:
        raise ValueError("ratios must be non-negative and sum to > 0")

    ratio_sum = float(sum(ratios))
    norm_ratios = [float(r) / ratio_sum for r in ratios]
    active_splits = [s for s, r in zip(SPLIT_NAMES, norm_ratios) if r > 0]

    sessions = sorted(session_sizes.keys())
    if len(sessions) < len(active_splits):
        raise ValueError(
            f"Need at least {len(active_splits)} distinct capture sessions "
            f"for active splits {active_splits}; found {len(sessions)}: {sessions}"
        )

    rng = random.Random(seed)
    rng.shuffle(sessions)

    total_images = sum(session_sizes.values())
    targets = {s: total_images * r for s, r in zip(SPLIT_NAMES, norm_ratios)}
    current = {s: 0 for s in SPLIT_NAMES}
    assigned: Dict[str, List[str]] = {s: [] for s in SPLIT_NAMES}

    for idx, sess in enumerate(sessions):
        n = session_sizes[sess]
        remaining = len(sessions) - idx
        empty_active = [s for s in active_splits if not assigned[s]]

        if remaining == len(empty_active):
            chosen = empty_active[0]
        else:
            def _delta_l2(split_name: str) -> float:
                before = (current[split_name] - targets[split_name]) ** 2
                after = (current[split_name] + n - targets[split_name]) ** 2
                return after - before

            chosen = min(active_splits, key=_delta_l2)

        assigned[chosen].append(sess)
        current[chosen] += n

    for s in SPLIT_NAMES:
        assigned[s].sort()
    return assigned


def _write_data_yaml(yaml_path: Path, out_dir: Path) -> None:
    yaml_path.parent.mkdir(parents=True, exist_ok=True)
    yaml_parent = yaml_path.parent.resolve()
    out_resolved = out_dir.resolve()

    try:
        rel_out = out_resolved.relative_to(yaml_parent).as_posix()
        base_path = yaml_parent.as_posix()
    except ValueError:
        base_path = out_resolved.parent.as_posix()
        rel_out = out_resolved.name

    data_cfg = {
        "path": base_path,
        "train": f"{rel_out}/train/images",
        "val": f"{rel_out}/val/images",
        "test": f"{rel_out}/test/images",
        "names": {i: name for i, name in enumerate(CLASS_NAMES)},
    }
    yaml_path.write_text(
        yaml.safe_dump(data_cfg, sort_keys=False),
        encoding="utf-8",
    )


def run_split(
    raw_dir: str | Path,
    out_dir: str | Path,
    yaml_path: str | Path,
    seed: int = 42,
    ratios: Sequence[float] = (0.70, 0.15, 0.15),
    phash_threshold: int = 6,
) -> Dict[str, object]:
    """Execute end-to-end session split, label remapping, data.yaml, and leakage check."""
    raw_path = Path(raw_dir)
    out_path = Path(out_dir)
    yaml_file = Path(yaml_path)

    if not raw_path.exists():
        raise FileNotFoundError(f"Raw dataset directory not found: {raw_path}")

    samples = discover_raw_samples(raw_path)
    if not samples:
        raise ValueError(f"No images found in {raw_path}")

    class_remap = load_class_remap(raw_path)

    by_session: Dict[str, List[Tuple[Path, Path | None]]] = defaultdict(list)
    for img_path, lbl_path in samples:
        sess = extract_session_id(img_path.name)
        by_session[sess].append((img_path, lbl_path))

    session_sizes = {sess: len(items) for sess, items in by_session.items()}
    split_sessions = assign_sessions_to_splits(session_sizes, ratios=ratios, seed=seed)

    out_path.mkdir(parents=True, exist_ok=True)
    for split in SPLIT_NAMES:
        split_dir = out_path / split
        if split_dir.exists():
            shutil.rmtree(split_dir)
        (split_dir / "images").mkdir(parents=True, exist_ok=True)
        (split_dir / "labels").mkdir(parents=True, exist_ok=True)

    counts: Dict[str, Dict[str, object]] = {}
    files_by_split: Dict[str, List[str]] = {}

    for split in SPLIT_NAMES:
        split_box_counts: Counter = Counter()
        empty_backgrounds = 0
        split_filenames: List[str] = []

        for sess in split_sessions[split]:
            for img_path, lbl_path in sorted(by_session[sess], key=lambda item: item[0].name):
                dst_img = out_path / split / "images" / img_path.name
                dst_lbl = out_path / split / "labels" / f"{img_path.stem}.txt"
                shutil.copy2(img_path, dst_img)

                if lbl_path is None:
                    remapped_text = ""
                    box_counts: Counter = Counter()
                else:
                    raw_text = lbl_path.read_text(encoding="utf-8")
                    remapped_text, box_counts = remap_yolo_label_text(
                        raw_text, class_remap, source_name=str(lbl_path)
                    )

                dst_lbl.write_text(remapped_text, encoding="utf-8")
                if sum(box_counts.values()) == 0:
                    empty_backgrounds += 1
                split_box_counts.update(box_counts)
                split_filenames.append(img_path.name)

        files_by_split[split] = split_filenames
        counts[split] = {
            "images": len(split_filenames),
            "sessions": len(split_sessions[split]),
            "empty_backgrounds": empty_backgrounds,
            "boxes_per_class": {
                CLASS_NAMES[i]: int(split_box_counts.get(i, 0))
                for i in range(len(CLASS_NAMES))
            },
        }

    _write_data_yaml(yaml_file, out_path)
    leakage = check_split_leakage(out_path, phash_threshold=phash_threshold)

    manifest: Dict[str, object] = {
        "seed": int(seed),
        "ratios": [float(r) for r in ratios],
        "raw_dir": str(raw_path),
        "out_dir": str(out_path),
        "yaml_path": str(yaml_file),
        "phash_threshold": int(phash_threshold),
        "class_names": list(CLASS_NAMES),
        "class_remap": {str(k): int(v) for k, v in class_remap.items()},
        "counts": counts,
        "sessions": split_sessions,
        "files": files_by_split,
        "leakage": leakage,
    }
    manifest_path = out_path / "split_manifest.json"
    manifest_path.write_text(json.dumps(manifest, indent=2), encoding="utf-8")

    if leakage["session_overlaps"]:
        raise RuntimeError(f"Session leakage detected: {leakage['session_overlaps']}")
    return manifest


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Split Label Studio YOLO export by capture session (70/15/15)."
    )
    parser.add_argument("--raw", default="dataset/raw", help="Raw Label Studio YOLO export dir")
    parser.add_argument("--out", default="dataset/splits", help="Output splits directory")
    parser.add_argument("--yaml", default="dataset/data.yaml", help="Output Ultralytics data.yaml")
    parser.add_argument("--seed", type=int, default=42, help="Deterministic random seed")
    parser.add_argument(
        "--ratios",
        type=float,
        nargs=3,
        default=[0.70, 0.15, 0.15],
        metavar=("TRAIN", "VAL", "TEST"),
        help="Train/val/test split ratios",
    )
    parser.add_argument(
        "--phash-threshold",
        type=int,
        default=6,
        help="Maximum dHash Hamming distance flagged as near-duplicate leakage",
    )
    return parser


def main(argv: Iterable[str] | None = None) -> int:
    args = build_parser().parse_args(list(argv) if argv is not None else None)
    manifest = run_split(
        raw_dir=args.raw,
        out_dir=args.out,
        yaml_path=args.yaml,
        seed=args.seed,
        ratios=args.ratios,
        phash_threshold=args.phash_threshold,
    )
    counts = manifest["counts"]
    leakage = manifest["leakage"]
    print(f"Split complete (seed={args.seed}) -> {args.out}")
    for split in SPLIT_NAMES:
        c = counts[split]
        print(
            f"  {split:5s}: {c['images']:4d} images | {c['sessions']:2d} sessions | "
            f"{c['empty_backgrounds']:3d} empty | boxes={c['boxes_per_class']}"
        )
    print(f"data.yaml written -> {args.yaml}")
    print(
        f"Leakage check: passed={leakage['passed']} "
        f"(session_overlaps={len(leakage['session_overlaps'])}, "
        f"near_duplicates={len(leakage['near_duplicates'])})"
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

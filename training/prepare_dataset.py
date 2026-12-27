"""Dataset verification and Label Studio YOLO export importer.

Validates raw Godot-captured JPEG images (valid dimensions, ASCII-only filenames,
session-group naming) and cleanly merges Label Studio YOLO exports (zip or folder,
including Local Files exports where ``images/`` is omitted) into ``dataset/raw/``
for ``training/split.py``. Never fabricates images or labels.
"""

from __future__ import annotations

import argparse
import json
import re
import shutil
import tempfile
import zipfile
from collections import Counter
from pathlib import Path
from typing import Any, Dict, Iterable, List, Tuple
from urllib.parse import parse_qs, unquote, urlparse

from PIL import Image, UnidentifiedImageError

from training.split import (
    CLASS_ALIASES,
    CLASS_NAMES,
    IMAGE_EXTENSIONS,
    discover_raw_samples,
    extract_session_id,
    load_class_remap,
)

_ASCII_SAFE_FILENAME_RE = re.compile(r"^[A-Za-z0-9][A-Za-z0-9._-]*\.(jpg|jpeg)$", re.IGNORECASE)
_LS_HEX_PREFIX_RE = re.compile(r"^[0-9a-fA-F]{8}-")
_SESSION_NAMED_RE = re.compile(
    r"^(?:[0-9a-fA-F]{8}-)?[A-Za-z][A-Za-z0-9]*(?:_s\d+)?_[A-Za-z0-9]+\.(jpg|jpeg)$",
    re.IGNORECASE,
)


def is_ascii_safe_jpg_name(filename: str) -> bool:
    """Return True if filename is pure ASCII, Windows/Label-Studio safe, and .jpg/.jpeg."""
    if not filename or any(ord(ch) > 127 or ch.isspace() for ch in filename):
        return False
    return _ASCII_SAFE_FILENAME_RE.match(filename) is not None


def is_valid_session_filename(filename: str) -> bool:
    """Return True if filename matches `<session>_<frame>.jpg` or `<env>_s<NN>_<frame>.jpg`."""
    if not is_ascii_safe_jpg_name(filename):
        return False
    return _SESSION_NAMED_RE.match(filename) is not None


def _collect_raw_images(raw_dir: Path) -> List[Path]:
    images_sub = raw_dir / "images"
    if images_sub.is_dir():
        sub_imgs = sorted(
            p for p in images_sub.iterdir()
            if p.is_file() and p.suffix.lower() in IMAGE_EXTENSIONS
        )
        if sub_imgs:
            return sub_imgs
    return sorted(
        p for p in raw_dir.iterdir()
        if p.is_file() and p.suffix.lower() in IMAGE_EXTENSIONS
    )


def validate_raw_dataset(
    raw_dir: str | Path,
    min_width: int = 160,
    min_height: int = 120,
    expected_size: Tuple[int, int] | None = None,
    min_sessions: int = 3,
) -> Dict[str, object]:
    """Validate raw captured JPEG images for dimensions, naming, and session diversity."""
    root = Path(raw_dir)
    if not root.exists():
        raise FileNotFoundError(f"Raw dataset directory not found: {root}")

    images = _collect_raw_images(root)
    invalid_filenames: List[str] = []
    invalid_session_names: List[str] = []
    corrupt_images: List[str] = []
    dimension_errors: List[Dict[str, object]] = []
    resolutions: Counter = Counter()
    session_counts: Counter = Counter()

    for img_path in images:
        fname = img_path.name
        if not is_ascii_safe_jpg_name(fname):
            invalid_filenames.append(fname)
        if not is_valid_session_filename(fname):
            invalid_session_names.append(fname)

        session_counts[extract_session_id(fname)] += 1

        try:
            with Image.open(img_path) as im:
                im.verify()
            with Image.open(img_path) as im:
                w, h = im.size
                fmt = (im.format or "").upper()
        except (OSError, UnidentifiedImageError, ValueError):
            corrupt_images.append(fname)
            continue

        resolutions[f"{w}x{h}"] += 1
        if fmt not in {"JPEG", "JPG"}:
            dimension_errors.append({"file": fname, "reason": f"unexpected format {fmt!r}"})
        elif expected_size is not None and (w, h) != expected_size:
            dimension_errors.append(
                {
                    "file": fname,
                    "size": [w, h],
                    "expected": list(expected_size),
                    "reason": "size mismatch",
                }
            )
        elif w < min_width or h < min_height:
            dimension_errors.append(
                {
                    "file": fname,
                    "size": [w, h],
                    "reason": f"smaller than {min_width}x{min_height}",
                }
            )

    samples = discover_raw_samples(root)
    labeled_count = sum(1 for _, lbl in samples if lbl is not None)
    unlabeled_count = len(samples) - labeled_count

    passed = (
        len(images) > 0
        and len(invalid_filenames) == 0
        and len(invalid_session_names) == 0
        and len(corrupt_images) == 0
        and len(dimension_errors) == 0
        and len(session_counts) >= min_sessions
    )

    return {
        "passed": passed,
        "raw_dir": str(root),
        "total_images": len(images),
        "labeled_files_found": labeled_count,
        "unlabeled_or_empty_files": unlabeled_count,
        "unique_sessions": len(session_counts),
        "session_counts": dict(sorted(session_counts.items())),
        "resolutions": dict(sorted(resolutions.items())),
        "invalid_filenames": invalid_filenames,
        "invalid_session_names": invalid_session_names,
        "corrupt_images": corrupt_images,
        "dimension_errors": dimension_errors,
    }


def _find_export_root(extracted_dir: Path) -> Path:
    """Locate the directory containing ``labels/`` or ``classes.txt`` inside an export."""
    if (extracted_dir / "labels").is_dir() or (extracted_dir / "classes.txt").is_file():
        return extracted_dir
    for child in sorted(extracted_dir.iterdir()):
        if child.is_dir() and (
            (child / "labels").is_dir() or (child / "classes.txt").is_file()
        ):
            return child
    return extracted_dir


def import_label_studio_export(
    export_path: str | Path,
    raw_dir: str | Path,
) -> Dict[str, object]:
    """Import a Label Studio YOLO export (.zip or directory) cleanly into ``raw_dir``.

    Handles both ``YOLO with Images`` (zip includes ``images/``) and Local Files
    ``YOLO`` exports (zip includes ``labels/`` + ``classes.txt`` while original
    ``.jpg`` files stay in ``raw_dir/``). Reconciles optional 8-hex prefixes on
    exported label filenames so ``training/split.py`` pairs every label cleanly.
    """
    src = Path(export_path)
    dst_raw = Path(raw_dir)
    if not src.exists():
        raise FileNotFoundError(f"Label Studio export not found: {src}")

    dst_raw.mkdir(parents=True, exist_ok=True)
    dst_labels = dst_raw / "labels"
    dst_labels.mkdir(parents=True, exist_ok=True)

    tmp_ctx = tempfile.TemporaryDirectory() if src.is_file() else None
    try:
        if src.is_file():
            if not zipfile.is_zipfile(src):
                raise ValueError(f"Expected a .zip file or directory, got: {src}")
            assert tmp_ctx is not None
            extract_dir = Path(tmp_ctx.name)
            with zipfile.ZipFile(src, "r") as zf:
                zf.extractall(extract_dir)
            export_root = _find_export_root(extract_dir)
        else:
            export_root = _find_export_root(src)

        classes_src = export_root / "classes.txt"
        classes_copied = False
        if classes_src.is_file():
            # Validate class names against canonical project classes before modifying dst_raw.
            load_class_remap(export_root)
            shutil.copy2(classes_src, dst_raw / "classes.txt")
            classes_copied = True

        # Copy exported images if present in the Label Studio archive.
        images_copied = 0
        src_images_dir = export_root / "images"
        if src_images_dir.is_dir():
            exported_imgs = [
                p for p in sorted(src_images_dir.iterdir())
                if p.is_file() and p.suffix.lower() in IMAGE_EXTENSIONS
            ]
            if exported_imgs:
                dst_images = dst_raw / "images"
                dst_images.mkdir(parents=True, exist_ok=True)
                for img in exported_imgs:
                    shutil.copy2(img, dst_images / img.name)
                    images_copied += 1

        # Build lookup of existing images in dst_raw (or dst_raw/images) so hex-prefixed
        # labels can align cleanly with Local Files image stems.
        existing_images = _collect_raw_images(dst_raw)
        stripped_to_img_stem: Dict[str, str] = {}
        exact_img_stems = {p.stem for p in existing_images}
        for img in existing_images:
            stripped_to_img_stem[_LS_HEX_PREFIX_RE.sub("", img.stem)] = img.stem

        src_labels_dir = export_root / "labels"
        if not src_labels_dir.is_dir():
            src_labels_dir = export_root

        labels_copied = 0
        for lbl in sorted(src_labels_dir.glob("*.txt")):
            if lbl.name.lower() == "classes.txt" or not lbl.is_file():
                continue
            target_stem = lbl.stem
            if target_stem not in exact_img_stems:
                stripped = _LS_HEX_PREFIX_RE.sub("", target_stem)
                if stripped in stripped_to_img_stem:
                    target_stem = stripped_to_img_stem[stripped]
            shutil.copy2(lbl, dst_labels / f"{target_stem}.txt")
            labels_copied += 1

        samples = discover_raw_samples(dst_raw)
        matched = sum(1 for _, lbl in samples if lbl is not None)
        return {
            "raw_dir": str(dst_raw),
            "classes_copied": classes_copied,
            "images_copied": images_copied,
            "labels_copied": labels_copied,
            "total_images_discovered": len(samples),
            "matched_label_pairs": matched,
            "canonical_classes": list(CLASS_NAMES),
            "supported_aliases": sorted(CLASS_ALIASES.keys()),
        }
    finally:
        if tmp_ctx is not None:
            tmp_ctx.cleanup()


def extract_ls_image_filename(image_ref: str) -> str:
    """Extract the base image filename from a Label Studio ``data.image`` reference.

    Handles URL-encoded Windows/POSIX Local Files URLs such as
    ``/data/local-files/?d=dataset%5Craw%5CenvA_s01_0001.jpg`` as well as plain
    paths or filenames.
    """
    if not image_ref or not isinstance(image_ref, str):
        return ""
    parsed = urlparse(image_ref)
    query = parse_qs(parsed.query)
    if "d" in query and query["d"]:
        raw_path = unquote(query["d"][0])
    else:
        raw_path = unquote(parsed.path or image_ref)
    normalized = raw_path.replace("\\", "/").strip()
    if not normalized:
        return ""
    return normalized.rsplit("/", 1)[-1]


def _clamp01(value: float) -> float:
    return min(1.0, max(0.0, float(value)))


def _ls_rect_to_yolo(x: float, y: float, width: float, height: float) -> Tuple[float, float, float, float]:
    """Convert Label Studio percentage top-left box [0, 100] to clamped YOLO xywh [0, 1]."""
    cx = _clamp01((float(x) + float(width) / 2.0) / 100.0)
    cy = _clamp01((float(y) + float(height) / 2.0) / 100.0)
    w = _clamp01(float(width) / 100.0)
    h = _clamp01(float(height) / 100.0)
    return cx, cy, w, h


def import_label_studio_json(
    json_path: str | Path,
    raw_dir: str | Path,
) -> Dict[str, object]:
    """Import a Label Studio JSON export into YOLO ``.txt`` labels inside ``raw_dir/labels/``.

    Uses canonical class IDs (``0: bottle``, ``1: cup``, ``2: cell phone``), converts
    Label Studio percentage coordinates ``(x, y, width, height)`` to normalized YOLO
    ``(cx, cy, w, h)``, creates empty ``.txt`` files for completed background frames
    (``result == []``), and skips cancelled annotations (``was_cancelled == True``).
    """
    src = Path(json_path)
    dst_raw = Path(raw_dir)
    if not src.is_file():
        raise FileNotFoundError(f"Label Studio JSON export not found: {src}")

    tasks = json.loads(src.read_text(encoding="utf-8"))
    if not isinstance(tasks, list):
        raise ValueError(f"Expected a JSON list of Label Studio tasks in {src}")

    dst_raw.mkdir(parents=True, exist_ok=True)
    existing_images = _collect_raw_images(dst_raw)
    exact_img_stems = {p.stem for p in existing_images}
    stripped_to_img_stem: Dict[str, str] = {
        _LS_HEX_PREFIX_RE.sub("", p.stem): p.stem for p in existing_images
    }

    parsed_labels: Dict[str, List[str]] = {}
    class_counts: Counter = Counter()
    empty_frames = 0
    cancelled_skipped = 0
    missing_annotations: List[str] = []
    unknown_labels: List[Dict[str, Any]] = []
    unmatched_json_images: List[str] = []
    covered_stems: set[str] = set()

    for task_idx, task in enumerate(tasks):
        if not isinstance(task, dict):
            raise ValueError(f"Task at index {task_idx} is not a JSON object")
        image_ref = str(task.get("data", {}).get("image", ""))
        filename = extract_ls_image_filename(image_ref)
        if not filename:
            raise ValueError(f"Task {task.get('id', task_idx)} is missing data.image")

        stem = Path(filename).stem
        if stem in exact_img_stems:
            target_stem = stem
        else:
            stripped = _LS_HEX_PREFIX_RE.sub("", stem)
            if stripped in stripped_to_img_stem:
                target_stem = stripped_to_img_stem[stripped]
            else:
                target_stem = stem
                if exact_img_stems:
                    unmatched_json_images.append(filename)

        annotations = task.get("annotations", [])
        if not isinstance(annotations, list):
            annotations = []

        valid_anns: List[Dict[str, Any]] = []
        for ann in annotations:
            if not isinstance(ann, dict):
                continue
            if ann.get("was_cancelled", False):
                cancelled_skipped += 1
                continue
            valid_anns.append(ann)

        if not valid_anns:
            missing_annotations.append(filename)
            continue

        # Select latest non-cancelled annotation deterministically.
        chosen_ann = max(
            enumerate(valid_anns),
            key=lambda item: (str(item[1].get("updated_at") or ""), item[0]),
        )[1]
        results = chosen_ann.get("result", [])
        if not isinstance(results, list):
            results = []

        yolo_lines: List[str] = []
        for item in results:
            if not isinstance(item, dict):
                continue
            value = item.get("value", {})
            if not isinstance(value, dict):
                continue
            rect_labels = value.get("rectanglelabels")
            if item.get("type") != "rectanglelabels" and not rect_labels:
                continue
            if not rect_labels or not isinstance(rect_labels, list):
                unknown_labels.append({"file": filename, "label": rect_labels})
                continue

            cx, cy, w, h = _ls_rect_to_yolo(
                value["x"], value["y"], value["width"], value["height"]
            )
            for raw_label in rect_labels:
                key = " ".join(str(raw_label).strip().lower().split())
                if key not in CLASS_ALIASES:
                    unknown_labels.append({"file": filename, "label": str(raw_label)})
                    continue
                cls_id = CLASS_ALIASES[key]
                class_counts[cls_id] += 1
                yolo_lines.append(f"{cls_id} {cx:.6f} {cy:.6f} {w:.6f} {h:.6f}")

        if not yolo_lines:
            empty_frames += 1

        parsed_labels[target_stem] = yolo_lines
        covered_stems.add(target_stem)

    if unknown_labels:
        raise ValueError(
            f"Unknown label(s) in {src}: {unknown_labels[:5]} "
            f"(expected subset of {CLASS_NAMES})"
        )

    dst_labels = dst_raw / "labels"
    dst_labels.mkdir(parents=True, exist_ok=True)
    (dst_raw / "classes.txt").write_text("\n".join(CLASS_NAMES) + "\n", encoding="utf-8")

    for target_stem, lines in sorted(parsed_labels.items()):
        text = "\n".join(lines) + ("\n" if lines else "")
        (dst_labels / f"{target_stem}.txt").write_text(text, encoding="utf-8")

    missing_raw_images = sorted(
        p.name for p in existing_images if p.stem not in covered_stems
    )

    samples = discover_raw_samples(dst_raw)
    matched = sum(1 for _, lbl in samples if lbl is not None)
    passed = (
        len(missing_annotations) == 0
        and len(missing_raw_images) == 0
        and len(unknown_labels) == 0
        and len(parsed_labels) > 0
    )

    return {
        "passed": passed,
        "raw_dir": str(dst_raw),
        "json_path": str(src),
        "tasks_total": len(tasks),
        "annotations_imported": len(parsed_labels),
        "cancelled_annotations_skipped": cancelled_skipped,
        "empty_background_frames": empty_frames,
        "total_boxes": int(sum(class_counts.values())),
        "class_instance_counts": {
            CLASS_NAMES[i]: int(class_counts.get(i, 0)) for i in range(len(CLASS_NAMES))
        },
        "missing_annotations": missing_annotations,
        "missing_raw_images": missing_raw_images,
        "unmatched_json_images": unmatched_json_images,
        "unknown_labels": unknown_labels,
        "total_images_discovered": len(samples),
        "matched_label_pairs": matched,
        "canonical_classes": list(CLASS_NAMES),
    }


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="python -m training.prepare_dataset",
        description="Verify Godot raw dataset images and import Label Studio YOLO exports.",
    )
    parser.add_argument("--raw", default="dataset/raw", help="Raw dataset directory")
    parser.add_argument(
        "--import-ls",
        default=None,
        help="Optional Label Studio YOLO export .zip or extracted folder to merge into --raw",
    )
    parser.add_argument(
        "--import-ls-json",
        default=None,
        help="Optional Label Studio JSON export file to convert into YOLO .txt labels in --raw/labels/",
    )
    parser.add_argument(
        "--verify",
        action="store_true",
        help="Validate raw JPEG dimensions, ASCII filenames, and session diversity",
    )
    parser.add_argument(
        "--expected-size",
        nargs=2,
        type=int,
        default=None,
        metavar=("WIDTH", "HEIGHT"),
        help="Require exact image dimensions (e.g. 640 360)",
    )
    parser.add_argument(
        "--min-sessions",
        type=int,
        default=3,
        help="Minimum number of distinct capture sessions required",
    )
    return parser


def main(argv: Iterable[str] | None = None) -> int:
    args = build_parser().parse_args(list(argv) if argv is not None else None)
    exit_code = 0

    if args.import_ls and args.import_ls_json:
        raise SystemExit("Specify at most one of --import-ls or --import-ls-json.")

    if args.import_ls:
        imp_report = import_label_studio_export(args.import_ls, args.raw)
        print("Label Studio import summary:")
        print(json.dumps(imp_report, indent=2))

    if args.import_ls_json:
        json_report = import_label_studio_json(args.import_ls_json, args.raw)
        print("Label Studio JSON import summary:")
        print(json.dumps(json_report, indent=2))
        if not json_report["passed"]:
            exit_code = 1

    if args.verify or (not args.import_ls and not args.import_ls_json):
        expected = tuple(args.expected_size) if args.expected_size else None
        val_report = validate_raw_dataset(
            args.raw,
            expected_size=expected,
            min_sessions=args.min_sessions,
        )
        print("Raw dataset verification summary:")
        print(json.dumps(val_report, indent=2))
        if not val_report["passed"]:
            exit_code = 1

    return exit_code


if __name__ == "__main__":
    raise SystemExit(main())

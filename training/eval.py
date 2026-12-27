"""Evaluate pretrained YOLO26 baseline (COCO-mapped) or fine-tuned weights.

Supports the frozen pre-training baseline protocol (COCO IDs 39/41/67 mapped to
bottle/cup/cell phone) and custom fine-tuned weights on the exact same split,
measuring mAP50, mAP50-95, per-class AP50, and single-frame inference FPS.
"""

from __future__ import annotations

import argparse
import json
import os
import shutil
import tempfile
import time
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from typing import Dict, Iterable, List, Mapping, Optional, Sequence, Tuple

import numpy as np
import yaml

CLASS_NAMES: List[str] = ["bottle", "cup", "cell phone"]
COCO_TO_DATASET: Dict[int, int] = {39: 0, 41: 1, 67: 2}
DATASET_TO_COCO: Dict[int, int] = {0: 39, 1: 41, 2: 67}
IMAGE_EXTENSIONS = {".jpg", ".jpeg", ".png", ".bmp", ".webp"}
DEFAULT_WORKERS: int = 0 if os.name == "nt" else 4
DEFAULT_BATCH: int = 8


def map_coco_id(coco_id: int) -> Optional[int]:
    """Map a COCO-80 class ID to canonical dataset ID (0..2), or None."""
    return COCO_TO_DATASET.get(int(coco_id), None)


def _require_ultralytics():
    try:
        import torch
        from ultralytics import YOLO
    except ImportError as exc:
        raise RuntimeError(
            "ultralytics and torch are required to run model evaluation. "
            "Install PyTorch (with CUDA for RTX 4050) and `pip install ultralytics>=8.4.0`."
        ) from exc
    return torch, YOLO


def resolve_split_paths(data_yaml_path: str | Path, split: str = "test") -> Tuple[Path, Path]:
    """Resolve image and label directories for a split defined in ``data.yaml``."""
    yaml_path = Path(data_yaml_path).resolve()
    if not yaml_path.exists():
        raise FileNotFoundError(f"Dataset YAML not found: {yaml_path}")

    cfg = yaml.safe_load(yaml_path.read_text(encoding="utf-8")) or {}
    if split not in cfg or not cfg[split]:
        raise KeyError(f"Split '{split}' not found in {yaml_path}")

    raw_base = cfg.get("path")
    if raw_base:
        base_candidate = Path(str(raw_base))
        if base_candidate.is_absolute():
            base_dir = base_candidate
        elif (yaml_path.parent / base_candidate).exists():
            base_dir = (yaml_path.parent / base_candidate).resolve()
        else:
            base_dir = base_candidate.resolve()
    else:
        base_dir = yaml_path.parent

    split_entry = Path(str(cfg[split]))
    images_dir = split_entry if split_entry.is_absolute() else (base_dir / split_entry).resolve()
    if not images_dir.exists():
        raise FileNotFoundError(f"Split images directory not found: {images_dir}")

    if images_dir.name == "images":
        labels_dir = images_dir.parent / "labels"
    else:
        labels_dir = Path(str(images_dir).replace(f"{os.sep}images", f"{os.sep}labels"))
    return images_dir, labels_dir


def list_split_images(images_dir: Path) -> List[Path]:
    return sorted(
        p for p in images_dir.iterdir()
        if p.is_file() and p.suffix.lower() in IMAGE_EXTENSIONS
    )


def remap_label_line_to_coco(line: str) -> Optional[str]:
    """Remap one canonical YOLO label line (0/1/2) to COCO IDs (39/41/67)."""
    stripped = line.strip()
    if not stripped:
        return None
    parts = stripped.split()
    if len(parts) < 5:
        raise ValueError(f"Malformed YOLO label line: '{stripped}'")
    ds_id = int(float(parts[0]))
    if ds_id not in DATASET_TO_COCO:
        raise ValueError(f"Unexpected dataset class ID {ds_id}; expected {sorted(DATASET_TO_COCO)}")
    coco_id = DATASET_TO_COCO[ds_id]
    return " ".join([str(coco_id)] + parts[1:5])


def count_gt_boxes(images: List[Path], labels_dir: Path) -> Dict[str, int]:
    counts: Counter = Counter()
    for img_path in images:
        lbl_path = labels_dir / f"{img_path.stem}.txt"
        if not lbl_path.exists():
            continue
        for line in lbl_path.read_text(encoding="utf-8").splitlines():
            stripped = line.strip()
            if not stripped:
                continue
            ds_id = int(float(stripped.split()[0]))
            if 0 <= ds_id < len(CLASS_NAMES):
                counts[ds_id] += 1
    return {CLASS_NAMES[i]: int(counts.get(i, 0)) for i in range(len(CLASS_NAMES))}


def _prepare_coco_temp_dataset(
    images: List[Path],
    labels_dir: Path,
    model_names: Mapping[int, str] | Sequence[str],
    tmp_root: Path,
) -> Path:
    tmp_imgs = tmp_root / "test" / "images"
    tmp_lbls = tmp_root / "test" / "labels"
    tmp_imgs.mkdir(parents=True, exist_ok=True)
    tmp_lbls.mkdir(parents=True, exist_ok=True)

    for img_path in images:
        dst_img = tmp_imgs / img_path.name
        try:
            os.link(img_path, dst_img)
        except OSError:
            shutil.copy2(img_path, dst_img)

        src_lbl = labels_dir / f"{img_path.stem}.txt"
        dst_lbl = tmp_lbls / f"{img_path.stem}.txt"
        if not src_lbl.exists():
            dst_lbl.write_text("", encoding="utf-8")
            continue

        remapped: List[str] = []
        for raw_line in src_lbl.read_text(encoding="utf-8").splitlines():
            mapped = remap_label_line_to_coco(raw_line)
            if mapped is not None:
                remapped.append(mapped)
        dst_lbl.write_text("\n".join(remapped) + ("\n" if remapped else ""), encoding="utf-8")

    if isinstance(model_names, Mapping):
        names_dict = {int(k): str(v) for k, v in model_names.items()}
    else:
        names_dict = {idx: str(v) for idx, v in enumerate(model_names)}
    tmp_yaml = tmp_root / "baseline_coco.yaml"
    cfg = {
        "path": tmp_root.resolve().as_posix(),
        "train": "test/images",
        "val": "test/images",
        "test": "test/images",
        "names": names_dict,
    }
    tmp_yaml.write_text(yaml.safe_dump(cfg, sort_keys=False), encoding="utf-8")
    return tmp_yaml


def _select_device(torch_mod, requested: str) -> Tuple[str, str]:
    if requested:
        device = requested
    elif torch_mod.cuda.is_available():
        device = "0"
    else:
        device = "cpu"

    if device != "cpu" and torch_mod.cuda.is_available():
        idx = int(device.split(",")[0]) if device.split(",")[0].isdigit() else 0
        device_name = torch_mod.cuda.get_device_name(idx)
    else:
        device_name = "CPU"
    return device, device_name


def _benchmark_fps(
    model,
    torch_mod,
    images: List[Path],
    imgsz: int,
    conf: float,
    device: str,
    filter_classes: Optional[List[int]],
) -> Tuple[float, float]:
    if not images:
        return 0.0, 0.0

    use_cuda = device != "cpu" and torch_mod.cuda.is_available()
    warmup_imgs = images[: min(3, len(images))]
    for img_path in warmup_imgs:
        model.predict(
            source=str(img_path),
            imgsz=imgsz,
            conf=conf,
            device=device,
            classes=filter_classes,
            verbose=False,
        )
    if use_cuda:
        torch_mod.cuda.synchronize()

    t0 = time.perf_counter()
    for img_path in images:
        model.predict(
            source=str(img_path),
            imgsz=imgsz,
            conf=conf,
            device=device,
            classes=filter_classes,
            verbose=False,
        )
    if use_cuda:
        torch_mod.cuda.synchronize()
    elapsed = max(time.perf_counter() - t0, 1e-9)

    fps = len(images) / elapsed
    avg_latency_ms = (elapsed / len(images)) * 1000.0
    return round(fps, 3), round(avg_latency_ms, 3)


def _extract_metrics(metrics, baseline: bool) -> Tuple[Optional[float], Optional[float], Dict[str, Optional[float]], Dict[str, Optional[float]]]:
    per_class_ap50: Dict[str, Optional[float]] = {name: None for name in CLASS_NAMES}
    per_class_ap: Dict[str, Optional[float]] = {name: None for name in CLASS_NAMES}

    raw_indices = getattr(metrics.box, "ap_class_index", [])
    raw_ap50 = getattr(metrics.box, "ap50", [])
    raw_ap = getattr(metrics.box, "ap", [])

    indices = [int(i) for i in np.atleast_1d(raw_indices).tolist()] if len(raw_indices) else []
    ap50_vals = [float(v) for v in np.atleast_1d(raw_ap50).tolist()] if len(raw_ap50) else []
    ap_vals = [float(v) for v in np.atleast_1d(raw_ap).tolist()] if len(raw_ap) else []

    matched_ap50: List[float] = []
    matched_ap: List[float] = []

    for idx, cls_id in enumerate(indices):
        ds_id = map_coco_id(cls_id) if baseline else (cls_id if 0 <= cls_id < len(CLASS_NAMES) else None)
        if ds_id is None:
            continue
        cls_name = CLASS_NAMES[ds_id]
        if idx < len(ap50_vals):
            per_class_ap50[cls_name] = round(ap50_vals[idx], 5)
            matched_ap50.append(ap50_vals[idx])
        if idx < len(ap_vals):
            per_class_ap[cls_name] = round(ap_vals[idx], 5)
            matched_ap.append(ap_vals[idx])

    map50 = round(float(np.mean(matched_ap50)), 5) if matched_ap50 else None
    map50_95 = round(float(np.mean(matched_ap)), 5) if matched_ap else None
    return map50, map50_95, per_class_ap50, per_class_ap


def evaluate(
    data_yaml: str | Path,
    split: str = "test",
    baseline: bool = False,
    weights: Optional[str | Path] = None,
    baseline_model: str = "yolo26n.pt",
    imgsz: int = 640,
    batch: int = DEFAULT_BATCH,
    fps_conf: float = 0.25,
    device: str = "",
    workers: int = DEFAULT_WORKERS,
    output_path: Optional[str | Path] = None,
) -> Dict[str, object]:
    """Run YOLO26 evaluation on ``split`` and optionally save JSON metrics."""
    if baseline == bool(weights):
        raise ValueError("Specify exactly one of --baseline or --weights <path.pt>.")

    torch_mod, YOLO = _require_ultralytics()
    images_dir, labels_dir = resolve_split_paths(data_yaml, split=split)
    images = list_split_images(images_dir)
    if not images:
        raise ValueError(f"No images found in split '{split}' directory: {images_dir}")

    gt_counts = count_gt_boxes(images, labels_dir)
    resolved_device, device_name = _select_device(torch_mod, device)

    if baseline:
        model_ref = baseline_model
        model = YOLO(model_ref)
        filter_classes = sorted(COCO_TO_DATASET.keys())
        with tempfile.TemporaryDirectory(prefix="yolo26_baseline_eval_") as tmp_dir:
            tmp_yaml = _prepare_coco_temp_dataset(
                images=images,
                labels_dir=labels_dir,
                model_names=model.names,
                tmp_root=Path(tmp_dir),
            )
            metrics = model.val(
                data=str(tmp_yaml),
                split="test",
                imgsz=imgsz,
                batch=batch,
                device=resolved_device,
                workers=workers,
                classes=filter_classes,
                plots=False,
                verbose=False,
            )
    else:
        weights_path = Path(str(weights))
        if not weights_path.exists():
            raise FileNotFoundError(f"Weights file not found: {weights_path}")
        model_ref = str(weights_path)
        model = YOLO(model_ref)
        filter_classes = None
        metrics = model.val(
            data=str(Path(data_yaml).resolve()),
            split=split,
            imgsz=imgsz,
            batch=batch,
            device=resolved_device,
            workers=workers,
            plots=False,
            verbose=False,
        )

    map50, map50_95, per_class_ap50, per_class_ap50_95 = _extract_metrics(metrics, baseline=baseline)
    fps, avg_latency_ms = _benchmark_fps(
        model=model,
        torch_mod=torch_mod,
        images=images,
        imgsz=imgsz,
        conf=fps_conf,
        device=resolved_device,
        filter_classes=filter_classes,
    )

    result: Dict[str, object] = {
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "mode": "baseline" if baseline else "finetuned",
        "model": model_ref,
        "data": str(data_yaml),
        "split": split,
        "imgsz": int(imgsz),
        "device": resolved_device,
        "device_name": device_name,
        "num_images": len(images),
        "gt_boxes_per_class": gt_counts,
        "coco_to_dataset": {str(k): v for k, v in COCO_TO_DATASET.items()} if baseline else None,
        "mAP50": map50,
        "mAP50_95": map50_95,
        "per_class_ap50": per_class_ap50,
        "per_class_ap50_95": per_class_ap50_95,
        "inference_fps": fps,
        "avg_latency_ms": avg_latency_ms,
        "fps_conf_threshold": float(fps_conf),
    }

    if output_path:
        out_file = Path(output_path)
        out_file.parent.mkdir(parents=True, exist_ok=True)
        out_file.write_text(json.dumps(result, indent=2), encoding="utf-8")

    return result


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Evaluate YOLO26 baseline (COCO-mapped) or fine-tuned weights."
    )
    parser.add_argument("--data", default="dataset/data.yaml", help="Path to data.yaml")
    parser.add_argument("--split", default="test", choices=["train", "val", "test"], help="Split to evaluate")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument(
        "--baseline",
        action="store_true",
        help="Evaluate pretrained yolo26n.pt mapped via COCO IDs 39/41/67",
    )
    mode.add_argument("--weights", default=None, help="Path to fine-tuned .pt weights")
    parser.add_argument("--baseline-model", default="yolo26n.pt", help="Pretrained baseline checkpoint")
    parser.add_argument("--imgsz", type=int, default=640, help="Evaluation image size")
    parser.add_argument(
        "--batch",
        type=int,
        default=DEFAULT_BATCH,
        help="Validation batch size (default 8 for 6GB VRAM safety on RTX 4050)",
    )
    parser.add_argument("--fps-conf", type=float, default=0.25, help="Confidence threshold for FPS benchmark")
    parser.add_argument("--device", default="", help="CUDA device id (e.g. '0') or 'cpu' (default: auto)")
    parser.add_argument(
        "--workers",
        type=int,
        default=DEFAULT_WORKERS,
        help="Validation DataLoader worker count (0 on Windows to avoid spawn/paging errors)",
    )
    parser.add_argument("--output", default="results/eval.json", help="Output JSON metrics file")
    return parser


def main(argv: Iterable[str] | None = None) -> int:
    args = build_parser().parse_args(list(argv) if argv is not None else None)
    result = evaluate(
        data_yaml=args.data,
        split=args.split,
        baseline=args.baseline,
        weights=args.weights,
        baseline_model=args.baseline_model,
        imgsz=args.imgsz,
        batch=args.batch,
        fps_conf=args.fps_conf,
        device=args.device,
        workers=args.workers,
        output_path=args.output,
    )
    print(f"Evaluation complete ({result['mode']}: {result['model']}) on {result['split']} ({result['num_images']} imgs)")
    print(f"  Device     : {result['device_name']} ({result['device']})")
    print(f"  mAP50      : {result['mAP50']}")
    print(f"  mAP50-95   : {result['mAP50_95']}")
    print(f"  Per-class AP50: {result['per_class_ap50']}")
    print(f"  Inference  : {result['inference_fps']} FPS ({result['avg_latency_ms']} ms/frame)")
    print(f"Saved -> {args.output}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

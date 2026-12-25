"""Rank worst detection failure cases and render an annotated contact sheet.

Provides pure-Python/PIL helpers (``score_image_errors`` and
``build_error_contact_sheet``) usable without ``ultralytics``/``torch``, plus a
CLI runner that evaluates a dataset split with either ``--baseline`` or
``--weights`` and writes the top-K worst errors PNG and JSON report.
"""

from __future__ import annotations

import argparse
import json
import math
import os
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
from typing import Any, Dict, Iterable, List, Optional, Sequence, Tuple

import numpy as np
import yaml
from PIL import Image, ImageDraw, ImageFont

CLASS_NAMES: List[str] = ["bottle", "cup", "cell phone"]
COCO_TO_DATASET: Dict[int, int] = {39: 0, 41: 1, 67: 2}
IMAGE_EXTENSIONS = {".jpg", ".jpeg", ".png", ".bmp", ".webp"}

_GT_COLOR = (0, 230, 118)
_PRED_COLOR = (255, 61, 87)
_BG_COLOR = (20, 24, 30)
_HEADER_BG = (32, 39, 50)
_TEXT_COLOR = (240, 244, 248)
_ACCENT_COLOR = (255, 209, 102)


def _normalize_class(cls_val: Any) -> str:
    if isinstance(cls_val, (int, np.integer)):
        idx = int(cls_val)
        return CLASS_NAMES[idx] if 0 <= idx < len(CLASS_NAMES) else str(idx)
    text = str(cls_val).strip().lower()
    if text.isdigit():
        idx = int(text)
        return CLASS_NAMES[idx] if 0 <= idx < len(CLASS_NAMES) else text
    return text


def _xywh_to_xyxy(box: Dict[str, Any]) -> Tuple[float, float, float, float]:
    xc = float(box["x"])
    yc = float(box["y"])
    w = max(0.0, float(box["w"]))
    h = max(0.0, float(box["h"]))
    return xc - w / 2.0, yc - h / 2.0, xc + w / 2.0, yc + h / 2.0


def compute_iou(box_a: Dict[str, Any], box_b: Dict[str, Any]) -> float:
    """Compute IoU between two normalized center-xywh box dicts."""
    ax1, ay1, ax2, ay2 = _xywh_to_xyxy(box_a)
    bx1, by1, bx2, by2 = _xywh_to_xyxy(box_b)

    ix1 = max(ax1, bx1)
    iy1 = max(ay1, by1)
    ix2 = min(ax2, bx2)
    iy2 = min(ay2, by2)

    iw = max(0.0, ix2 - ix1)
    ih = max(0.0, iy2 - iy1)
    inter = iw * ih
    if inter <= 0.0:
        return 0.0

    area_a = max(0.0, ax2 - ax1) * max(0.0, ay2 - ay1)
    area_b = max(0.0, bx2 - bx1) * max(0.0, by2 - by1)
    union = area_a + area_b - inter
    return float(inter / union) if union > 0.0 else 0.0


def score_image_errors(
    gt_boxes: Sequence[Dict[str, Any]],
    pred_boxes: Sequence[Dict[str, Any]],
    iou_thresh: float = 0.5,
    loc_iou_min: float = 0.1,
) -> Dict[str, Any]:
    """Score detection errors on a single image.

    Boxes are dicts with normalized center ``x, y, w, h`` and ``cls`` (int or
    class name), plus optional ``conf`` on predictions.

    Returns counts for ``tp``, ``fn``, ``fp``, ``class_confusion``,
    ``localization``, a numeric ``severity`` score (0.0 for perfect), and
    ``primary_cause``.
    """
    n_gt = len(gt_boxes)
    n_pred = len(pred_boxes)

    gt_classes = [_normalize_class(b["cls"]) for b in gt_boxes]
    sorted_preds = sorted(
        list(pred_boxes),
        key=lambda b: float(b.get("conf", 1.0)),
        reverse=True,
    )
    pred_classes = [_normalize_class(b["cls"]) for b in sorted_preds]
    pred_confs = [float(b.get("conf", 1.0)) for b in sorted_preds]

    iou_mat = np.zeros((n_pred, n_gt), dtype=np.float64)
    for pi, pb in enumerate(sorted_preds):
        for gi, gb in enumerate(gt_boxes):
            iou_mat[pi, gi] = compute_iou(pb, gb)

    matched_gt = [False] * n_gt
    matched_pred = [False] * n_pred

    tp = 0
    class_confusion = 0
    localization = 0
    cause_weights = {
        "false_negative": 0.0,
        "class_confusion": 0.0,
        "false_positive": 0.0,
        "localization": 0.0,
    }

    # 1. True positives: same class, IoU >= iou_thresh
    for pi in range(n_pred):
        best_gi = -1
        best_iou = iou_thresh - 1e-12
        for gi in range(n_gt):
            if matched_gt[gi] or pred_classes[pi] != gt_classes[gi]:
                continue
            if iou_mat[pi, gi] >= iou_thresh and iou_mat[pi, gi] > best_iou:
                best_iou = float(iou_mat[pi, gi])
                best_gi = gi
        if best_gi >= 0:
            matched_pred[pi] = True
            matched_gt[best_gi] = True
            tp += 1

    # 2. Class confusion: different class, well-localized (IoU >= iou_thresh)
    for pi in range(n_pred):
        if matched_pred[pi]:
            continue
        best_gi = -1
        best_iou = iou_thresh - 1e-12
        for gi in range(n_gt):
            if matched_gt[gi] or pred_classes[pi] == gt_classes[gi]:
                continue
            if iou_mat[pi, gi] >= iou_thresh and iou_mat[pi, gi] > best_iou:
                best_iou = float(iou_mat[pi, gi])
                best_gi = gi
        if best_gi >= 0:
            matched_pred[pi] = True
            matched_gt[best_gi] = True
            class_confusion += 1
            cause_weights["class_confusion"] += 0.9 + 0.3 * pred_confs[pi]

    # 3. Localization error: same class, loc_iou_min <= IoU < iou_thresh
    for pi in range(n_pred):
        if matched_pred[pi]:
            continue
        best_gi = -1
        best_iou = loc_iou_min - 1e-12
        for gi in range(n_gt):
            if matched_gt[gi] or pred_classes[pi] != gt_classes[gi]:
                continue
            val = float(iou_mat[pi, gi])
            if loc_iou_min <= val < iou_thresh and val > best_iou:
                best_iou = val
                best_gi = gi
        if best_gi >= 0:
            matched_pred[pi] = True
            matched_gt[best_gi] = True
            localization += 1
            cause_weights["localization"] += 0.5 * (1.0 - best_iou)

    # 4. Remaining unmatched GT -> false negatives
    fn = sum(1 for m in matched_gt if not m)
    cause_weights["false_negative"] += float(fn) * 1.0

    # 5. Remaining unmatched predictions -> false positives
    fp = 0
    for pi, is_matched in enumerate(matched_pred):
        if not is_matched:
            fp += 1
            cause_weights["false_positive"] += 0.6 + 0.4 * pred_confs[pi]

    severity = round(sum(cause_weights.values()), 4)
    if severity <= 0.0:
        primary_cause = "correct"
    else:
        primary_cause = max(cause_weights.items(), key=lambda item: item[1])[0]

    return {
        "severity": severity,
        "primary_cause": primary_cause,
        "tp": tp,
        "fn": fn,
        "fp": fp,
        "class_confusion": class_confusion,
        "localization": localization,
        "num_gt": n_gt,
        "num_pred": n_pred,
    }


def _draw_box_with_tag(
    draw: ImageDraw.ImageDraw,
    box: Dict[str, Any],
    offset: Tuple[int, int],
    scaled_size: Tuple[int, int],
    bounds: Tuple[int, int],
    color: Tuple[int, int, int],
    tag: str,
    font: ImageFont.ImageFont,
) -> None:
    ox, oy = offset
    nw, nh = scaled_size
    tw, th = bounds
    x1, y1, x2, y2 = _xywh_to_xyxy(box)

    px1 = int(round(ox + x1 * nw))
    py1 = int(round(oy + y1 * nh))
    px2 = int(round(ox + x2 * nw))
    py2 = int(round(oy + y2 * nh))

    px1, px2 = sorted((max(0, min(tw - 1, px1)), max(0, min(tw - 1, px2))))
    py1, py2 = sorted((max(0, min(th - 1, py1)), max(0, min(th - 1, py2))))
    if px2 <= px1:
        px2 = min(tw - 1, px1 + 1)
    if py2 <= py1:
        py2 = min(th - 1, py1 + 1)

    draw.rectangle([px1, py1, px2, py2], outline=color, width=2)
    ty = max(0, py1 - 12)
    draw.rectangle([px1, ty, min(tw - 1, px1 + len(tag) * 6 + 6), min(th - 1, ty + 12)], fill=color)
    draw.text((px1 + 3, ty + 1), tag, fill=(10, 12, 16), font=font)


def _render_tile(
    record: Dict[str, Any],
    thumb_size: Tuple[int, int],
    header_h: int,
    font: ImageFont.ImageFont,
) -> Image.Image:
    tw, th = thumb_size
    tile = Image.new("RGB", (tw, th + header_h), _BG_COLOR)
    draw = ImageDraw.Draw(tile)

    # Header bar
    draw.rectangle([0, 0, tw - 1, header_h - 1], fill=_HEADER_BG)
    img_path = Path(record["image_path"])
    fname = str(record.get("filename") or img_path.name)
    if len(fname) > 20:
        fname = fname[:17] + "..."
    cause = str(record.get("primary_cause", "unknown"))
    severity = float(record.get("severity", 0.0))
    header_text = f"{fname} | {cause} | {severity:.2f}"
    draw.text((6, 7), header_text, fill=_ACCENT_COLOR, font=font)

    # Letterboxed image thumbnail
    canvas = Image.new("RGB", (tw, th), (12, 15, 20))
    resampling = getattr(Image, "Resampling", Image).LANCZOS
    with Image.open(img_path) as im:
        rgb = im.convert("RGB")
        iw, ih = rgb.size
        scale = min(tw / max(iw, 1), th / max(ih, 1))
        nw = max(1, int(round(iw * scale)))
        nh = max(1, int(round(ih * scale)))
        ox = (tw - nw) // 2
        oy = (th - nh) // 2
        resized = rgb.resize((nw, nh), resampling)
        canvas.paste(resized, (ox, oy))

    canvas_draw = ImageDraw.Draw(canvas)
    for gt in record.get("gt_boxes", []):
        cls_label = _normalize_class(gt["cls"])
        _draw_box_with_tag(
            canvas_draw,
            gt,
            offset=(ox, oy),
            scaled_size=(nw, nh),
            bounds=(tw, th),
            color=_GT_COLOR,
            tag=f"GT:{cls_label}",
            font=font,
        )

    for pred in record.get("pred_boxes", []):
        cls_label = _normalize_class(pred["cls"])
        conf = float(pred.get("conf", 0.0))
        _draw_box_with_tag(
            canvas_draw,
            pred,
            offset=(ox, oy),
            scaled_size=(nw, nh),
            bounds=(tw, th),
            color=_PRED_COLOR,
            tag=f"{cls_label} {conf:.2f}",
            font=font,
        )

    tile.paste(canvas, (0, header_h))
    return tile


def build_error_contact_sheet(
    records: Sequence[Dict[str, Any]],
    output_path: str | Path,
    cols: int = 5,
    thumb_size: Tuple[int, int] = (320, 240),
) -> Path:
    """Render up to ``len(records)`` error tiles into a grid contact sheet PNG.

    Draws green GT boxes, red predicted boxes, and per-tile headers showing
    ``filename | primary_cause | severity``.
    """
    out_file = Path(output_path)
    out_file.parent.mkdir(parents=True, exist_ok=True)
    font = ImageFont.load_default()
    tw, th = int(thumb_size[0]), int(thumb_size[1])
    header_h = 26
    legend_h = 30
    pad = 8

    items = list(records)
    if not items:
        sheet = Image.new("RGB", (max(480, tw + 2 * pad), legend_h + 64), _BG_COLOR)
        draw = ImageDraw.Draw(sheet)
        draw.text((12, 10), "Error Contact Sheet | GREEN=GT | RED=Pred", fill=_TEXT_COLOR, font=font)
        draw.text((12, 46), "No error cases to display.", fill=_ACCENT_COLOR, font=font)
        sheet.save(out_file, format="PNG")
        return out_file

    n_cols = max(1, min(int(cols), len(items)))
    n_rows = math.ceil(len(items) / n_cols)
    cell_w = tw
    cell_h = th + header_h

    sheet_w = pad + n_cols * (cell_w + pad)
    sheet_h = legend_h + pad + n_rows * (cell_h + pad)
    sheet = Image.new("RGB", (sheet_w, sheet_h), _BG_COLOR)
    draw = ImageDraw.Draw(sheet)

    draw.rectangle([0, 0, sheet_w - 1, legend_h - 1], fill=_HEADER_BG)
    draw.text(
        (10, 9),
        f"Worst Error Cases ({len(items)})  |  GREEN = Ground Truth  |  RED = Prediction",
        fill=_TEXT_COLOR,
        font=font,
    )

    for idx, rec in enumerate(items):
        r = idx // n_cols
        c = idx % n_cols
        tile = _render_tile(rec, thumb_size=(tw, th), header_h=header_h, font=font)
        x0 = pad + c * (cell_w + pad)
        y0 = legend_h + pad + r * (cell_h + pad)
        sheet.paste(tile, (x0, y0))

    sheet.save(out_file, format="PNG")
    return out_file


def _require_ultralytics():
    try:
        import torch
        from ultralytics import YOLO
    except ImportError as exc:
        raise RuntimeError(
            "ultralytics and torch are required to run model inference for error analysis. "
            "Install PyTorch (with CUDA for RTX 4050) and `pip install ultralytics>=8.4.0`."
        ) from exc
    return torch, YOLO


def _resolve_split_paths(data_yaml_path: str | Path, split: str = "test") -> Tuple[Path, Path]:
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


def _load_gt_boxes(label_path: Path) -> List[Dict[str, Any]]:
    if not label_path.exists():
        return []
    boxes: List[Dict[str, Any]] = []
    for raw_line in label_path.read_text(encoding="utf-8").splitlines():
        stripped = raw_line.strip()
        if not stripped:
            continue
        parts = stripped.split()
        if len(parts) < 5:
            continue
        cls_id = int(float(parts[0]))
        cls_name = CLASS_NAMES[cls_id] if 0 <= cls_id < len(CLASS_NAMES) else str(cls_id)
        boxes.append(
            {
                "cls": cls_name,
                "x": float(parts[1]),
                "y": float(parts[2]),
                "w": float(parts[3]),
                "h": float(parts[4]),
            }
        )
    return boxes


def analyze_split_errors(
    data_yaml: str | Path,
    split: str = "test",
    baseline: bool = False,
    weights: Optional[str | Path] = None,
    baseline_model: str = "yolo26n.pt",
    top_k: int = 30,
    conf: float = 0.25,
    iou_thresh: float = 0.5,
    imgsz: int = 640,
    device: str = "",
    cols: int = 5,
    output_png: str | Path = "results/error_contact_sheet.png",
    output_json: str | Path = "results/errors_top30.json",
) -> Dict[str, Any]:
    """Run inference on ``split``, rank top-K errors, and save contact sheet + JSON."""
    if baseline == bool(weights):
        raise ValueError("Specify exactly one of --baseline or --weights <path.pt>.")

    torch_mod, YOLO = _require_ultralytics()
    images_dir, labels_dir = _resolve_split_paths(data_yaml, split=split)
    images = sorted(
        p for p in images_dir.iterdir()
        if p.is_file() and p.suffix.lower() in IMAGE_EXTENSIONS
    )
    if not images:
        raise ValueError(f"No images found in {images_dir}")

    resolved_device = device if device else ("0" if torch_mod.cuda.is_available() else "cpu")
    model_ref = baseline_model if baseline else str(Path(str(weights)))
    if not baseline and not Path(model_ref).exists():
        raise FileNotFoundError(f"Weights file not found: {model_ref}")

    model = YOLO(model_ref)
    filter_classes = sorted(COCO_TO_DATASET.keys()) if baseline else None

    all_records: List[Dict[str, Any]] = []
    cause_summary: Counter = Counter()

    for img_path in images:
        gt_boxes = _load_gt_boxes(labels_dir / f"{img_path.stem}.txt")
        preds = model.predict(
            source=str(img_path),
            imgsz=imgsz,
            conf=conf,
            device=resolved_device,
            classes=filter_classes,
            verbose=False,
        )
        pred_boxes: List[Dict[str, Any]] = []
        if preds and preds[0].boxes is not None and len(preds[0].boxes) > 0:
            boxes_obj = preds[0].boxes
            xywhn = boxes_obj.xywhn.cpu().numpy()
            confs = boxes_obj.conf.cpu().numpy()
            clss = boxes_obj.cls.cpu().numpy()
            for (xc, yc, bw, bh), c_val, cls_raw in zip(xywhn, confs, clss):
                cls_int = int(cls_raw)
                ds_id = COCO_TO_DATASET.get(cls_int) if baseline else cls_int
                if ds_id is None or not (0 <= ds_id < len(CLASS_NAMES)):
                    continue
                pred_boxes.append(
                    {
                        "cls": CLASS_NAMES[ds_id],
                        "conf": round(float(c_val), 4),
                        "x": round(float(xc), 6),
                        "y": round(float(yc), 6),
                        "w": round(float(bw), 6),
                        "h": round(float(bh), 6),
                    }
                )

        scored = score_image_errors(gt_boxes, pred_boxes, iou_thresh=iou_thresh)
        cause_summary[scored["primary_cause"]] += 1
        all_records.append(
            {
                "filename": img_path.name,
                "image_path": str(img_path),
                **scored,
                "gt_boxes": gt_boxes,
                "pred_boxes": pred_boxes,
            }
        )

    ranked = sorted(all_records, key=lambda r: (-float(r["severity"]), r["filename"]))
    error_only = [r for r in ranked if float(r["severity"]) > 0.0]
    selected = error_only[: max(0, int(top_k))]

    sheet_path = build_error_contact_sheet(selected, output_path=output_png, cols=cols)

    report: Dict[str, Any] = {
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "mode": "baseline" if baseline else "finetuned",
        "model": model_ref,
        "data": str(data_yaml),
        "split": split,
        "imgsz": int(imgsz),
        "conf_threshold": float(conf),
        "iou_threshold": float(iou_thresh),
        "total_images": len(all_records),
        "images_with_errors": len(error_only),
        "top_k_selected": len(selected),
        "cause_counts_all_images": dict(cause_summary),
        "contact_sheet": str(sheet_path),
        "top_errors": selected,
    }

    json_file = Path(output_json)
    json_file.parent.mkdir(parents=True, exist_ok=True)
    json_file.write_text(json.dumps(report, indent=2), encoding="utf-8")
    return report


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Rank worst YOLO26 error cases and build a contact sheet."
    )
    parser.add_argument("--data", default="dataset/data.yaml", help="Path to data.yaml")
    parser.add_argument("--split", default="test", choices=["train", "val", "test"], help="Split to analyze")
    mode = parser.add_mutually_exclusive_group(required=True)
    mode.add_argument("--weights", default=None, help="Path to fine-tuned .pt weights")
    mode.add_argument("--baseline", action="store_true", help="Analyze pretrained yolo26n.pt baseline")
    parser.add_argument("--baseline-model", default="yolo26n.pt", help="Pretrained baseline model")
    parser.add_argument("--top-k", type=int, default=30, help="Maximum worst error images to include")
    parser.add_argument("--conf", type=float, default=0.25, help="Prediction confidence threshold")
    parser.add_argument("--iou", type=float, default=0.5, help="IoU threshold for TP/confusion matching")
    parser.add_argument("--imgsz", type=int, default=640, help="Inference image size")
    parser.add_argument("--cols", type=int, default=5, help="Columns in output contact sheet")
    parser.add_argument("--device", default="", help="CUDA device id or 'cpu' (default: auto)")
    parser.add_argument(
        "--output",
        default="results/error_contact_sheet.png",
        help="Output contact sheet PNG path",
    )
    parser.add_argument(
        "--json",
        default="results/errors_top30.json",
        help="Output JSON error report path",
    )
    return parser


def main(argv: Iterable[str] | None = None) -> int:
    args = build_parser().parse_args(list(argv) if argv is not None else None)
    report = analyze_split_errors(
        data_yaml=args.data,
        split=args.split,
        baseline=args.baseline,
        weights=args.weights,
        baseline_model=args.baseline_model,
        top_k=args.top_k,
        conf=args.conf,
        iou_thresh=args.iou,
        imgsz=args.imgsz,
        device=args.device,
        cols=args.cols,
        output_png=args.output,
        output_json=args.json,
    )
    print(
        f"Error analysis complete: {report['images_with_errors']}/{report['total_images']} images had errors "
        f"(saved top {report['top_k_selected']})."
    )
    print(f"  Cause breakdown : {report['cause_counts_all_images']}")
    print(f"  Contact sheet   : {report['contact_sheet']}")
    print(f"  JSON report     : {args.json}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

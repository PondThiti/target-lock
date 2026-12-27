"""Fine-tune YOLO26 on the custom 3-class dataset with persistent checkpoints.

Supports deterministic seeding, periodic checkpointing, clean ``--resume``,
and writes a concise ``train_summary.json`` inside the run directory.
"""

from __future__ import annotations

import argparse
import csv
import json
import os
import time
from datetime import datetime, timezone
from pathlib import Path
from typing import Dict, Iterable, Optional, Tuple

DEFAULT_WORKERS: int = 0 if os.name == "nt" else 4
DEFAULT_BATCH: int = 8


def _require_ultralytics():
    try:
        import torch
        from ultralytics import YOLO
    except ImportError as exc:
        raise RuntimeError(
            "ultralytics and torch are required for training. "
            "Install PyTorch (with CUDA for RTX 4050) and `pip install ultralytics>=8.4.0`."
        ) from exc
    return torch, YOLO


def find_resume_checkpoint(
    project: str | Path,
    name: str,
    weights: Optional[str | Path] = None,
) -> Path:
    """Resolve checkpoint path for ``--resume`` (explicit ``--weights`` or ``last.pt``)."""
    candidate = Path(weights) if weights else Path(project) / name / "weights" / "last.pt"
    if not candidate.exists():
        raise FileNotFoundError(
            f"Resume checkpoint not found at {candidate}. "
            "Pass --weights <path/to/last.pt> or run without --resume first."
        )
    return candidate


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


def _read_last_results_row(save_dir: Path) -> Optional[Dict[str, float]]:
    csv_path = save_dir / "results.csv"
    if not csv_path.exists():
        return None
    with csv_path.open("r", encoding="utf-8", newline="") as f:
        rows = list(csv.DictReader(f))
    if not rows:
        return None
    last = rows[-1]
    parsed: Dict[str, float] = {}
    for k, v in last.items():
        if k is None or v is None:
            continue
        key = k.strip()
        val_str = v.strip()
        try:
            parsed[key] = float(val_str)
        except ValueError:
            continue
    return parsed or None


def run_train(
    data: str | Path = "dataset/data.yaml",
    model_name: str = "yolo26n.pt",
    imgsz: int = 640,
    epochs: int = 100,
    patience: int = 20,
    save_period: int = 5,
    batch: int = DEFAULT_BATCH,
    project: str | Path = "training/runs",
    name: str = "yolo26n_custom",
    seed: int = 42,
    resume: bool = False,
    weights: Optional[str | Path] = None,
    device: str = "",
    workers: int = DEFAULT_WORKERS,
) -> Dict[str, object]:
    """Train or resume YOLO26 and write ``train_summary.json`` into the run folder."""
    torch_mod, YOLO = _require_ultralytics()
    resolved_device, device_name = _select_device(torch_mod, device)

    t0 = time.perf_counter()
    if resume:
        ckpt = find_resume_checkpoint(project=project, name=name, weights=weights)
        model = YOLO(str(ckpt))
        train_kwargs = {"resume": True}
        if device:
            train_kwargs["device"] = resolved_device
        results = model.train(**train_kwargs)
        used_model = str(ckpt)
    else:
        data_path = Path(data).resolve()
        if not data_path.exists():
            raise FileNotFoundError(f"Dataset YAML not found: {data_path}")
        project_path = Path(project).resolve()
        project_path.mkdir(parents=True, exist_ok=True)
        model = YOLO(model_name)
        results = model.train(
            data=str(data_path),
            imgsz=imgsz,
            epochs=epochs,
            patience=patience,
            save_period=save_period,
            batch=batch,
            project=str(project_path),
            name=name,
            exist_ok=True,
            seed=seed,
            deterministic=True,
            device=resolved_device,
            workers=workers,
        )
        used_model = model_name

    duration_sec = round(time.perf_counter() - t0, 2)
    trainer_save_dir = getattr(getattr(model, "trainer", None), "save_dir", None)
    save_dir = Path(trainer_save_dir) if trainer_save_dir else (Path(project).resolve() / name)
    best_pt = save_dir / "weights" / "best.pt"
    last_pt = save_dir / "weights" / "last.pt"

    val_metrics: Dict[str, Optional[float]] = {}
    box_metrics = getattr(results, "box", None) if results is not None else None
    if box_metrics is not None:
        val_metrics["mAP50"] = round(float(box_metrics.map50), 5)
        val_metrics["mAP50_95"] = round(float(box_metrics.map), 5)
    last_csv = _read_last_results_row(save_dir)

    summary: Dict[str, object] = {
        "timestamp": datetime.now(timezone.utc).isoformat(),
        "resumed": bool(resume),
        "model": used_model,
        "data": str(data),
        "imgsz": int(imgsz),
        "epochs": int(epochs),
        "patience": int(patience),
        "save_period": int(save_period),
        "batch": int(batch),
        "seed": int(seed),
        "device": resolved_device,
        "device_name": device_name,
        "duration_sec": duration_sec,
        "save_dir": str(save_dir),
        "best_weights": str(best_pt) if best_pt.exists() else None,
        "last_weights": str(last_pt) if last_pt.exists() else None,
        "val_metrics": val_metrics or None,
        "last_epoch_csv": last_csv,
    }

    save_dir.mkdir(parents=True, exist_ok=True)
    summary_path = save_dir / "train_summary.json"
    summary_path.write_text(json.dumps(summary, indent=2), encoding="utf-8")
    return summary


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        description="Train or resume YOLO26 on the custom bottle/cup/cell phone dataset."
    )
    parser.add_argument("--data", default="dataset/data.yaml", help="Path to data.yaml")
    parser.add_argument("--model", default="yolo26n.pt", help="Pretrained YOLO26 model checkpoint")
    parser.add_argument("--imgsz", type=int, default=640, help="Training image size")
    parser.add_argument("--epochs", type=int, default=100, help="Maximum training epochs")
    parser.add_argument("--patience", type=int, default=20, help="Early stopping patience")
    parser.add_argument("--save-period", type=int, default=5, help="Checkpoint save period (epochs)")
    parser.add_argument(
        "--batch",
        type=int,
        default=DEFAULT_BATCH,
        help="Batch size (default 8 for 6GB VRAM safety on RTX 4050)",
    )
    parser.add_argument("--project", default="training/runs", help="Persistent output project dir")
    parser.add_argument("--name", default="yolo26n_custom", help="Run folder name under --project")
    parser.add_argument("--seed", type=int, default=42, help="Deterministic random seed")
    parser.add_argument("--resume", action="store_true", help="Resume training from last.pt or --weights")
    parser.add_argument("--weights", default=None, help="Explicit checkpoint path for --resume")
    parser.add_argument("--device", default="", help="CUDA device id (e.g. '0') or 'cpu' (default: auto)")
    parser.add_argument(
        "--workers",
        type=int,
        default=DEFAULT_WORKERS,
        help="DataLoader worker count (0 on Windows to avoid spawn/paging errors)",
    )
    return parser


def main(argv: Iterable[str] | None = None) -> int:
    args = build_parser().parse_args(list(argv) if argv is not None else None)
    summary = run_train(
        data=args.data,
        model_name=args.model,
        imgsz=args.imgsz,
        epochs=args.epochs,
        patience=args.patience,
        save_period=args.save_period,
        batch=args.batch,
        project=args.project,
        name=args.name,
        seed=args.seed,
        resume=args.resume,
        weights=args.weights,
        device=args.device,
        workers=args.workers,
    )
    print(f"Training finished in {summary['duration_sec']}s -> {summary['save_dir']}")
    print(f"  Best weights : {summary['best_weights']}")
    print(f"  Val metrics  : {summary['val_metrics']}")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

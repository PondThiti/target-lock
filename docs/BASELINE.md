# Frozen Baseline Protocol (Pre-Training)

> **Status**: FROZEN protocol (metrics are `TBD` until S3 dataset is exported to `dataset/raw/` and `training/eval.py --baseline` is executed in S4). Do NOT modify protocol after training starts.

## Baseline Definition
- **Model**: Pretrained `yolo26n.pt` (Ultralytics YOLO26 nano, COCO-80 weights, zero fine-tuning)
- **COCO -> Dataset Class Mapping**:
  | Dataset ID | Class Name | COCO Class ID |
  | --- | --- | --- |
  | `0` | `bottle` | `39` |
  | `1` | `cup` | `41` |
  | `2` | `cell phone` | `67` |
- **Evaluation Split**: Held-out `test` split (`15%` by capture session, `seed=42`) from `dataset/data.yaml` — exact same split used for fine-tuned evaluation.
- **Inference Settings**: `imgsz=640`, standard evaluation thresholds (`conf=0.001` for mAP; `conf=0.25` or recorded runtime threshold for FPS benchmark), hardware recorded at run time.
- **Rule**: Never tune hyperparameters on the `test` split. Losing to baseline is a valid scientific result and must be explained honestly in `docs/ERROR_ANALYSIS.md`.

## Baseline Metrics (Frozen Target Table)
| Metric | Pretrained `yolo26n.pt` Baseline | Fine-Tuned `yolo26n.pt` | Result File |
| --- | --- | --- | --- |
| `mAP50` | TBD | TBD | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| `mAP50-95` | TBD | TBD | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| AP50 `bottle` | TBD | TBD | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| AP50 `cup` | TBD | TBD | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| AP50 `cell phone` | TBD | TBD | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| Inference FPS (imgsz=640) | TBD | TBD | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| Hardware / Device | TBD | TBD | Recorded by `training/eval.py` |

## Command to Populate Baseline (S4)
```bash
python training/eval.py --data dataset/data.yaml --baseline --output results/eval_baseline.json
```

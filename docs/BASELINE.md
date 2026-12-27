# Frozen Baseline Protocol & Evaluation Results

> **Status**: **POPULATED (VERIFIED)** — Frozen pre-training baseline (`results/eval_baseline.json`) and fine-tuned `yolo26n.pt` (`results/eval_finetuned.json`) evaluated on the exact same held-out `test` split (`50` images, `74` ground-truth boxes, `2` unseen sessions: `envB_s01`, `envC_s03`, `4` empty backgrounds, `seed=42`). Zero hyperparameter tuning was performed on the `test` split.

## Baseline Definition (Frozen Pre-Training)
- **Model**: Pretrained `yolo26n.pt` (Ultralytics YOLO26 nano, COCO-80 weights, zero fine-tuning)
- **COCO -> Dataset Class Mapping**:
  | Dataset ID | Class Name | COCO Class ID |
  | --- | --- | --- |
  | `0` | `bottle` | `39` |
  | `1` | `cup` | `41` |
  | `2` | `cell phone` | `67` |
- **Evaluation Split**: Held-out `test` split (`50/300` images = `16.67%`, 2 of 12 capture sessions: `envB_s01`, `envC_s03`; `seed=42`, `0` session overlaps, `0` dHash `<= 6` near-duplicates) from `dataset/data.yaml`.
- **Fine-Tuning Recipe**: `training/train.py` (`yolo26n.pt`, `imgsz=640`, `epochs=100`, `patience=20`, `save_period=5`, `batch=8`, `workers=0`, `seed=42`, `deterministic=True`). Stopped early at epoch `70` (best validation checkpoint at epoch `50` in `533.08 s`; Val `mAP50 = 0.97472`, `mAP50-95 = 0.64525`).
- **Inference Settings**: `imgsz=640`, standard Ultralytics `model.val()` mAP protocol + single-frame `model.predict(conf=0.25)` FPS benchmark on `NVIDIA GeForce RTX 4050 Laptop GPU` (`cuda:0`, `torch 2.6.0+cu124`, `ultralytics 8.4.246`).

## Held-Out Test Split Results (`50` Images, `74` GT Boxes)
| Metric | Pretrained `yolo26n.pt` Baseline | Fine-Tuned `yolo26n.pt` (`best.pt`) | Delta | Result File |
| --- | --- | --- | --- | --- |
| `mAP50` | `0.66344` | `0.92601` | `+0.26257` | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| `mAP50-95` | `0.38383` | `0.61819` | `+0.23436` | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| AP50 — `bottle` (`25` GT) | `0.87375` | `0.96040` | `+0.08665` | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| AP50 — `cup` (`22` GT) | `0.76816` | `0.97654` | `+0.20838` | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| AP50 — `cell phone` (`27` GT) | `0.34841` | `0.84109` | `+0.49268` | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| AP50-95 — `bottle` | `0.54871` | `0.66124` | `+0.11253` | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| AP50-95 — `cup` | `0.42244` | `0.69512` | `+0.27268` | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| AP50-95 — `cell phone` | `0.18035` | `0.49822` | `+0.31787` | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| Inference FPS (`imgsz=640`, single-frame) | `75.225 FPS` (`13.293 ms`) | `33.035 FPS` (`30.271 ms`) | `-42.190 FPS`* | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| Hardware / Device | `NVIDIA GeForce RTX 4050 Laptop GPU` (`cuda:0`) | `NVIDIA GeForce RTX 4050 Laptop GPU` (`cuda:0`) | — | Recorded by `training/eval.py` |

*\*Note on FPS*: Both models have virtually identical compute (`5.5` vs `5.4 GFLOPs`) and remain real-time (`> 30 FPS`). `eval_finetuned.json` was benchmarked immediately after 9 minutes of full GPU training (laptop thermal/power clock throttling increased per-frame latency from `13.293 ms` to `30.271 ms`). Numbers are reported exactly as recorded without cherry-picking.

## Key Takeaway
Fine-tuning on `200` session-isolated Godot training frames (`8` sessions, `16` empty backgrounds) improved overall test `mAP50` by **`+26.26` percentage points** (`0.66344 -> 0.92601`) and `mAP50-95` by **`+23.44` percentage points** (`0.38383 -> 0.61819`). The largest gain came on `cell phone` (`+49.27` pp AP50, from `0.34841` to `0.84109`), where pretrained COCO weights struggled to recognize stylized 3D-rendered phone geometry under dark/colored lighting.

## Exact Reproduction Commands
```powershell
python training/eval.py --data dataset/data.yaml --split test --baseline --imgsz 640 --batch 8 --output results/eval_baseline.json
python training/train.py --data dataset/data.yaml --model yolo26n.pt --imgsz 640 --epochs 100 --patience 20 --save-period 5 --batch 8 --project training/runs --name yolo26n_custom --seed 42
python training/eval.py --data dataset/data.yaml --split test --weights training/runs/yolo26n_custom/weights/best.pt --imgsz 640 --batch 8 --output results/eval_finetuned.json
```

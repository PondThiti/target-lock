# Project Plan

## S1: Foundation (LEAD)
- Create folder layout, `.gitignore`, `README.md`, `AGENTS.md` (<60 lines), `requirements.txt`.
- Create `docs/PLAN.md`, `docs/BASELINE.md` (frozen before training), `docs/AI_LOG.md`, `docs/AI_ERRORS.md`, `docs/STATE.md`.
- Check: VERIFIER validates layout, Contract alignment, zero fabricated metrics, clean git commit.

## S2: Code Implementation (Parallel, No Real Data Required)
- **M1 (`dataset/`, `training/`, `docs/CAPTURE_GUIDE.md`)**: `split.py` (70/15/15 by capture session, fixed seed, `data.yaml`, pHash leakage check), `eval.py` (test split, baseline COCO mapping + custom weights), `train.py` (`yolo26n.pt`, imgsz 640, epochs 100, patience 20, save_period 5, resume), `errors.py` (top-30 worst error contact sheet), `CAPTURE_GUIDE.md`.
- **M2 (`bridge/`, `esp32_firmware/`)**: UDP + Serial relay (`--mock-serial`, `--mock-detections`, unplugged-board resilience), non-blocking `millis()` ESP32 sketch (`LOCK`/`HIT`/`IDLE`, 2s watchdog, wiring + servo power note).
- **M3 (`godot_hud/`)**: Godot 4 HUD (`127.0.0.1:5005` recv, `:5006` send, center `xywh` -> top-left scaled, 0.5s packet clear, 1.0s lock at `conf >= 0.6`, hit/score/combo/fire effect).
- **Tests (`tests/`)**: JSON schema, UDP roundtrip, mock serial + unplug resilience, split leakage (perceptual hash), model loading (skip with reason).
- Check: automated tests + mock end-to-end run + VERIFIER audit.

## S3: Data Gate (Human Step)
- Collect 200–500 labelled images (`bottle`, `cup`, `cell phone` + ~10% empty backgrounds) in Label Studio YOLO format -> `dataset/raw/`.
- If absent, log exact commands in `docs/HUMAN_TODO.md` and proceed to S5.

## S4: Model & Error Analysis (After S3 Data Present)
- Run `split.py` + leakage test, freeze & run pretrained `yolo26n.pt` baseline on `test` split, record in `docs/BASELINE.md`.
- Train fine-tuned `yolo26n.pt` in background with persistent checkpoints, evaluate on `test` split (never tune on test), compare to baseline, run `errors.py`, group failure causes in `docs/ERROR_ANALYSIS.md`.

## S5: Delivery & Audit
- Repo audit (public readiness, secret scan, test suite, git history).
- Draft `docs/POSTER.md`, `docs/DEMO.md`, `docs/QA/{M1,M2,M3}.md`, `docs/HUMAN_TODO.md`, and final `docs/STATE.md`.
- Check: VERIFIER final audit.

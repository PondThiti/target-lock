# Project State (`target-lock`)

## Done (Blocks 1–5 Complete — Ready for Human Labeling Checkpoint)
- **GPU & Python Env (`torch_env`)**: Python 3.12.16, `torch 2.6.0+cu124` (`cuda: True`, RTX 4050 Laptop 6GB), `ultralytics 8.4.246`, `pyserial 3.5`, `pytest 9.2.0`, `jsonschema 4.26.0`; `yolo26n.pt` verified on `cuda:0`.
- **Full Test Suite**: `pytest tests/ -v` -> **29/29 passed (0 skipped)**; `0` secrets, `0` tracked `__pycache__/`, `.pt`, or raw `.jpg`.
- **Godot 4.7.2 & Clean Capture**: `headless_smoke.gd` **PASS**; fixed `gl_compatibility` `envA` white-clipping (`5a86a19`); generated & verified **300 clean `640x360` `.jpg` images** in `dataset/raw/` (12 sessions `envA/B/C_s01..04`, 24 empty BG = 8%, 0 labels, `<=0.07%` clipped white).
- **Bare ESP32 Compile Check**: `esp32_firmware.ino` compiled cleanly via bundled `arduino-cli` (`esp32:esp32 3.3.12`: 272,148 bytes = 20% flash). Physical upload/LED test still `NOT VERIFIED` (no COM port connected yet).
- **Label Studio Ready**: `miniconda3\envs\labelstudioenv` (`label-studio 1.23.2`, `sentry-sdk 2.78.0` < 3.0.0) verified ready to launch.

## Next Run (Block 6 / Phase B — Triggered After User Returns)
1. User labels 300 images in Label Studio (`bottle`, `cup`, `cell phone`; submit 24 empty frames with zero boxes) and returns exported YOLO `.zip` path.
2. User creates/pushes `PondThiti/target-lock` (public) and plugs in + flashes bare ESP32 to verify LED (`LOCK`/`HIT` 1-blink/`IDLE`/`IDLE_TIMEOUT`).
3. Run `prepare_dataset --import-ls` -> `training/split.py` -> `pytest tests/test_split_leakage.py -v`.
4. Run Baseline `eval.py --baseline` -> `train.py` (RTX 4050, `batch=8`) -> Final `eval.py` & `errors.py`.
5. Populate real metrics/errors into `docs/{BASELINE,POSTER,ERROR_ANALYSIS,DEMO,QA/M1-M3}.md`, `README.md`, commit & push final submission.

## Blockers (Human Checkpoints Only)
- Manual Label Studio annotation of `dataset/raw/` (300 images -> YOLO `.zip`).
- Bare ESP32 USB connection & physical flash/LED verification (`NOT VERIFIED` — 0 COM ports currently attached).
- GitHub remote `PondThiti/target-lock` does not exist yet (policy forbids AI from creating remote repos).

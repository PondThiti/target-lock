# Project State (`target-lock`)

## Done (Blocks 1–5 Complete — Ready for Human Labeling Checkpoint)
- **GPU & Python Env (`torch_env`)**: Python 3.12.16, `torch 2.6.0+cu124` (`cuda: True`, RTX 4050 Laptop 6GB), `ultralytics 8.4.246`, `pyserial 3.5`, `pytest 9.2.0`; `pytest tests/ -v` -> **29/29 passed (0 skipped)**.
- **Godot 4.7.2 & Clean Capture**: `headless_smoke.gd` **PASS**; **300 clean `640x360` `.jpg` images** verified in `dataset/raw/` (12 sessions `envA/B/C_s01..04`, 24 empty BG = 8%, 0 corrupt/invalid).
- **Bare ESP32 Flashed (`COM6`)**: `esp32_firmware/esp32_firmware.ino` compiled (`272,148 bytes = 20%`) and **flashed to `COM6`** (`USB-SERIAL CH340`, `ESP32-D0WD-V3 rev v3.1`, `Hash of data verified`). Live Serial (`LOCK`/`HIT`/`IDLE`/`IDLE_TIMEOUT`) & LED visual check remain `NOT VERIFIED` because Arduino IDE `serial-monitor` currently holds `COM6`.
- **Label Studio Ready**: `labelstudioenv` (`label-studio 1.23.2`, `sentry-sdk 2.78.0 < 3.0.0`) verified ready to launch.

## Next Run (Block 6 / Phase B — Triggered After User Returns)
1. User verifies ESP32 LED/Serial on `COM6` (and closes Arduino IDE Serial Monitor so Python can open `COM6`).
2. User creates/pushes `PondThiti/target-lock` (public) via `gh repo create` or `git remote add origin` + `git push`.
3. User labels 300 images in Label Studio (`bottle`, `cup`, `cell phone`; submit 24 empty frames with zero boxes) and returns exported YOLO `.zip` path.
4. Run `prepare_dataset --import-ls` -> `training/split.py` -> `pytest tests/test_split_leakage.py -v` -> Baseline `eval.py --baseline` -> `train.py` (RTX 4050, `batch=8`) -> Final `eval.py` & `errors.py`.
5. Populate real metrics/errors into `docs/{BASELINE,POSTER,ERROR_ANALYSIS,DEMO,QA/M1-M3}.md`, `README.md`, commit & push.

## Blockers (Human Checkpoints Only)
- Manual Label Studio annotation of `dataset/raw/` (300 images -> YOLO `.zip`).
- Live ESP32 Serial & onboard LED verification on `COM6` (`NOT VERIFIED` — close Arduino IDE `serial-monitor` first).
- GitHub remote `PondThiti/target-lock` does not exist yet (policy forbids AI from creating remote repos).

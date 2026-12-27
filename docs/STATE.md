# Project State

## Done
- **S1 Foundation & S2 Code**: repo scaffold, `training/{split,eval,train,errors}.py`, `bridge/`, `esp32_firmware/`, `godot_hud/`, S5 draft docs (`POSTER.md`, `DEMO.md`, `QA/M1-M3.md`, `HUMAN_TODO.md`).
- **Godot 4 Clean Capture & Live Stream Pipeline**:
  - `godot_hud/`: isolated `CleanViewport` (`640x360`) 3D procedural world (`envA`/`envB`/`envC`, `bottle`/`cup`/`cell phone`, 8% empty hard negatives), interactive capture (`F6`–`F11`) in `main.tscn`, batch randomized exporter `batch_capture.tscn`, and updated `headless_smoke.gd`.
  - `bridge/`: local TCP JPEG frame receiver (`bridge/godot_source.py`) + `--source godot` (`GodotYoloDetector`, port `5007`, non-breaking for webcam/mock modes and Contract v1 UDP `5005`/`5006`).
  - `training/`: `extract_session_id` & `discover_raw_samples` updated for `envX_sNN_####.jpg` + Label Studio Local Files exports; added `training/prepare_dataset.py` verifier/importer.
  - `tests/`: `25` unit tests (`24` passed, `1` skipped `ultralytics`); fixed all 5 read-only VERIFIER findings (logged in `docs/AI_ERRORS.md`).

## Assumptions & Environment
- Canonical classes: `bottle` (0), `cup` (1), `cell phone` (2); Contract v1 UDP `5005`/`5006` + Serial `LOCK`/`HIT`/`IDLE` preserved pending user confirmation of Bare ESP32 option 1 vs 2.
- `godot`, `ultralytics`, CUDA `torch`, `pyserial`, `pytest`, and `arduino-cli` not installed yet (marked `NOT VERIFIED`).

## Next Run
1. User confirms Bare ESP32 option 1 vs 2 and installs Godot 4 + `torch`/`ultralytics`/`pyserial`.
2. Capture 200–500 clean `.jpg` via Godot (`batch_capture.tscn` or interactive `F9`/`F10`), verify with `training.prepare_dataset --verify`, label manually in Label Studio, and import YOLO export.
3. Run `training/split.py` + leakage test -> **S4 Model** (`eval.py --baseline`, `train.py`, `eval.py --weights`, `errors.py`, real metrics in `docs/BASELINE.md` & `docs/POSTER.md`).
4. Run live loop: `bridge.main --source godot` <-> Godot 4 `main.tscn` <-> ESP32.

## Blockers (Human Action Required)
- Godot 4, `ultralytics`, CUDA `torch`, `pyserial`, and Arduino CLI/IDE not installed.
- `dataset/raw/` has `0` captured/labelled images (`200–500` needed via Godot + Label Studio).
- Bare ESP32 option choice (1 vs 2), physical flashing, and GitHub `origin` remote creation.

# Project State (`target-lock`)

## Done (Phase A Complete)
- **Bare ESP32 Firmware (Option 1 — Contract v1)**: `esp32_firmware/esp32_firmware.ino` refactored to onboard Built-in LED (`#define LED_PIN 2`, zero external libs/servo/buzzer), non-blocking `millis()`, `IDLE`=OFF, `LOCK`=SOLID ON, `HIT`=1x clean blink (`150ms` ON / `150ms` OFF -> `IDLE`), `2000ms` `IDLE_TIMEOUT` watchdog.
- **Godot 4 Clean Capture & Live Stream**: isolated `CleanViewport` (`640x360`) 3D world (`envA`/`envB`/`envC`, 8% empty BG), interactive (`F6`–`F11`) + `batch_capture.tscn`, and `bridge/main.py --source godot` TCP (`:5007`) live receiver.
- **Training & Repo Readiness**: `training/train.py` & `training/eval.py` hardened for RTX 4050 6GB + Windows (`batch=8`, `workers=0` on Windows, `data.yaml` resolver verified); `README.md`, `AGENTS.md`, `esp32_firmware/README.md`, `docs/{HUMAN_TODO,DEMO,POSTER,QA/M2}.md` updated for `target-lock` & Bare ESP32.
- **Tests & Hygiene**: `29` unit tests (`28` passed, `1` skipped `ultralytics`); `0` secrets, `0` tracked `__pycache__/` or heavy artifacts.

## Next Run (Phase B — Waiting for User Real Outputs)
1. User links/pushes `origin` to `https://github.com/<YOUR_GITHUB_USERNAME>/target-lock.git` and installs `torch` (CUDA), `ultralytics`, `pyserial`, `pytest`, Godot 4.
2. Flash bare ESP32 (`esp32_firmware.ino`) & verify `READY`/`LOCK`/`HIT` (1-blink)/`IDLE`/`IDLE_TIMEOUT` via Serial Monitor + Python CLI.
3. Capture 200–500 `.jpg` via Godot `batch_capture.tscn` -> Label Studio -> `prepare_dataset.py` -> `split.py` + leakage test.
4. Run `eval.py --baseline` -> `train.py` -> `eval.py --weights` -> `errors.py`, then run live end-to-end demo (`Godot <-> bridge <-> Bare ESP32`).
5. Populate real verified metrics & error analysis into `docs/{BASELINE,POSTER,ERROR_ANALYSIS,DEMO,QA/M1-M3}.md`, `README.md`, and push final commit.

## Blockers (Human Action Required)
- `torch` (CUDA), `ultralytics`, `pyserial`, `pytest`, Godot 4, and Arduino IDE/`arduino-cli` not installed yet (`NOT VERIFIED`).
- Bare ESP32 flashing, Godot capture/Label Studio (0 images in `dataset/raw/`), and GitHub `target-lock` remote creation/push require human execution.

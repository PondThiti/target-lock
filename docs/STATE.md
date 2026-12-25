# Project State

## Done
- **S1 Foundation**: repo layout, `.gitignore`, `README.md`, `AGENTS.md` (28 lines), `requirements.txt`, `docs/PLAN.md`, frozen `docs/BASELINE.md`, `docs/AI_LOG.md`, `docs/AI_ERRORS.md` (VERIFIER PASS).
- **S2 Code**: `training/{split,eval,train,errors}.py`, `dataset/README.md`, `docs/CAPTURE_GUIDE.md`, `bridge/{protocol,serial_link,detector,main}.py`, `esp32_firmware/{esp32_firmware.ino,README.md}`, `godot_hud/` (Godot 4 HUD + `headless_smoke.gd`), `tests/` (17 unit tests: 16 passed, 1 skipped `ultralytics`). Fixed 2 S2 VERIFIER defects (logged in `docs/AI_ERRORS.md`).
- **S3 Data Gate**: checked `dataset/raw/` -> `0` images (skipped S4 per `GOAL.md`).
- **S5 Delivery**: `docs/POSTER.md` (real/TBD only), `docs/DEMO.md`, `docs/QA/{M1,M2,M3}.md`, `docs/HUMAN_TODO.md`.

## Assumptions & Environment
- CONFIG defaults: `bottle`/`cup`/`cell phone` (COCO 39/41/67); ESP32 DevKit V1 (`GPIO2/18/19`); `MEMBER=all`.
- Local RTX 4050 6GB GPU detected -> no Colab notebook created.
- Local git repo initialized on `main` (`NomeDesu`); no `origin` remote yet (no remote repo created).

## Next Run
1. Check `docs/HUMAN_TODO.md` completion: verify `dataset/raw/` has `200–500` labelled images and `ultralytics`+CUDA `torch` are installed.
2. Execute **S4 Model**: `split.py` + leakage test -> frozen `eval.py --baseline` -> background `train.py` -> `eval.py --weights` -> `errors.py` -> `docs/ERROR_ANALYSIS.md` -> fill real numbers in `docs/BASELINE.md` & `docs/POSTER.md`.
3. Run Godot `headless_smoke.gd` if `godot` is installed; push to `origin` if configured.

## Blockers (Human Action Required)
- No labelled images in `dataset/raw/` (`0` / `200–500` needed).
- `ultralytics`, CUDA `torch`, `pyserial`, Godot 4, and Arduino CLI/IDE not installed yet.
- Physical ESP32 DevKit V1 wiring/flashing & GitHub `origin` remote creation.

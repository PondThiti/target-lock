# Project State

## Done
- S1 Foundation created: repo folders, `.gitignore`, `README.md`, `AGENTS.md` (<60 lines), `requirements.txt`, `docs/PLAN.md`, `docs/BASELINE.md` (frozen), `docs/AI_LOG.md`, `docs/AI_ERRORS.md`, local git init (`main`).

## Assumptions & Environment
- CONFIG defaults active: classes=`bottle, cup, cell phone` (COCO 39, 41, 67); ESP32 DevKit V1 (`LED=GPIO2`, `SERVO=GPIO18`, `BUZZER=GPIO19`); `MEMBER=all`.
- Local GPU detected: NVIDIA GeForce RTX 4050 Laptop GPU (6141 MiB), so Colab notebook is skipped per GOAL.md.
- Python 3.11 has `numpy`, `cv2`, `PIL`, `yaml`, `jsonschema`; missing `ultralytics`, `torch`, `pyserial`, `pytest`, Godot 4, and Arduino CLI/PIO.
- No GitHub remote `origin` configured yet; commits stay local only.

## Next
- Run S1 VERIFIER audit.
- Launch S2 parallel writers (`DATA+MODEL`, `BRIDGE+FIRMWARE`, `HUD`) + `tests/` + mock end-to-end verification.

## Blockers
- S3 Data Gate: `dataset/raw/` has 0 images (human capture + Label Studio export needed).
- Hardware/GUI/ML tools (`ultralytics`, CUDA `torch`, `pyserial`, Godot 4, Arduino IDE/CLI) not installed yet.

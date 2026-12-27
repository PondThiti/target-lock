# Project State (`target-lock`)

## Done (Phase A + Block 6 / Phase B Complete)
- **Dataset & Anti-Leakage Split**: Added `--import-ls-json` in `training/prepare_dataset.py`; imported `300/300` Label Studio annotations (`437` boxes: `142` bottle, `138` cup, `157` cell phone; `24` empty BG); split `seed=42` -> `train=200` (`8` sess), `val=50` (`2` sess), `test=50` (`2` sess: `envB_s01`, `envC_s03`); leakage check **PASS** (`0` overlaps, `0` dHash `<= 6` near-duplicates).
- **Frozen Baseline vs Fine-Tuned `yolo26n.pt` (RTX 4050 6GB, `test` split `50` imgs / `74` GT boxes)**:
  - Baseline (`results/eval_baseline.json`): `mAP50 = 0.66344`, `mAP50-95 = 0.38383`, AP50 `bottle=0.874 / cup=0.768 / cell phone=0.348`, `75.225 FPS`.
  - Fine-Tuned `best.pt` (`70/100` ep early stop, best ep `50`, `533.08 s`, Val `mAP50=0.97472`, `results/eval_finetuned.json`): **`mAP50 = 0.92601`** (`+0.26257`), **`mAP50-95 = 0.61819`** (`+0.23436`), AP50 `bottle=0.960 / cup=0.977 / cell phone=0.841`, `33.035 FPS`.
- **Error Analysis (`results/error_contact_sheet.png`, `docs/ERROR_ANALYSIS.md`)**: `35/50` error-free; `15/50` errors (`FP=8` desk distractors, `FN=5` tiny/dim targets, `class_confusion=1`, `localization=1`; `0/4` empty BG crossed HUD `0.6` threshold).
- **Docs & Repo**: Populated `docs/{BASELINE,ERROR_ANALYSIS,POSTER,DEMO,HUMAN_TODO,QA/M1-M3}.md`, `README.md`, `docs/AI_LOG.md`; public repo `https://github.com/PondThiti/target-lock` synced on `main`; `pytest tests/ -v` **32/32 PASS**; 0 secrets.
- **Hardware Flash**: Bare ESP32 firmware flashed to `COM6` (`Hash of data verified`), board currently unplugged (`COM_PORTS: []`).

## Next (Human Demo Prep — see `docs/HUMAN_TODO.md`)
1. Plug bare ESP32 into USB (`COM6`), close Arduino Serial Monitor, run `pyserial` check and visually confirm onboard `GPIO2` LED (`LOCK`/`HIT` 1-blink/`IDLE`/`IDLE_TIMEOUT`).
2. Run live full-stack Godot 4 GUI (`godot_hud`) + `bridge.main --source godot --weights training/runs/yolo26n_custom/weights/best.pt --serial-port COM6` and record `demo_fallback.mp4`.

## Blockers (Human-Only Hardware / GUI)
- Live ESP32 `COM6` Serial ACK & physical onboard `GPIO2` LED check (`NOT VERIFIED` — USB unplugged).
- Live Godot 4 GUI + `best.pt` + ESP32 physical rehearsal & fallback video (`NOT VERIFIED`).

# Project State (`target-lock`)

## Done (Phase A + Phase B + One-Click Launcher Verified)
- **Dataset & Split**: `300/300` Label Studio annotations imported (`437` boxes, `24` empty BG); split `seed=42` -> `train=200 / val=50 / test=50`; leakage check **PASS** (`0` overlaps, `0` dHash `<= 6` near-dups).
- **YOLO26 Model (`test` split `50` imgs / `74` GT boxes, RTX 4050)**:
  - Baseline (`eval_baseline.json`): `mAP50=0.66344`, `mAP50-95=0.38383`, `75.225 FPS`.
  - Fine-Tuned `best.pt` (`eval_finetuned.json`): **`mAP50=0.92601`** (`+0.26257`), **`mAP50-95=0.61819`** (`+0.23436`), AP50 `bottle=0.960 / cup=0.977 / cell phone=0.841`, `33.035 FPS`; Error Analysis (`15/50` errors) in `docs/ERROR_ANALYSIS.md`.
- **Windows x64 Launcher & HUD Fix (`36aef81`)**:
  - Fixed `hud.gd:406` (`60%` -> `60%%`) eliminating per-frame Godot stderr spam.
  - Fixed `AppCrash_TargetLockDemo.exe` (`RichTextBox`/`EDITSTREAM64` crash): switched to Win32 `TextBox` + `100 ms` timer, managed `ProcessTreeManager` (`taskkill /T /F`), async stdout/stderr, global `launcher_crash.log` guard, GUI `Godot_v4.7.2-stable_win64.exe`, `/platform:x64` build + Desktop shortcut (`Target-Lock Demo.lnk`).
  - Verified: `TargetLockDemo.exe --no-serial --self-test` **PASS** (`8.33 s`, exit `0`, `0` Godot errors, `0` crashes, `0` leftovers), `headless_smoke.gd` **PASS** (`0.40 s`), `pytest tests/ -v` **32/32 PASS** (`5.64 s`).
- **GitHub & Hardware Flash**: Public repo `https://github.com/PondThiti/target-lock` synced on `main`; bare ESP32 flashed on `COM6` (`Hash of data verified`).

## Next (Human Demo Prep — see `docs/HUMAN_TODO.md`)
1. Plug bare ESP32 into USB (`COM6`), close Arduino Serial Monitor, verify `pyserial` ACK & physical onboard `GPIO2` LED (`LOCK`/`HIT` 1-blink/`IDLE`/`IDLE_TIMEOUT`).
2. Double-click `Target-Lock Demo.lnk` (or `TargetLockDemo.exe`) with ESP32 connected for live stage rehearsal and record `demo_fallback.mp4`.

## Blockers (Human-Only Hardware)
- Live physical ESP32 `COM6` Serial ACK & onboard `GPIO2` LED visual verification (`NOT VERIFIED` — board unplugged).
- Final live rehearsal recording `demo_fallback.mp4` (`NOT VERIFIED`).

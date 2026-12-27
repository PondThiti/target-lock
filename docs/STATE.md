# Project State (`target-lock`)

## Done (Phase A + Phase B + Launcher + True Mouse-Look Verified)
- **Dataset & Split**: `300/300` Label Studio annotations imported (`437` boxes, `24` empty BG); split `seed=42` -> `train=200 / val=50 / test=50`; leakage check **PASS** (`0` overlaps, `0` dHash `<= 6` near-dups).
- **YOLO26 Model (`test` split `50` imgs / `74` GT boxes, RTX 4050)**:
  - Baseline (`eval_baseline.json`): `mAP50=0.66344`, `mAP50-95=0.38383`, `75.225 FPS`.
  - Fine-Tuned `best.pt` (`eval_finetuned.json`): **`mAP50=0.92601`** (`+0.26257`), **`mAP50-95=0.61819`** (`+0.23436`), AP50 `bottle=0.960 / cup=0.977 / cell phone=0.841`, `33.035 FPS`; Error Analysis (`15/50` errors) in `docs/ERROR_ANALYSIS.md`.
- **Launcher (`36aef81`) & True Mouse-Look (`c5c2fcd`)**:
  - `TargetLockDemo.exe` (x64) + Desktop shortcut (`Target-Lock Demo.lnk`): Win32 `TextBox` + `100 ms` timer, managed `ProcessTreeManager`, async streams, global `launcher_crash.log` guard.
  - Removed Right-Click look gate (`world_scene.gd`) completely; added `_input()` true mouse-look, startup/deferred/focus-in auto-capture, Left-Click recapture without firing, `Esc`/`Tab` unlock toggle, `V` FPS/DRONE modes (`Space`/`E` up, `Ctrl`/`Q` down in DRONE), `MOUSE_FILTER_IGNORE` on `Main`/`CleanViewportContainer`/`MainHUD`, and unlock-only HUD hint.
  - Verified: `headless_smoke.gd` **PASS** (`0.40 s`, simulated mouse-look without RMB), `pytest tests/ -v` **32/32 PASS** (`4.51 s`), `TargetLockDemo.exe --no-serial --self-test` **PASS** (`7.58 s`, `0` Godot errors, `0` leftovers).
- **GitHub & Hardware Flash**: Public repo `https://github.com/PondThiti/target-lock` synced on `main`; bare ESP32 flashed on `COM6` (`Hash of data verified`).

## Next (Human Demo Prep — see `docs/HUMAN_TODO.md`)
1. Plug bare ESP32 into USB (`COM6`), close Arduino Serial Monitor, verify `pyserial` ACK & physical onboard `GPIO2` LED (`LOCK`/`HIT` 1-blink/`IDLE`/`IDLE_TIMEOUT`).
2. Double-click `Target-Lock Demo.lnk` (or `TargetLockDemo.exe`) to verify live mouse feel + FPS/DRONE (`V`) + ESP32 LED and record `demo_fallback.mp4`.

## Blockers (Human-Only Hardware)
- Live physical ESP32 `COM6` Serial ACK & onboard `GPIO2` LED visual verification (`NOT VERIFIED` — board unplugged).
- Final live rehearsal recording `demo_fallback.mp4` (`NOT VERIFIED`).

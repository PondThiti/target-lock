# Project State (`target-lock`)

## Done (Phase A/B + Launcher + Asset-Backed NYC Map & Pre-Game UI Verified)
- **Dataset & YOLO26 (`test` 50 imgs / 74 GT boxes, RTX 4050)**:
  - `300/300` Label Studio labels imported (`437` boxes, `24` empty BG); split `seed=42` (`200/50/50`), leakage check **PASS** (`0` overlaps, `0` dHash near-dups).
  - Baseline `mAP50=0.66344`, `mAP50-95=0.38383`; Fine-tuned `best.pt` **`mAP50=0.92601`**, **`mAP50-95=0.61819`** (`bottle 0.960 / cup 0.977 / cell phone 0.841`, `33.035 FPS`).
- **Real Asset-Backed NYC Map, Pre-Game UI, City Generator & Test Lab**:
  - Generated **21 `.glb` models** + **9 `.png` textures** (`scripts/generate_assets.py`), **22 Prefab `.tscn` scenes** (`godot_hud/scenes/prefabs/`), real `main_menu.tscn` (default `run/main_scene`), `pause_menu.tscn`, baked editable `nyc_city.tscn` (`45` buildings, `121` props, `10` yellow taxis, `28` walking pedestrians), `test_lab.tscn`, and `city_generator.gd` (`3x3`/`5x5`/`7x7` + Seed).
  - Shared `player_controller.gd`: true mouse-look (**0** Right-Click gates), auto-capture, Left-Click recapture without firing, `V` FPS/Drone (`Space`/`E` up, `Ctrl`/`Q` down, wheel FOV zoom `35°–75°`), `1/2/3` teleports, `R` randomize, `Esc` Pause Menu, strictly clean `640x360` `CleanFeedViewport` TCP `:5007`.
- **Verified Checks (0 errors, 0 crashes, 0 zombie processes)**:
  - `verify_all_scenes.gd` **PASS** (`0.48s`), `headless_smoke.gd` **PASS** (`0.38s`), `pytest tests/ -v` **32/32 PASS** (`5.01s`).
  - Closed-loop `best.pt` (`conf=0.35`) on 7 GPU clean `640x360` NYC/TestLab frames **PASS**: all 3 classes detected cleanly above `0.60` lock threshold (max `cell phone 0.87`, `cup 0.85`, `bottle 0.84`; loft table all 3 `0.79–0.83`; walking NPCs `bottle 0.73`, `cup 0.73`, `cell phone 0.75`).
  - Rebuilt x64 `TargetLockDemo.exe` + Desktop shortcut (`Target-Lock Demo.lnk`); `--no-serial --self-test` **PASS** (`9.36s`, `udp5005=True`, `godotTcpConnected=True`, `0` Godot errors, `0` leftovers).
- **GitHub & Hardware Flash**: Public repo `https://github.com/PondThiti/target-lock` on `main`; bare ESP32 flashed on `COM6` (`Hash of data verified`).

## Next (Human Demo Prep — see `docs/HUMAN_TODO.md`)
1. Plug bare ESP32 into USB (`COM6`), close Arduino Serial Monitor, verify `pyserial` ACK & physical onboard `GPIO2` LED (`LOCK`/`HIT` 1-blink/`IDLE`/`IDLE_TIMEOUT`).
2. Double-click `Target-Lock Demo.lnk` -> test Main Menu, `Play NYC`, `Generate City`, `Test Lab`, mouse-look, FPS/Drone (`V`), and record `demo_fallback.mp4`.

## Blockers (Human-Only Hardware)
- Physical ESP32 `COM6` Serial ACK & onboard `GPIO2` LED visual verification (`NOT VERIFIED` — board unplugged).
- Final live rehearsal recording `demo_fallback.mp4` (`NOT VERIFIED`).

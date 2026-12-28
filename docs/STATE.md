# Project State (`target-lock`)

## Done (Phase A/B + Launcher + Asset-Backed NYC Map, Pre-Game UI & Live Settings Verified)
- **Dataset & YOLO26 (`test` 50 imgs / 74 GT boxes, RTX 4050)**:
  - `300/300` Label Studio labels imported (`437` boxes, `24` empty BG); split `seed=42` (`200/50/50`), leakage check **PASS** (`0` overlaps, `0` dHash near-dups).
  - Baseline `mAP50=0.66344`, `mAP50-95=0.38383`; Fine-tuned `best.pt` **`mAP50=0.92601`**, **`mAP50-95=0.61819`** (`bottle 0.960 / cup 0.977 / cell phone 0.841`, `33.035 FPS`).
- **Real Asset-Backed NYC Map, Pre-Game UI, City Generator, Test Lab & Live Settings**:
  - **21 `.glb` models** + **9 `.png` textures** (`scripts/generate_assets.py`), **22 Prefab `.tscn` scenes**, real `main_menu.tscn`, `pause_menu.tscn`, baked editable `nyc_city.tscn`, `test_lab.tscn`, and `city_generator.gd` (`3x3`/`5x5`/`7x7` + Seed).
  - **Persistent Settings System**: `SettingsManager` Autoload (`godot_hud/scripts/settings_manager.gd`, `user://settings.cfg`) + editable `godot_hud/scenes/settings_panel.tscn` wired to both Main Menu and `Esc` Pause Menu, updating `player_controller.gd` live (`mouse_sensitivity`, `invert_y`, `fps_walk_speed`, `fps_sprint_multiplier`, `drone_fly_speed`, `drone_smoothness`, `zoom_sensitivity`, `base_fov` synced to `CleanCamera`; 0 Right-Click gates).
- **Verified Checks (0 errors, 0 crashes, 0 zombie processes)**:
  - `verify_settings.gd` **PASS** (`0.67s`, exit `0`), `verify_all_scenes.gd` **PASS** (`0.55s`, exit `0`), `headless_smoke.gd` **PASS** (`0.38s`, exit `0`), `pytest tests/ -v` **32/32 PASS** (`4.57s`).
  - `TargetLockDemo.exe --no-serial --self-test` **PASS** (`8.33s`, exit `0`, `yoloReady=True`, `udp5005=True`, `godotTcpConnected=True`, `0` Godot errors, `0` crashes/leftovers).
- **GitHub & Hardware Flash**: Public repo `https://github.com/PondThiti/target-lock` on `main`; bare ESP32 flashed on `COM6` (`Hash of data verified`).

## Next (Human Demo Prep — see `docs/HUMAN_TODO.md`)
1. Plug bare ESP32 into USB (`COM6`), close Arduino Serial Monitor, verify `pyserial` ACK & physical onboard `GPIO2` LED (`LOCK`/`HIT` 1-blink/`IDLE`/`IDLE_TIMEOUT`).
2. Double-click `Target-Lock Demo.lnk` -> test Main Menu, Settings (`Sensitivity`/`Speed`/`FOV`), `Play NYC`, `Generate City`, `Test Lab`, `Esc` -> Settings mid-game, and record `demo_fallback.mp4`.

## Blockers (Human-Only Hardware)
- Physical ESP32 `COM6` Serial ACK & onboard `GPIO2` LED visual verification (`NOT VERIFIED` — board unplugged).
- Final live rehearsal recording `demo_fallback.mp4` (`NOT VERIFIED`).

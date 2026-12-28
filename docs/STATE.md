# Project State (`target-lock`)

## Done (Phase A/B + NYC Map + Settings + Fortress & YOLO26 Auto-Lock Turret Verified)
- **Dataset & YOLO26 (`test` 50 imgs / 74 GT boxes, RTX 4050)**:
  - `300/300` Label Studio labels imported (`437` boxes, `24` empty BG); split `seed=42` (`200/50/50`), leakage check **PASS** (`0` overlaps, `0` dHash near-dups).
  - Baseline `mAP50=0.66344`, `mAP50-95=0.38383`; Fine-tuned `best.pt` **`mAP50=0.92601`**, **`mAP50-95=0.61819`** (`bottle 0.960 / cup 0.977 / cell phone 0.841`, `33.035 FPS`).
- **Real Asset-Backed NYC Map, Fortress Map, Auto-Lock Turret, Main Menu & Live Settings**:
  - **NYC Map (`nyc_city.tscn`) + Test Lab (`test_lab.tscn`) + Settings (`SettingsManager` + `settings_panel.tscn`)**: 21 `.glb`, 9 `.png`, 22 Prefabs, City Generator (`3x3`/`5x5`/`7x7`), live 8-param settings (`user://settings.cfg`), 0 Right-Click gates.
  - **Fortress Map (`fortress.tscn`) + Visual-Servoing Auto-Lock Turret (`auto_turret.gd`)**: 11 `.glb` + 5 `.png` (`scripts/generate_fortress_assets.py`), 11 Prefabs (`scenes/prefabs/fortress/`), baked editable `fortress.tscn` (22 walls, 4 towers, gate, radar, 2 moving rails, 6 patrol personnel, 13 targets, `AutoTurret`), wired to Main Menu `PlayFortressButton`. Pure 2D IBVS driven ONLY by live UDP `5005` YOLO26 detections; layer-2 barrel/laser isolation (`CleanCamera.cull_mask=1`, 0 parallax); `T` Auto/Manual, `F` Auto-Fire, `C` class filter, `V`/`1-3` Turret/FPS/Drone.
- **Verified Checks (0 errors, 0 crashes, 0 zombie processes)**:
  - `verify_fortress_turret.gd` **PASS** (`1.10s`), `verify_all_scenes.gd` **PASS** (`1.19s`), `verify_settings.gd` **PASS** (`1.24s`), `headless_smoke.gd` **PASS** (`0.95s`), `pytest tests/ -v` **32/32 PASS** (`4.73s`).
  - **Closed-Loop `best.pt` GPU Sanity (`fortress.tscn`)**: clean `640x360` frame 0 detected all 3 classes `>= 0.80` (`cell phone 0.835`, `bottle 0.819`, `cup 0.803`) + moving rail `bottle 0.792`; live 7s closed-loop `bridge.main` + `fortress.tscn` emitted real autonomous `LOCK -> HIT -> IDLE -> LOCK -> HIT -> LOCK -> HIT` (`0` Godot errors, `0` leftovers).
  - `TargetLockDemo.exe --no-serial --self-test` **PASS** (`8.35s`, exit `0`, `yoloReady=True`, `udp5005=True`, `godotTcpConnected=True`, `0` crashes/leftovers).
- **GitHub & Hardware Flash**: Public repo `https://github.com/PondThiti/target-lock` on `main`; bare ESP32 flashed on `COM6` (`Hash of data verified`).

## Next (Human Demo Prep — see `docs/HUMAN_TODO.md`)
1. Plug bare ESP32 into USB (`COM6`), close Arduino Serial Monitor, verify `pyserial` ACK & physical onboard `GPIO2` LED (`LOCK`/`HIT` 1-blink/`IDLE`/`IDLE_TIMEOUT`).
2. Double-click `Target-Lock Demo.lnk` -> test Main Menu, `Fortress + Auto-Lock Turret` (watch autonomous `LOCK -> HIT` trigger ESP32 LED!), `Play NYC`, `Generate City`, `Test Lab`, `Settings`, and record `demo_fallback.mp4`.

## Blockers (Human-Only Hardware)
- Physical ESP32 `COM6` Serial ACK & onboard `GPIO2` LED visual verification (`NOT VERIFIED` — board unplugged).
- Final live rehearsal recording `demo_fallback.mp4` (`NOT VERIFIED`).

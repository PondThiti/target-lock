# Project State (`target-lock`)

## Done (Phase A/B + NYC + Settings + Fortress Auto-Lock Turret + Destructible Shatter & 3s Respawn)
- **Dataset & YOLO26 (`test` 50 imgs / 74 GT boxes, RTX 4050)**:
  - `300/300` labels imported (`437` boxes, `24` empty BG); split `seed=42` (`200/50/50`), leakage **PASS** (`0` overlaps, `0` dHash near-dups).
  - Baseline `mAP50=0.66344`, `mAP50-95=0.38383`; Fine-tuned `best.pt` **`mAP50=0.92601`**, **`mAP50-95=0.61819`** (`bottle 0.960 / cup 0.977 / cell phone 0.841`, `33.035 FPS`).
- **Asset-Backed Playable Maps, Auto-Lock Turret, Settings & Destructible Targets**:
  - **NYC (`nyc_city.tscn`) + Fortress (`fortress.tscn`) + Test Lab (`test_lab.tscn`) + Main Menu + Live Settings**: 32 `.glb` models, 14 `.png` textures, 33 Prefabs, City Generator (`3x3`/`5x5`/`7x7`), pure-IBVS Auto-Lock Turret (UDP `5005`), 9-param persistent `SettingsManager` (`user://settings.cfg`, including `target_respawn_delay=3.0s`), 0 Right-Click gates.
  - **Destructible Shatter Targets + 3.0s Random Respawn**: `target_destructible.gd` (`target_hit` physics layer 4), `shatter_vfx.gd` (8–12 material-matched shards + 0.18s impact spark strictly on visual layer 2, shadows off, excluded from `CleanCamera.cull_mask=1` in all 3 scenes), `target_respawn_manager.gd` (80m raycast + locked-box Aim-Assist + solid-wall LOS guard, independent `3.0s` cooldown queue, random class/unoccupied slot/empty-handed NPC/rail respawn with `0.2s` pop-in, `R` clears timers), HUD `TARGETS SHATTERED`, `RESPAWN IN` countdown, and `0.6s` `SHATTERED` flash.
- **Verified Checks (0 crashes, 0 zombie processes)**:
  - `verify_destructible_respawn.gd` **PASS** (`0.79s`, 0 stderr), `verify_fortress_turret.gd` **PASS** (`0.69s`, 0 stderr), `verify_all_scenes.gd` **PASS** (`0.79s`), `verify_settings.gd` **PASS** (`0.96s`), `headless_smoke.gd` **PASS** (`0.51s`), `pytest tests/ -v` **32/32 PASS** (`5.29s`).
  - **Live 9s GPU Closed-Loop `fortress.tscn` + `best.pt` (RTX 4050)**: autonomous shatter cycle `LOCK -> HIT -> IDLE -> LOCK -> HIT -> IDLE` (`0` Godot stderr, `0` leftovers).
  - `TargetLockDemo.exe --no-serial --self-test` **PASS** (`8.57s`, exit `0`, `yoloReady=True`, `udp5005=True`, `godotTcpConnected=True`, `0` crashes/leftovers).
- **GitHub & Hardware Flash**: Public repo `https://github.com/PondThiti/target-lock` on `main`; bare ESP32 flashed on `COM6` (`Hash of data verified`).

## Next (Human Demo Prep — see `docs/HUMAN_TODO.md`)
1. Plug bare ESP32 into USB (`COM6`), close Arduino Serial Monitor, verify `pyserial` ACK & physical onboard `GPIO2` LED (`LOCK`/`HIT` 1-blink/`IDLE`/`IDLE_TIMEOUT`).
2. Double-click `Target-Lock Demo.lnk` -> test Fortress Auto-Lock Turret shatter + 3s respawn, NYC City, Test Lab, Settings, and record `demo_fallback.mp4`.

## Blockers (Human-Only Hardware)
- Physical ESP32 `COM6` Serial ACK & onboard `GPIO2` LED visual verification (`NOT VERIFIED` — board unplugged).
- Final live rehearsal recording `demo_fallback.mp4` (`NOT VERIFIED`).

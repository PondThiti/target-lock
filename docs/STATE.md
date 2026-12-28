# Project State (`target-lock`)

## Done (Phase A/B + NYC + Fortress + Destructible Targets + Aerial Assets & 200-Image Dataset)
- **3-Class YOLO26 (`test` 50 imgs / 74 GT boxes, RTX 4050 — untouched)**:
  - `300/300` labels (`437` boxes, `24` empty BG); split `seed=42` (`200/50/50`), leakage **PASS**.
  - Baseline `mAP50=0.66344`; Fine-tuned `best.pt` **`mAP50=0.92601`**, **`mAP50-95=0.61819`** (`bottle 0.960 / cup 0.977 / cell phone 0.841`, `33.035 FPS`).
- **New Aerial Classes (`drone`, `missile`) Assets, 200-Image Capture & Fortress `[M]` Toggle**:
  - Real assets via `scripts/generate_aerial_assets.py`: `drone.glb` (4 spinning rotors), `missile.glb` (red ogive nose, seeker ring, 4 delta wings, 4 tail fins, nozzle), 4 `.png` textures, `drone.tscn`, `missile.tscn` (Layer-2 `ThrusterVFX`, `target_hit` layer 8, `TargetDestructible`).
  - Clean dataset in gitignored `dataset/raw_aerial/` (`batch_capture_aerial.tscn`): **200** `640x360` JPGs across 8 sessions (`fortress_s01..04`, `nyc_s01..04` x 25; `72` solo drone, `72` solo missile, `40` both, `16` empty BG; `0` `.txt` fake labels; `std_min=35.63`, `0` cross-session dHash `<=6` near-dups). Visual previews: `results/aerial_dataset_preview.png` & `results/aerial_closeups.png`.
  - Optional `[M]` Aerial Threats toggle in `fortress.tscn` (default **OFF**): spawns 2 orbiting drones + 1 sweeping missile with Layer-2 shatter debris & `3.0s` respawn cooldown.
- **Verified Checks (0 crashes, 0 zombie processes)**:
  - `verify_aerial_assets.gd` (`0.69s`), `verify_destructible_respawn.gd` (`0.86s`), `verify_fortress_turret.gd` (`0.67s`), `verify_all_scenes.gd` (`0.77s`), `verify_settings.gd` (`0.87s`), `headless_smoke.gd` (`0.50s`), `pytest tests/ -v` **32/32 PASS** (`6.45s`), `TargetLockDemo.exe --no-serial --self-test` **PASS** (`8.76s`).
- **GitHub & Hardware Flash**: Public repo `https://github.com/PondThiti/target-lock` on `main`; bare ESP32 flashed on `COM6`.

## Next (Human Checkpoint)
1. Inspect `results/aerial_dataset_preview.png` & `results/aerial_closeups.png`, then import `dataset/raw_aerial` into Label Studio to manually label `drone` and `missile` (and submit the 16 empty frames).
2. Plug bare ESP32 (`COM6`), verify `pyserial` ACK & physical `GPIO2` LED, and record `demo_fallback.mp4`.

## Blockers (Human-Only)
- Manual Label Studio annotation of `dataset/raw_aerial/` (200 images — no fake labels created).
- Physical ESP32 `COM6` Serial ACK & onboard `GPIO2` LED verification (`NOT VERIFIED` — board unplugged).
- Final live rehearsal recording `demo_fallback.mp4` (`NOT VERIFIED`).

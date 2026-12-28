# YOLO26 Sci-Fi HUD, Asset-Backed NYC Map & Clean Capture Pipeline (Godot 4)

Real-time sci-fi tactical HUD + pre-game Main Menu + asset-backed New York City 3D map (`.glb` + `.png` + `.tscn` prefabs) + City Generator + Test Lab + clean `640x360` dataset/live-stream pipeline for Godot 4.

## Requirements

- Godot **4.2+** (tested on Godot **4.7.2**, `GL Compatibility` renderer).

## Clean Viewport Architecture (Zero HUD Contamination)

- **Main Menu (`scenes/main_menu.tscn`, default `run/main_scene`)**: Tactical dark UI with Thai/English controls:
  - **เข้าเมือง New York (`scenes/nyc_city.tscn`)** — Baked editable Manhattan 5x5 city built from real Prefab `.tscn` instances (`assets/models/*.glb`, `assets/textures/*.png`).
  - **สร้างเมืองใหม่ (`Generate City & Play`)** — Choose Seed & Grid Size (`Compact 3x3`, `Standard 5x5`, `Large 7x7`) to generate and save a real `.tscn` via `scripts/city_generator.gd`.
  - **ห้องทดลอง (`scenes/test_lab.tscn`)** — Controlled `envA` / `envB` / `envC` room with shared FPS/Drone true mouse-look.
  - **ตั้งค่า (`scenes/settings_panel.tscn` + `SettingsManager` Autoload)** — Live sensitivity, movement speed, drone smoothness, zoom sensitivity, and Base FOV settings persisted to `user://settings.cfg` (accessible from Main Menu and `Esc` Pause Menu).
  - **ออกจากโปรแกรม (Quit)** — Clean exit.
- **Strictly Clean YOLO26 Feed (`640x360`)**: Both `nyc_city.tscn` and `test_lab.tscn` maintain a dedicated `CleanFeedViewport` (`SubViewport`, `640x360`, shared `World3D`, zero `CanvasLayer`/HUD/menu nodes) synced every frame to `Player/CameraPivot/MainCamera` and streamed over TCP `127.0.0.1:5007` via `scripts/live_stream_bridge.gd`. `scenes/main.tscn` and `scenes/batch_capture.tscn` remain intact for dataset capture and `headless_smoke.gd`.

## Open & Run

1. Open Godot 4 Project Manager -> **Import** -> select `godot_hud/project.godot`.
2. Press **F5** (or run `godot --path godot_hud`) to open `res://scenes/main_menu.tscn`.
3. Re-generate assets or re-bake the default Manhattan 5x5 scene anytime:
   ```powershell
   python scripts/generate_assets.py
   godot --headless --path godot_hud --import
   godot --headless --path godot_hud --script res://scripts/bake_nyc_city.gd -- --seed 42 --size 5
   ```

## Batch Randomized Clean Dataset Export (`dataset/raw/`)

```powershell
godot --path godot_hud res://scenes/batch_capture.tscn -- --count 300 --seed 42 --sessions-per-env 4 --empty-ratio 0.08
```

## Interactive Controls (`nyc_city.tscn` & `test_lab.tscn`)

| Action | Input | Behavior |
|---|---|---|
| Aim / Look | Move Mouse (no Right-Click needed) or Arrow keys | True captured mouse-look in both `FPS` and `DRONE` modes; auto-captures on entry & focus-in. |
| Pause / Unlock | `Esc` (Pause Menu), `Tab` (quick cursor unlock), `Left-Click` (recapture) | `Esc` opens real Pause Menu (`Resume`, `Randomize`, `FPS/Drone`, `Settings`, `Main Menu`, `Quit`). Left-Click while unlocked recaptures without firing. |
| Toggle FPS / Drone | `V` | `FPS`: grounded `CharacterBody3D` (`WASD`, `Shift` sprint, `Space` jump). `DRONE`: 6-DOF flight (`WASD`, `Space`/`E` up, `Ctrl`/`Q` down, `Shift` boost, mouse wheel FOV zoom `35°–100°`). |
| Fire `HIT` | `Left Click` (while captured) or `Enter` | While **LOCKED** (`conf >= 0.6` for `1.0 s`): `combo += 1`, `score += 100 * combo`, sends UDP `hit`. |
| Teleport / Switch Env | `1`, `2`, `3` | NYC: `1` Loft Room, `2` Manhattan Sidewalk, `3` Low Drone Overlook. Test Lab: `1` `envA`, `2` `envB`, `3` `envC`. |
| Randomize Props & NPCs | `R` | Randomizes loft/café target props and pedestrian held targets (`bottle`, `cup`, `cell phone`, ~20% empty). |
| Toggle Stream | `F11` | Toggles local TCP JPEG stream (`127.0.0.1:5007`) to `bridge.main --source godot`. |

## Headless Verification

```powershell
godot --headless --path godot_hud --script res://scripts/verify_settings.gd
godot --headless --path godot_hud --script res://scripts/verify_all_scenes.gd
godot --headless --path godot_hud --script res://scripts/headless_smoke.gd
```

Expected outputs: `VERIFY_SETTINGS_PASS`, `VERIFY_ALL_SCENES_PASS`, and `PASS` (exit code `0`).

## Key Files

- `assets/models/*.glb` (21 models) & `assets/textures/*.png` (9 textures) — Generated via `scripts/generate_assets.py`.
- `assets/ui_theme.tres` — Tactical HUD theme with Thai-capable Windows `SystemFont`.
- `scenes/prefabs/*.tscn` (22 prefabs) — Targets (`bottle`, `cup`, `cell_phone`), NYC buildings (`brownstone`, `brick_walkup`, `artdeco`, `skyscraper`), enterable `nyc_loft_room`, street/furniture props, cruising `nyc_taxi`, and articulated walking `pedestrian`.
- `scenes/main_menu.tscn`, `scenes/pause_menu.tscn`, `scenes/settings_panel.tscn`, `scenes/nyc_city.tscn`, `scenes/test_lab.tscn` — Editable UI and playable scenes.
- `scripts/settings_manager.gd`, `scripts/settings_panel.gd`, `scripts/player_controller.gd`, `scripts/city_generator.gd`, `scripts/nyc_world_controller.gd`, `scripts/test_lab_controller.gd`, `scripts/live_stream_bridge.gd`, `scripts/verify_settings.gd`, `scripts/verify_all_scenes.gd`.

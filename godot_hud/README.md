# YOLO26 Sci-Fi HUD, Asset-Backed NYC Map & Clean Capture Pipeline (Godot 4)

Real-time sci-fi tactical HUD + pre-game Main Menu + asset-backed New York City 3D map (`.glb` + `.png` + `.tscn` prefabs) + City Generator + Test Lab + clean `640x360` dataset/live-stream pipeline for Godot 4.

## Requirements

- Godot **4.2+** (tested on Godot **4.7.2**, `GL Compatibility` renderer).

## Clean Viewport Architecture (Zero HUD Contamination)

- **Main Menu (`scenes/main_menu.tscn`, default `run/main_scene`)**: Tactical dark UI with Thai/English controls:
  - **เข้าเมือง New York (`scenes/nyc_city.tscn`)** — Baked editable Manhattan 5x5 city built from real Prefab `.tscn` instances (`assets/models/*.glb`, `assets/textures/*.png`).
  - **ป้อมปราการ + ป้อมปืน Auto-Lock (`scenes/fortress.tscn`)** — Baked editable Fortress Defense arena built from 11 Fortress/Turret `.glb` models, 5 `.png` textures, and 11 Prefab `.tscn` scenes (`assets/models/fortress/`, `scenes/prefabs/fortress/`), featuring an **Autonomous Visual-Servoing Auto-Lock Turret (`scripts/auto_turret.gd`)** driven strictly by live YOLO26 detections from UDP `5005` (`MainHUD`), with visual layer-2 barrel/laser isolation so `CleanCamera` (`cull_mask=1`) never sees turret geometry.
  - **สร้างเมืองใหม่ (`Generate City & Play`)** — Choose Seed & Grid Size (`Compact 3x3`, `Standard 5x5`, `Large 7x7`) to generate and save a real `.tscn` via `scripts/city_generator.gd`.
  - **ห้องทดลอง (`scenes/test_lab.tscn`)** — Controlled `envA` / `envB` / `envC` room with shared FPS/Drone true mouse-look.
  - **ตั้งค่า (`scenes/settings_panel.tscn` + `SettingsManager` Autoload)** — Live sensitivity, movement speed, drone smoothness, zoom sensitivity, and Base FOV settings persisted to `user://settings.cfg` (accessible from Main Menu and `Esc` Pause Menu).
  - **ออกจากโปรแกรม (Quit)** — Clean exit.
- **Strictly Clean YOLO26 Feed (`640x360`)**: `nyc_city.tscn`, `fortress.tscn`, and `test_lab.tscn` maintain a dedicated `CleanFeedViewport` (`SubViewport`, `640x360`, shared `World3D`, zero `CanvasLayer`/HUD/menu nodes) streamed over TCP `127.0.0.1:5007` via `scripts/live_stream_bridge.gd`. Across all three playable scenes, `CleanCamera` (and `AutoTurret/OpticalCamera`) uses `cull_mask = 1` so Layer 2 turret meshes/laser/muzzle flash AND Layer 2 shatter debris shards/impact sparks/spawn rings (`scripts/shatter_vfx.gd`) NEVER appear in YOLO26 frames. `scenes/main.tscn` and `scenes/batch_capture.tscn` remain intact for dataset capture and `headless_smoke.gd`.
- **Destructible Targets & 3.0s Random Respawn**: Real target prefabs (`bottle.tscn`, `cup.tscn`, `cell_phone.tscn`) include `scripts/target_destructible.gd` on physics layer 4 (`target_hit`). On `HIT` (manual Left-Click or Turret Auto-Fire), `scripts/target_respawn_manager.gd` resolves 3D raycast + locked-box Aim-Assist (with solid-wall LOS check), hides & disables the target immediately, spawns 8–12 Layer-2 shards + spark, tracks independent `3.0 s` cooldowns on HUD (`TARGETS SHATTERED`, `RESPAWN IN`, `SHATTERED` flash), and respawns random classes onto unoccupied world slots, moving rails, or empty-handed walking NPCs.

## Open & Run

1. Open Godot 4 Project Manager -> **Import** -> select `godot_hud/project.godot`.
2. Press **F5** (or run `godot --path godot_hud`) to open `res://scenes/main_menu.tscn`.
3. Re-generate assets or re-bake Manhattan 5x5 / Fortress scenes anytime:
   ```powershell
   python scripts/generate_assets.py
   python scripts/generate_fortress_assets.py
   godot --headless --path godot_hud --import
   godot --headless --path godot_hud --script res://scripts/bake_nyc_city.gd -- --seed 42 --size 5
   godot --headless --path godot_hud --script res://scripts/bake_fortress.gd -- --seed 2026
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
| Toggle FPS / Drone / Turret | `V` | NYC/Lab: toggles `FPS` <-> `DRONE`. Fortress: cycles `TURRET` -> `FPS` -> `DRONE` -> `TURRET`. |
| Fortress Turret Controls | `T`, `F`, `C`, Mouse Wheel | `T`: Auto-Lock IBVS <-> Manual True Mouse-Look (0 RMB); `F`: Auto-Fire on Lock; `C`: Class filter (`ALL`/`BOTTLE`/`CUP`/`CELL PHONE`); Wheel: Optical FOV zoom (`22°–72°`). |
| Fire `HIT` | `Left Click` (while captured) or `Enter` | While **LOCKED** (`conf >= 0.6` for `1.0 s`): `combo += 1`, `score += 100 * combo`, sends UDP `hit`. |
| Teleport / Switch Env | `1`, `2`, `3` | NYC: `1` Loft Room, `2` Sidewalk, `3` Drone. Fortress: `1` Turret Seat, `2` Courtyard FPS, `3` Watchtower Drone. Test Lab: `1` `envA`, `2` `envB`, `3` `envC`. |
| Randomize Props & NPCs | `R` | Randomizes loft/café target props and pedestrian held targets (`bottle`, `cup`, `cell phone`, ~20% empty). |
| Toggle Stream | `F11` | Toggles local TCP JPEG stream (`127.0.0.1:5007`) to `bridge.main --source godot`. |

## Headless Verification

```powershell
godot --headless --path godot_hud --script res://scripts/verify_destructible_respawn.gd
godot --headless --path godot_hud --script res://scripts/verify_fortress_turret.gd
godot --headless --path godot_hud --script res://scripts/verify_settings.gd
godot --headless --path godot_hud --script res://scripts/verify_all_scenes.gd
godot --headless --path godot_hud --script res://scripts/headless_smoke.gd
```

Expected outputs: `VERIFY_DESTRUCTIBLE_RESPAWN_PASS`, `VERIFY_FORTRESS_TURRET_PASS`, `VERIFY_SETTINGS_PASS`, `VERIFY_ALL_SCENES_PASS`, and `PASS` (exit code `0`).

## Key Files

- `assets/models/*.glb` (21 NYC/target models) + `assets/models/fortress/*.glb` (11 Fortress/Turret models) & `assets/textures/*.png` (9 NYC) + `assets/textures/fortress/*.png` (5 Fortress) — Generated via `scripts/generate_assets.py` & `scripts/generate_fortress_assets.py`.
- `assets/ui_theme.tres` — Tactical HUD theme with Thai-capable Windows `SystemFont`.
- `scenes/prefabs/*.tscn` (22 NYC/target prefabs) + `scenes/prefabs/fortress/*.tscn` (11 Fortress/Turret prefabs including `auto_turret`, `moving_target_rail`, walls, towers, gate, sandbags, crates, radar, APC, floodlight, target stand).
- `scenes/main_menu.tscn`, `scenes/pause_menu.tscn`, `scenes/settings_panel.tscn`, `scenes/nyc_city.tscn`, `scenes/fortress.tscn`, `scenes/test_lab.tscn` — Editable UI and playable scenes.
- `scripts/auto_turret.gd`, `scripts/fortress_generator.gd`, `scripts/fortress_world_controller.gd`, `scripts/moving_target_rail.gd`, `scripts/radar_spin.gd`, `scripts/settings_manager.gd`, `scripts/settings_panel.gd`, `scripts/player_controller.gd`, `scripts/city_generator.gd`, `scripts/live_stream_bridge.gd`, `scripts/verify_fortress_turret.gd`, `scripts/verify_settings.gd`, `scripts/verify_all_scenes.gd`.

# YOLO26 Sci-Fi HUD & Clean Capture Pipeline (Godot 4)

Real-time sci-fi tactical HUD + procedural 3D clean-camera capture & live streaming module for Godot 4.

## Requirements

- Godot **4.2+** (uses `GL Compatibility` renderer for broad GPU/laptop compatibility).

## Clean Viewport Architecture (Zero HUD Contamination)

`scenes/main.tscn` isolates the 3D world inside `CleanViewport` (`SubViewport`, `640x360`, 16:9) as a sibling behind `MainHUD` (`Control`). Both dataset capture (`F9`/`F10` and `batch_capture.tscn`) and live TCP streaming to Python (`127.0.0.1:5007`) read strictly from `CleanViewport.get_texture().get_image()`, guaranteeing **zero** HUD reticles, crosshairs, boxes, or text in captured or inferred frames.

## Open & Run

1. Open Godot 4 Project Manager -> **Import** -> select `godot_hud/project.godot`.
2. Press **F5** (or run from CLI):
   ```powershell
   godot --path godot_hud
   ```
3. Default window size is `1280x720`, main scene is `res://scenes/main.tscn`.

## Batch Randomized Clean Dataset Export (200–500 `.jpg` -> `dataset/raw/`)

Run in normal GPU windowed mode (**do NOT pass `--headless`**, because Godot's dummy renderer cannot read 3D viewport textures):

```powershell
godot --path godot_hud res://scenes/batch_capture.tscn -- --count 300 --seed 42 --sessions-per-env 4 --empty-ratio 0.08
```

- Exports 300 clean `640x360` `.jpg` images across 12 sessions (`envA_s01`..`envC_s04`), including ~8% empty hard-negative backgrounds, directly into `dataset/raw/` (raw `.jpg` only — label manually in Label Studio).

## Interactive Controls (`scenes/main.tscn`)

| Action | Input | Behavior |
|---|---|---|
| Aim / Look | Move Mouse (no Right-Click needed) or Arrow keys | True mouse-look in both `FPS` and `DRONE` modes; auto-captures mouse on startup and focus-in. |
| Lock / Unlock Mouse | `Esc` or `Tab` / `Left Click` while unlocked | `Esc`/`Tab` toggles `MOUSE_MODE_VISIBLE` <-> `MOUSE_MODE_CAPTURED`; Left-Click while unlocked recaptures cursor without firing. |
| Toggle Camera Mode | `V` | Toggles `FPS` (grounded horizontal `WASD`) <-> `DRONE` (`WASD` 3D flight + `Space`/`E` up + `Ctrl`/`Q` down). |
| Move / Reset Camera | `WASD` (+ `Space`/`E` up, `Ctrl`/`Q` down in `DRONE`), `R` reset | Moves the 3D `CleanViewport` camera smoothly (`640x360` clean stream stays 100% synced). |
| Fire | `Left Click` (while mouse captured), `Space` (`FPS` mode), or `Enter` | While **LOCKED**: `combo += 1`, `score += 100 * combo`, hit FX, sends `hit`. While **NOT LOCKED**: resets `combo = 0`. |
| Cycle Environment | `F6` | Cycles `envA` -> `envB` -> `envC`. |
| Next Session | `F7` | Advances `s01` -> `s02` -> ... with new lighting/palette/clutter. |
| Randomize Targets | `F8` (`Shift+F8` empty BG) | Spawns varied `bottle`/`cup`/`cell phone` layouts (or empty hard negative). |
| Single Clean Shot | `F9` | Saves one clean `.jpg` directly to `dataset/raw/<env>_s<NN>_<####>.jpg`. |
| Auto Timed Capture | `F10` | Toggles timed capture every `0.5 s` into `dataset/raw/`. |
| Toggle Live Stream | `F11` | Toggles local TCP JPEG stream (`127.0.0.1:5007`) for `bridge/main.py --source godot`. |

## Network Contract

| Direction | Transport & Address | Payload |
|---|---|---|
| Godot -> Python (optional live source) | TCP `127.0.0.1:5007` | `[4-byte uint32 BE length][JPEG bytes]` from `CleanViewport` |
| Python -> Godot | UDP `127.0.0.1:5005` | `{"v":1,"frame":0,"ts":0.0,"detections":[{"cls":"cup","conf":0.85,"x":0.5,"y":0.5,"w":0.2,"h":0.3}]}` |
| Godot -> Python | UDP `127.0.0.1:5006` | `{"v":1,"event":"lock\|hit\|idle","cls":"cup"}` |

## Headless Smoke Test

Verifies `HudLogic`, `CaptureLogic` (ASCII/session filenames, path resolution, 5–10% empty-frame batch plan), and clean loading of `world_scene.tscn`, `main.tscn`, and `batch_capture.tscn`:

```powershell
godot --headless --path godot_hud --script res://scripts/headless_smoke.gd
```

Expected output: `PASS` with exit code `0`.

## Files

- `project.godot` — Godot 4.2+ project config (`1280x720`, `fire` input mapping).
- `scenes/main.tscn` — Root scene isolating `CleanViewport` behind `MainHUD` + `CaptureStreamController`.
- `scenes/world_scene.tscn` & `scripts/world_scene.gd` — Procedural 3D room/desk environments (`envA`/`envB`/`envC`) & `bottle`/`cup`/`cell phone` generators.
- `scenes/batch_capture.tscn` & `scripts/batch_capture.gd` — Dedicated batch randomized clean `.jpg` exporter.
- `scripts/capture_logic.gd` — Pure `CaptureLogic` naming, path resolution, and deterministic batch planner.
- `scripts/capture_stream_controller.gd` — Interactive `F6`–`F11` capture controller + non-blocking TCP JPEG streamer.
- `scripts/hud_logic.gd` & `scripts/hud.gd` — Pure HUD lock/hit/score state machine and sci-fi HUD renderer.
- `scripts/headless_smoke.gd` — `SceneTree` headless verification script.

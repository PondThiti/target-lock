# YOLO26 Sci-Fi HUD (Godot 4)

Real-time sci-fi tactical HUD that receives YOLO26 detections over UDP, runs all lock/hit/score game logic locally in Godot 4, and relays events back to the Python bridge for ESP32 hardware feedback.

## Requirements

- Godot **4.2+** (uses `GL Compatibility` renderer for broad GPU/laptop compatibility).

## Open & Run

1. Open Godot 4 Project Manager -> **Import** -> select `godot_hud/project.godot`.
2. Press **F5** (or run from CLI):
   ```bash
   godot --path godot_hud
   ```
3. Default window size is `1280x720`, main scene is `res://scenes/main.tscn`.

## Controls

| Action | Input | Behavior |
|---|---|---|
| Fire | `Space`, `Left Mouse Click`, or `Enter` (`ui_accept`) | While **LOCKED**: `combo += 1`, `score += 100 * combo`, hit shockwave FX, sends `hit` event. While **NOT LOCKED**: resets `combo = 0`. |

## UDP Contract

| Direction | Address | JSON Payload |
|---|---|---|
| Python -> Godot | `127.0.0.1:5005` | `{"v":1,"frame":0,"ts":0.0,"detections":[{"cls":"cup","conf":0.85,"x":0.5,"y":0.5,"w":0.2,"h":0.3}]}` |
| Godot -> Python | `127.0.0.1:5006` | `{"v":1,"event":"lock\|hit\|idle","cls":"cup"}` |

- `x, y` are normalized box center coordinates (`0.0..1.0`); `w, h` are normalized width/height (`0.0..1.0`).
- **Lock rule**: target has `conf >= 0.6` and the center crosshair stays inside the box continuously for `1.0 s`. Sends `lock` immediately when lock completes, and repeats a `lock` keepalive every `1.0 s` while locked so the ESP32 2 s watchdog stays alive without flooding.
- **Release / Idle rule**: if the target leaves the crosshair, drops below `conf 0.6`, or changes class, the lock timer resets and `idle` (`cls: ""`) is sent if previously locked.
- **Packet timeout**: after `0.5 s` without a valid UDP packet, displayed boxes clear, lock resets, status switches to `NO SIGNAL`, and `idle` is sent if previously locked.

## Headless Smoke Test

Runs unit checks on `HudLogic` (center-to-top-left scaling, packet parsing, `1.0 s` lock at `conf >= 0.6`, `1.0 s` keepalive, `score += 100 * combo`, class switch, and `0.5 s` timeout clear):

```bash
godot --headless --path godot_hud --script res://scripts/headless_smoke.gd
```

Expected output: `PASS` with exit code `0`.

## Files

- `project.godot` — Godot 4.2+ project config (`1280x720`, `fire` input mapping).
- `scenes/main.tscn` — Root `MainHUD` (`Control`) scene.
- `scripts/hud_logic.gd` — Pure `RefCounted` (`class_name HudLogic`) state machine & math.
- `scripts/hud.gd` — UDP networking, input handling, and custom sci-fi `_draw()` rendering.
- `scripts/headless_smoke.gd` — `SceneTree` headless verification script.

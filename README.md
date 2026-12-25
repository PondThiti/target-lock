# YOLO26 -> Godot 4 Sci-Fi HUD -> ESP32

End-to-end computer vision target-lock pipeline for our Deep Learning course project:

```
Camera / Video -> YOLO26 (Python bridge)
                    |  UDP 127.0.0.1:5005 (normalized xywh detections)
                    v
             Godot 4 Sci-Fi HUD (crosshair, 1.0s lock, fire, score/combo)
                    |  UDP 127.0.0.1:5006 (lock | hit | idle)
                    v
             Python bridge -> Serial 115200 -> ESP32 DevKit V1 (LED / Servo / Buzzer)
```

## Target Classes & Hardware Config
- **Classes**: `bottle` (id `0`, COCO `39`), `cup` (id `1`, COCO `41`), `cell phone` (id `2`, COCO `67`)
- **Board**: ESP32 DevKit V1
  - `LED`: `GPIO2`
  - `SERVO`: `GPIO18` (external 5V supply + common GND — see `esp32_firmware/README.md`)
  - `BUZZER`: `GPIO19`

## Team Roles & Folder Ownership
| Member | Scope | Owned Folders / Deliverables |
| --- | --- | --- |
| **M1** | Data & Model | `dataset/`, `training/`, `docs/CAPTURE_GUIDE.md`, `docs/BASELINE.md`, `docs/ERROR_ANALYSIS.md` |
| **M2** | Bridge & Firmware | `bridge/`, `esp32_firmware/`, `tests/` |
| **M3** | Godot HUD & Poster | `godot_hud/`, `docs/POSTER.md`, `docs/DEMO.md` |

## Repository Layout
- `dataset/` — Label Studio YOLO export instructions (`dataset/raw/` is git-ignored)
- `training/` — session-aware dataset split, evaluation, training (`yolo26n.pt`), and top-30 error contact sheet
- `bridge/` — YOLO/mock detector -> UDP sender + UDP event receiver -> Serial/mock ESP32 relay
- `godot_hud/` — Godot 4 sci-fi HUD owning all lock/hit/score/combo game logic
- `esp32_firmware/` — non-blocking `millis()` ESP32 Arduino sketch + wiring guide
- `tests/` — schema, UDP roundtrip, mock serial/unplug resilience, split leakage (pHash), and model load tests
- `docs/` — plan, state, frozen baseline protocol, capture guide, human TODO, poster, demo runbook, Q&A, AI logs

## Quick Verification (No Hardware / No Dataset Required)
```bash
python -m unittest discover -s tests -v
python -m bridge.main --mock-detections --mock-serial --max-frames 30
```

See `docs/HUMAN_TODO.md` for full environment setup, data capture, training, Godot 4, and ESP32 steps.

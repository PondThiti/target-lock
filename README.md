# target-lock — YOLO26 -> Godot 4 Sci-Fi HUD -> Bare ESP32

End-to-end computer vision target-lock pipeline for our Deep Learning course project (`https://github.com/<YOUR_GITHUB_USERNAME>/target-lock.git`):

```
Godot 4 CleanViewport (TCP 5007) / Camera / Video
                    |
                    v
            YOLO26 (Python bridge)
                    |  UDP 127.0.0.1:5005 (normalized xywh detections)
                    v
             Godot 4 Sci-Fi HUD (crosshair, 1.0s lock, fire, score/combo)
                    |  UDP 127.0.0.1:5006 (lock | hit | idle)
                    v
             Python bridge -> Serial 115200 -> Bare ESP32 DevKit V1 (Onboard LED GPIO2)
```

## Target Classes & Hardware Config
- **Classes**: `bottle` (id `0`, COCO `39`), `cup` (id `1`, COCO `41`), `cell phone` (id `2`, COCO `67`)
- **Board**: **Bare ESP32 DevKit V1** (no external servo/buzzer, zero third-party Arduino libraries)
  - Onboard Built-in LED: `GPIO2` (`#define LED_PIN 2`)
  - Serial `115200` baud Contract v1: `IDLE\n` (LED OFF), `LOCK\n` (LED SOLID ON), `HIT\n` (1x clean blink `150 ms` ON / `150 ms` OFF -> `IDLE`), `2000 ms` safety watchdog (`IDLE_TIMEOUT` -> LED OFF)

## Team Roles & Folder Ownership
| Member | Scope | Owned Folders / Deliverables |
| --- | --- | --- |
| **M1** | Data & Model | `dataset/`, `training/`, `docs/CAPTURE_GUIDE.md`, `docs/BASELINE.md`, `docs/ERROR_ANALYSIS.md` |
| **M2** | Bridge & Firmware | `bridge/`, `esp32_firmware/`, `tests/` |
| **M3** | Godot HUD & Poster | `godot_hud/`, `docs/POSTER.md`, `docs/DEMO.md` |

## Repository Layout
- `dataset/` — Label Studio YOLO export instructions (`dataset/raw/` is git-ignored)
- `training/` — dataset verifier/Label Studio importer, session-aware split + dHash leakage check, baseline/fine-tuned evaluation, YOLO26 training (`yolo26n.pt`), and top-30 error contact sheet
- `bridge/` — Godot TCP / webcam / mock detector -> UDP sender + UDP event receiver -> Serial/mock ESP32 relay
- `godot_hud/` — Godot 4 clean-viewport 3D capture (`envA`/`envB`/`envC`) + sci-fi HUD owning all lock/hit/score/combo game logic
- `esp32_firmware/` — non-blocking `millis()` bare ESP32 onboard-LED Arduino sketch + verification guide
- `tests/` — schema, UDP roundtrip, mock/timeout/unplug serial & firmware contract, Godot capture/stream, split leakage (dHash), and model load tests
- `docs/` — plan, state, frozen baseline protocol, capture guide, human TODO, poster, demo runbook, Q&A, AI logs

## Quick Verification (No Hardware / No Dataset Required)
```powershell
python -m unittest discover -s tests -v
python -m bridge.main --mock-detections --mock-serial --max-frames 30
```

See `docs/HUMAN_TODO.md` for full environment setup, Godot clean capture, Label Studio, training, bare ESP32 flashing, and `target-lock` GitHub push steps.

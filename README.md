# target-lock — YOLO26 -> Godot 4 Sci-Fi HUD -> Bare ESP32

End-to-end computer vision target-lock pipeline for our Deep Learning course project (`https://github.com/PondThiti/target-lock`):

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

## Verified Model Results (Held-Out `test` Split: 50 Images, 74 Boxes, 0 Leakage)
| Metric (`NVIDIA GeForce RTX 4050 Laptop GPU`) | Pretrained `yolo26n.pt` Baseline | Fine-Tuned `yolo26n.pt` (`best.pt`) | Delta |
| --- | --- | --- | --- |
| `mAP50` | `0.66344` | `0.92601` | `+0.26257` |
| `mAP50-95` | `0.38383` | `0.61819` | `+0.23436` |
| AP50 (`bottle` / `cup` / `cell phone`) | `0.87375` / `0.76816` / `0.34841` | `0.96040` / `0.97654` / `0.84109` | `+0.087` / `+0.208` / `+0.493` |
| Inference Speed (`imgsz=640`, single-frame) | `75.225 FPS` (`13.293 ms`) | `33.035 FPS` (`30.271 ms`) | `> 30 FPS` real-time |

See [docs/BASELINE.md](docs/BASELINE.md) and [docs/ERROR_ANALYSIS.md](docs/ERROR_ANALYSIS.md) for full metrics and error breakdown (`35/50` error-free, `15/50` error frames analyzed).

## Team Roles & Folder Ownership
| Member | Scope | Owned Folders / Deliverables |
| --- | --- | --- |
| **M1** | Data & Model | `dataset/`, `training/`, `docs/CAPTURE_GUIDE.md`, `docs/BASELINE.md`, `docs/ERROR_ANALYSIS.md` |
| **M2** | Bridge & Firmware | `bridge/`, `esp32_firmware/`, `tests/` |
| **M3** | Godot HUD & Poster | `godot_hud/`, `docs/POSTER.md`, `docs/DEMO.md` |

## Repository Layout
- `dataset/` — Label Studio YOLO/JSON export instructions (`dataset/raw/` and `dataset/splits/` are git-ignored)
- `training/` — dataset verifier, Label Studio YOLO `.zip` & JSON (`--import-ls-json`) importer, session-aware split + dHash leakage check, baseline/fine-tuned evaluation, YOLO26 training (`yolo26n.pt`), and top-30 error contact sheet
- `bridge/` — Godot TCP / webcam / mock detector -> UDP sender + UDP event receiver -> Serial/mock ESP32 relay
- `godot_hud/` — Godot 4 clean-viewport 3D capture (`envA`/`envB`/`envC`) + sci-fi HUD owning all lock/hit/score/combo game logic
- `esp32_firmware/` — non-blocking `millis()` bare ESP32 onboard-LED Arduino sketch + verification guide
- `launcher/` & `scripts/` — Windows x64 1-click demo launcher (`launcher/TargetLockLauncher.cs`) and `.NET csc.exe` build + Desktop shortcut script (`scripts/build_launcher.ps1`; compiled `TargetLockDemo.exe` is git-ignored)
- `tests/` — schema, UDP roundtrip, mock/timeout/unplug serial & firmware contract, Godot capture/stream & Label Studio JSON import, split leakage (dHash), and model load tests
- `docs/` — plan, state, baseline results, error analysis, capture guide, human TODO, poster, demo runbook, Q&A, AI logs

## Quick Verification & One-Click Demo Launcher
```powershell
pytest tests/ -v
python -m bridge.main --mock-detections --mock-serial --max-frames 30
.\scripts\build_launcher.ps1 -CreateDesktopShortcut
.\TargetLockDemo.exe --no-serial --self-test
```

See `docs/HUMAN_TODO.md` for remaining live hardware/demo verification steps (ESP32 `COM6` Serial/LED visual check and live Godot GUI demo run).

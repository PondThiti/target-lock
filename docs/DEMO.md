# Live Demo Runbook (`docs/DEMO.md`)

## 1. Pre-Flight Checklist (5 min before slot)
1. **Hardware (M2)**:
   - Confirm ESP32 DevKit V1 wiring: `LED=GPIO2`, `SERVO=GPIO18`, `BUZZER=GPIO19`.
   - Confirm servo VCC is powered by an **external 5V (>=1A) supply** with **common GND** tied to ESP32 GND (never ESP32 3.3V).
   - Connect ESP32 USB to laptop; note the COM port in Device Manager (e.g., `COM3`) and close Arduino Serial Monitor so Python can open the port.
2. **Camera & Props (M1)**:
   - Place physical `bottle`, `cup`, and `cell phone` props on a well-lit table.
   - Confirm fallback video file `demo_fallback.mp4` exists in the project root (recorded before demo day).
3. **Software (M2 + M3)**:
   - Verify no stale process is holding UDP `127.0.0.1:5005` or `127.0.0.1:5006`.
   - Verify fine-tuned weights path (`training/runs/yolo26n_custom/weights/best.pt`) or fallback `yolo26n.pt` is present.

## 2. Exact Run Order
Always start receivers before senders so zero startup packets are lost:

### Step 1 — Power ESP32 (Hardware Ready)
Plug in external 5V servo supply first, then ESP32 USB. Servo moves to neutral (`90 deg`), LED stays OFF (`IDLE`).

### Step 2 — Launch Godot 4 Sci-Fi HUD (binds UDP `127.0.0.1:5005`, sends to `:5006`)
```powershell
godot --path godot_hud
```
Confirm HUD displays `NO SIGNAL` (expected before bridge starts).

### Step 3 — Launch Python YOLO26 Bridge (sends UDP `:5005`, listens `:5006`, relays Serial `115200`)
```powershell
python -m bridge.main --source 0 --weights training/runs/yolo26n_custom/weights/best.pt --serial-port COM3 --baud 115200
```
Confirm HUD switches to `LINK ACTIVE` and draws cyan corner brackets over detected objects.

## 3. Demo Time Budget (5 Minutes Total)
| Time | Duration | Owner | Action & Talking Point |
| --- | --- | --- | --- |
| `0:00–0:45` | 45 s | M3 | Introduce architecture (`YOLO26 -> UDP 5005 -> Godot 4 -> UDP 5006 -> Serial -> ESP32`) and show live bounding boxes scaling smoothly on HUD. |
| `0:45–1:45` | 60 s | M3 + M2 | Aim camera crosshair onto `cup` (`conf >= 0.6`), hold steady `1.0 s` to trigger `LOCK` (amber -> red box, ESP32 LED blinks, servo moves to `45 deg`, soft chirp). Press `Space` / Left Click twice to show `HIT` (`score = 100 * combo`, hit shockwave, servo trigger sweep `135 deg`, buzzer double burst). |
| `1:45–2:30` | 45 s | M2 | Move target out of crosshair -> HUD sends `IDLE` -> ESP32 resets. Demonstrate **fault tolerance**: unplug ESP32 USB mid-run to prove HUD + bridge keep running without crashing, then show 2 s watchdog safety behavior. |
| `2:30–3:45` | 75 s | M1 | Present frozen `yolo26n.pt` baseline vs fine-tuned `yolo26n.pt` metrics (`docs/BASELINE.md` / `docs/POSTER.md`), session-level split + dHash leakage test, and top-30 error contact sheet (`results/error_contact_sheet.png`). |
| `3:45–5:00` | 75 s | All | Live Q&A (see `docs/QA/M1.md`, `M2.md`, `M3.md`). |

## 4. Fallback Ladder (Zero Panic Under Live Failure)
Switch to the lowest fallback level needed — never debug live on stage:

### Fallback A — Webcam / Lighting Fails -> Use Pre-Recorded Video
```powershell
python -m bridge.main --source demo_fallback.mp4 --weights training/runs/yolo26n_custom/weights/best.pt --serial-port COM3
```

### Fallback B — ESP32 COM Port / Power Fails -> Use Mock Serial
```powershell
python -m bridge.main --source 0 --weights training/runs/yolo26n_custom/weights/best.pt --mock-serial --mock-serial-log results/demo_serial.log
```
(Or combine with `--source demo_fallback.mp4`.)

### Fallback C — GPU / Weights Unavailable -> Full Software Mock Pipeline
```powershell
python -m bridge.main --mock-detections --mock-serial --fps 30
```
Demonstrates real UDP `5005/5006` round-trip, Godot 4 `1.0 s` lock acquisition, `Space` fire (`score = 100 * combo`), and `LOCK\n`/`HIT\n`/`IDLE\n` serial command logging live.

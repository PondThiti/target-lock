# Remaining Human Steps (`docs/HUMAN_TODO.md`)

Everything that does not require human labels, system software installs, hardware flashing, or GitHub credentials is complete and verified. Complete the steps below in order and report outputs back for Phase B final documentation.

---

## 1. Install Local Dependencies (One-Time Setup)

### 1A. Python ML + Serial Packages (for local RTX 4050 6GB GPU & Bare ESP32)
```powershell
pip install torch torchvision --index-url https://download.pytorch.org/whl/cu124
pip install -r requirements.txt
python -c "import torch, ultralytics, serial, pytest; print('cuda:', torch.cuda.is_available(), 'gpu:', torch.cuda.get_device_name(0) if torch.cuda.is_available() else 'cpu', 'ultralytics:', ultralytics.__version__)"
```
*(After installing `ultralytics` and `pytest`, run `pytest tests/ -v` or `python -m unittest discover -s tests -v`.)*

### 1B. Godot 4 (4.2+ Standard Edition)
1. Download Godot 4.2+ for Windows from https://godotengine.org/download/windows/
2. Add the folder containing `godot.exe` (or `godot4.exe`) to your Windows `PATH`.
3. Verify: `godot --version`

### 1C. Arduino IDE or `arduino-cli` (Bare ESP32 — Zero External Libraries)
1. Install Arduino IDE 2.x (https://www.arduino.cc/en/software) or `arduino-cli`.
2. Add **only** the ESP32 board package (`esp32` by Espressif Systems) via Boards Manager.
3. No external Arduino libraries (`ESP32Servo`, etc.) are required.

---

## 2. Link & Push Public GitHub Repo (`target-lock`)
Create a public repository named **`target-lock`** on GitHub, then run:
```powershell
git config user.name
git config user.email
git remote add origin https://github.com/<YOUR_GITHUB_USERNAME>/target-lock.git
git push -u origin main
```

---

## 3. Flash & Verify Bare ESP32 Firmware (`NOT VERIFIED`) (M2)
Hardware: **Bare ESP32 DevKit V1 only** — onboard Built-in LED on `GPIO 2` (`#define LED_PIN 2`), connected via USB.
1. Flash `esp32_firmware/esp32_firmware.ino` via Arduino IDE (Board: `DOIT ESP32 DEVKIT V1` / `ESP32 Dev Module`) or:
   ```powershell
   arduino-cli compile --fqbn esp32:esp32:esp32 esp32_firmware
   arduino-cli upload -p COM3 --fqbn esp32:esp32:esp32 esp32_firmware
   ```
2. Open **Serial Monitor** at `115200` baud (Newline `\n`):
   - Press **EN/RST** -> prints `READY`, LED OFF.
   - Send `LOCK` -> prints `ACK:LOCK`, LED **SOLID ON**.
   - Wait `> 2 s` without sending -> prints `IDLE_TIMEOUT`, LED turns **OFF** automatically.
   - Send `HIT` -> prints `ACK:HIT`, LED blinks cleanly **1 time** (`150 ms` ON / `150 ms` OFF), then stays **OFF**.
   - Send `LOCK` then `IDLE` -> prints `ACK:LOCK`, `ACK:IDLE`, LED turns **OFF** immediately.
3. **Close Serial Monitor** and test from Python CLI (`pyserial`):
   ```powershell
   python -c "import time, serial; s=serial.Serial('COM3', 115200, timeout=1); time.sleep(2); s.reset_input_buffer(); [print(c.strip(), '->', (s.write(c.encode()), s.readline().decode().strip())[1]) for c in ('LOCK\n','HIT\n','IDLE\n')]; s.close()"
   ```
4. Test bridge + **unplug resilience**:
   ```powershell
   python -m bridge.main --mock-detections --serial-port COM3 --baud 115200
   ```
   Unplug ESP32 USB mid-run -> confirm bridge logs a warning and keeps streaming UDP without crashing; replug USB -> confirm automatic reconnect.

---

## 4. S3 Data Gate — Godot 4 Clean Capture & Label Studio (M1 / M3)
```powershell
# 1) Godot 4 headless smoke test (expect "PASS")
godot --headless --path godot_hud --script res://scripts/headless_smoke.gd

# 2) Batch randomized 300 clean 640x360 .jpg across envA/envB/envC (12 sessions, 8% empty BG)
#    (Do NOT pass --headless; 3D viewport readback requires normal renderer)
godot --path godot_hud res://scenes/batch_capture.tscn -- --count 300 --seed 42 --sessions-per-env 4 --empty-ratio 0.08

# 3) Verify raw images (dimensions, ASCII names, session diversity)
python -m training.prepare_dataset --raw dataset/raw --verify --expected-size 640 360 --min-sessions 8
```
4. Label all images manually in **Label Studio** (Local Files -> `dataset/raw` -> `Load Preview` -> `Sync`, exact classes: `bottle`, `cup`, `cell phone`; submit empty backgrounds with zero boxes).
5. Export **YOLO** `.zip` from Label Studio, import, split, and verify zero leakage:
```powershell
python -m training.prepare_dataset --raw dataset/raw --import-ls "C:\path\to\project-yolo-export.zip" --verify
python training/split.py --raw dataset/raw --out dataset/splits --yaml dataset/data.yaml --seed 42 --ratios 0.70 0.15 0.15 --phash-threshold 6
pytest tests/ -v
```

---

## 5. S4 Model — Baseline Eval, Fine-Tuning & Top-30 Error Analysis (RTX 4050 6GB)
```powershell
# 1) Frozen pretrained yolo26n.pt baseline on held-out test split (BEFORE training)
python training/eval.py --data dataset/data.yaml --split test --baseline --imgsz 640 --batch 8 --output results/eval_baseline.json

# 2) Fine-tune yolo26n.pt on local RTX 4050 6GB (safe batch=8, workers=0 on Windows, resumable every 5 epochs)
python training/train.py --data dataset/data.yaml --model yolo26n.pt --imgsz 640 --epochs 100 --patience 20 --save-period 5 --batch 8 --seed 42

# 3) Evaluate fine-tuned best.pt on the EXACT SAME held-out test split (never tune on test)
python training/eval.py --data dataset/data.yaml --split test --weights training/runs/yolo26n_custom/weights/best.pt --imgsz 640 --batch 8 --output results/eval_finetuned.json

# 4) Generate top-30 worst error contact sheet for docs/ERROR_ANALYSIS.md
python training/errors.py --data dataset/data.yaml --split test --weights training/runs/yolo26n_custom/weights/best.pt --top-k 30 --imgsz 640 --output results/error_contact_sheet.png --json results/errors_top30.json
```

---

## 6. Full End-to-End Live Demo (`Godot CleanViewport <-> Python YOLO26 <-> Bare ESP32`)
Open 2 PowerShell windows (close Arduino Serial Monitor first):
```powershell
# Terminal 1: Python bridge (replace COM3 with your actual port)
python -m bridge.main --source godot --weights training/runs/yolo26n_custom/weights/best.pt --conf 0.35 --serial-port COM3 --baud 115200 --fps 30

# Terminal 2: Godot 4 HUD + 3D CleanViewport live streamer
godot --path godot_hud
```
Verify: aim crosshair onto target (`WASD` + RMB) -> lock ring fills in `1.0 s` (`conf >= 0.6`, ESP32 LED turns **SOLID ON**) -> press `Space` / Left Click -> hit FX + `score = 100 * combo` + ESP32 LED blinks cleanly **1 time** -> move off target -> LED turns **OFF**.

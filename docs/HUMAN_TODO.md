# Remaining Human Steps (`docs/HUMAN_TODO.md`)

Everything that does not require human photos/labels, system software installs, hardware flashing, or GitHub credentials is complete and verified. Complete the steps below, then re-run `/goal` (`GOAL.md`) so the agent resumes automatically from S3 -> S4!

---

## 1. Install Local Dependencies (One-Time Setup)

### 1A. Python ML + Serial Packages (for local RTX 4050 6GB GPU & ESP32)
```powershell
pip install torch torchvision --index-url https://download.pytorch.org/whl/cu124
pip install -r requirements.txt
python -c "import torch, ultralytics, serial; print('cuda:', torch.cuda.is_available(), 'ultralytics:', ultralytics.__version__)"
```
*(After installing `ultralytics`, re-run `python -m unittest discover -s tests -v` to verify `tests/test_model_loading.py` once weights are present.)*

### 1B. Godot 4 (4.2+ Standard Edition)
1. Download Godot 4.2+ for Windows from https://godotengine.org/download/windows/
2. Add the folder containing `godot.exe` (or `godot4.exe`) to your Windows `PATH`.
3. Verify: `godot --version`

### 1C. Arduino IDE or `arduino-cli` + `ESP32Servo` Library
1. Install Arduino IDE 2.x (https://www.arduino.cc/en/software) or `arduino-cli`.
2. Add ESP32 board package (`esp32` by Espressif Systems) via Boards Manager.
3. Install library **`ESP32Servo`** (by Kevin Harrington) via Library Manager.

---

## 2. S3 Data Gate — Collect & Annotate 200–500 Images (M1)
Follow `docs/CAPTURE_GUIDE.md` strictly:
1. Shoot **200–500 photos** across `bottle`, `cup`, `cell phone` + **~10% empty backgrounds**.
2. Name files by capture session: `<session>_<number>.jpg` (e.g., `deskA_001.jpg`, `cafeB_014.jpg`) — keep each lighting/location batch in its own session prefix so train/val/test never leak!
3. Annotate tight bounding boxes in **Label Studio** using exact class labels: `bottle`, `cup`, `cell phone` (leave empty backgrounds with zero boxes).
4. Export from Label Studio in **YOLO** format (`images/`, `labels/`, `classes.txt`) into:
   ```text
   dataset/raw/
   ```
5. Verify image count:
   ```powershell
   (Get-ChildItem -Path dataset/raw -Recurse -File -Include *.jpg,*.jpeg,*.png).Count
   ```
   *(Expect `200` to `500`.)*

---

## 3. Resume `/goal` for Stage S4 (Model Baseline, Training, Eval & Error Analysis)
Once Step 1A and Step 2 are done, simply re-run `/goal` with `GOAL.md`, **OR** run the exact commands manually:
```powershell
# 1) Session-level 70/15/15 split + pHash leakage verification
python training/split.py --raw dataset/raw --out dataset/splits --yaml dataset/data.yaml --seed 42

# 2) Frozen pretrained yolo26n.pt baseline on held-out test split (BEFORE training)
python training/eval.py --data dataset/data.yaml --split test --baseline --output results/eval_baseline.json

# 3) Fine-tune yolo26n.pt on local RTX 4050 (resumable persistent checkpoints)
python training/train.py --data dataset/data.yaml --model yolo26n.pt --imgsz 640 --epochs 100 --patience 20 --save-period 5 --batch 16 --seed 42

# 4) Evaluate fine-tuned best.pt on the SAME held-out test split (never tune on test)
python training/eval.py --data dataset/data.yaml --split test --weights training/runs/yolo26n_custom/weights/best.pt --output results/eval_finetuned.json

# 5) Generate top-30 worst error contact sheet for docs/ERROR_ANALYSIS.md
python training/errors.py --data dataset/data.yaml --split test --weights training/runs/yolo26n_custom/weights/best.pt --top-k 30 --output results/error_contact_sheet.png --json results/errors_top30.json
```
*(After S4 finishes, populate real numbers from `results/eval_*.json` into `docs/BASELINE.md`, `docs/POSTER.md`, and `docs/ERROR_ANALYSIS.md`.)*

---

## 4. Manual Verification — Godot 4 HUD (`NOT VERIFIED` until Godot 4 installed) (M3)
```powershell
# 1) Headless logic smoke test (expect "PASS")
godot --headless --path godot_hud --script res://scripts/headless_smoke.gd

# 2) Live mock end-to-end (open 2 terminals)
# Terminal 1:
godot --path godot_hud
# Terminal 2:
python -m bridge.main --mock-detections --mock-serial --fps 30
```
Verify in Godot window: box scales to center, lock ring fills in `1.0 s` (`conf >= 0.6`), `Space` / Left Click triggers fire effect and increments `score = 100 * combo`, stopping Terminal 2 clears boxes after `0.5 s` (`NO SIGNAL`).

---

## 5. Manual Verification — ESP32 Wiring, Flash & Serial (`NOT VERIFIED`) (M2)
> **WARNING (Servo Power)**: Power the servo VCC from an **external 5V (>=1A) supply** with **common GND** tied to ESP32 GND (plus optional 100–470uF cap). Do NOT power the servo from ESP32 3.3V.

1. Wire ESP32 DevKit V1 per `esp32_firmware/README.md` (`LED=GPIO2`, `SERVO=GPIO18`, `BUZZER=GPIO19`).
2. Flash `esp32_firmware/esp32_firmware.ino` via Arduino IDE (Board: `ESP32 Dev Module`, Upload Speed `115200`/`921600`) or:
   ```powershell
   arduino-cli compile --fqbn esp32:esp32:esp32 esp32_firmware
   arduino-cli upload -p COM3 --fqbn esp32:esp32:esp32 esp32_firmware
   ```
3. Open Serial Monitor at `115200` baud (Newline `\n`):
   - Confirm startup prints `READY` (LED off, servo `90 deg`, buzzer off).
   - Send `LOCK` -> LED blinks, servo `45 deg`, short ready chirp.
   - Wait `> 2 s` without sending -> confirm auto-return to `IDLE` (`IDLE_TIMEOUT`, servo `90 deg`, LED off).
   - Send `HIT` -> LED rapid pulse, servo sweeps `135 deg` for `350 ms` then `90 deg`, buzzer double burst.
   - Send `IDLE` -> immediate reset.
4. Close Serial Monitor and run live bridge test + **unplug test**:
   ```powershell
   python -m bridge.main --mock-detections --serial-port COM3 --baud 115200
   ```
   Unplug ESP32 USB mid-run -> confirm bridge logs a warning and keeps streaming UDP to Godot without crashing; replug USB -> confirm automatic reconnect.

---

## 6. Record Demo Fallback Video (Before Presentation Day)
Record a 30–60 s video showing `bottle`, `cup`, and `cell phone` held steady at screen center, save as `demo_fallback.mp4` (do not commit large video to git), and rehearse `docs/DEMO.md`.

---

## 7. Create GitHub Remote & Push (Public Repo)
Local git repo has clean history on `main`, but no `origin` remote exists yet (agents do not create remote repos).
1. Create a public GitHub repository in your browser (or via `gh repo create`).
2. Link and push:
   ```powershell
   git remote add origin https://github.com/<YOUR_USER>/<YOUR_REPO>.git
   git push -u origin main
   ```
3. Next time `/goal` runs with `AUTO_PUSH: yes`, commits can push to `origin`.

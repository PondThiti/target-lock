# Remaining Human Steps (`docs/HUMAN_TODO.md`)

Local environment (`torch_env` CUDA GPU), full test suite (`29/29 passed`), Godot 4.7.2 clean capture (`300` verified `640x360` `.jpg` images in `dataset/raw/`), and bare ESP32 compile + flash to `COM6` (`ESP32-D0WD-V3 rev v3.1`, `Hash of data verified`) are complete. Only the **3 human-in-the-loop checkpoints** below remain before automated Phase B training and final documentation.

---

## 1. Create & Push Public GitHub Repo (`PondThiti/target-lock`)
Local git identity is configured (`NomeDesu` / `pondthiti2006@gmail.com`) and `gh` is logged in as `PondThiti`, but `PondThiti/target-lock` does not exist on GitHub yet.
- **Option A (GitHub CLI — 1 command):**
  ```powershell
  gh repo create PondThiti/target-lock --public --source=. --remote=origin --push
  ```
- **Option B (Create empty public repo `target-lock` on github.com first, then push):**
  ```powershell
  git remote add origin https://github.com/PondThiti/target-lock.git
  git push -u origin main
  ```

---

## 2. Verify Bare ESP32 Serial & LED Behavior on `COM6` (`NOT VERIFIED`) (M2)
Firmware is already **compiled and flashed** to `COM6` (`USB-SERIAL CH340`, `ESP32-D0WD-V3 rev v3.1`, `272,148 bytes = 20% flash`, `Hash of data verified`). Automated `pyserial` verification was blocked only because Arduino IDE 2.3.10's `serial-monitor` currently holds `COM6` (`PermissionError: Access is denied`).

1. **Test in your open Arduino IDE Serial Monitor (`COM6`, `115200` baud, Newline `\n`)**:
   - Press **EN/RST** -> `READY`, onboard LED (`GPIO2`) OFF.
   - Send `LOCK` -> `ACK:LOCK`, LED **SOLID ON** -> wait `>2s` -> `IDLE_TIMEOUT`, LED **OFF**.
   - Send `HIT` -> `ACK:HIT`, LED blinks cleanly **1 time** (`150ms` ON / `150ms` OFF), then OFF.
   - Send `LOCK` then `IDLE` -> `ACK:LOCK`, `ACK:IDLE`, LED OFF immediately.
2. **Close Serial Monitor** in Arduino IDE (to release `COM6`) and run the automated `torch_env` Python (`pyserial`) check:
   ```powershell
   & "$env:USERPROFILE\miniconda3\envs\torch_env\python.exe" -c "import time, serial; s=serial.Serial('COM6', 115200, timeout=1); time.sleep(2); s.reset_input_buffer(); [print(c.strip(), '->', (s.write(c.encode()), s.readline().decode().strip())[1]) for c in ('LOCK\n','HIT\n','IDLE\n')]; s.close()"
   ```
   *(If you ever need to re-flash manually: `& "$env:LOCALAPPDATA\Programs\arduino-ide\resources\app\lib\backend\resources\arduino-cli.exe" upload -p COM6 --fqbn esp32:esp32:esp32 esp32_firmware`)*

---

## 3. Manual Labeling in Label Studio (300 Clean Images Ready in `dataset/raw/`)
1. **Launch Label Studio** from Windows PowerShell (`labelstudioenv` already has `label-studio 1.23.2` and `sentry-sdk 2.78.0 < 3.0.0`):
   ```powershell
   $env:LABEL_STUDIO_LOCAL_FILES_SERVING_ENABLED = "true"
   $env:LABEL_STUDIO_LOCAL_FILES_DOCUMENT_ROOT = "C:\Users\zeroy\Documents\! WorksAllTerm2\DeepLearning\Project"
   & "$env:USERPROFILE\miniconda3\envs\labelstudioenv\Scripts\label-studio.exe" start
   ```
   *(If `TypeError: Unknown option 'send_default_pii'` ever appears after upgrading packages, fix with: `& "$env:USERPROFILE\miniconda3\envs\labelstudioenv\python.exe" -m pip install "sentry-sdk<3.0.0"`)*
2. In Label Studio (`http://localhost:8080`):
   - Create Project -> **Labeling Setup -> Object Detection with Bounding Boxes** with exact lowercase labels: `bottle`, `cup`, `cell phone`.
   - **Settings -> Cloud Storage -> Add Source Storage -> Local Files**:
     - Absolute local path: `C:\Users\zeroy\Documents\! WorksAllTerm2\DeepLearning\Project\dataset\raw`
     - File Filter Regex: `.*\.jpg$`
     - Click **Check Connection** -> **Add Storage** -> **Sync Storage**.
   - Label all 300 images tightly; for the **24 empty background frames**, click **Submit** with **zero boxes** (do not delete them).
   - Click **Export -> YOLO** (downloads a `.zip` file).
3. Reply with the exported YOLO `.zip` path (and ESP32 verification result) to kick off automated **Block 6 / Phase B** (import, leakage-checked split, Baseline eval, RTX 4050 fine-tuning, Final eval + Top-30 Error Analysis, docs & final push).

---

## 4. Reference: Local Tool Paths Detected
- **PyTorch GPU Env (`torch_env`)**: `C:\Users\zeroy\miniconda3\envs\torch_env\python.exe` (Python 3.12.16, `torch 2.6.0+cu124`, `ultralytics 8.4.246`)
- **Godot 4.7.2**: `C:\Users\zeroy\Documents\Godot-Games\GmaeEngine\Godot_v4.7.2-stable_win64_console.exe`
- **Arduino IDE**: `C:\Users\zeroy\AppData\Local\Programs\arduino-ide\Arduino IDE.exe`
- **Bundled `arduino-cli`**: `C:\Users\zeroy\AppData\Local\Programs\arduino-ide\resources\app\lib\backend\resources\arduino-cli.exe`
- **Label Studio**: `C:\Users\zeroy\miniconda3\envs\labelstudioenv\Scripts\label-studio.exe`

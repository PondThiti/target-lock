# Remaining Human Steps (`docs/HUMAN_TODO.md`)

All software, dataset import/split/leakage checks, RTX 4050 baseline + fine-tuning (`mAP50 0.66344 -> 0.92601`), top-30 error analysis, poster/report/Q&A docs, and public GitHub repo (`https://github.com/PondThiti/target-lock`) are **COMPLETE & VERIFIED**. Only **2 physical hardware / live GUI demo checks** remain for the team before demo day.

---

## Completed Milestones (VERIFIED)
- **Public GitHub Repo**: `https://github.com/PondThiti/target-lock` (`PUBLIC`, `main` synced, 0 secrets).
- **Dataset & Leakage Check**: `300` clean `640x360` Godot frames imported from Label Studio JSON (`437` boxes: `bottle: 142`, `cup: 138`, `cell phone: 157`; `24` empty BG) -> deterministic `seed=42` split (`200/50/50`, `0` session overlaps, `0` dHash `<= 6` near-duplicates).
- **Baseline vs Fine-Tuned Model (RTX 4050 6GB)**:
  - Pretrained `yolo26n.pt` Baseline (`results/eval_baseline.json`): `mAP50 = 0.66344`, `mAP50-95 = 0.38383`, `75.225 FPS`.
  - Fine-Tuned `yolo26n.pt` (`training/runs/yolo26n_custom/weights/best.pt`, `results/eval_finetuned.json`): **`mAP50 = 0.92601`** (`+0.26257`), **`mAP50-95 = 0.61819`** (`+0.23436`), `33.035 FPS` (`bottle 0.960`, `cup 0.977`, `cell phone 0.841`).
  - Error Analysis (`results/error_contact_sheet.png`, `docs/ERROR_ANALYSIS.md`): `35/50` perfect, `15/50` errors (`FP=8`, `FN=5`, `class_confusion=1`, `localization=1`).
- **Bare ESP32 Firmware Flash**: Compiled (`272,148 bytes = 20%`) and flashed to `COM6` (`ESP32-D0WD-V3 rev v3.1`, `Hash of data verified`).

---

## 1. Live Bare ESP32 Serial & Onboard LED Verification (`NOT VERIFIED`) (M2)
The board was unplugged (`COM_PORTS: []`) during the final automated run. Plug the ESP32 back into USB (confirm COM port in Device Manager, previously `COM6`) and ensure Arduino IDE Serial Monitor is **closed**:

1. **Automated Python (`pyserial`) Protocol Check** (prints `ACK:LOCK`, `IDLE_TIMEOUT`, `ACK:HIT`, `ACK:IDLE` while you watch onboard LED `GPIO2`):
   ```powershell
   & "$env:USERPROFILE\miniconda3\envs\torch_env\python.exe" -c "import time, serial; s=serial.Serial('COM6', 115200, timeout=1.0); time.sleep(2.0); print('BOOT:', s.read_all().decode(errors='replace').strip()); s.write(b'LOCK\n'); print('LOCK->', s.readline().decode().strip()); time.sleep(2.3); print('WATCHDOG->', s.read_all().decode(errors='replace').strip()); s.write(b'HIT\n'); print('HIT->', s.readline().decode().strip()); time.sleep(0.4); s.write(b'LOCK\n'); print('LOCK2->', s.readline().decode().strip()); s.write(b'IDLE\n'); print('IDLE->', s.readline().decode().strip()); s.close()"
   ```
2. **Visual Onboard LED (`GPIO2`) Confirmation**:
   - Boot -> `READY` (LED **OFF**).
   - `LOCK\n` -> `ACK:LOCK` (LED **SOLID ON**) -> after `2.0 s` silence -> `IDLE_TIMEOUT` (LED **OFF**).
   - `HIT\n` -> `ACK:HIT` (LED blinks cleanly **1 time** `150 ms ON / 150 ms OFF`).
   - `LOCK\n` then `IDLE\n` -> LED **OFF** immediately.

---

## 2. Full-Stack Live GUI Demo & Fallback Video Recording (`NOT VERIFIED`) (M3 + M2)
1. **Start Godot 4 HUD** (Terminal 1):
   ```powershell
   & "C:\Users\zeroy\Documents\Godot-Games\GmaeEngine\Godot_v4.7.2-stable_win64_console.exe" --path godot_hud
   ```
2. **Start Python Bridge with Fine-Tuned `best.pt` + ESP32** (Terminal 2):
   ```powershell
   & "$env:USERPROFILE\miniconda3\envs\torch_env\python.exe" -m bridge.main --source godot --weights training/runs/yolo26n_custom/weights/best.pt --serial-port COM6 --baud 115200
   ```
   *(Or use `--mock-serial` if testing without the ESP32 plugged in, or `--source 0` for a physical webcam.)*
3. **Verify Gameplay & Record Fallback**:
   - Aim crosshair on `bottle` / `cup` / `cell phone` for `1.0 s` (`LOCK` -> LED solid ON), press `Space` / Left Click (`HIT` -> `score += 100 * combo`, LED 1x blink), move off target (`IDLE` -> LED OFF).
   - Record a short fallback demo clip `demo_fallback.mp4` (git-ignored) in project root per `docs/DEMO.md`.

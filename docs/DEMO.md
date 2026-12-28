# Live Demo Runbook (`docs/DEMO.md`)

## 1. Pre-Flight Checklist (5 min before slot)
1. **Hardware (M2)**:
   - Confirm **bare ESP32 DevKit V1** (onboard Built-in LED `GPIO2`, zero external wiring) is flashed with `esp32_firmware/esp32_firmware.ino`.
   - Connect ESP32 USB to laptop; note the COM port in Device Manager (`COM6` on this dev machine; verify in Device Manager) and close Arduino Serial Monitor so Python can open the port.
2. **Camera & Props (M1)**:
   - Place physical `bottle`, `cup`, and `cell phone` props on a well-lit table.
   - Confirm fallback video file `demo_fallback.mp4` exists in the project root (recorded before demo day).
3. **Software (M2 + M3)**:
   - Verify no stale process is holding UDP `127.0.0.1:5005` or `127.0.0.1:5006`.
   - Verify fine-tuned weights path (`training/runs/yolo26n_custom/weights/best.pt`, verified `mAP50=0.92601` on held-out `test`) or fallback `yolo26n.pt` is present.

## 2. Exact Run Order

### Option A — One-Click Windows Demo Launcher (Recommended on Demo Laptop)
Rebuild the standalone x64 launcher and Desktop shortcut (`Target-Lock Demo.lnk`) anytime from repo root:
```powershell
.\scripts\build_launcher.ps1 -CreateDesktopShortcut
```
- **Interactive Live Launch**: Double-click `TargetLockDemo.exe` (or Desktop shortcut `Target-Lock Demo.lnk`). It auto-discovers `torch_env`, CUDA RTX 4050, `best.pt`, `Godot_v4.7.2-stable_win64.exe`, and the ESP32 COM port (prompting if locked by Arduino Serial Monitor or falling back cleanly to `--mock-serial`), starts `bridge.main` before launching and focusing the Godot 4 pre-game **Main Menu** (`main_menu.tscn`), and tears down the entire process tree cleanly when you close Godot or click **Stop All**.
- **Pre-Game Main Menu & Playable Modes**:
  - **เข้าเมือง New York (`nyc_city.tscn`)**: Asset-backed Manhattan 5x5 city (`.glb` + `.png` + `.tscn` prefabs) with enterable NYC Loft Room, sidewalk cafés, cruising yellow taxis, and 28 articulated walking pedestrians holding `bottle`/`cup`/`cell phone` (~20% empty-handed hard negatives).
  - **ป้อมปราการ + ป้อมปืน Auto-Lock (`fortress.tscn`)**: Asset-backed fortified defense compound (11 Fortress/Turret `.glb` models, 5 `.png` textures, 11 Prefab `.tscn` scenes, moving target rails, patrolling personnel) featuring an **Autonomous Visual-Servoing Auto-Lock Turret** driven strictly by live YOLO26 UDP `5005` detections (zero 3D ground-truth cheating; `CleanCamera` uses `cull_mask=1` so layer-2 turret barrel & laser never occlude YOLO26). Keys: `T` Auto/Manual turret (true mouse-look, 0 RMB), `F` Auto-Fire on 1.0s Lock, `C` class filter (`ALL`/`BOTTLE`/`CUP`/`CELL PHONE`), `V` cycle Turret/FPS/Drone, `1/2/3` presets (`Turret` / `Courtyard FPS` / `Watchtower Drone`), `R` randomize targets.
  - **สร้างเมืองใหม่ (`Generate City & Play`)**: Choose Seed + Grid Size (`3x3` / `5x5` / `7x7`) to build and save a fresh NYC `.tscn` from real Prefabs and enter immediately.
  - **ห้องทดลอง (`test_lab.tscn`)**: Controlled `envA` / `envB` / `envC` room (`1`/`2`/`3`) for repeatable benchmark & ESP32 verification.
  - **ตั้งค่า (`settings_panel.tscn` + `SettingsManager` Autoload)**: Open from the Main Menu **ตั้งค่า (Settings)** button or mid-game via `Esc` -> **ตั้งค่า (Settings)** to tune `Mouse Sensitivity` (`0.05–1.50`), `Invert Y`, `FPS Walk Speed` (`1.5–10.0 m/s`), `Sprint Multiplier` (`1.2–3.0x`), `Drone Speed` (`3.0–25.0 m/s`), `Drone Smoothness` (`1.0–15.0`), `Zoom Sensitivity` (`1.0–10.0°`), `Base FOV` (`50–100°`), and `Target Respawn Delay` (`1.0–10.0 s`, default strictly `3.0 s`) with live camera updates, `Reset Defaults`, and automatic persistence to `user://settings.cfg`.
  - **Destructible Shatter Targets & 3-Second Random Respawn (`target_destructible.gd` + `shatter_vfx.gd` + `target_respawn_manager.gd`)**: Active across `fortress.tscn`, `nyc_city.tscn`, and `test_lab.tscn`. Every `HIT` (manual `Left-Click` or Turret `Auto-Fire`) resolves via primary `80 m` 3D raycast (`target_hit` physics layer 4) plus locked-box Aim-Assist fallback with solid-wall line-of-sight guard, immediately hiding the intact target & disabling collision so YOLO26 drops the box cleanly (`IDLE`), while spawning 8–12 material-matched 3D debris shards & glowing impact spark on Visual Layer 2 (strictly excluded from `CleanCamera.cull_mask=1`). Each shattered target waits an independent `3.0 s` cooldown (`TARGETS SHATTERED` counter + `RESPAWN IN` countdown badge + `0.6 s` `SHATTERED` flash on HUD), then respawns as a random class (`bottle`/`cup`/`cell phone`) onto an unoccupied world slot (preferring a different slot away from player), moving rail, or empty-handed walking NPC's hand (NPCs survive and walk naturally empty-handed when their held item shatters). Pressing `R` cancels pending respawn timers and re-randomizes all targets cleanly.
  - **Controls (True Mouse-Look, Zero Right-Click)**: Move mouse directly to aim, `WASD` move, `Shift` sprint/boost, `Space` jump (FPS) / ascend (Drone), `V` toggle FPS/Drone (`E`/`Q` up/down, mouse wheel FOV zoom `35°–100°`), `Left-Click` fire `HIT` (or recapture mouse when unlocked), `R` randomize props & NPCs, `1/2/3` teleport presets, `Esc` Pause Menu (`Resume`, `Randomize`, `FPS/Drone`, `Settings`, `Main Menu`, `Quit`).
- **Automated Self-Test (No ESP32 Required)**:
```powershell
.\TargetLockDemo.exe --no-serial --self-test
```
Launches Godot with `--auto-play` (Main Menu -> `nyc_city.tscn`), verifies `best.pt` load, TCP `:5007` + UDP `:5005/:5006`, live Godot 4 connection, clean teardown, and writes `launcher_selftest.log` (exits `0` in ~9–15 s).

### Option B — Manual CLI Run Order
Always start receivers before senders so zero startup packets are lost:

### Step 1 — Power Bare ESP32 (Hardware Ready)
Connect ESP32 USB to the laptop. Board prints `READY` and onboard LED (`GPIO2`) stays **OFF** (`IDLE`).

### Step 2 — Launch Godot 4 Sci-Fi HUD (binds UDP `127.0.0.1:5005`, sends to `:5006`)
```powershell
godot --path godot_hud
```
Confirm HUD displays `NO SIGNAL` (expected before bridge starts).

### Step 3 — Launch Python YOLO26 Bridge (reads Godot CleanViewport TCP `:5007` or webcam, sends UDP `:5005`, listens `:5006`, relays Serial `115200`)
```powershell
python -m bridge.main --source godot --weights training/runs/yolo26n_custom/weights/best.pt --serial-port COM6 --baud 115200
```
Confirm HUD switches to `LINK ACTIVE` and draws cyan corner brackets over detected objects.

## 3. Demo Time Budget (5 Minutes Total)
| Time | Duration | Owner | Action & Talking Point |
| --- | --- | --- | --- |
| `0:00–0:45` | 45 s | M3 | Introduce architecture (`YOLO26 -> UDP 5005 -> Godot 4 -> UDP 5006 -> Serial -> ESP32`) and show live bounding boxes scaling smoothly on HUD. |
| `0:45–1:45` | 60 s | M3 + M2 | Aim crosshair onto `cup` (`conf >= 0.6`), hold steady `1.0 s` to trigger `LOCK` (amber -> red box, bare ESP32 onboard LED `GPIO2` turns **SOLID ON**). Press `Space` / Left Click to show `HIT` (`score = 100 * combo`, hit shockwave, ESP32 LED blinks cleanly **1 time** `150 ms ON / 150 ms OFF`). |
| `1:45–2:30` | 45 s | M2 | Move target out of crosshair -> HUD sends `IDLE` -> ESP32 LED turns **OFF**. Demonstrate **fault tolerance**: unplug ESP32 USB mid-run to prove HUD + bridge keep running without crashing, then show 2 s watchdog safety behavior (`IDLE_TIMEOUT` turns LED OFF). |
| `2:30–3:45` | 75 s | M1 | Present frozen `yolo26n.pt` baseline vs fine-tuned `yolo26n.pt` metrics (`docs/BASELINE.md` / `docs/POSTER.md`), session-level split + dHash leakage test, and top-30 error contact sheet (`results/error_contact_sheet.png`). |
| `3:45–5:00` | 75 s | All | Live Q&A (see `docs/QA/M1.md`, `M2.md`, `M3.md`). |

## 4. Fallback Ladder (Zero Panic Under Live Failure)
Switch to the lowest fallback level needed — never debug live on stage:

### Fallback A — Webcam / Lighting Fails -> Use Pre-Recorded Video
```powershell
python -m bridge.main --source demo_fallback.mp4 --weights training/runs/yolo26n_custom/weights/best.pt --serial-port COM6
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

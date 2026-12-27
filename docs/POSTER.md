# Poster Draft — `target-lock`: Real-Time YOLO26 Sci-Fi HUD & Bare ESP32

> **Verification note**: All dataset counts, split checks, baseline vs fine-tuned metrics, and error-analysis numbers below come directly from verified output files (`dataset/splits/split_manifest.json`, `results/eval_baseline.json`, `results/eval_finetuned.json`, `results/errors_top30.json`). Hardware items not yet executed live remain clearly labeled `NOT VERIFIED`.

## 1. Problem & Objective
Build a real-time, modular end-to-end computer vision system that detects three everyday tabletop objects (`bottle`, `cup`, `cell phone`), visualizes target acquisition inside a Godot 4 sci-fi HUD, and triggers physical feedback on a bare ESP32 DevKit V1 onboard Built-in LED (`GPIO2`) — while enforcing clean separation between perception, game logic, and hardware I/O.

## 2. System Architecture & Wire Contract
```
Godot 4 CleanViewport (TCP 127.0.0.1:5007) / Camera / Video
   │
   ▼
[Python Bridge: bridge/main.py]  ── YOLO26n (imgsz=640, best.pt)
   │  UDP 127.0.0.1:5005
   │  {"v":1,"frame":N,"ts":T,"detections":[{"cls":"cup","conf":0.9,"x":0.5,"y":0.5,"w":0.2,"h":0.3}]}
   ▼  (normalized center x,y,w,h in [0,1])
[Godot 4 Sci-Fi HUD: godot_hud/] ── Owns ALL game logic
   │  • Center xywh -> top-left scaled Rect2
   │  • Lock: conf >= 0.6 & crosshair inside box for 1.0 s
   │  • Hit: fire while locked -> combo += 1, score += 100 * combo
   │  • Timeout: clear boxes & IDLE after 0.5 s packet silence
   │  UDP 127.0.0.1:5006
   │  {"v":1,"event":"lock|hit|idle","cls":"cup"}
   ▼
[Python Bridge: bridge/serial_link.py] ── Stateless relay, survives unplugged USB
   │  Serial 115200 baud: "LOCK\n" | "HIT\n" | "IDLE\n"
   ▼
[Bare ESP32 DevKit V1: esp32_firmware.ino] ── Non-blocking millis(), 2.0 s IDLE watchdog
      Onboard LED=GPIO2 (IDLE=OFF | LOCK=SOLID ON | HIT=1x blink 150ms/150ms)
```

## 3. Dataset & Anti-Leakage Protocol (M1)
- **Classes**: `0: bottle` (COCO `39`), `1: cup` (COCO `41`), `2: cell phone` (COCO `67`).
- **Dataset Collected & Labeled**: `300` clean `640x360` JPEG frames captured from Godot 4 `CleanViewport` across `3` distinct lighting/desk environments (`envA`, `envB`, `envC`) × `4` capture sessions = `12` sessions (`25` frames/session), manually annotated in Label Studio (`437` total boxes: `bottle: 142`, `cup: 138`, `cell phone: 157`) plus `24` (`8.0%`) empty background hard negatives.
- **Session-Level Split (`seed=42`, `dataset/splits/split_manifest.json`)**:
  - `train`: `200` images (`8` sessions, `16` empty BG, `290` boxes: `97` bottle / `92` cup / `101` cell phone)
  - `val`: `50` images (`2` sessions: `envA_s02`, `envA_s04`, `4` empty BG, `73` boxes: `20` / `24` / `29`)
  - `test`: `50` images (`2` sessions: `envB_s01`, `envC_s03`, `4` empty BG, `74` boxes: `25` / `22` / `27`)
- **Leakage Verification (`PASS`)**: `check_split_leakage(phash_threshold=6)` confirmed **`0` session overlaps** and **`0` dHash near-duplicates** across splits.

## 4. Model & Baseline Comparison (M1)
- **Frozen Baseline**: Pretrained `yolo26n.pt` (COCO IDs `39/41/67` mapped to `0/1/2`) evaluated on the held-out `test` split before any fine-tuning (`docs/BASELINE.md`).
- **Fine-Tuning Recipe**: `yolo26n.pt`, `imgsz=640`, `epochs=100`, `patience=20`, `save_period=5`, `batch=8`, `seed=42` (`training/train.py`). Stopped early at epoch `70` (best checkpoint at epoch `50`, `533.08 s` on RTX 4050 6GB; Val `mAP50 = 0.97472`, `mAP50-95 = 0.64525`).
- **Test-Set Discipline**: Zero hyperparameter tuning on the `test` split.

| Metric (Held-Out `test`: 50 imgs, 74 boxes) | Pretrained `yolo26n.pt` Baseline | Fine-Tuned `yolo26n.pt` (`best.pt`) | Delta | Source File |
| --- | --- | --- | --- | --- |
| `mAP50` | `0.66344` | `0.92601` | `+0.26257` | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| `mAP50-95` | `0.38383` | `0.61819` | `+0.23436` | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| AP50 — `bottle` (`25` GT) | `0.87375` | `0.96040` | `+0.08665` | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| AP50 — `cup` (`22` GT) | `0.76816` | `0.97654` | `+0.20838` | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| AP50 — `cell phone` (`27` GT) | `0.34841` | `0.84109` | `+0.49268` | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| Inference FPS (`imgsz=640`, single-frame) | `75.225 FPS` (`13.293 ms`) | `33.035 FPS` (`30.271 ms`) | `-42.190 FPS`* | `results/eval_baseline.json` / `results/eval_finetuned.json` |
| Hardware | RTX 4050 Laptop 6GB (`cuda:0`) | RTX 4050 Laptop 6GB (`cuda:0`) | — | Recorded in eval JSON |

*\*Both exceed `30 FPS` real-time (`5.5` vs `5.4 GFLOPs`); fine-tuned eval ran immediately after 9 min of GPU training (laptop thermal/clock scaling).*

## 5. Error Analysis (M1 — `docs/ERROR_ANALYSIS.md`)
- Generated via `training/errors.py` (`results/error_contact_sheet.png`, `results/errors_top30.json`, `conf=0.25`, `iou=0.5`): **`35 / 50` test images error-free**; **`15 / 50`** had >= 1 error (`10 / 15` in dim blue `envC_s03`, `5 / 15` in `envB_s01`).
- **Breakdown (`n=15` error images)**:
  - **False Positives (`8`, `53.3%`)**: Rectangular desk distractors (books/cards) misclassified as `cell phone` (`0.73–0.87`) and one dark cylinder as `cup` (`0.80`); `4/8` FPs (including both empty-background FPs at `0.25` and `0.39`) fall below the HUD's `0.60` lock threshold.
  - **False Negatives (`5`, `33.3%`)**: Small (`< 20 px` short side), flat-lying, or occluded targets in dim `envC` (`3` phones, `1` tiny bottle, `1` narrow cup).
  - **Class Confusion (`1`, `6.7%`)**: Foreshortened `bottle` in dim `envC_s03_0001.jpg` predicted as `cup` (`0.63`).
  - **Localization (`1`, `6.7%`)**: Thin `11 px`-wide edge-on `cell phone` (`envB_s01_0008.jpg`, `conf=0.72`) with slightly padded width (`IoU < 0.5`).

## 6. Software & Hardware Engineering Highlights (M2 & M3)
- **Resilient Bridge (`bridge/`)**: Validated with Draft 2020-12 JSON Schema (`protocol.py`); `--mock-detections` and `--mock-serial` allow hardware-free testing; `SerialLink` catches USB disconnects (`OSError`) and retries periodically without dropping UDP frames.
- **Non-Blocking Bare ESP32 Firmware (`esp32_firmware/`)**: Fixed 32-byte line buffer + `millis()` state machine (0 `delay()` calls, zero third-party Arduino libraries), onboard Built-in LED (`#define LED_PIN 2`: `IDLE`=OFF, `LOCK`=SOLID ON, `HIT`=1x clean 150ms/150ms blink), and `2000 ms` safety watchdog (`IDLE_TIMEOUT`).
- **Godot 4 HUD (`godot_hud/`)**: Isolated `CleanViewport` (`640x360`) for zero-HUD dataset capture & live TCP streaming + pure decoupled `HudLogic` state machine + `1.0 s` lock keepalive heartbeat aligned with ESP32's `2.0 s` watchdog.

## 7. Verification Status
- **Verified**:
  - Public GitHub repo: `https://github.com/PondThiti/target-lock` (`PUBLIC`, `main` synced, 0 secrets).
  - Automated unit/contract/leakage/model tests (`pytest tests/ -v`): **32/32 passed (0 skipped)** in `torch_env`.
  - Godot `4.7.2` `headless_smoke.gd` **PASS** & `300` verified `640x360` clean captures.
  - Leakage-free 70/15/15 split (`0` overlaps, `0` dHash near-duplicates), baseline eval, RTX 4050 fine-tuning (`mAP50 0.66344 -> 0.92601`), and Top-30 error contact sheet.
  - Bare ESP32 firmware compiled (`272,148 bytes = 20%`) and flashed to `COM6` (`Hash of data verified`).
- **NOT VERIFIED (Pending Live Hardware/GUI Demo Session — see `docs/HUMAN_TODO.md`)**:
  - Live `COM6` Serial ACK (`LOCK`/`HIT`/`IDLE`/`IDLE_TIMEOUT`) & physical onboard `GPIO2` LED visual verification (board was unplugged during final test run).
  - Live full-stack Godot 4 GUI + `best.pt` + ESP32 physical demo & `demo_fallback.mp4` recording.

## 8. Team Contributions
- **M1**: Dataset capture protocol, Label Studio JSON/YOLO importer, session-level split + dHash leakage checker, baseline/fine-tuning/error-analysis pipeline (`dataset/`, `training/`).
- **M2**: UDP/Serial bridge, JSON schema & unplug resilience, bare ESP32 non-blocking firmware & wiring, automated tests (`bridge/`, `esp32_firmware/`, `tests/`).
- **M3**: Godot 4 sci-fi HUD & game state machine, poster & live demo runbook (`godot_hud/`, `docs/POSTER.md`, `docs/DEMO.md`).

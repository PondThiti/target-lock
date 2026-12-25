# GOAL: YOLO26 -> Godot 4 HUD -> ESP32, end to end

You are the LEAD. Run this project with your own subagents. Do not ask me anything unless an action is destructive; use CONFIG, record assumptions in docs/STATE.md, and continue.

## CONFIG (defaults work as is)
CLASSES: bottle, cup, cell phone   # all in COCO
BOARD: ESP32 DevKit V1; LED=GPIO2, SERVO=GPIO18, BUZZER=GPIO19
MEMBER: all                        # or one name: do only that member's tasks
ROLES: M1=data+model, M2=bridge+firmware, M3=Godot+poster
AUTO_PUSH: yes                     # only if a GitHub remote "origin" already exists

## Finish line (the goal is MET when all are true)
1. Every task that needs no human is done and its check was run.
2. docs/HUMAN_TODO.md lists every remaining human step, with exact commands.
3. docs/STATE.md says what the next run does.
Waiting for a human (photos, labels, GPU, hardware, GitHub login) counts as MET. Never loop or poll while blocked.

## Resume
First read docs/STATE.md and docs/HUMAN_TODO.md if present, verify which human items are now done, and continue from there. Never redo finished work. This same file is run again after each human step.

## Team
Delegate to subagents. At most 3 writers at once, each owning separate folders:
- DATA+MODEL: dataset/, training/
- BRIDGE+FIRMWARE: bridge/, esp32_firmware/
- HUD: godot_hud/
- VERIFIER (read-only, fresh context, after each stage): reruns checks, recomputes reported numbers, checks the Contract. Never edits.
Brief each with: task, files, Contract, done-when. They reply in max 10 lines and never commit. Only you commit. Fix verifier findings once; if still failing, log it in HUMAN_TODO.md and move on.

## Stages
S1 Foundation (you): folders dataset/ training/ bridge/ godot_hud/ esp32_firmware/ tests/ docs/, .gitignore, README with roles, AGENTS.md (write it from Contract + Rules below, under 60 lines, replacing any older version), docs/PLAN.md, docs/BASELINE.md, docs/AI_LOG.md, docs/AI_ERRORS.md.
BASELINE.md is frozen before any training: pretrained yolo26n with COCO ids mapped to dataset ids, same test split, mAP50, mAP50-95, per-class AP, FPS.

S2 Code, in parallel, no real data needed:
- training/split.py: Label Studio YOLO export -> 70/15/15 by capture session (filename prefix), never by single image, fixed seed, data.yaml.
- training/eval.py (test split, baseline or any weights), train.py (yolo26n.pt, imgsz 640, epochs 100, patience 20, save_period 5, resume), errors.py (30 worst cases as a contact sheet). Colab notebook if there is no local GPU.
- bridge/: camera or video -> detections -> UDP; events back -> serial. --mock-serial, --mock-detections. Survives an unplugged board.
- godot_hud/: Godot 4 lock box, timer, score, combo, fire effect. Center xywh -> top-left, scaled. Clear after 0.5 s without packets.
- esp32_firmware/: parse commands, non-blocking millis(), IDLE after 2 s silence, wiring table, servo power note.
- tests/: JSON schema, UDP round trip, mock serial, split leakage (perceptual hash), model loading (skip with reason).
- docs/CAPTURE_GUIDE.md: shot list per class, about 10% empty backgrounds, box standard, filename = session_number.
Run the mock end-to-end: fake detections -> Godot (headless if installed) -> events -> mock serial.

S3 Data gate: need 200-500 labelled images exported to dataset/raw. If absent, write the HUMAN_TODO items and skip to S5.

S4 Model: split, leakage test, BASELINE first, then train. Run training as a background task; do not stream or repeatedly read logs. Save checkpoints to persistent storage. Then eval, compare to baseline, run errors.py, group errors by cause in docs/ERROR_ANALYSIS.md. Never tune on the test set. Losing to baseline is a valid result: explain it.

S5 Delivery: repo audit (public, secrets, tests, history), docs/POSTER.md, docs/DEMO.md (run order, time budget, fallback video), docs/QA/<member>.md (8 questions and short answers about their own code, failure images, moving the camera). Numbers only from real result files; otherwise write TBD.

## Contract
Python -> Godot, UDP 127.0.0.1:5005
{"v":1,"frame":0,"ts":0.0,"detections":[{"cls":"cup","conf":0.0,"x":0.0,"y":0.0,"w":0.0,"h":0.0}]}
x,y = box center; values normalized 0-1.
Godot -> Python, UDP 127.0.0.1:5006: {"v":1,"event":"lock|hit|idle","cls":"cup"}
Python -> ESP32, serial 115200: "LOCK\n" "HIT\n" "IDLE\n"
Game logic only in Godot: lock = conf >= 0.6 and crosshair in box for 1.0 s; hit = fire while locked; score = 100 x combo.

## Rules
Tokens: search before reading; read line ranges; never open dataset images in bulk, weights, runs/, .godot/; tail long output; minimal diffs; no features not listed here; after 2 failed fixes, stop that task and record it.
Honesty: never invent metrics, images, labels or test results. A check you could not run is NOT VERIFIED.
Git: small commits, type(scope): message, after each passing task, with the current user's git identity. Scan for secrets before commit. No force push, no history rewrite. Do not create repos or change visibility.
Safety: work only inside this folder; no deleting files you did not create; ask before installing system software or flashing the board.
Logs: one AI_LOG.md row per task (date | member | files | AI did | verified by). Real AI mistakes, including ones the VERIFIER finds, go to AI_ERRORS.md (symptom | cause | fix | commit).

## Final report
In Thai, max 10 lines: done, NOT VERIFIED, what I must do next.

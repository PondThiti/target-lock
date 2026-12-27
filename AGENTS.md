# AGENTS.md

## Project
YOLO26 (Python) -> UDP -> Godot 4 sci-fi HUD -> UDP -> Python -> Serial -> ESP32.
Classes: bottle (0, COCO 39), cup (1, COCO 41), cell phone (2, COCO 67).
Board: Bare ESP32 DevKit V1; Onboard LED=GPIO2 (no external servo/buzzer).
Roles: M1=data+model (`dataset/`, `training/`), M2=bridge+firmware (`bridge/`, `esp32_firmware/`), M3=Godot+poster (`godot_hud/`, `docs/POSTER.md`).

## Layout
`dataset/` `training/` `bridge/` `godot_hud/` `esp32_firmware/` `tests/` `docs/`

## Contract (change only with owner approval, update tests in same commit)
- Python -> Godot, UDP `127.0.0.1:5005`:
  `{"v":1,"frame":0,"ts":0.0,"detections":[{"cls":"cup","conf":0.0,"x":0.0,"y":0.0,"w":0.0,"h":0.0}]}`
  `x,y` = box center; `x,y,w,h` normalized `0-1`.
- Godot -> Python, UDP `127.0.0.1:5006`:
  `{"v":1,"event":"lock|hit|idle","cls":"cup"}`
- Python -> ESP32, Serial `115200`: `"LOCK\n"`, `"HIT\n"`, `"IDLE\n"`.
- Game logic ONLY in Godot: `lock` = `conf >= 0.6` and crosshair inside box for `1.0 s`; `hit` = fire while locked; `score = 100 * combo`. Python only relays events.

## Rules
- Tokens: search before reading; read line ranges; never open dataset images in bulk, weights, `runs/`, `.godot/`; tail long output; minimal diffs; no extra features; after 2 failed fixes, stop that task and record it.
- Honesty: never invent metrics, images, labels, or test results. Any unrun hardware/GUI/model check is `NOT VERIFIED` with manual steps.
- Git: small commits `type(scope): message` after each passing task with current member's git identity. Scan for secrets before commit. No force push, no history rewrite, no creating remote repos or changing visibility.
- Safety: work only inside this repo; never delete files you did not create; ask before installing system software or flashing the board.
- Logs: append one row per task to `docs/AI_LOG.md` (`date | member | files | AI did | verified by`). Record real AI mistakes in `docs/AI_ERRORS.md` (`symptom | cause | fix | commit`).
- Handoff: end each task by rewriting `docs/STATE.md` (max 30 lines): done, next, blockers.
- Reply in Thai, concise (max 8-10 lines unless asked).

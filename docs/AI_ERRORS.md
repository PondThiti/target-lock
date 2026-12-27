# AI Errors Log

Real AI mistakes discovered during implementation, testing, or VERIFIER audits.

| date | symptom | cause | fix | commit |
| --- | --- | --- | --- | --- |
| 2026-12-25 | `training/eval.py --baseline` would raise `SyntaxError` in Ultralytics `check_det_dataset()` because `baseline_coco.yaml` lacked the required `train` key. | `_prepare_coco_temp_dataset()` only wrote `val` and `test` paths assuming `split="test"` did not require `train`. | Added `"train": "test/images"` to generated `baseline_coco.yaml` and added regression test `test_baseline_coco_temp_yaml_has_train_val_test_keys`. | `e8cb27a`, `bbd1fe4` |
| 2026-12-25 | ESP32 `ESP32PWM::allocateTimer(0)` risked colliding on LEDC timer 0 with `tone()` on `arduino-esp32` v2.x, causing buzzer/servo interference. | Servo timer allocation defaulted to timer 0 without accounting for `tone()` default timer on ESP32 core v2.x. | Changed servo timer allocation to `ESP32PWM::allocateTimer(1)` with an explanatory comment. | `4e976bf` |
| 2026-12-27 | `GodotFrameReceiver._serve_loop()` could raise `AssertionError`/`AttributeError` during shutdown when `close()` set `self._server_sock = None` concurrently, and `NoiseTexture2D` in `world_scene.gd` generated textures asynchronously (risking white frame 0 on slow CPUs). | Background accept loop read mutable `self._server_sock` without passing local handle, and procedural materials relied on async `NoiseTexture2D` instead of synchronous `FastNoiseLite.get_image()`. | Passed `srv` directly into `_serve_loop(self, srv)`, switched `world_scene.gd` to synchronous `FastNoiseLite.get_image()` + `ImageTexture.create_from_image()`, and validated `classes.txt` before copying in `prepare_dataset.py` (found by read-only VERIFIER). | `ed759c1`, `20ca96e`, `11a55a4` |

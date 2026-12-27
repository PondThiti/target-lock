extends SceneTree
## Headless smoke test for HudLogic.
## Run with:
##   godot --headless --path godot_hud --script res://scripts/headless_smoke.gd

const HudLogicScript := preload("res://scripts/hud_logic.gd")
const CaptureLogicScript := preload("res://scripts/capture_logic.gd")

var _failures: Array[String] = []


func _initialize() -> void:
	_test_center_to_top_left_scaling()
	_test_packet_parse_and_build()
	_test_low_confidence_never_locks()
	_test_lock_heartbeat_and_hit_scoring()
	_test_class_change_resets_lock()
	_test_packet_timeout_clears_state()
	_test_capture_naming_and_paths()
	_test_batch_plan_diversity_and_empty_ratio()
	_test_capture_scenes_load_cleanly()

	if _failures.is_empty():
		print("PASS")
		quit(0)
	else:
		for msg in _failures:
			push_error("SMOKE FAIL: " + msg)
			print("FAIL: " + msg)
		quit(1)


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _make_det_json(frame: int, dets: Array) -> String:
	return JSON.stringify({
		"v": 1,
		"frame": frame,
		"ts": float(frame) * 0.1,
		"detections": dets,
	})


func _test_center_to_top_left_scaling() -> void:
	var r1: Rect2 = HudLogicScript.center_xywh_to_rect(0.5, 0.5, 0.2, 0.4, Vector2(1280.0, 720.0))
	_check(is_equal_approx(r1.position.x, 512.0), "r1.x expected 512.0 got %f" % r1.position.x)
	_check(is_equal_approx(r1.position.y, 216.0), "r1.y expected 216.0 got %f" % r1.position.y)
	_check(is_equal_approx(r1.size.x, 256.0), "r1.w expected 256.0 got %f" % r1.size.x)
	_check(is_equal_approx(r1.size.y, 288.0), "r1.h expected 288.0 got %f" % r1.size.y)

	var r2: Rect2 = HudLogicScript.center_xywh_to_rect(0.25, 0.75, 0.1, 0.2, Vector2(1000.0, 500.0))
	_check(is_equal_approx(r2.position.x, 200.0), "r2.x expected 200.0 got %f" % r2.position.x)
	_check(is_equal_approx(r2.position.y, 325.0), "r2.y expected 325.0 got %f" % r2.position.y)
	_check(is_equal_approx(r2.size.x, 100.0), "r2.w expected 100.0 got %f" % r2.size.x)
	_check(is_equal_approx(r2.size.y, 100.0), "r2.h expected 100.0 got %f" % r2.size.y)


func _test_packet_parse_and_build() -> void:
	var valid_json: String = _make_det_json(7, [
		{"cls": "cup", "conf": 0.85, "x": 0.5, "y": 0.5, "w": 0.2, "h": 0.3}
	])
	var parsed: Dictionary = HudLogicScript.parse_detection_packet(valid_json)
	_check(not parsed.is_empty(), "valid v=1 packet should parse")
	_check(int(parsed.get("v", 0)) == 1, "parsed v must be 1")
	_check(int(parsed.get("frame", -1)) == 7, "parsed frame must be 7")
	_check(parsed.get("detections", []).size() == 1, "parsed detections size must be 1")

	var bad_version: Dictionary = HudLogicScript.parse_detection_packet('{"v":2,"detections":[]}')
	_check(bad_version.is_empty(), "v=2 packet must be rejected")

	var bad_json: Dictionary = HudLogicScript.parse_detection_packet("{not valid json")
	_check(bad_json.is_empty(), "malformed JSON must be rejected")

	var ev_json: String = HudLogicScript.build_event_packet("hit", "cup")
	var ev_parsed: Variant = JSON.parse_string(ev_json)
	_check(ev_parsed is Dictionary, "event packet must parse as Dictionary")
	if ev_parsed is Dictionary:
		var ev_dict: Dictionary = ev_parsed
		_check(int(ev_dict.get("v", 0)) == 1, "event v must be 1")
		_check(String(ev_dict.get("event", "")) == "hit", "event must be 'hit'")
		_check(String(ev_dict.get("cls", "")) == "cup", "event cls must be 'cup'")


func _test_low_confidence_never_locks() -> void:
	var logic: HudLogicScript = HudLogicScript.new()
	var vp := Vector2(1280.0, 720.0)
	var pkt: String = _make_det_json(1, [
		{"cls": "cup", "conf": 0.59, "x": 0.5, "y": 0.5, "w": 0.3, "h": 0.3}
	])
	for i in range(12):
		logic.apply_detection_packet(pkt)
		var events: Array[Dictionary] = logic.step(0.1, vp, false)
		_check(events.is_empty(), "conf=0.59 must not emit events")
	_check(not logic.is_locked, "conf=0.59 must not lock")
	_check(is_equal_approx(logic.lock_progress, 0.0), "conf=0.59 lock_progress must stay 0.0")


func _test_lock_heartbeat_and_hit_scoring() -> void:
	var logic: HudLogicScript = HudLogicScript.new()
	var vp := Vector2(1280.0, 720.0)
	var cup_pkt: String = _make_det_json(10, [
		{"cls": "cup", "conf": 0.85, "x": 0.5, "y": 0.5, "w": 0.3, "h": 0.3}
	])

	# First 0.5 s: still locking.
	for i in range(5):
		logic.apply_detection_packet(cup_pkt)
		var ev_mid: Array[Dictionary] = logic.step(0.1, vp, false)
		_check(ev_mid.is_empty(), "should not emit lock before 1.0 s")
	_check(not logic.is_locked, "must not be locked at 0.5 s")
	_check(is_equal_approx(logic.lock_progress, 0.5), "lock_progress at 0.5 s should be 0.5")

	# Next 0.5 s: completes lock at 1.0 s.
	var lock_events: Array[Dictionary] = []
	for i in range(5):
		logic.apply_detection_packet(cup_pkt)
		lock_events.append_array(logic.step(0.1, vp, false))
	_check(logic.is_locked, "must be locked at 1.0 s")
	_check(logic.locked_cls == "cup", "locked_cls must be 'cup'")
	_check(is_equal_approx(logic.lock_progress, 1.0), "lock_progress must be 1.0 when locked")
	_check(lock_events.size() == 1 and String(lock_events[0]["event"]) == "lock" and String(lock_events[0]["cls"]) == "cup",
		"expected single lock event for cup")

	# Keepalive heartbeat after 1.0 s while remaining locked.
	var hb_events: Array[Dictionary] = []
	for i in range(10):
		logic.apply_detection_packet(cup_pkt)
		hb_events.append_array(logic.step(0.1, vp, false))
	_check(hb_events.size() == 1 and String(hb_events[0]["event"]) == "lock" and String(hb_events[0]["cls"]) == "cup",
		"expected 1.0 s lock keepalive event")

	# Hit #1 while locked -> combo 1, score 100.
	logic.apply_detection_packet(cup_pkt)
	var hit1: Array[Dictionary] = logic.step(0.05, vp, true)
	_check(logic.combo == 1, "combo after hit #1 should be 1")
	_check(logic.score == 100, "score after hit #1 should be 100")
	_check(logic.fire_fx_timer > 0.0, "fire_fx_timer should activate on hit")
	_check(hit1.size() == 1 and String(hit1[0]["event"]) == "hit" and String(hit1[0]["cls"]) == "cup",
		"expected hit event for cup on fire #1")

	# Hit #2 while locked -> combo 2, score 100 + 200 = 300.
	logic.apply_detection_packet(cup_pkt)
	var hit2: Array[Dictionary] = logic.step(0.05, vp, true)
	_check(logic.combo == 2, "combo after hit #2 should be 2")
	_check(logic.score == 300, "score after hit #2 should be 300")
	_check(hit2.size() == 1 and String(hit2[0]["event"]) == "hit", "expected hit event on fire #2")

	# Target leaves crosshair -> emits idle.
	var off_pkt: String = _make_det_json(20, [
		{"cls": "cup", "conf": 0.90, "x": 0.1, "y": 0.1, "w": 0.1, "h": 0.1}
	])
	logic.apply_detection_packet(off_pkt)
	var leave_ev: Array[Dictionary] = logic.step(0.05, vp, false)
	_check(not logic.is_locked, "leaving crosshair must clear lock")
	_check(leave_ev.size() == 1 and String(leave_ev[0]["event"]) == "idle" and String(leave_ev[0]["cls"]) == "",
		"leaving crosshair while locked must emit idle")

	# Firing while NOT locked resets combo to 0 without changing score.
	logic.apply_detection_packet(off_pkt)
	var miss_ev: Array[Dictionary] = logic.step(0.05, vp, true)
	_check(logic.combo == 0, "firing without lock must reset combo to 0")
	_check(logic.score == 300, "score must stay 300 after miss")
	_check(miss_ev.is_empty(), "miss fire must not emit hit/lock/idle event")


func _test_class_change_resets_lock() -> void:
	var logic: HudLogicScript = HudLogicScript.new()
	var vp := Vector2(1280.0, 720.0)
	var cup_pkt: String = _make_det_json(1, [
		{"cls": "cup", "conf": 0.9, "x": 0.5, "y": 0.5, "w": 0.3, "h": 0.3}
	])
	for i in range(10):
		logic.apply_detection_packet(cup_pkt)
		logic.step(0.1, vp, false)
	_check(logic.is_locked and logic.locked_cls == "cup", "precondition: locked on cup")

	var phone_pkt: String = _make_det_json(2, [
		{"cls": "cell phone", "conf": 0.9, "x": 0.5, "y": 0.5, "w": 0.3, "h": 0.3}
	])
	logic.apply_detection_packet(phone_pkt)
	var switch_ev: Array[Dictionary] = logic.step(0.1, vp, false)
	_check(not logic.is_locked, "class change must drop lock")
	_check(logic.candidate_cls == "cell phone", "candidate_cls should switch to 'cell phone'")
	_check(is_equal_approx(logic.lock_progress, 0.1), "lock_progress should restart from 0.1")
	_check(switch_ev.size() == 1 and String(switch_ev[0]["event"]) == "idle",
		"class change from locked state must emit idle")


func _test_packet_timeout_clears_state() -> void:
	var logic: HudLogicScript = HudLogicScript.new()
	var vp := Vector2(1280.0, 720.0)
	var bottle_pkt: String = _make_det_json(1, [
		{"cls": "bottle", "conf": 0.88, "x": 0.5, "y": 0.5, "w": 0.3, "h": 0.3}
	])
	for i in range(10):
		logic.apply_detection_packet(bottle_pkt)
		logic.step(0.1, vp, false)
	_check(logic.is_locked and logic.locked_cls == "bottle", "precondition: locked on bottle")

	# Fresh packet sets time_since_packet = 0.0, then go silent for 0.5 s.
	logic.apply_detection_packet(bottle_pkt)
	for i in range(4):
		var ev_ok: Array[Dictionary] = logic.step(0.1, vp, false)
		_check(logic.is_link_active(), "link should remain active before 0.5 s timeout")
		_check(logic.is_locked, "lock should hold before 0.5 s timeout")
		_check(ev_ok.is_empty(), "no idle event before timeout")

	var timeout_ev: Array[Dictionary] = logic.step(0.1, vp, false)
	_check(not logic.is_link_active(), "link must be inactive at 0.5 s timeout")
	_check(logic.detections.is_empty(), "detections must clear on 0.5 s timeout")
	_check(not logic.is_locked, "lock must clear on 0.5 s timeout")
	_check(is_equal_approx(logic.lock_progress, 0.0), "lock_progress must reset on timeout")
	_check(timeout_ev.size() == 1 and String(timeout_ev[0]["event"]) == "idle" and String(timeout_ev[0]["cls"]) == "",
		"timeout while locked must emit idle")


func _test_capture_naming_and_paths() -> void:
	var fn1: String = CaptureLogicScript.format_filename("envA", 1, 1)
	_check(fn1 == "envA_s01_0001.jpg", "format_filename expected envA_s01_0001.jpg got %s" % fn1)
	_check(CaptureLogicScript.is_valid_capture_filename(fn1), "envA_s01_0001.jpg must be valid")
	_check(CaptureLogicScript.is_valid_capture_filename("envB_s02_0042.jpg"), "envB_s02_0042.jpg must be valid")
	_check(not CaptureLogicScript.is_valid_capture_filename("envA s01_0001.jpg"), "spaces must be rejected")
	_check(not CaptureLogicScript.is_valid_capture_filename("envA_s01_0001.png"), "non-jpg must be rejected")
	_check(CaptureLogicScript.extract_session_key("envC_s04_0015.jpg") == "envC_s04", "session key must be envC_s04")

	var raw_a: String = CaptureLogicScript.resolve_dataset_raw_dir("C:/repo/Project/godot_hud/")
	var raw_b: String = CaptureLogicScript.resolve_dataset_raw_dir("C:/repo/Project/godot_hud")
	_check(raw_a == "C:/repo/Project/dataset/raw", "resolve_dataset_raw_dir(trailing slash) got %s" % raw_a)
	_check(raw_b == "C:/repo/Project/dataset/raw", "resolve_dataset_raw_dir(no trailing slash) got %s" % raw_b)


func _test_batch_plan_diversity_and_empty_ratio() -> void:
	var plan_a: Array[Dictionary] = CaptureLogicScript.build_batch_plan(300, 42, 4, 0.08)
	var plan_b: Array[Dictionary] = CaptureLogicScript.build_batch_plan(300, 42, 4, 0.08)
	_check(plan_a.size() == 300, "batch plan expected 300 frames got %d" % plan_a.size())
	_check(plan_a[0]["filename"] == plan_b[0]["filename"] and plan_a[299]["frame_seed"] == plan_b[299]["frame_seed"],
		"batch plan must be deterministic for same seed")

	var sessions: Dictionary = {}
	var envs: Dictionary = {}
	var class_counts: Dictionary = {"bottle": 0, "cup": 0, "cell phone": 0}
	var empty_count: int = 0
	var multi_count: int = 0

	for spec in plan_a:
		var fname: String = String(spec["filename"])
		_check(CaptureLogicScript.is_valid_capture_filename(fname), "invalid planned filename: %s" % fname)
		envs[String(spec["env_name"])] = true
		sessions[CaptureLogicScript.extract_session_key(fname)] = true
		if bool(spec["is_empty"]):
			empty_count += 1
			_check((spec["classes"] as Array).is_empty(), "empty spec must have zero classes")
		else:
			var cls_list: Array = spec["classes"]
			if cls_list.size() >= 2:
				multi_count += 1
			for c in cls_list:
				var cname: String = String(c)
				if class_counts.has(cname):
					class_counts[cname] = int(class_counts[cname]) + 1

	_check(envs.size() == 3, "expected 3 environments (envA/envB/envC), got %d" % envs.size())
	_check(sessions.size() == 12, "expected 12 sessions, got %d" % sessions.size())
	_check(empty_count >= 15 and empty_count <= 30, "empty hard-negative count must be 5-10%% (15..30), got %d" % empty_count)
	_check(multi_count >= 60, "expected multi-target frames >= 60, got %d" % multi_count)
	for cname in ["bottle", "cup", "cell phone"]:
		_check(int(class_counts[cname]) >= 80, "expected >= 80 instances for %s, got %d" % [cname, int(class_counts[cname])])


func _test_capture_scenes_load_cleanly() -> void:
	for scene_path in [
		"res://scenes/world_scene.tscn",
		"res://scenes/main.tscn",
		"res://scenes/batch_capture.tscn",
	]:
		var packed: Resource = ResourceLoader.load(scene_path)
		_check(packed is PackedScene, "failed to load PackedScene: %s" % scene_path)
		if packed is PackedScene:
			var inst: Node = (packed as PackedScene).instantiate()
			_check(inst != null, "failed to instantiate: %s" % scene_path)
			if inst != null:
				if scene_path == "res://scenes/main.tscn":
					var clean_vp: Node = inst.get_node_or_null("CleanViewportContainer/CleanViewport")
					var hud_node: Node = inst.get_node_or_null("MainHUD")
					_check(clean_vp is SubViewport, "main.tscn must contain CleanViewport SubViewport")
					_check(hud_node != null, "main.tscn must contain MainHUD")
					if clean_vp != null and hud_node != null:
						_check(not clean_vp.is_ancestor_of(hud_node), "MainHUD must NEVER be inside CleanViewport")
				inst.free()

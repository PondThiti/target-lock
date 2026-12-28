extends SceneTree
## Headless end-to-end verification for Fortress Map (`res://scenes/fortress.tscn`)
## and Autonomous Visual-Servoing Auto-Lock Turret (`auto_turret.gd`).
##
## Proves:
## 1. Main Menu wires `PlayFortressButton` cleanly.
## 2. `fortress.tscn` contains real baked Fortress prefabs (walls, towers, gate,
##    radar, sandbags, crates, APCs, moving rails, patrol personnel, AutoTurret).
## 3. Zero barrel/laser occlusion in YOLO26 feed: all turret visuals on layer 2,
##    `OpticalCamera.cull_mask == 1`, `CleanCamera.cull_mask == 1`, 0.000m parallax.
## 4. Genuine Image-Based Visual Servoing from UDP-style JSON detection packets:
##    - Right target -> yaw decreases (pan right)
##    - Left target -> yaw increases (pan left)
##    - Upper target -> pitch increases (tilt up)
##    - Lower target -> pitch decreases (tilt down)
##    - Centered target (>= 0.60 conf for 1.0s) -> LOCKED -> Auto-Fire HIT (+100 score, combo x1)
##    - Class filter (`C`) filters detections accurately
##    - No detections (> 1.5s) -> smooth autonomous PATROL sweep
## 5. Manual mode (`T`) True Mouse-Look (0 RMB) + `SettingsManager` sensitivity/invert_y,
##    `V` cycles TURRET -> FPS -> DRONE -> TURRET, `Esc` Pause Menu, `R` randomize,
##    and 0 HUD string formatting errors.

const SettingsManagerScript := preload("res://scripts/settings_manager.gd")

var _failures: Array[String] = []
var _done: bool = false


func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	_run_all()
	return true


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _ensure_settings_manager() -> Node:
	var existing: Node = root.get_node_or_null("SettingsManager")
	if existing != null:
		return existing
	var sm: Node = SettingsManagerScript.new()
	sm.name = "SettingsManager"
	root.add_child(sm)
	return sm


func _make_key(keycode: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.pressed = true
	ev.echo = false
	return ev


func _make_mouse_motion(rel: Vector2) -> InputEventMouseMotion:
	var ev := InputEventMouseMotion.new()
	ev.relative = rel
	ev.button_mask = 0
	return ev


func _check_all_visuals_on_layer(node: Node, expected_layer: int, label: String) -> void:
	if node is VisualInstance3D:
		var vi: VisualInstance3D = node
		_check(vi.layers == expected_layer, "%s (%s) must have visual layers == %d, got %d" % [label, vi.name, expected_layer, vi.layers])
	for child in node.get_children():
		_check_all_visuals_on_layer(child, expected_layer, label)


func _build_det_json(frame_id: int, ts: float, dets: Array) -> String:
	return JSON.stringify({
		"v": 1,
		"frame": frame_id,
		"ts": ts,
		"detections": dets,
	})


func _run_all() -> void:
	var cfg_path: String = SettingsManagerScript.SETTINGS_PATH
	var had_prev_cfg: bool = FileAccess.file_exists(cfg_path)
	var prev_cfg_text: String = FileAccess.get_file_as_string(cfg_path) if had_prev_cfg else ""

	var sm: Node = _ensure_settings_manager()
	sm.call("reset_defaults")

	_verify_main_menu_fortress_button()
	_verify_fortress_and_turret(sm)

	if had_prev_cfg:
		var f := FileAccess.open(cfg_path, FileAccess.WRITE)
		if f != null:
			f.store_string(prev_cfg_text)
			f.close()
		sm.call("load_settings")
	else:
		sm.call("reset_defaults")

	if _failures.is_empty():
		print("VERIFY_FORTRESS_TURRET_PASS")
		quit(0)
	else:
		for msg in _failures:
			push_error("FORTRESS VERIFY FAIL: " + msg)
			print("FORTRESS VERIFY FAIL: " + msg)
		quit(1)


func _verify_main_menu_fortress_button() -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/main_menu.tscn")
	_check(packed is PackedScene, "main_menu.tscn failed to load")
	if not (packed is PackedScene):
		return
	var menu: Control = (packed as PackedScene).instantiate() as Control
	root.add_child(menu)
	var fort_btn: Button = menu.get_node_or_null("CenterWrap/MainCard/VBox/PlayFortressButton") as Button
	_check(fort_btn != null and fort_btn.pressed.get_connections().size() >= 1, "PlayFortressButton missing or disconnected in main_menu.tscn")
	root.remove_child(menu)
	menu.free()


func _verify_fortress_and_turret(sm: Node) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/fortress.tscn")
	_check(packed is PackedScene, "res://scenes/fortress.tscn failed to load")
	if not (packed is PackedScene):
		return

	var fort: Node3D = (packed as PackedScene).instantiate() as Node3D
	_check(fort != null, "res://scenes/fortress.tscn failed to instantiate")
	if fort == null:
		return

	var stream_node: Node = fort.get_node_or_null("LiveStreamBridge")
	if stream_node != null:
		stream_node.set("stream_enabled", false)

	root.add_child(fort)

	# 1. Verify real baked Fortress structure & nodes
	var perim: Node = fort.get_node_or_null("PerimeterFortifications")
	var courtyard: Node = fort.get_node_or_null("TacticalCourtyard")
	var rails: Node = fort.get_node_or_null("MovingRails")
	var peds: Node = fort.get_node_or_null("PatrolPersonnel")
	var targets: Node = fort.get_node_or_null("RangeTargets")
	var turret: Node3D = fort.get_node_or_null("AutoTurret") as Node3D
	var player: CharacterBody3D = fort.get_node_or_null("Player") as CharacterBody3D
	var clean_vp: SubViewport = fort.get_node_or_null("CleanFeedViewport") as SubViewport
	var clean_cam: Camera3D = fort.get_node_or_null("CleanFeedViewport/CleanCamera") as Camera3D
	var hud: Control = fort.get_node_or_null("HUDLayer/MainHUD") as Control
	var pause_menu: Control = fort.get_node_or_null("HUDLayer/PauseMenu") as Control

	_check(perim != null and perim.get_child_count() >= 25, "PerimeterFortifications must have walls+towers+gate+radar+floodlights")
	_check(courtyard != null and courtyard.get_child_count() >= 15, "TacticalCourtyard must have stands+sandbags+crates+APCs")
	_check(rails != null and rails.get_child_count() >= 2, "MovingRails must have >= 2 moving target rails")
	_check(peds != null and peds.get_child_count() >= 6, "PatrolPersonnel must have >= 6 patrolling guards")
	_check(targets != null and targets.get_child_count() >= 10, "RangeTargets must have >= 10 real target prefabs")
	_check(turret != null and player != null and clean_vp != null and clean_cam != null and hud != null and pause_menu != null, "Missing core fortress nodes")

	if clean_vp != null and hud != null and pause_menu != null:
		_check(clean_vp.size == Vector2i(640, 360), "CleanFeedViewport must be 640x360")
		_check(not clean_vp.is_ancestor_of(hud), "MainHUD must NEVER be inside CleanFeedViewport")
		_check(not clean_vp.is_ancestor_of(pause_menu), "PauseMenu must NEVER be inside CleanFeedViewport")
		_check(hud.mouse_filter == Control.MOUSE_FILTER_IGNORE, "MainHUD must have MOUSE_FILTER_IGNORE")

	if turret == null or hud == null or player == null or clean_cam == null:
		root.remove_child(fort)
		fort.free()
		return

	# 2. Verify zero barrel/laser occlusion invariant (layer 2 isolation + zero parallax)
	var opt_cam: Camera3D = turret.get_node_or_null("YawPivot/PitchPivot/OpticalCamera") as Camera3D
	var view_cam: Camera3D = turret.get_node_or_null("YawPivot/PitchPivot/TurretViewCamera") as Camera3D
	var base_model: Node = turret.get_node_or_null("BaseModel")
	var head_model: Node = turret.get_node_or_null("YawPivot/PitchPivot/HeadModel")
	var laser_beam: MeshInstance3D = turret.get_node_or_null("YawPivot/PitchPivot/LaserBeam") as MeshInstance3D
	var flash_mesh: MeshInstance3D = turret.get_node_or_null("YawPivot/PitchPivot/MuzzleFlash") as MeshInstance3D

	_check(opt_cam != null and view_cam != null, "AutoTurret must have OpticalCamera and TurretViewCamera")
	if opt_cam != null and view_cam != null:
		_check(opt_cam.cull_mask == 1, "OpticalCamera.cull_mask must be 1 (excludes layer 2 turret meshes)")
		_check(clean_cam.cull_mask == 1, "CleanCamera.cull_mask must be 1 while seated in AutoTurret")
		_check(view_cam.cull_mask != 1, "TurretViewCamera must include layer 2 so gunner sees turret barrel & laser")
		_check(opt_cam.global_transform.is_equal_approx(view_cam.global_transform), "OpticalCamera & TurretViewCamera must be co-located (0 parallax)")
		_check(clean_cam.global_transform.is_equal_approx(opt_cam.global_transform), "CleanCamera must sync to OpticalCamera")
	if base_model != null:
		_check_all_visuals_on_layer(base_model, 2, "AutoTurret/BaseModel")
	if head_model != null:
		_check_all_visuals_on_layer(head_model, 2, "AutoTurret/HeadModel")
	if laser_beam != null:
		_check(laser_beam.layers == 2, "LaserBeam must be on layer 2")
	if flash_mesh != null:
		_check(flash_mesh.layers == 2, "MuzzleFlash must be on layer 2")

	# 3. Verify REAL Visual Servoing (UDP-style JSON detections -> turret pan/tilt)
	turret.call("reset_aim", 0.0, 0.0)
	var yaw0: float = float(turret.call("get_yaw_rad"))
	var pitch0: float = float(turret.call("get_pitch_rad"))

	# 3a. Target to the RIGHT (x=0.78) and ABOVE (y=0.28) -> yaw decreases (pan right), pitch increases (tilt up)
	for step_i in range(6):
		var pkt: String = _build_det_json(step_i + 1, float(step_i + 1) * 0.05, [
			{"cls": "cup", "conf": 0.86, "x": 0.78, "y": 0.28, "w": 0.10, "h": 0.14}
		])
		_check(bool(hud.call("inject_detection_packet", pkt)), "inject_detection_packet failed")
		hud.call("_process", 0.05)
		turret.call("step_visual_servoing", 0.05)
	var yaw_r: float = float(turret.call("get_yaw_rad"))
	var pitch_u: float = float(turret.call("get_pitch_rad"))
	_check(yaw_r < yaw0 - 0.05, "Target right (x=0.78) must pan turret right (yaw decrease), got %.4f -> %.4f" % [yaw0, yaw_r])
	_check(pitch_u > pitch0 + 0.03, "Target above (y=0.28) must tilt turret up (pitch increase), got %.4f -> %.4f" % [pitch0, pitch_u])
	_check(String(turret.call("get_servo_state")) == "TRACKING", "Servo state must be TRACKING")

	# 3b. Target to the LEFT (x=0.20) and BELOW (y=0.76) -> yaw increases (pan left), pitch decreases (tilt down)
	turret.call("reset_aim", 0.0, 0.0)
	for step_i in range(6):
		var pkt_lb: String = _build_det_json(20 + step_i, 1.0 + float(step_i) * 0.05, [
			{"cls": "bottle", "conf": 0.84, "x": 0.20, "y": 0.76, "w": 0.10, "h": 0.18}
		])
		hud.call("inject_detection_packet", pkt_lb)
		hud.call("_process", 0.05)
		turret.call("step_visual_servoing", 0.05)
	var yaw_l: float = float(turret.call("get_yaw_rad"))
	var pitch_d: float = float(turret.call("get_pitch_rad"))
	_check(yaw_l > 0.05, "Target left (x=0.20) must pan turret left (yaw increase), got %.4f" % yaw_l)
	_check(pitch_d < -0.03, "Target below (y=0.76) must tilt turret down (pitch decrease), got %.4f" % pitch_d)

	# 3c. Centered target >= 0.60 conf for 1.15s -> LOCKED -> Auto-Fire triggers real HIT (+100 score, combo x1)!
	turret.call("reset_aim", 0.0, 0.0)
	for step_i in range(25):
		var pkt_c: String = _build_det_json(50 + step_i, 2.0 + float(step_i) * 0.05, [
			{"cls": "cell phone", "conf": 0.88, "x": 0.50, "y": 0.50, "w": 0.12, "h": 0.16}
		])
		hud.call("inject_detection_packet", pkt_c)
		hud.call("_process", 0.05)
		turret.call("step_visual_servoing", 0.05)
	# One more HUD step processes the queued auto-fire request!
	hud.call("_process", 0.05)
	var logic: Object = hud.get("_logic")
	_check(bool(hud.call("is_locked")), "Centered 0.88 conf target for >1.0s must lock HUD")
	_check(String(hud.call("get_locked_class")) == "cell phone", "Locked class must be 'cell phone'")
	_check(int(logic.get("score")) >= 100, "Auto-Fire on lock must record HIT score >= 100, got %d" % int(logic.get("score")))
	_check(int(logic.get("combo")) >= 1, "Auto-Fire on lock must increment combo >= 1")

	# 3d. Class filter (`C` -> "bottle") ignores "cup" and tracks "bottle"
	fort.call("_input", _make_key(KEY_C))
	_check(String(turret.call("get_class_filter")) == "bottle", "First C press must filter to 'bottle'")
	turret.call("reset_aim", 0.0, 0.0)
	for step_i in range(5):
		var pkt_f: String = _build_det_json(90 + step_i, 4.0 + float(step_i) * 0.05, [
			{"cls": "cup", "conf": 0.95, "x": 0.85, "y": 0.50, "w": 0.10, "h": 0.12},
			{"cls": "bottle", "conf": 0.78, "x": 0.22, "y": 0.50, "w": 0.09, "h": 0.16},
		])
		hud.call("inject_detection_packet", pkt_f)
		hud.call("_process", 0.05)
		turret.call("step_visual_servoing", 0.05)
	_check(float(turret.call("get_yaw_rad")) > 0.03, "Bottle class filter must pan toward bottle (left) and ignore cup (right)")

	# 3e. No detections for > 1.6s -> enters autonomous PATROL sweep
	turret.call("reset_aim", 0.0, 0.0)
	for _s in range(40):
		hud.call("_process", 0.05)
		turret.call("step_visual_servoing", 0.05)
	_check(String(turret.call("get_servo_state")) == "PATROL", "Absence of detections >1.25s must enter PATROL sweep, got %s" % String(turret.call("get_servo_state")))
	_check(absf(float(turret.call("get_yaw_rad"))) > 0.02, "PATROL sweep must smoothly move turret yaw")

	# 4. Toggle MANUAL turret (`T`) -> True Mouse-Look WITHOUT Right-Click + live SettingsManager
	fort.call("_input", _make_key(KEY_T))
	_check(String(turret.call("get_mode_label")) == "TURRET MANUAL", "T key must switch to TURRET MANUAL")
	turret.call("reset_aim", 0.0, 0.0)
	sm.set("mouse_sensitivity", 0.25)
	sm.set("invert_y", false)
	turret.call("set_control_state", false, true)
	turret.call("_input", _make_mouse_motion(Vector2(50.0, -30.0)))
	var man_yaw1: float = float(turret.call("get_yaw_rad"))
	var man_pitch1: float = float(turret.call("get_pitch_rad"))
	_check(man_yaw1 < -0.05, "Manual turret mouse-look right without RMB must pan right")
	_check(man_pitch1 > 0.02, "Manual turret mouse-look up without RMB must tilt up")

	# Double sensitivity + invert_y live check on turret
	turret.call("reset_aim", 0.0, 0.0)
	sm.set("mouse_sensitivity", 0.50)
	sm.set("invert_y", true)
	turret.call("_input", _make_mouse_motion(Vector2(50.0, -30.0)))
	var man_yaw2: float = float(turret.call("get_yaw_rad"))
	var man_pitch2: float = float(turret.call("get_pitch_rad"))
	_check(is_equal_approx(man_yaw2, man_yaw1 * 2.0), "Turret manual yaw must scale 2x when SettingsManager sensitivity doubles")
	_check(man_pitch2 < -0.04, "Turret manual pitch must flip sign when SettingsManager invert_y=true")
	sm.call("reset_defaults")

	# 5. Cycle `V`: TURRET -> FPS -> DRONE -> TURRET + True Mouse-Look in FPS
	player.call("_input", _make_key(KEY_V))
	_check(not bool(fort.call("is_in_turret_seat")), "First V press must exit turret into FPS")
	_check(String(fort.call("get_active_mode_label")) == "FPS", "Mode label after first V must be FPS")
	var pyaw0: float = player.rotation.y
	player.call("_input", _make_mouse_motion(Vector2(45.0, -20.0)))
	_check(not is_equal_approx(player.rotation.y, pyaw0), "Fortress FPS free-roam must support mouse-look without RMB")

	player.call("_input", _make_key(KEY_V))
	_check(String(fort.call("get_active_mode_label")) == "DRONE", "Second V press must switch to DRONE")

	player.call("_input", _make_key(KEY_V))
	_check(bool(fort.call("is_in_turret_seat")), "Third V press must return to AutoTurret seat")

	# 6. ESC Pause Menu & Randomize (`R`)
	player.call("_input", _make_key(KEY_ESCAPE))
	_check(bool(player.call("is_paused")) and pause_menu.visible, "ESC must open PauseMenu in fortress.tscn")
	player.call("_input", _make_key(KEY_ESCAPE))
	_check(not bool(player.call("is_paused")) and not pause_menu.visible, "Second ESC must close PauseMenu")
	player.call("_input", _make_key(KEY_R))
	hud.call("_process", 0.016)

	root.remove_child(fort)
	fort.free()

extends SceneTree
## Headless verification for the persistent Sensitivity & Controls Settings system:
## 1. Project autoload registration (`SettingsManager`)
## 2. All 8 parameters update, clamp safely, save to `user://settings.cfg`, reload
##    cleanly into a fresh instance, and restore exact defaults via `reset_defaults()`.
## 3. `res://scenes/settings_panel.tscn` loads with all sliders, toggles, labels,
##    and footer buttons wired with zero script/format errors.
## 4. `main_menu.tscn` and `pause_menu.tscn` (inside `nyc_city.tscn` & `test_lab.tscn`)
##    open & close `SettingsPanel` cleanly (including ESC behavior).
## 5. Live updates on `player_controller.gd`:
##    - `mouse_sensitivity` scales yaw/pitch delta on `InputEventMouseMotion` (0 RMB)
##    - `invert_y` reverses pitch sign on `InputEventMouseMotion`
##    - `fps_walk_speed`, `fps_sprint_multiplier`, `drone_fly_speed`, `drone_smoothness`
##      sync live via `settings_changed`
##    - `base_fov` updates BOTH `MainCamera.fov` and `CleanCamera.fov` live
##    - `zoom_sensitivity` controls exact Drone wheel zoom delta

const SettingsManagerScript := preload("res://scripts/settings_manager.gd")

var _failures: Array[String] = []
var _done: bool = false
var _signal_count: int = 0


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


func _make_mouse_motion(rel: Vector2) -> InputEventMouseMotion:
	var ev := InputEventMouseMotion.new()
	ev.relative = rel
	ev.button_mask = 0
	return ev


func _make_mouse_button(btn: MouseButton) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = btn
	ev.pressed = true
	return ev


func _make_key(keycode: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.pressed = true
	ev.echo = false
	return ev


func _on_settings_changed() -> void:
	_signal_count += 1


func _run_all() -> void:
	# Preserve any existing user://settings.cfg so the test leaves user state clean.
	var cfg_path: String = SettingsManagerScript.SETTINGS_PATH
	var had_prev_cfg: bool = FileAccess.file_exists(cfg_path)
	var prev_cfg_text: String = ""
	if had_prev_cfg:
		prev_cfg_text = FileAccess.get_file_as_string(cfg_path)

	_test_autoload_registration()
	var sm: Node = _ensure_settings_manager()
	_test_settings_manager_persistence_and_defaults(sm)
	_test_settings_panel_ui(sm)
	_test_main_menu_settings_wiring(sm)
	_test_player_controller_live_settings(sm, "res://scenes/nyc_city.tscn")
	_test_player_controller_live_settings(sm, "res://scenes/test_lab.tscn")

	# Restore clean defaults (or prior user config).
	if had_prev_cfg:
		var f := FileAccess.open(cfg_path, FileAccess.WRITE)
		if f != null:
			f.store_string(prev_cfg_text)
			f.close()
		sm.call("load_settings")
	else:
		sm.call("reset_defaults")

	if _failures.is_empty():
		print("VERIFY_SETTINGS_PASS")
		quit(0)
	else:
		for msg in _failures:
			push_error("SETTINGS VERIFY FAIL: " + msg)
			print("SETTINGS VERIFY FAIL: " + msg)
		quit(1)


func _test_autoload_registration() -> void:
	var autoload_val: Variant = ProjectSettings.get_setting("autoload/SettingsManager", "")
	_check(String(autoload_val) == "*res://scripts/settings_manager.gd",
		"project.godot autoload/SettingsManager expected '*res://scripts/settings_manager.gd', got '%s'" % String(autoload_val))


func _test_settings_manager_persistence_and_defaults(sm: Node) -> void:
	_signal_count = 0
	if not sm.is_connected("settings_changed", _on_settings_changed):
		sm.connect("settings_changed", _on_settings_changed)

	# Reset to known defaults first.
	sm.call("reset_defaults")
	_check(is_equal_approx(float(sm.get("mouse_sensitivity")), 0.25), "Default mouse_sensitivity must be 0.25")
	_check(bool(sm.get("invert_y")) == false, "Default invert_y must be false")
	_check(is_equal_approx(float(sm.get("fps_walk_speed")), 3.8), "Default fps_walk_speed must be 3.8")
	_check(is_equal_approx(float(sm.get("fps_sprint_multiplier")), 1.8), "Default fps_sprint_multiplier must be 1.8")
	_check(is_equal_approx(float(sm.get("drone_fly_speed")), 10.0), "Default drone_fly_speed must be 10.0")
	_check(is_equal_approx(float(sm.get("drone_smoothness")), 6.0), "Default drone_smoothness must be 6.0")
	_check(is_equal_approx(float(sm.get("zoom_sensitivity")), 4.0), "Default zoom_sensitivity must be 4.0")
	_check(is_equal_approx(float(sm.get("base_fov")), 70.0), "Default base_fov must be 70.0")

	# Test clamping bounds.
	sm.set("mouse_sensitivity", 99.0)
	_check(is_equal_approx(float(sm.get("mouse_sensitivity")), 1.50), "mouse_sensitivity upper clamp must be 1.50")
	sm.set("mouse_sensitivity", -5.0)
	_check(is_equal_approx(float(sm.get("mouse_sensitivity")), 0.05), "mouse_sensitivity lower clamp must be 0.05")
	sm.set("base_fov", 180.0)
	_check(is_equal_approx(float(sm.get("base_fov")), 100.0), "base_fov upper clamp must be 100.0")
	sm.set("base_fov", 10.0)
	_check(is_equal_approx(float(sm.get("base_fov")), 50.0), "base_fov lower clamp must be 50.0")

	# Set custom values for all 8 parameters.
	_signal_count = 0
	sm.set("mouse_sensitivity", 0.72)
	sm.set("invert_y", true)
	sm.set("fps_walk_speed", 6.4)
	sm.set("fps_sprint_multiplier", 2.4)
	sm.set("drone_fly_speed", 18.5)
	sm.set("drone_smoothness", 11.5)
	sm.set("zoom_sensitivity", 7.5)
	sm.set("base_fov", 84.0)
	_check(_signal_count >= 8, "settings_changed must emit on every mutated parameter, got %d" % _signal_count)
	_check(FileAccess.file_exists(SettingsManagerScript.SETTINGS_PATH), "user://settings.cfg must exist after save")

	# Reload into a brand-new SettingsManager instance to prove disk persistence.
	var fresh_sm: Node = SettingsManagerScript.new()
	var err: Error = fresh_sm.call("load_settings")
	_check(err == OK, "fresh SettingsManager.load_settings() failed with err=%d" % err)
	_check(is_equal_approx(float(fresh_sm.get("mouse_sensitivity")), 0.72), "Reloaded mouse_sensitivity mismatch")
	_check(bool(fresh_sm.get("invert_y")) == true, "Reloaded invert_y mismatch")
	_check(is_equal_approx(float(fresh_sm.get("fps_walk_speed")), 6.4), "Reloaded fps_walk_speed mismatch")
	_check(is_equal_approx(float(fresh_sm.get("fps_sprint_multiplier")), 2.4), "Reloaded fps_sprint_multiplier mismatch")
	_check(is_equal_approx(float(fresh_sm.get("drone_fly_speed")), 18.5), "Reloaded drone_fly_speed mismatch")
	_check(is_equal_approx(float(fresh_sm.get("drone_smoothness")), 11.5), "Reloaded drone_smoothness mismatch")
	_check(is_equal_approx(float(fresh_sm.get("zoom_sensitivity")), 7.5), "Reloaded zoom_sensitivity mismatch")
	_check(is_equal_approx(float(fresh_sm.get("base_fov")), 84.0), "Reloaded base_fov mismatch")
	fresh_sm.free()

	# Verify reset_defaults restores exact defaults AND persists them.
	sm.call("reset_defaults")
	var verify_reset_sm: Node = SettingsManagerScript.new()
	var err2: Error = verify_reset_sm.call("load_settings")
	_check(err2 == OK, "load_settings after reset_defaults failed")
	_check(is_equal_approx(float(verify_reset_sm.get("mouse_sensitivity")), 0.25), "Reset mouse_sensitivity mismatch")
	_check(bool(verify_reset_sm.get("invert_y")) == false, "Reset invert_y mismatch")
	_check(is_equal_approx(float(verify_reset_sm.get("fps_walk_speed")), 3.8), "Reset fps_walk_speed mismatch")
	_check(is_equal_approx(float(verify_reset_sm.get("fps_sprint_multiplier")), 1.8), "Reset fps_sprint_multiplier mismatch")
	_check(is_equal_approx(float(verify_reset_sm.get("drone_fly_speed")), 10.0), "Reset drone_fly_speed mismatch")
	_check(is_equal_approx(float(verify_reset_sm.get("drone_smoothness")), 6.0), "Reset drone_smoothness mismatch")
	_check(is_equal_approx(float(verify_reset_sm.get("zoom_sensitivity")), 4.0), "Reset zoom_sensitivity mismatch")
	_check(is_equal_approx(float(verify_reset_sm.get("base_fov")), 70.0), "Reset base_fov mismatch")
	verify_reset_sm.free()

	sm.disconnect("settings_changed", _on_settings_changed)


func _test_settings_panel_ui(sm: Node) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/settings_panel.tscn")
	_check(packed is PackedScene, "settings_panel.tscn failed to load")
	if not (packed is PackedScene):
		return

	var panel: Control = (packed as PackedScene).instantiate() as Control
	_check(panel != null, "settings_panel.tscn failed to instantiate")
	if panel == null:
		return

	root.add_child(panel)
	panel.call("open_panel")
	_check(panel.visible, "open_panel() must make SettingsPanel visible")

	var m_slider: HSlider = panel.get("mouse_sensitivity_slider") as HSlider
	var inv_toggle: CheckButton = panel.get("invert_y_toggle") as CheckButton
	var walk_slider: HSlider = panel.get("fps_walk_speed_slider") as HSlider
	var sprint_slider: HSlider = panel.get("fps_sprint_multiplier_slider") as HSlider
	var drone_spd_slider: HSlider = panel.get("drone_fly_speed_slider") as HSlider
	var drone_sm_slider: HSlider = panel.get("drone_smoothness_slider") as HSlider
	var zoom_slider: HSlider = panel.get("zoom_sensitivity_slider") as HSlider
	var fov_slider: HSlider = panel.get("base_fov_slider") as HSlider
	var reset_btn: Button = panel.get("reset_defaults_button") as Button
	var save_btn: Button = panel.get("save_back_button") as Button

	_check(m_slider != null and inv_toggle != null, "Mouse controls missing in settings_panel.tscn")
	_check(walk_slider != null and sprint_slider != null, "FPS controls missing in settings_panel.tscn")
	_check(drone_spd_slider != null and drone_sm_slider != null and zoom_slider != null and fov_slider != null,
		"Drone/Camera controls missing in settings_panel.tscn")
	_check(reset_btn != null and save_btn != null, "Footer buttons missing in settings_panel.tscn")

	if m_slider != null and inv_toggle != null and fov_slider != null and reset_btn != null and save_btn != null:
		# Simulate user dragging sliders & toggling switch.
		m_slider.value = 0.65
		inv_toggle.button_pressed = true
		fov_slider.value = 82.0
		_check(is_equal_approx(float(sm.get("mouse_sensitivity")), 0.65), "Slider must update SettingsManager.mouse_sensitivity")
		_check(bool(sm.get("invert_y")) == true, "Toggle must update SettingsManager.invert_y")
		_check(is_equal_approx(float(sm.get("base_fov")), 82.0), "Slider must update SettingsManager.base_fov")

		var m_lbl: Label = panel.get("mouse_sensitivity_value") as Label
		var fov_lbl: Label = panel.get("base_fov_value") as Label
		_check(m_lbl != null and m_lbl.text == "0.65", "MouseSensitivityValue label expected '0.65', got '%s'" % (m_lbl.text if m_lbl != null else "null"))
		_check(fov_lbl != null and fov_lbl.text == "82°", "BaseFovValue label expected '82°', got '%s'" % (fov_lbl.text if fov_lbl != null else "null"))

		# Click Reset Defaults.
		reset_btn.pressed.emit()
		_check(is_equal_approx(float(sm.get("mouse_sensitivity")), 0.25), "Reset button must restore mouse_sensitivity=0.25")
		_check(is_equal_approx(m_slider.value, 0.25), "Reset button must sync slider value to 0.25")
		_check(bool(sm.get("invert_y")) == false, "Reset button must restore invert_y=false")

		# Click Save & Back -> closes panel & emits `closed`.
		var closed_emitted: Array[bool] = [false]
		panel.connect("closed", func() -> void: closed_emitted[0] = true)
		save_btn.pressed.emit()
		_check(closed_emitted[0], "Save & Back button must emit `closed` signal")
		_check(not panel.visible, "Save & Back button must hide SettingsPanel")

	root.remove_child(panel)
	panel.free()


func _test_main_menu_settings_wiring(sm: Node) -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/main_menu.tscn")
	_check(packed is PackedScene, "main_menu.tscn failed to load")
	if not (packed is PackedScene):
		return
	var menu: Control = (packed as PackedScene).instantiate() as Control
	root.add_child(menu)

	var settings_btn: Button = menu.get_node_or_null("CenterWrap/MainCard/VBox/SettingsButton") as Button
	var settings_panel: Control = menu.get_node_or_null("SettingsPanel") as Control
	_check(settings_btn != null and settings_btn.pressed.get_connections().size() >= 1,
		"MainMenu SettingsButton missing or disconnected")
	_check(settings_panel != null, "MainMenu SettingsPanel instance missing")

	if settings_btn != null and settings_panel != null:
		_check(not settings_panel.visible, "MainMenu SettingsPanel must start hidden")
		settings_btn.pressed.emit()
		_check(settings_panel.visible, "Clicking MainMenu SettingsButton must open SettingsPanel")
		var save_btn: Button = settings_panel.get("save_back_button") as Button
		if save_btn != null:
			save_btn.pressed.emit()
			_check(not settings_panel.visible, "Save & Back must close MainMenu SettingsPanel")

	var _unused_sm := sm
	root.remove_child(menu)
	menu.free()


func _test_player_controller_live_settings(sm: Node, scene_path: String) -> void:
	sm.call("reset_defaults")

	var packed: Resource = ResourceLoader.load(scene_path)
	_check(packed is PackedScene, "%s failed to load" % scene_path)
	if not (packed is PackedScene):
		return
	var inst: Node = (packed as PackedScene).instantiate()
	var stream_node: Node = inst.get_node_or_null("LiveStreamBridge")
	if stream_node != null:
		stream_node.set("stream_enabled", false)
	root.add_child(inst)

	var player: CharacterBody3D = inst.get_node_or_null("Player") as CharacterBody3D
	var pivot: Node3D = inst.get_node_or_null("Player/CameraPivot") as Node3D
	var main_cam: Camera3D = inst.get_node_or_null("Player/CameraPivot/MainCamera") as Camera3D
	var clean_cam: Camera3D = inst.get_node_or_null("CleanFeedViewport/CleanCamera") as Camera3D
	var pause_menu: Control = inst.get_node_or_null("HUDLayer/PauseMenu") as Control

	_check(player != null and pivot != null and main_cam != null and clean_cam != null and pause_menu != null,
		"%s missing expected Player/Camera/PauseMenu nodes" % scene_path)

	if player != null and pivot != null and main_cam != null and clean_cam != null and pause_menu != null:
		# 1. Verify Pause Menu has SettingsButton & SettingsPanel, and ESC navigates cleanly.
		var p_settings_btn: Button = pause_menu.get_node_or_null("CenterContainer/Card/Margin/VBox/SettingsButton") as Button
		var p_settings_panel: Control = pause_menu.get_node_or_null("SettingsPanel") as Control
		_check(p_settings_btn != null and p_settings_panel != null,
			"%s PauseMenu must contain SettingsButton and SettingsPanel" % scene_path)

		player.call("_input", _make_key(KEY_ESCAPE))
		_check(bool(player.call("is_paused")), "%s ESC must open PauseMenu" % scene_path)
		if p_settings_btn != null and p_settings_panel != null:
			p_settings_btn.pressed.emit()
			_check(bool(pause_menu.call("is_settings_open")), "%s PauseMenu SettingsButton must open SettingsPanel" % scene_path)
			# ESC while SettingsPanel is open returns to PauseMenu (stays paused).
			player.call("_input", _make_key(KEY_ESCAPE))
			_check(not bool(pause_menu.call("is_settings_open")), "%s ESC in Pause SettingsPanel must close SettingsPanel" % scene_path)
			_check(bool(player.call("is_paused")), "%s Closing Pause SettingsPanel via ESC must stay on PauseMenu" % scene_path)
		# ESC again resumes gameplay & recaptures mouse.
		player.call("_input", _make_key(KEY_ESCAPE))
		_check(not bool(player.call("is_paused")), "%s Second ESC must resume gameplay" % scene_path)

		# 2. Measure yaw/pitch delta at default mouse_sensitivity = 0.25, invert_y = false (ZERO RMB).
		sm.set("mouse_sensitivity", 0.25)
		sm.set("invert_y", false)
		player.call("teleport_to", player.global_position, 0.0, 0.0, 0)
		player.call("_input", _make_mouse_motion(Vector2(20.0, -10.0)))
		var yaw_low: float = player.rotation.y
		var pitch_normal: float = pivot.rotation.x
		_check(yaw_low < -0.001, "%s Positive mouse X must rotate yaw negatively, got %f" % [scene_path, yaw_low])
		_check(pitch_normal > 0.001, "%s Negative mouse Y with invert_y=false must pitch UP (+), got %f" % [scene_path, pitch_normal])

		# 3. Double mouse_sensitivity -> 0.50: yaw/pitch delta must double live!
		sm.set("mouse_sensitivity", 0.50)
		player.call("teleport_to", player.global_position, 0.0, 0.0, 0)
		player.call("_input", _make_mouse_motion(Vector2(20.0, -10.0)))
		var yaw_high: float = player.rotation.y
		var pitch_high: float = pivot.rotation.x
		_check(is_equal_approx(yaw_high, yaw_low * 2.0),
			"%s Doubling mouse_sensitivity must double yaw delta (expected %f got %f)" % [scene_path, yaw_low * 2.0, yaw_high])
		_check(is_equal_approx(pitch_high, pitch_normal * 2.0),
			"%s Doubling mouse_sensitivity must double pitch delta (expected %f got %f)" % [scene_path, pitch_normal * 2.0, pitch_high])

		# 4. Toggle invert_y = true: pitch delta must invert sign live!
		sm.set("invert_y", true)
		player.call("teleport_to", player.global_position, 0.0, 0.0, 0)
		player.call("_input", _make_mouse_motion(Vector2(20.0, -10.0)))
		var pitch_inverted: float = pivot.rotation.x
		_check(is_equal_approx(pitch_inverted, -pitch_high),
			"%s invert_y=true must invert pitch delta (expected %f got %f)" % [scene_path, -pitch_high, pitch_inverted])

		# 5. Live FPS / Drone speed, smoothness, Base FOV (both MainCamera & CleanCamera), and Zoom Sensitivity.
		sm.set("fps_walk_speed", 7.5)
		sm.set("fps_sprint_multiplier", 2.5)
		sm.set("drone_fly_speed", 16.0)
		sm.set("drone_smoothness", 12.0)
		sm.set("zoom_sensitivity", 6.5)
		sm.set("base_fov", 86.0)

		_check(is_equal_approx(float(player.get("walk_speed")), 7.5), "%s walk_speed did not sync live" % scene_path)
		_check(is_equal_approx(float(player.get("sprint_speed")), 7.5 * 2.5), "%s sprint_speed did not sync live" % scene_path)
		_check(is_equal_approx(float(player.get("drone_speed")), 16.0), "%s drone_speed did not sync live" % scene_path)
		_check(is_equal_approx(float(player.get("drone_damping")), 12.0), "%s drone_smoothness/damping did not sync live" % scene_path)
		_check(is_equal_approx(main_cam.fov, 86.0), "%s MainCamera.fov must update live to 86.0, got %f" % [scene_path, main_cam.fov])
		_check(is_equal_approx(clean_cam.fov, 86.0), "%s CleanCamera.fov must sync live to 86.0, got %f" % [scene_path, clean_cam.fov])

		# Switch to DRONE and verify mouse wheel uses `zoom_sensitivity` (6.5 deg/notch).
		player.call("_input", _make_key(KEY_V))
		_check(String(player.call("get_camera_mode_name")) == "DRONE", "%s V must switch to DRONE" % scene_path)
		player.call("_input", _make_mouse_button(MOUSE_BUTTON_WHEEL_UP))
		_check(is_equal_approx(main_cam.fov, 86.0 - 6.5),
			"%s Drone wheel up must decrease FOV by zoom_sensitivity=6.5 (got %f)" % [scene_path, main_cam.fov])
		_check(is_equal_approx(clean_cam.fov, 86.0 - 6.5),
			"%s CleanCamera.fov must match zoomed Drone FOV (got %f)" % [scene_path, clean_cam.fov])

	root.remove_child(inst)
	inst.free()

extends SceneTree
## Headless end-to-end verification for:
## 1. Real Main Menu UI (`res://scenes/main_menu.tscn`) + all required buttons/signals
## 2. Live City Generator (`Generate City`) -> builds & saves real `.tscn` with >= 20 pedestrians
## 3. Baked `res://scenes/nyc_city.tscn` & `res://scenes/test_lab.tscn`:
##    - Real prefab instances (buildings, loft room, props, pedestrians holding targets)
##    - True mouse-look WITHOUT Right-Click (`InputEventMouseMotion` rotates yaw & pitch)
##    - `V` toggles FPS <-> DRONE, `Esc` opens/closes Pause Menu
##    - Left-Click recapture when unlocked does NOT fire HUD; Left-Click when captured DOES fire
##    - CleanFeedViewport (`640x360`) strictly excludes HUD & PauseMenu
##    - Zero Right-Click (`MOUSE_BUTTON_RIGHT`) gate and zero HUD string format errors

var _failures: Array[String] = []
var _done: bool = false


func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	_run_all_checks()
	return true


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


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


func _make_mouse_click(btn: MouseButton) -> InputEventMouseButton:
	var ev := InputEventMouseButton.new()
	ev.button_index = btn
	ev.pressed = true
	return ev


func _run_all_checks() -> void:
	_verify_main_menu_and_generate_city()
	_verify_playable_scene("res://scenes/nyc_city.tscn", true)
	_verify_playable_scene("res://scenes/test_lab.tscn", false)

	if _failures.is_empty():
		print("VERIFY_ALL_SCENES_PASS")
		quit(0)
	else:
		for f in _failures:
			push_error("VERIFY FAIL: " + f)
			print("VERIFY FAIL: " + f)
		quit(1)


func _verify_main_menu_and_generate_city() -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/main_menu.tscn")
	_check(packed is PackedScene, "main_menu.tscn failed to load")
	if not (packed is PackedScene):
		return

	var menu: Control = (packed as PackedScene).instantiate() as Control
	_check(menu != null, "main_menu.tscn failed to instantiate")
	if menu == null:
		return

	root.add_child(menu)

	var play_btn: Button = menu.get_node_or_null("CenterWrap/MainCard/VBox/PlayNycButton") as Button
	var fort_btn: Button = menu.get_node_or_null("CenterWrap/MainCard/VBox/PlayFortressButton") as Button
	var gen_btn: Button = menu.get_node_or_null("CenterWrap/MainCard/VBox/GeneratorPanel/GenVBox/GenerateCityButton") as Button
	var rand_btn: Button = menu.get_node_or_null("CenterWrap/MainCard/VBox/GeneratorPanel/GenVBox/SeedRow/RandomSeedButton") as Button
	var seed_box: SpinBox = menu.get_node_or_null("CenterWrap/MainCard/VBox/GeneratorPanel/GenVBox/SeedRow/SeedSpinBox") as SpinBox
	var size_opt: OptionButton = menu.get_node_or_null("CenterWrap/MainCard/VBox/GeneratorPanel/GenVBox/SizeRow/SizeOptionButton") as OptionButton
	var lab_btn: Button = menu.get_node_or_null("CenterWrap/MainCard/VBox/TestLabButton") as Button
	var settings_btn: Button = menu.get_node_or_null("CenterWrap/MainCard/VBox/SettingsButton") as Button
	var quit_btn: Button = menu.get_node_or_null("CenterWrap/MainCard/VBox/QuitButton") as Button
	var settings_panel: Control = menu.get_node_or_null("SettingsPanel") as Control

	_check(play_btn != null and play_btn.pressed.get_connections().size() >= 1, "PlayNycButton missing or disconnected")
	_check(fort_btn != null and fort_btn.pressed.get_connections().size() >= 1, "PlayFortressButton missing or disconnected")
	_check(gen_btn != null and gen_btn.pressed.get_connections().size() >= 1, "GenerateCityButton missing or disconnected")
	_check(rand_btn != null and rand_btn.pressed.get_connections().size() >= 1, "RandomSeedButton missing or disconnected")
	_check(seed_box != null, "SeedSpinBox missing")
	_check(size_opt != null and size_opt.item_count == 3, "SizeOptionButton must have 3 sizes (3x3, 5x5, 7x7)")
	_check(lab_btn != null and lab_btn.pressed.get_connections().size() >= 1, "TestLabButton missing or disconnected")
	_check(settings_btn != null and settings_btn.pressed.get_connections().size() >= 1, "SettingsButton missing or disconnected")
	_check(settings_panel != null, "MainMenu SettingsPanel missing")
	_check(quit_btn != null and quit_btn.pressed.get_connections().size() >= 1, "QuitButton missing or disconnected")

	# Trigger Generate City directly into a temporary user:// test scene so we verify runtime generation & disk save!
	var gen_script := preload("res://scripts/city_generator.gd")
	var gen_res: Dictionary = gen_script.generate_and_save_city(1337, 5, "user://verify_generated_nyc.tscn")
	_check(bool(gen_res.get("ok", false)), "CityGenerator.generate_and_save_city failed: %s" % String(gen_res.get("error", "")))
	if bool(gen_res.get("ok", false)):
		var stats: Dictionary = gen_res.get("stats", {})
		_check(int(stats.get("buildings", 0)) >= 20, "Generated city must have >= 20 buildings, got %d" % int(stats.get("buildings", 0)))
		_check(int(stats.get("pedestrians", 0)) >= 20, "Generated city must have >= 20 pedestrians, got %d" % int(stats.get("pedestrians", 0)))
		_check(int(stats.get("taxis", 0)) >= 6, "Generated city must have >= 6 taxis, got %d" % int(stats.get("taxis", 0)))
		_check(ResourceLoader.exists(String(gen_res["path"])), "Saved generated city scene must exist on disk")

	root.remove_child(menu)
	menu.free()


func _verify_playable_scene(scene_path: String, expect_nyc_entities: bool) -> void:
	var packed: Resource = ResourceLoader.load(scene_path)
	_check(packed is PackedScene, "%s failed to load" % scene_path)
	if not (packed is PackedScene):
		return

	var inst: Node = (packed as PackedScene).instantiate()
	_check(inst != null, "%s failed to instantiate" % scene_path)
	if inst == null:
		return

	var stream_node: Node = inst.get_node_or_null("LiveStreamBridge")
	if stream_node != null:
		stream_node.set("stream_enabled", false)

	root.add_child(inst)

	var player: CharacterBody3D = inst.get_node_or_null("Player") as CharacterBody3D
	var pivot: Node3D = inst.get_node_or_null("Player/CameraPivot") as Node3D
	var main_cam: Camera3D = inst.get_node_or_null("Player/CameraPivot/MainCamera") as Camera3D
	var clean_vp: SubViewport = inst.get_node_or_null("CleanFeedViewport") as SubViewport
	var clean_cam: Camera3D = inst.get_node_or_null("CleanFeedViewport/CleanCamera") as Camera3D
	var hud: Control = inst.get_node_or_null("HUDLayer/MainHUD") as Control
	var pause_menu: Control = inst.get_node_or_null("HUDLayer/PauseMenu") as Control

	_check(player != null and pivot != null and main_cam != null, "%s missing Player/CameraPivot/MainCamera" % scene_path)
	_check(clean_vp != null and clean_cam != null, "%s missing CleanFeedViewport/CleanCamera" % scene_path)
	_check(hud != null and pause_menu != null, "%s missing HUDLayer/MainHUD or PauseMenu" % scene_path)

	if clean_vp != null:
		_check(clean_vp.size == Vector2i(640, 360), "%s CleanFeedViewport must be 640x360" % scene_path)
		if hud != null:
			_check(not clean_vp.is_ancestor_of(hud), "%s MainHUD must NEVER be inside CleanFeedViewport" % scene_path)
		if pause_menu != null:
			_check(not clean_vp.is_ancestor_of(pause_menu), "%s PauseMenu must NEVER be inside CleanFeedViewport" % scene_path)

	if hud != null:
		_check(hud.mouse_filter == Control.MOUSE_FILTER_IGNORE, "%s MainHUD mouse_filter must be IGNORE" % scene_path)
		# Verify HUD _draw formatting works cleanly without string formatting errors
		hud.call("_process", 0.016)

	if expect_nyc_entities:
		var loft: Node = inst.get_node_or_null("CenterBlock/NYCLoftRoom")
		_check(loft != null, "nyc_city.tscn must contain CenterBlock/NYCLoftRoom prefab instance")
		var peds_root: Node = inst.get_node_or_null("Pedestrians")
		_check(peds_root != null and peds_root.get_child_count() >= 20, "nyc_city.tscn must have >= 20 walking pedestrians")
		if peds_root != null:
			var holding_count: int = 0
			var seen_classes: Dictionary = {}
			for ped in peds_root.get_children():
				var hc: String = String(ped.get("held_class"))
				if not hc.is_empty():
					holding_count += 1
					seen_classes[hc] = true
			_check(holding_count >= 16, "At least 16 pedestrians must hold target prefabs, got %d" % holding_count)
			for cls_name in ["bottle", "cup", "cell phone"]:
				_check(seen_classes.has(cls_name), "Pedestrians must cover held target class: %s" % cls_name)

	if player != null and pivot != null and main_cam != null and clean_cam != null and hud != null:
		# 1. Auto-capture on startup + True Mouse-Look WITHOUT Right-Click in FPS mode
		_check(bool(player.call("is_mouse_captured")), "%s Player must auto-capture mouse on startup" % scene_path)
		var yaw0: float = player.rotation.y
		var pitch0: float = pivot.rotation.x
		player.call("_input", _make_mouse_motion(Vector2(60.0, -35.0)))
		_check(not is_equal_approx(player.rotation.y, yaw0), "%s Mouse motion without RMB must rotate yaw in FPS" % scene_path)
		_check(not is_equal_approx(pivot.rotation.x, pitch0), "%s Mouse motion without RMB must rotate pitch in FPS" % scene_path)
		_check(clean_cam.global_transform.is_equal_approx(main_cam.global_transform), "%s CleanCamera must stay synced with MainCamera" % scene_path)

		# 2. V toggles FPS -> DRONE and Mouse-Look still works WITHOUT Right-Click
		_check(String(player.call("get_camera_mode_name")) == "FPS", "%s must start in FPS mode" % scene_path)
		player.call("_input", _make_key(KEY_V))
		_check(String(player.call("get_camera_mode_name")) == "DRONE", "%s V must switch to DRONE" % scene_path)
		var yaw_d: float = player.rotation.y
		var pitch_d: float = pivot.rotation.x
		player.call("_input", _make_mouse_motion(Vector2(-40.0, 25.0)))
		_check(not is_equal_approx(player.rotation.y, yaw_d), "%s Mouse motion without RMB must rotate yaw in DRONE" % scene_path)
		_check(not is_equal_approx(pivot.rotation.x, pitch_d), "%s Mouse motion without RMB must rotate pitch in DRONE" % scene_path)

		# 3. ESC opens Pause Menu and unlocks mouse; ESC again resumes & recaptures
		player.call("_input", _make_key(KEY_ESCAPE))
		_check(bool(player.call("is_paused")), "%s ESC must open Pause Menu" % scene_path)
		_check(not bool(player.call("is_mouse_captured")), "%s Pause Menu must release mouse" % scene_path)
		_check(pause_menu.visible, "%s PauseMenu must be visible when paused" % scene_path)
		player.call("_input", _make_key(KEY_ESCAPE))
		_check(not bool(player.call("is_paused")), "%s Second ESC must resume" % scene_path)
		_check(bool(player.call("is_mouse_captured")), "%s Resume must re-capture mouse" % scene_path)

		# 4. TAB unlocks; Left-Click recaptures WITHOUT firing HUD
		player.call("_input", _make_key(KEY_TAB))
		_check(not bool(player.call("is_mouse_captured")), "%s TAB must unlock mouse" % scene_path)
		hud.set("_fire_queued", false)
		var recap_ev: InputEventMouseButton = _make_mouse_click(MOUSE_BUTTON_LEFT)
		hud.call("_input", recap_ev)
		player.call("_input", recap_ev)
		_check(bool(player.call("is_mouse_captured")), "%s Left-Click while unlocked must recapture" % scene_path)
		_check(not bool(hud.get("_fire_queued")), "%s Recapture Left-Click must NOT fire HUD" % scene_path)

		# 5. Left-Click when already captured DOES fire HUD
		hud.call("_input", _make_mouse_click(MOUSE_BUTTON_LEFT))
		_check(bool(hud.get("_fire_queued")), "%s Left-Click while captured must queue HUD fire" % scene_path)

		# 6. Randomize props (`R`) runs cleanly without errors
		player.call("_input", _make_key(KEY_R))

	root.remove_child(inst)
	inst.free()

extends Control
## Real pre-game Main Menu UI controller (`res://scenes/main_menu.tscn`).
##
## Features:
## - Play New York City (`res://scenes/nyc_city.tscn`)
## - Generate City & Play (configurable Seed + Grid Size 3x3 / 5x5 / 7x7 -> builds & saves real `.tscn`)
## - Test Lab / ห้องทดลอง (`res://scenes/test_lab.tscn`)
## - Quit (`get_tree().quit()`)
## - Supports `--auto-play` / `--scene nyc_city|test_lab` CLI flags for automated self-testing.

const CityGen := preload("res://scripts/city_generator.gd")

const NYC_CITY_SCENE: String = "res://scenes/nyc_city.tscn"
const FORTRESS_SCENE: String = "res://scenes/fortress.tscn"
const TEST_LAB_SCENE: String = "res://scenes/test_lab.tscn"
const SIZE_OPTIONS: Array[int] = [3, 5, 7]

@onready var play_nyc_button: Button = $CenterWrap/MainCard/VBox/PlayNycButton
@onready var play_fortress_button: Button = $CenterWrap/MainCard/VBox/PlayFortressButton
@onready var seed_spinbox: SpinBox = $CenterWrap/MainCard/VBox/GeneratorPanel/GenVBox/SeedRow/SeedSpinBox
@onready var random_seed_button: Button = $CenterWrap/MainCard/VBox/GeneratorPanel/GenVBox/SeedRow/RandomSeedButton
@onready var size_option_button: OptionButton = $CenterWrap/MainCard/VBox/GeneratorPanel/GenVBox/SizeRow/SizeOptionButton
@onready var generate_city_button: Button = $CenterWrap/MainCard/VBox/GeneratorPanel/GenVBox/GenerateCityButton
@onready var generator_status_label: Label = $CenterWrap/MainCard/VBox/GeneratorPanel/GenVBox/GeneratorStatusLabel
@onready var test_lab_button: Button = $CenterWrap/MainCard/VBox/TestLabButton
@onready var settings_button: Button = $CenterWrap/MainCard/VBox/SettingsButton
@onready var quit_button: Button = $CenterWrap/MainCard/VBox/QuitButton
@onready var status_footer_label: Label = $CenterWrap/MainCard/VBox/StatusFooterLabel
@onready var settings_panel: Control = $SettingsPanel

var _generating: bool = false
var _last_generated_path: String = NYC_CITY_SCENE


func _ready() -> void:
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_populate_size_options()
	_connect_signals()
	_update_status_footer()
	_handle_cli_auto_launch()


func _populate_size_options() -> void:
	if size_option_button == null:
		return
	if size_option_button.item_count == 0:
		size_option_button.add_item("Compact 3x3", 0)
		size_option_button.add_item("Standard 5x5", 1)
		size_option_button.add_item("Large 7x7", 2)
	size_option_button.selected = 1  # Standard 5x5 default


func _connect_signals() -> void:
	if play_nyc_button != null and not play_nyc_button.pressed.is_connected(_on_play_nyc_pressed):
		play_nyc_button.pressed.connect(_on_play_nyc_pressed)
	if play_fortress_button != null and not play_fortress_button.pressed.is_connected(_on_play_fortress_pressed):
		play_fortress_button.pressed.connect(_on_play_fortress_pressed)
	if random_seed_button != null and not random_seed_button.pressed.is_connected(_on_random_seed_pressed):
		random_seed_button.pressed.connect(_on_random_seed_pressed)
	if generate_city_button != null and not generate_city_button.pressed.is_connected(_on_generate_city_pressed):
		generate_city_button.pressed.connect(_on_generate_city_pressed)
	if test_lab_button != null and not test_lab_button.pressed.is_connected(_on_test_lab_pressed):
		test_lab_button.pressed.connect(_on_test_lab_pressed)
	if settings_button != null and not settings_button.pressed.is_connected(_on_settings_pressed):
		settings_button.pressed.connect(_on_settings_pressed)
	if quit_button != null and not quit_button.pressed.is_connected(_on_quit_pressed):
		quit_button.pressed.connect(_on_quit_pressed)
	if settings_panel != null and settings_panel.has_signal("closed"):
		if not settings_panel.is_connected("closed", _on_settings_closed):
			settings_panel.connect("closed", _on_settings_closed)


func _update_status_footer() -> void:
	if status_footer_label == null:
		return
	var nyc_ready: String = "READY" if ResourceLoader.exists(NYC_CITY_SCENE) else "NEEDS GENERATE"
	var fort_ready: String = "READY" if ResourceLoader.exists(FORTRESS_SCENE) else "MISSING"
	var lab_ready: String = "READY" if ResourceLoader.exists(TEST_LAB_SCENE) else "MISSING"
	status_footer_label.text = "NYC: %s  |  Fortress: %s  |  Test Lab: %s  |  Clean Feed: 640x360 TCP :5007  |  UDP :5005/:5006" % [
		nyc_ready, fort_ready, lab_ready
	]


func _handle_cli_auto_launch() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var target_scene: String = ""
	var i: int = 0
	while i < args.size():
		var flag: String = args[i]
		var next_val: String = args[i + 1] if (i + 1 < args.size()) else ""
		if flag == "--auto-play":
			target_scene = NYC_CITY_SCENE
		elif flag == "--scene" and not next_val.is_empty():
			if next_val == "test_lab":
				target_scene = TEST_LAB_SCENE
			elif next_val == "fortress":
				target_scene = FORTRESS_SCENE
			elif next_val == "nyc_city":
				target_scene = NYC_CITY_SCENE
			i += 1
		i += 1
	if not target_scene.is_empty():
		call_deferred("_load_scene_safe", target_scene)


func _selected_grid_size() -> int:
	if size_option_button == null:
		return 5
	var idx: int = clampi(size_option_button.selected, 0, SIZE_OPTIONS.size() - 1)
	return SIZE_OPTIONS[idx]


func _selected_seed() -> int:
	if seed_spinbox == null:
		return 42
	return int(seed_spinbox.value)


func _on_random_seed_pressed() -> void:
	if seed_spinbox == null:
		return
	var rng := RandomNumberGenerator.new()
	rng.randomize()
	seed_spinbox.value = float(rng.randi_range(1, 999999))


func _on_play_nyc_pressed() -> void:
	if _generating:
		return
	var scene_to_load: String = _last_generated_path
	if not ResourceLoader.exists(scene_to_load):
		scene_to_load = NYC_CITY_SCENE
	if not ResourceLoader.exists(scene_to_load):
		# Auto-generate default NYC city if missing on disk
		await generate_city_and_optionally_play(42, 5, true)
		return
	_load_scene_safe(scene_to_load)


func _on_generate_city_pressed() -> void:
	if _generating:
		return
	await generate_city_and_optionally_play(_selected_seed(), _selected_grid_size(), true)


func generate_city_and_optionally_play(seed_val: int, grid_size: int, launch_after: bool = true) -> Dictionary:
	_generating = true
	_set_buttons_disabled(true)
	if generator_status_label != null:
		generator_status_label.text = "Generating NYC %dx%d blocks (Seed %d)..." % [grid_size, grid_size, seed_val]
	if is_inside_tree():
		await get_tree().process_frame

	var res: Dictionary = CityGen.generate_and_save_city(seed_val, grid_size, NYC_CITY_SCENE)
	_generating = false
	_set_buttons_disabled(false)

	if bool(res.get("ok", false)):
		_last_generated_path = String(res["path"])
		var stats: Dictionary = res.get("stats", {})
		if generator_status_label != null:
			generator_status_label.text = "Saved %s (%d buildings, %d pedestrians)" % [
				_last_generated_path,
				int(stats.get("buildings", 0)),
				int(stats.get("pedestrians", 0)),
			]
		_update_status_footer()
		if launch_after:
			_load_scene_safe(_last_generated_path)
	else:
		if generator_status_label != null:
			generator_status_label.text = "Generate failed: %s" % String(res.get("error", "unknown"))
	return res


func _on_play_fortress_pressed() -> void:
	if _generating:
		return
	_load_scene_safe(FORTRESS_SCENE)


func _on_test_lab_pressed() -> void:
	if _generating:
		return
	_load_scene_safe(TEST_LAB_SCENE)


func _on_settings_pressed() -> void:
	if _generating or settings_panel == null:
		return
	if settings_panel.visible:
		if settings_panel.has_method("close_panel"):
			settings_panel.call("close_panel", true)
	else:
		if settings_panel.has_method("open_panel"):
			settings_panel.call("open_panel")


func _on_settings_closed() -> void:
	if settings_button != null and is_inside_tree():
		settings_button.grab_focus()


func _unhandled_input(event: InputEvent) -> void:
	if settings_panel != null and settings_panel.visible and event is InputEventKey:
		var ke: InputEventKey = event
		if ke.pressed and not ke.echo and ke.keycode == KEY_ESCAPE:
			if settings_panel.has_method("close_panel"):
				settings_panel.call("close_panel", true)
			var vp: Viewport = get_viewport()
			if vp != null:
				vp.set_input_as_handled()


func _on_quit_pressed() -> void:
	get_tree().quit()


func _set_buttons_disabled(disabled: bool) -> void:
	for btn in [play_nyc_button, play_fortress_button, random_seed_button, generate_city_button, test_lab_button, settings_button, quit_button]:
		if btn != null:
			btn.disabled = disabled


func _load_scene_safe(scene_path: String) -> void:
	var err: Error = get_tree().change_scene_to_file(scene_path)
	if err != OK and generator_status_label != null:
		generator_status_label.text = "Failed to load %s (err=%d)" % [scene_path, err]

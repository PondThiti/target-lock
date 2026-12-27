extends Control
## Batch randomized clean dataset exporter for Godot 4.
##
## Renders `N` varied 3D scenes across distinct environment sessions
## (`envA`, `envB`, `envC`) with 5-10% empty hard-negative backgrounds from an
## isolated CleanViewport (ZERO HUD overlays) and saves `.jpg` files directly
## into `<repo>/dataset/raw/` for manual labeling in Label Studio.
##
## Run from repo root (normal GPU window, NOT --headless):
##   godot --path godot_hud res://scenes/batch_capture.tscn -- --count 300 --seed 42

const CaptureLogicScript := preload("res://scripts/capture_logic.gd")

@export var total_count: int = 300
@export var random_seed: int = 42
@export var sessions_per_env: int = 4
@export var empty_ratio: float = 0.08
@export var capture_width: int = 640
@export var capture_height: int = 360
@export var jpg_quality: float = 0.90
@export var auto_quit: bool = true

@onready var clean_viewport: SubViewport = $CleanViewport
@onready var world_scene: Node = $CleanViewport/WorldScene
@onready var preview_rect: TextureRect = $PreviewRect
@onready var status_label: Label = $OverlayPanel/Margin/VBox/StatusLabel
@onready var progress_bar: ProgressBar = $OverlayPanel/Margin/VBox/ProgressBar

var _output_dir: String = ""


func _ready() -> void:
	_parse_cli_args()

	if DisplayServer.get_name() == "headless":
		push_error("batch_capture.tscn requires GPU rendering (do NOT pass --headless). Run: godot --path godot_hud res://scenes/batch_capture.tscn -- --count 300 --seed 42")
		print("ERROR: batch_capture requires windowed GPU rendering (omit --headless).")
		get_tree().quit(2)
		return

	if _output_dir.is_empty():
		_output_dir = CaptureLogicScript.resolve_dataset_raw_dir(ProjectSettings.globalize_path("res://"))
	DirAccess.make_dir_recursive_absolute(_output_dir)

	clean_viewport.size = Vector2i(capture_width, capture_height)
	clean_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	if preview_rect != null:
		preview_rect.texture = clean_viewport.get_texture()
	if world_scene != null:
		world_scene.set("interactive_camera_enabled", false)

	call_deferred("_run_batch")


func _parse_cli_args() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var i: int = 0
	while i < args.size():
		var flag: String = args[i]
		var next_val: String = args[i + 1] if (i + 1 < args.size()) else ""
		match flag:
			"--count":
				if next_val.is_valid_int():
					total_count = maxi(1, int(next_val))
					i += 1
			"--seed":
				if next_val.is_valid_int():
					random_seed = int(next_val)
					i += 1
			"--sessions-per-env":
				if next_val.is_valid_int():
					sessions_per_env = maxi(1, int(next_val))
					i += 1
			"--empty-ratio":
				if next_val.is_valid_float():
					empty_ratio = clampf(float(next_val), 0.0, 0.5)
					i += 1
			"--width":
				if next_val.is_valid_int():
					capture_width = maxi(128, int(next_val))
					i += 1
			"--height":
				if next_val.is_valid_int():
					capture_height = maxi(128, int(next_val))
					i += 1
			"--quality":
				if next_val.is_valid_float():
					jpg_quality = clampf(float(next_val), 0.1, 1.0)
					i += 1
			"--out":
				if not next_val.is_empty():
					_output_dir = next_val
					i += 1
			"--no-quit":
				auto_quit = false
			"--auto-quit":
				auto_quit = true
		i += 1


func _run_batch() -> void:
	var plan: Array[Dictionary] = CaptureLogicScript.build_batch_plan(
		total_count, random_seed, sessions_per_env, empty_ratio
	)
	progress_bar.max_value = float(plan.size())
	progress_bar.value = 0.0

	print("Batch capture starting: %d clean frames (%dx%d) -> %s" % [
		plan.size(), capture_width, capture_height, _output_dir
	])

	var saved: int = 0
	var empty_saved: int = 0
	var last_session_key: String = ""

	# Allow initial shader compilation & first viewport frame to warm up.
	await get_tree().process_frame
	await RenderingServer.frame_post_draw

	for idx in range(plan.size()):
		var spec: Dictionary = plan[idx]
		var sess_key: String = "%s_s%02d" % [String(spec["env_name"]), int(spec["session_num"])]
		world_scene.call("apply_capture_spec", spec)

		# Give newly configured session meshes/lights one extra frame to settle.
		if sess_key != last_session_key:
			last_session_key = sess_key
			await get_tree().process_frame
			await RenderingServer.frame_post_draw

		# Wait two frames so transforms, materials, and shadows finish drawing to CleanViewport.
		await get_tree().process_frame
		await RenderingServer.frame_post_draw

		var img: Image = clean_viewport.get_texture().get_image()
		if img == null or img.is_empty():
			push_error("Batch capture failed: CleanViewport returned empty image at frame %d" % idx)
			get_tree().quit(1)
			return

		if img.get_width() != capture_width or img.get_height() != capture_height:
			img.resize(capture_width, capture_height, Image.INTERPOLATE_LANCZOS)

		var fname: String = String(spec["filename"])
		var abs_path: String = _output_dir.path_join(fname)
		var err: Error = img.save_jpg(abs_path, jpg_quality)
		if err != OK:
			push_error("Failed to save %s (err=%d)" % [abs_path, err])
			get_tree().quit(1)
			return

		saved += 1
		if bool(spec["is_empty"]):
			empty_saved += 1

		progress_bar.value = float(saved)
		status_label.text = "Batch Clean Capture: %d / %d  (%s)  |  Empty BG: %d" % [
			saved, plan.size(), fname, empty_saved
		]
		if saved % 25 == 0 or saved == plan.size():
			print("Saved %d / %d -> %s" % [saved, plan.size(), fname])

	print("BATCH_CAPTURE_DONE saved=%d empty=%d dir=%s" % [saved, empty_saved, _output_dir])
	status_label.text = "DONE: Saved %d clean images (%d empty BG) to %s" % [saved, empty_saved, _output_dir]

	if auto_quit:
		await get_tree().create_timer(0.4).timeout
		get_tree().quit(0)

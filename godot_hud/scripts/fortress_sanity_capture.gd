extends Node
## Windowed GPU closed-loop sanity capturer for `fortress.tscn` + `AutoTurret`.
## Captures strictly clean 640x360 frames from `CleanFeedViewport` (optical sensor
## with `cull_mask=1`, proving ZERO turret barrel/laser occlusion) aimed at the
## Fortress target stands, moving rail, and patrolling guard, plus one external
## courtyard shot showing the 3D Fortress & Turret itself.
##
## Run (windowed GPU, NOT --headless):
##   godot --path godot_hud res://scenes/fortress_sanity_capture.tscn

var _out_dir: String = ""


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("fortress_sanity_capture requires windowed GPU rendering.")
		get_tree().quit(2)
		return
	var repo_root: String = ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()
	_out_dir = repo_root.path_join("results").path_join("fortress_sanity")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	call_deferred("_run_capture")


func _run_capture() -> void:
	var packed: PackedScene = ResourceLoader.load("res://scenes/fortress.tscn") as PackedScene
	if packed == null:
		push_error("Failed to load res://scenes/fortress.tscn")
		get_tree().quit(1)
		return

	var fort: Node3D = packed.instantiate() as Node3D
	var stream_node: Node = fort.get_node_or_null("LiveStreamBridge")
	if stream_node != null:
		stream_node.set("stream_enabled", false)
	add_child(fort)

	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

	var turret: Node3D = fort.get_node("AutoTurret") as Node3D
	var player: Node3D = fort.get_node("Player") as Node3D
	var clean_vp: SubViewport = fort.get_node("CleanFeedViewport") as SubViewport

	# Put turret in MANUAL so we can aim reproducibly at each target stand & rail.
	turret.call("set_auto_lock_enabled", false)
	# Pause moving rails at center for reproducible sanity frame.
	var rails_root: Node = fort.get_node("MovingRails")
	for r in rails_root.get_children():
		r.set("move_speed", 0.0)
	var near_rail: Node3D = rails_root.get_child(0) as Node3D
	if near_rail != null:
		var sled: Node3D = near_rail.get_node_or_null("Sled") as Node3D
		if sled != null:
			sled.position.x = 1.05

	await _warm_frames()

	# Shot 1: Turret Clean Optical Feed aimed at Hero Center Cup + Flanking Bottle & Phone (default FOV 38 deg)
	await _aim_turret_and_capture(clean_vp, turret, 0.0, -10.5, 38.0, "01_turret_clean_center_all3.jpg")

	# Shot 2: Turret Clean Optical Feed aimed directly at Hero Left Bottle Stand
	await _aim_turret_and_capture(clean_vp, turret, 24.8, -10.0, 30.0, "02_turret_clean_bottle.jpg")

	# Shot 3: Turret Clean Optical Feed aimed directly at Hero Center Cup Stand
	await _aim_turret_and_capture(clean_vp, turret, 0.0, -11.5, 28.0, "03_turret_clean_cup.jpg")

	# Shot 4: Turret Clean Optical Feed aimed directly at Hero Right Cell Phone Stand
	await _aim_turret_and_capture(clean_vp, turret, -24.8, -10.0, 30.0, "04_turret_clean_phone.jpg")

	# Shot 5: Turret Clean Optical Feed zoomed onto Moving Rail Target (z=3.10, shifted slightly x=1.2)
	if near_rail != null:
		var sled2: Node3D = near_rail.get_node_or_null("Sled") as Node3D
		if sled2 != null:
			sled2.position.x = 0.95
	await _aim_turret_and_capture(clean_vp, turret, -8.2, -9.5, 24.0, "05_turret_clean_moving_rail.jpg")

	# Shot 6: Turret Gunner POV (main viewport WITH 3D barrel, laser beam & HUD overlay)
	turret.set("_current_fov", 42.0)
	turret.call("reset_aim", 0.0, -10.5)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	await _warm_frames()
	var gunner_img: Image = get_viewport().get_texture().get_image()
	if gunner_img != null and not gunner_img.is_empty():
		gunner_img.save_jpg(_out_dir.path_join("06_turret_gunner_pov_with_barrel.jpg"), 0.92)
		print("Saved gunner POV: 06_turret_gunner_pov_with_barrel.jpg (%dx%d)" % [gunner_img.get_width(), gunner_img.get_height()])

	# Shot 7: External FPS Courtyard View showing the 3D Fortress walls, watchtowers, gate, turret & targets
	fort.call("apply_teleport_preset", 2, player)
	player.call("teleport_to", Vector3(-6.2, 0.25, 13.8), -0.46, -0.14, 0)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	await _warm_frames()
	var main_img: Image = get_viewport().get_texture().get_image()
	if main_img != null and not main_img.is_empty():
		main_img.save_jpg(_out_dir.path_join("07_fortress_external_view.jpg"), 0.92)
		print("Saved external overview: 07_fortress_external_view.jpg (%dx%d)" % [main_img.get_width(), main_img.get_height()])

	print("FORTRESS_SANITY_CAPTURE_DONE dir=%s" % _out_dir)
	remove_child(fort)
	fort.free()
	await get_tree().create_timer(0.15).timeout
	get_tree().quit(0)


func _warm_frames() -> void:
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	await get_tree().process_frame
	await RenderingServer.frame_post_draw


func _aim_turret_and_capture(
	clean_vp: SubViewport,
	turret: Node3D,
	yaw_deg: float,
	pitch_deg: float,
	fov_deg: float,
	fname: String
) -> void:
	turret.set("_current_fov", fov_deg)
	turret.call("reset_aim", yaw_deg, pitch_deg)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	await _warm_frames()
	var img: Image = clean_vp.get_texture().get_image()
	if img == null or img.is_empty():
		push_error("CleanFeedViewport empty image for " + fname)
		return
	img.save_jpg(_out_dir.path_join(fname), 0.92)
	print("Saved fortress clean frame: %s (%dx%d)" % [fname, img.get_width(), img.get_height()])

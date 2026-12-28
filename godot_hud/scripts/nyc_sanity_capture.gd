extends Node
## Windowed GPU closed-loop sanity capturer for `best.pt` verification.
## Captures strictly clean 640x360 frames from `CleanFeedViewport` in
## `nyc_city.tscn` (loft table, street café, walking NPCs holding bottle/cup/phone)
## and `test_lab.tscn` into `<repo>/results/nyc_sanity/`.
##
## Run (windowed GPU, NOT --headless):
##   godot --path godot_hud res://scenes/nyc_sanity_capture.tscn

var _out_dir: String = ""


func _ready() -> void:
	if DisplayServer.get_name() == "headless":
		push_error("nyc_sanity_capture requires windowed GPU rendering.")
		get_tree().quit(2)
		return
	var repo_root: String = ProjectSettings.globalize_path("res://").trim_suffix("/").get_base_dir()
	_out_dir = repo_root.path_join("results").path_join("nyc_sanity")
	DirAccess.make_dir_recursive_absolute(_out_dir)
	call_deferred("_run_capture")


func _run_capture() -> void:
	# 1. Load baked nyc_city.tscn
	var nyc_packed: PackedScene = ResourceLoader.load("res://scenes/nyc_city.tscn") as PackedScene
	if nyc_packed == null:
		push_error("Failed to load res://scenes/nyc_city.tscn")
		get_tree().quit(1)
		return
	var nyc: Node3D = nyc_packed.instantiate() as Node3D
	var stream_node: Node = nyc.get_node_or_null("LiveStreamBridge")
	if stream_node != null:
		stream_node.set("stream_enabled", false)
	add_child(nyc)

	var player: Node3D = nyc.get_node("Player") as Node3D
	var clean_vp: SubViewport = nyc.get_node("CleanFeedViewport") as SubViewport
	# Keep mouse visible during automated GPU capture so OS cursor isn't grabbed
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

	# Freeze pedestrians momentarily at hero sidewalk spots for reproducible close-up verification
	var peds_root: Node = nyc.get_node("Pedestrians")
	var hero_peds: Array[Node3D] = []
	for p_idx in range(min(3, peds_root.get_child_count())):
		var ped: Node3D = peds_root.get_child(p_idx) as Node3D
		ped.set("walk_speed", 0.0)
		hero_peds.append(ped)

	# Warm up renderer
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	await get_tree().process_frame
	await RenderingServer.frame_post_draw

	# Shot 1: NYC Loft Room Dining Table (bottle + cup + cell phone)
	await _capture_shot(clean_vp, player, Vector3(-1.55, 0.18, 5.10), Vector3(-1.58, 1.02, 3.85), "01_nyc_loft_table.jpg")

	# Shot 2: Sidewalk Cafe Table outside Loft (cup + cell phone + bottle)
	await _capture_shot(clean_vp, player, Vector3(4.20, 0.18, 11.45), Vector3(4.20, 1.00, 10.10), "02_nyc_street_cafe_cup_phone.jpg")

	# Shot 3: Sidewalk Cafe Table 1 (bottle + cup)
	await _capture_shot(clean_vp, player, Vector3(-4.80, 0.18, 11.45), Vector3(-4.80, 1.02, 10.10), "03_nyc_street_cafe_bottle_cup.jpg")

	# Shots 4, 5, 6: Hero Walking Pedestrians holding bottle, cup, cell phone cleanly in HandAnchor
	for hi in range(hero_peds.size()):
		var ped: Node3D = hero_peds[hi]
		var cls_name: String = String(ped.get("held_class")).replace(" ", "_")
		var anchor: Node3D = ped.get_node("HandAnchor") as Node3D
		var target_pt: Vector3 = anchor.global_position + Vector3(0.0, 0.06, 0.0)
		var forward_dir: Vector3 = ped.global_transform.basis.z.normalized()
		var right_dir: Vector3 = ped.global_transform.basis.x.normalized()
		var cam_stand: Vector3 = target_pt + forward_dir * 1.45 + right_dir * 0.48
		cam_stand.y = 0.18
		await _capture_shot(clean_vp, player, cam_stand, target_pt, "0%d_nyc_ped_%s.jpg" % [hi + 4, cls_name])

	remove_child(nyc)
	nyc.free()
	await get_tree().process_frame

	# 7. Capture 1 shot from test_lab.tscn
	var lab_packed: PackedScene = ResourceLoader.load("res://scenes/test_lab.tscn") as PackedScene
	if lab_packed != null:
		var lab: Node3D = lab_packed.instantiate() as Node3D
		var ls: Node = lab.get_node_or_null("LiveStreamBridge")
		if ls != null:
			ls.set("stream_enabled", false)
		add_child(lab)
		Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		await get_tree().process_frame
		await RenderingServer.frame_post_draw
		var lab_vp: SubViewport = lab.get_node("CleanFeedViewport") as SubViewport
		var lab_img: Image = lab_vp.get_texture().get_image()
		if lab_img != null and not lab_img.is_empty():
			lab_img.save_jpg(_out_dir.path_join("07_test_lab_envA.jpg"), 0.92)
		lab.queue_free()

	print("NYC_SANITY_CAPTURE_DONE dir=%s" % _out_dir)
	await get_tree().create_timer(0.2).timeout
	get_tree().quit(0)


func _capture_shot(clean_vp: SubViewport, player: Node3D, stand_pos: Vector3, look_pt: Vector3, fname: String) -> void:
	player.call("teleport_to", stand_pos, 0.0, 0.0, 0)
	player.call("set_look_at_target", look_pt)
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	await get_tree().process_frame
	await RenderingServer.frame_post_draw
	var img: Image = clean_vp.get_texture().get_image()
	if img == null or img.is_empty():
		push_error("CleanFeedViewport empty image for " + fname)
		return
	var save_path: String = _out_dir.path_join(fname)
	img.save_jpg(save_path, 0.92)
	print("Saved sanity frame: %s (%dx%d)" % [fname, img.get_width(), img.get_height()])

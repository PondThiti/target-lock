extends Control
## Automated clean 640x360 dataset exporter for the `drone` and `missile` aerial classes.
##
## Captures 200 clean RGB JPG images (quality 92, ZERO HUD/crosshair/boxes) across
## 8 anti-leakage sessions (4 Fortress + 4 NYC x 25 frames/session) directly into
## `<repo>/dataset/raw_aerial/` for manual labeling in Label Studio.
## Also saves 4 clean studio closeups of `drone.glb` and `missile.glb` into
## `<repo>/results/aerial_closeup_raw/` and a diagnostic capture manifest into
## `<repo>/results/aerial_capture_manifest.json` (NEVER writing fake labels into dataset/).
##
## Run from repo root (windowed GPU rendering — do NOT pass --headless):
##   godot --path godot_hud res://scenes/batch_capture_aerial.tscn -- --seed 2026

const FORTRESS_SCENE := preload("res://scenes/fortress.tscn")
const NYC_SCENE := preload("res://scenes/nyc_city.tscn")
const DRONE_PREFAB := preload("res://scenes/prefabs/aerial/drone.tscn")
const MISSILE_PREFAB := preload("res://scenes/prefabs/aerial/missile.tscn")

const WORLD_SOLID_LAYER: int = 1
const CAPTURE_WIDTH: int = 640
const CAPTURE_HEIGHT: int = 360
const JPG_QUALITY: float = 0.92
const FRAMES_PER_SESSION: int = 25

# Local AABB half-extents for guaranteed in-frame projection & non-occlusion checks
const DRONE_AABB_MIN := Vector3(-0.34, -0.095, -0.34)
const DRONE_AABB_MAX := Vector3(0.34, 0.145, 0.34)
const MISSILE_AABB_MIN := Vector3(-0.44, -0.44, -1.05)
const MISSILE_AABB_MAX := Vector3(0.44, 0.44, 1.00)

@export var random_seed: int = 2026
@export var auto_quit: bool = true

@onready var clean_viewport: SubViewport = $CleanViewport
@onready var capture_cam: Camera3D = $CleanViewport/CaptureRig/CaptureCamera
@onready var world_holder: Node3D = $CleanViewport/WorldHolder
@onready var aerial_holder: Node3D = $CleanViewport/AerialHolder
@onready var preview_rect: TextureRect = $PreviewRect
@onready var status_label: Label = $OverlayPanel/Margin/VBox/StatusLabel
@onready var progress_bar: ProgressBar = $OverlayPanel/Margin/VBox/ProgressBar

var _output_dir: String = ""
var _results_dir: String = ""
var _capture_closeups: bool = true

var _current_env_name: String = ""
var _current_world: Node3D = null
var _world_env_node: WorldEnvironment = null
var _sun_node: DirectionalLight3D = null

var _drone_inst: Node3D = null
var _missile_inst: Node3D = null


func _ready() -> void:
	_parse_cli_args()

	if DisplayServer.get_name() == "headless":
		push_error("batch_capture_aerial.tscn requires GPU rendering (omit --headless).")
		print("ERROR: batch_capture_aerial requires GPU rendering (omit --headless).")
		get_tree().quit(2)
		return

	var repo_root: String = ProjectSettings.globalize_path("res://").rstrip("/\\").get_base_dir()
	if _output_dir.is_empty():
		_output_dir = repo_root.path_join("dataset").path_join("raw_aerial")
	if _results_dir.is_empty():
		_results_dir = repo_root.path_join("results")

	DirAccess.make_dir_recursive_absolute(_output_dir)
	DirAccess.make_dir_recursive_absolute(_results_dir)

	clean_viewport.size = Vector2i(CAPTURE_WIDTH, CAPTURE_HEIGHT)
	clean_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	capture_cam.cull_mask = 1
	capture_cam.current = true
	if preview_rect != null:
		preview_rect.texture = clean_viewport.get_texture()

	_setup_aerial_prefabs()
	call_deferred("_run_capture")


func _parse_cli_args() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var i: int = 0
	while i < args.size():
		var flag: String = args[i]
		var next_val: String = args[i + 1] if (i + 1 < args.size()) else ""
		match flag:
			"--seed":
				if next_val.is_valid_int():
					random_seed = int(next_val)
					i += 1
			"--out":
				if not next_val.is_empty():
					_output_dir = next_val
					i += 1
			"--results":
				if not next_val.is_empty():
					_results_dir = next_val
					i += 1
			"--no-closeups":
				_capture_closeups = false
			"--no-quit":
				auto_quit = false
		i += 1


func _setup_aerial_prefabs() -> void:
	_drone_inst = DRONE_PREFAB.instantiate() as Node3D
	_drone_inst.name = "CaptureDrone"
	_drone_inst.set("spin_rotors", false)
	_drone_inst.visible = false
	aerial_holder.add_child(_drone_inst)
	_disable_target_colliders(_drone_inst)

	_missile_inst = MISSILE_PREFAB.instantiate() as Node3D
	_missile_inst.name = "CaptureMissile"
	_missile_inst.set("enable_thruster_vfx", false)
	_missile_inst.visible = false
	aerial_holder.add_child(_missile_inst)
	_disable_target_colliders(_missile_inst)


func _disable_target_colliders(node: Node) -> void:
	if node is CollisionObject3D:
		(node as CollisionObject3D).collision_layer = 0
		(node as CollisionObject3D).collision_mask = 0
	if node is CollisionShape3D:
		(node as CollisionShape3D).disabled = true
	for child in node.get_children():
		_disable_target_colliders(child)


func _build_sessions() -> Array[Dictionary]:
	# 8 visually distinct sessions (4 Fortress + 4 NYC) x 25 frames = 200 clean images.
	# Distinct lighting, sky palette, and camera vantage regions prevent cross-session dHash overlap.
	return [
		{
			"env": "fortress",
			"prefix": "fortress_s01",
			"label": "Fortress Bright Daylight",
			"sky_top": Color(0.14, 0.36, 0.72),
			"sky_horizon": Color(0.56, 0.70, 0.84),
			"ground_horizon": Color(0.38, 0.42, 0.46),
			"ambient": Color(0.58, 0.64, 0.72),
			"ambient_energy": 0.40,
			"sun_color": Color(1.0, 0.96, 0.90),
			"sun_energy": 0.96,
			"sun_rot": Vector3(-48.0, 26.0, 0.0),
			"fog_density": 0.0014,
			"fov_range": Vector2(52.0, 62.0),
			"cam_box_min": Vector3(-12.0, 2.0, 4.0),
			"cam_box_max": Vector3(12.0, 5.2, 19.0),
			"yaw_deg_range": Vector2(-42.0, 42.0),
			"pitch_deg_range": Vector2(6.0, 28.0),
		},
		{
			"env": "fortress",
			"prefix": "fortress_s02",
			"label": "Fortress Golden Hour",
			"sky_top": Color(0.18, 0.26, 0.50),
			"sky_horizon": Color(0.88, 0.56, 0.32),
			"ground_horizon": Color(0.44, 0.34, 0.28),
			"ambient": Color(0.76, 0.58, 0.46),
			"ambient_energy": 0.40,
			"sun_color": Color(1.0, 0.72, 0.44),
			"sun_energy": 1.02,
			"sun_rot": Vector3(-19.0, 108.0, 0.0),
			"fog_density": 0.0020,
			"fov_range": Vector2(50.0, 60.0),
			"cam_box_min": Vector3(-21.0, 2.8, -10.0),
			"cam_box_max": Vector3(-11.0, 7.2, 14.0),
			"yaw_deg_range": Vector2(-128.0, -52.0),
			"pitch_deg_range": Vector2(-4.0, 24.0),
		},
		{
			"env": "fortress",
			"prefix": "fortress_s03",
			"label": "Fortress Overcast Upward",
			"sky_top": Color(0.24, 0.32, 0.44),
			"sky_horizon": Color(0.56, 0.62, 0.70),
			"ground_horizon": Color(0.36, 0.39, 0.43),
			"ambient": Color(0.60, 0.65, 0.72),
			"ambient_energy": 0.46,
			"sun_color": Color(0.90, 0.94, 1.0),
			"sun_energy": 0.74,
			"sun_rot": Vector3(-58.0, -52.0, 0.0),
			"fog_density": 0.0020,
			"fov_range": Vector2(54.0, 65.0),
			"cam_box_min": Vector3(-14.0, 1.60, -12.0),
			"cam_box_max": Vector3(14.0, 2.8, 10.0),
			"yaw_deg_range": Vector2(-180.0, 180.0),
			"pitch_deg_range": Vector2(6.0, 26.0),
		},
		{
			"env": "fortress",
			"prefix": "fortress_s04",
			"label": "Fortress Wall & Courtyard Backdrop",
			"sky_top": Color(0.18, 0.38, 0.66),
			"sky_horizon": Color(0.58, 0.68, 0.78),
			"ground_horizon": Color(0.38, 0.40, 0.42),
			"ambient": Color(0.56, 0.60, 0.66),
			"ambient_energy": 0.38,
			"sun_color": Color(1.0, 0.93, 0.84),
			"sun_energy": 0.96,
			"sun_rot": Vector3(-34.0, -128.0, 0.0),
			"fog_density": 0.0014,
			"fov_range": Vector2(48.0, 58.0),
			"cam_box_min": Vector3(11.0, 2.2, -14.0),
			"cam_box_max": Vector3(21.0, 6.4, 14.0),
			"yaw_deg_range": Vector2(58.0, 132.0),
			"pitch_deg_range": Vector2(-8.0, 12.0),
		},
		{
			"env": "nyc",
			"prefix": "nyc_s01",
			"label": "NYC Daytime Avenue Sky",
			"sky_top": Color(0.16, 0.40, 0.78),
			"sky_horizon": Color(0.58, 0.72, 0.86),
			"ground_horizon": Color(0.38, 0.42, 0.48),
			"ambient": Color(0.58, 0.64, 0.72),
			"ambient_energy": 0.40,
			"sun_color": Color(1.0, 0.96, 0.90),
			"sun_energy": 0.94,
			"sun_rot": Vector3(-46.0, 34.0, 0.0),
			"fog_density": 0.0012,
			"fov_range": Vector2(54.0, 64.0),
			"cam_spots": [
				{"pos": Vector3(17.0, 3.2, 26.0), "yaw": Vector2(-22.0, 22.0), "pitch": Vector2(10.0, 34.0)},
				{"pos": Vector3(-17.0, 3.8, -26.0), "yaw": Vector2(158.0, 202.0), "pitch": Vector2(10.0, 34.0)},
				{"pos": Vector3(17.0, 4.4, -10.0), "yaw": Vector2(-24.0, 24.0), "pitch": Vector2(12.0, 34.0)},
				{"pos": Vector3(-17.0, 3.0, 20.0), "yaw": Vector2(-24.0, 24.0), "pitch": Vector2(12.0, 36.0)},
			],
		},
		{
			"env": "nyc",
			"prefix": "nyc_s02",
			"label": "NYC Skyscraper Glass Backdrop",
			"sky_top": Color(0.20, 0.40, 0.70),
			"sky_horizon": Color(0.54, 0.66, 0.78),
			"ground_horizon": Color(0.36, 0.40, 0.46),
			"ambient": Color(0.56, 0.62, 0.70),
			"ambient_energy": 0.38,
			"sun_color": Color(0.98, 0.94, 0.88),
			"sun_energy": 0.92,
			"sun_rot": Vector3(-36.0, -48.0, 0.0),
			"fog_density": 0.0014,
			"fov_range": Vector2(48.0, 58.0),
			"cam_spots": [
				{"pos": Vector3(17.0, 12.5, 17.0), "yaw": Vector2(-180.0, 180.0), "pitch": Vector2(-6.0, 18.0)},
				{"pos": Vector3(-17.0, 14.5, 17.0), "yaw": Vector2(-180.0, 180.0), "pitch": Vector2(-6.0, 16.0)},
				{"pos": Vector3(17.0, 13.5, -17.0), "yaw": Vector2(-180.0, 180.0), "pitch": Vector2(-6.0, 16.0)},
				{"pos": Vector3(-17.0, 11.0, -17.0), "yaw": Vector2(-180.0, 180.0), "pitch": Vector2(-4.0, 18.0)},
			],
		},
		{
			"env": "nyc",
			"prefix": "nyc_s03",
			"label": "NYC Street-Level Upward Golden",
			"sky_top": Color(0.18, 0.28, 0.54),
			"sky_horizon": Color(0.86, 0.58, 0.36),
			"ground_horizon": Color(0.42, 0.34, 0.28),
			"ambient": Color(0.74, 0.60, 0.48),
			"ambient_energy": 0.42,
			"sun_color": Color(1.0, 0.76, 0.50),
			"sun_energy": 0.98,
			"sun_rot": Vector3(-22.0, -68.0, 0.0),
			"fog_density": 0.0016,
			"fov_range": Vector2(54.0, 64.0),
			"cam_spots": [
				{"pos": Vector3(-24.0, 1.85, 17.0), "yaw": Vector2(-115.0, -65.0), "pitch": Vector2(16.0, 42.0)},
				{"pos": Vector3(24.0, 1.85, -17.0), "yaw": Vector2(65.0, 115.0), "pitch": Vector2(16.0, 42.0)},
				{"pos": Vector3(-6.0, 1.85, 17.0), "yaw": Vector2(-120.0, 120.0), "pitch": Vector2(18.0, 44.0)},
				{"pos": Vector3(6.0, 1.85, -17.0), "yaw": Vector2(-120.0, 120.0), "pitch": Vector2(18.0, 44.0)},
			],
		},
		{
			"env": "nyc",
			"prefix": "nyc_s04",
			"label": "NYC Rooftop Drone Overlook",
			"sky_top": Color(0.28, 0.42, 0.60),
			"sky_horizon": Color(0.62, 0.68, 0.76),
			"ground_horizon": Color(0.40, 0.44, 0.48),
			"ambient": Color(0.62, 0.66, 0.74),
			"ambient_energy": 0.44,
			"sun_color": Color(0.96, 0.97, 1.0),
			"sun_energy": 0.84,
			"sun_rot": Vector3(-56.0, 135.0, 0.0),
			"fog_density": 0.0014,
			"fov_range": Vector2(52.0, 62.0),
			"cam_spots": [
				{"pos": Vector3(17.0, 28.0, 44.0), "yaw": Vector2(-38.0, 38.0), "pitch": Vector2(-16.0, 12.0)},
				{"pos": Vector3(-17.0, 30.0, -44.0), "yaw": Vector2(142.0, 218.0), "pitch": Vector2(-16.0, 12.0)},
				{"pos": Vector3(-44.0, 26.0, 17.0), "yaw": Vector2(-128.0, -52.0), "pitch": Vector2(-14.0, 12.0)},
				{"pos": Vector3(44.0, 29.0, -17.0), "yaw": Vector2(52.0, 128.0), "pitch": Vector2(-14.0, 12.0)},
			],
		},
	]


func _load_environment_world(env_name: String) -> void:
	if _current_env_name == env_name and _current_world != null:
		return

	if _current_world != null:
		world_holder.remove_child(_current_world)
		_current_world.queue_free()
		_current_world = null
		_world_env_node = null
		_sun_node = null
		await get_tree().process_frame

	var packed: PackedScene = FORTRESS_SCENE if env_name == "fortress" else NYC_SCENE
	var inst: Node3D = packed.instantiate() as Node3D
	inst.set_script(null)  # Disable runtime gameplay controller script cleanly!

	# Strip HUD, Player, LiveStreamBridge, RespawnManager, AutoTurret, and ground targets
	# so ONLY the real 3D Fortress/NYC architecture, streets, sky & sun render cleanly.
	var strip_names: Array[String] = [
		"HUDLayer",
		"Player",
		"LiveStreamBridge",
		"TargetRespawnManager",
		"CleanFeedViewport",
		"AutoTurret",
		"RangeTargets",
		"MovingRails",
		"PatrolPersonnel",
		"AerialThreatManager",
		"StreetTargets",
		"Pedestrians",
	]
	for n_name in strip_names:
		var child: Node = inst.get_node_or_null(n_name)
		if child != null:
			inst.remove_child(child)
			child.queue_free()

	world_holder.add_child(inst)
	_current_world = inst
	_current_env_name = env_name
	_world_env_node = inst.get_node_or_null("WorldEnvironment") as WorldEnvironment
	_sun_node = inst.get_node_or_null("SunLight") as DirectionalLight3D

	# Wait 2 physics frames & 1 render frame so static colliders index in CleanViewport.world_3d!
	await get_tree().physics_frame
	await get_tree().physics_frame
	await get_tree().process_frame
	await RenderingServer.frame_post_draw


func _apply_session_lighting(sess: Dictionary) -> void:
	if _world_env_node != null and _world_env_node.environment != null:
		var env: Environment = _world_env_node.environment.duplicate() as Environment
		if env.sky != null and env.sky.sky_material is ProceduralSkyMaterial:
			var sky_dup: Sky = env.sky.duplicate() as Sky
			var sm: ProceduralSkyMaterial = (env.sky.sky_material as ProceduralSkyMaterial).duplicate() as ProceduralSkyMaterial
			sm.sky_top_color = sess["sky_top"]
			sm.sky_horizon_color = sess["sky_horizon"]
			sm.ground_horizon_color = sess["ground_horizon"]
			sky_dup.sky_material = sm
			env.sky = sky_dup
		env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
		env.ambient_light_color = sess["ambient"]
		env.ambient_light_energy = float(sess["ambient_energy"])
		env.tonemap_mode = Environment.TONE_MAPPER_ACES
		env.fog_enabled = true
		env.fog_light_color = sess["sky_horizon"]
		env.fog_density = float(sess["fog_density"])
		_world_env_node.environment = env

	if _sun_node != null:
		_sun_node.light_color = sess["sun_color"]
		_sun_node.light_energy = float(sess["sun_energy"])
		_sun_node.rotation_degrees = sess["sun_rot"]


func _sample_camera_pose(sess: Dictionary, rng: RandomNumberGenerator) -> void:
	var fov_rng: Vector2 = sess["fov_range"]
	capture_cam.fov = rng.randf_range(fov_rng.x, fov_rng.y)

	if sess.has("cam_spots"):
		var spots: Array = sess["cam_spots"]
		var sp: Dictionary = spots[rng.randi() % spots.size()]
		var base_pos: Vector3 = sp["pos"]
		var jitter := Vector3(rng.randf_range(-2.6, 2.6), rng.randf_range(-0.6, 1.4), rng.randf_range(-2.6, 2.6))
		capture_cam.global_position = base_pos + jitter
		var y_rng: Vector2 = sp["yaw"]
		var p_rng: Vector2 = sp["pitch"]
		var yaw_deg: float = rng.randf_range(y_rng.x, y_rng.y)
		var pitch_deg: float = rng.randf_range(p_rng.x, p_rng.y)
		var roll_deg: float = rng.randf_range(-3.0, 3.0)
		capture_cam.rotation_degrees = Vector3(pitch_deg, yaw_deg, roll_deg)
	else:
		var bmin: Vector3 = sess["cam_box_min"]
		var bmax: Vector3 = sess["cam_box_max"]
		capture_cam.global_position = Vector3(
			rng.randf_range(bmin.x, bmax.x),
			rng.randf_range(bmin.y, bmax.y),
			rng.randf_range(bmin.z, bmax.z)
		)
		var y_rng2: Vector2 = sess["yaw_deg_range"]
		var p_rng2: Vector2 = sess["pitch_deg_range"]
		capture_cam.rotation_degrees = Vector3(
			rng.randf_range(p_rng2.x, p_rng2.y),
			rng.randf_range(y_rng2.x, y_rng2.y),
			rng.randf_range(-3.0, 3.0)
		)


func _project_world_aabb(xform: Transform3D, aabb_min: Vector3, aabb_max: Vector3) -> Dictionary:
	var cam_inv: Transform3D = capture_cam.global_transform.affine_inverse()
	var aspect: float = float(CAPTURE_WIDTH) / float(CAPTURE_HEIGHT)
	var tan_half_v: float = tan(deg_to_rad(capture_cam.fov) * 0.5)
	var tan_half_h: float = tan_half_v * aspect

	var min_x: float = 1e9
	var min_y: float = 1e9
	var max_x: float = -1e9
	var max_y: float = -1e9
	var world_corners: Array[Vector3] = []

	for ix in [0, 1]:
		for iy in [0, 1]:
			for iz in [0, 1]:
				var local_c := Vector3(
					aabb_min.x if ix == 0 else aabb_max.x,
					aabb_min.y if iy == 0 else aabb_max.y,
					aabb_min.z if iz == 0 else aabb_max.z
				)
				var wc: Vector3 = xform * local_c
				world_corners.append(wc)
				var lc: Vector3 = cam_inv * wc
				if lc.z >= -1.0:
					return {"valid": false}
				var ndc_x: float = lc.x / (-lc.z * tan_half_h)
				var ndc_y: float = -lc.y / (-lc.z * tan_half_v)
				var px: float = (0.5 + 0.5 * ndc_x) * float(CAPTURE_WIDTH)
				var py: float = (0.5 + 0.5 * ndc_y) * float(CAPTURE_HEIGHT)
				min_x = minf(min_x, px)
				min_y = minf(min_y, py)
				max_x = maxf(max_x, px)
				max_y = maxf(max_y, py)

	return {
		"valid": true,
		"rect": Rect2(min_x, min_y, max_x - min_x, max_y - min_y),
		"corners": world_corners,
	}


func _has_clear_los_points(points: Array[Vector3]) -> bool:
	var w3d: World3D = clean_viewport.world_3d
	if w3d == null or w3d.direct_space_state == null:
		return true
	var space: PhysicsDirectSpaceState3D = w3d.direct_space_state
	var origin: Vector3 = capture_cam.global_position
	for pt in points:
		var q := PhysicsRayQueryParameters3D.create(origin, pt, WORLD_SOLID_LAYER)
		q.collide_with_bodies = true
		q.collide_with_areas = false
		var hit: Dictionary = space.intersect_ray(q)
		if not hit.is_empty():
			return false
	return true


func _sample_target_placement(
	cls_name: String,
	rng: RandomNumberGenerator,
	avoid_rect: Rect2 = Rect2(),
	ndc_x_override: Vector2 = Vector2(-0.68, 0.68)
) -> Dictionary:
	var aspect: float = float(CAPTURE_WIDTH) / float(CAPTURE_HEIGHT)
	var tan_half_v: float = tan(deg_to_rad(capture_cam.fov) * 0.5)
	var tan_half_h: float = tan_half_v * aspect
	var cam_pos: Vector3 = capture_cam.global_position
	var cam_fwd: Vector3 = -capture_cam.global_transform.basis.z.normalized()
	var cam_right: Vector3 = capture_cam.global_transform.basis.x.normalized()
	var cam_up: Vector3 = capture_cam.global_transform.basis.y.normalized()

	var is_drone: bool = (cls_name == "drone")
	var aabb_min: Vector3 = DRONE_AABB_MIN if is_drone else MISSILE_AABB_MIN
	var aabb_max: Vector3 = DRONE_AABB_MAX if is_drone else MISSILE_AABB_MAX

	for attempt in range(48):
		var dist: float = rng.randf_range(2.3, 8.6) if is_drone else rng.randf_range(4.2, 14.2)
		if attempt > 28:
			# Pull closer to mid-range on retry to guarantee clear LOS & readable pixel size
			dist = rng.randf_range(2.6, 5.8) if is_drone else rng.randf_range(4.6, 9.4)

		var nx: float = rng.randf_range(ndc_x_override.x, ndc_x_override.y)
		var ny: float = rng.randf_range(-0.56, 0.56)
		var world_pos: Vector3 = (
			cam_pos
			+ cam_fwd * dist
			+ cam_right * (nx * dist * tan_half_h)
			+ cam_up * (ny * dist * tan_half_v)
		)
		if world_pos.y < 1.2:
			continue

		var rot_basis := Basis.IDENTITY
		if is_drone:
			var yaw: float = rng.randf_range(0.0, TAU)
			var pitch: float = deg_to_rad(rng.randf_range(-28.0, 28.0))
			var roll: float = deg_to_rad(rng.randf_range(-28.0, 28.0))
			rot_basis = Basis.from_euler(Vector3(pitch, yaw, roll))
		else:
			# 4 varied missile flight attitudes relative to camera
			var mode_idx: int = rng.randi() % 4
			var base_dir: Vector3 = cam_fwd
			match mode_idx:
				0:
					# Crossing horizontally left or right with slight dive/climb
					var dir_sign: float = -1.0 if (rng.randi() % 2 == 0) else 1.0
					base_dir = (cam_right * dir_sign + cam_fwd * rng.randf_range(-0.35, 0.35) + Vector3.UP * rng.randf_range(-0.28, 0.28)).normalized()
				1:
					# Diving obliquely toward camera (classic incoming intercept!)
					base_dir = (-cam_fwd * 0.72 + cam_right * rng.randf_range(-0.58, 0.58) + Vector3.DOWN * rng.randf_range(0.18, 0.55)).normalized()
				2:
					# Climbing / oblique launch away or across
					base_dir = (cam_right * rng.randf_range(-0.85, 0.85) + cam_fwd * rng.randf_range(-0.45, 0.55) + Vector3.UP * rng.randf_range(0.25, 0.65)).normalized()
				_:
					# Free oblique 3/4 angle
					base_dir = Vector3(rng.randf_range(-1.0, 1.0), rng.randf_range(-0.65, 0.65), rng.randf_range(-1.0, 1.0)).normalized()
			if base_dir.length_squared() < 0.01:
				base_dir = cam_right
			var up_ref: Vector3 = Vector3.UP if absf(base_dir.dot(Vector3.UP)) < 0.92 else Vector3.RIGHT
			rot_basis = Basis.looking_at(base_dir, up_ref)
			rot_basis = rot_basis.rotated(base_dir, rng.randf_range(0.0, TAU))

		var xform := Transform3D(rot_basis, world_pos)
		var proj: Dictionary = _project_world_aabb(xform, aabb_min, aabb_max)
		if not bool(proj.get("valid", false)):
			continue
		var rect: Rect2 = proj["rect"]

		# Strict inside-frame margin check (never clipped off-screen!)
		if rect.position.x < 18.0 or rect.end.x > float(CAPTURE_WIDTH) - 18.0:
			continue
		if rect.position.y < 14.0 or rect.end.y > float(CAPTURE_HEIGHT) - 14.0:
			continue

		# Readable pixel dimension bounds (crisp for Label Studio & YOLO26n multi-scale learning!)
		var min_dim: float = minf(rect.size.x, rect.size.y)
		var max_dim: float = maxf(rect.size.x, rect.size.y)
		if is_drone:
			if rect.size.x < 44.0 or rect.size.y < 30.0 or max_dim > 310.0:
				continue
		else:
			if max_dim < 68.0 or min_dim < 30.0 or max_dim > 370.0:
				continue

		# Non-overlap check against paired target in "both" frames
		if avoid_rect.size.x > 0.0 and rect.grow(22.0).intersects(avoid_rect):
			continue

		# Verify 5-point clear line of sight (center + 4 extrema points) so walls/buildings never occlude!
		var los_pts: Array[Vector3] = [world_pos]
		if is_drone:
			los_pts.append(xform * Vector3(-0.30, 0.02, 0.0))
			los_pts.append(xform * Vector3(0.30, 0.02, 0.0))
			los_pts.append(xform * Vector3(0.0, 0.02, -0.30))
			los_pts.append(xform * Vector3(0.0, 0.02, 0.30))
		else:
			los_pts.append(xform * Vector3(0.0, 0.0, -0.96))
			los_pts.append(xform * Vector3(0.0, 0.0, 0.90))
			los_pts.append(xform * Vector3(0.36, 0.0, 0.20))
			los_pts.append(xform * Vector3(-0.36, 0.0, 0.20))

		if not _has_clear_los_points(los_pts):
			continue

		return {
			"ok": true,
			"transform": xform,
			"rect": rect,
			"dist": dist,
		}

	return {"ok": false}


func _build_session_compositions(rng: RandomNumberGenerator) -> Array[String]:
	# Exact 25-frame composition per session:
	# 9 solo drone, 9 solo missile, 5 drone+missile pair, 2 hard-negative empty background
	var comps: Array[String] = []
	for _i in range(9):
		comps.append("drone")
	for _i in range(9):
		comps.append("missile")
	for _i in range(5):
		comps.append("both")
	for _i in range(2):
		comps.append("empty")
	# Deterministic Fisher-Yates shuffle
	for i in range(comps.size() - 1, 0, -1):
		var j: int = rng.randi_range(0, i)
		var tmp: String = comps[i]
		comps[i] = comps[j]
		comps[j] = tmp
	return comps


func _run_capture() -> void:
	var sessions: Array[Dictionary] = _build_sessions()
	var total_frames: int = sessions.size() * FRAMES_PER_SESSION
	progress_bar.max_value = float(total_frames)
	progress_bar.value = 0.0

	var rng := RandomNumberGenerator.new()
	rng.seed = random_seed

	print("Aerial batch capture starting: %d clean frames (%dx%d) across %d sessions -> %s" % [
		total_frames, CAPTURE_WIDTH, CAPTURE_HEIGHT, sessions.size(), _output_dir
	])

	var manifest_entries: Array[Dictionary] = []
	var counts := {"drone": 0, "missile": 0, "both": 0, "empty": 0}
	var saved: int = 0

	for s_idx in range(sessions.size()):
		var sess: Dictionary = sessions[s_idx]
		var env_name: String = String(sess["env"])
		var prefix: String = String(sess["prefix"])

		await _load_environment_world(env_name)
		_apply_session_lighting(sess)

		var comps: Array[String] = _build_session_compositions(rng)

		for f_idx in range(FRAMES_PER_SESSION):
			var comp: String = comps[f_idx]
			var fname: String = "%s_%04d.jpg" % [prefix, f_idx + 1]

			var placed_ok: bool = false
			var drone_info: Dictionary = {}
			var missile_info: Dictionary = {}

			for cam_try in range(18):
				_sample_camera_pose(sess, rng)
				if comp == "empty":
					# Keep empty hard-negative frames pitched near horizon/buildings (never blank pure sky)
					capture_cam.rotation_degrees.x = clampf(capture_cam.rotation_degrees.x, -10.0, 14.0)
					# Ensure empty camera is not staring point-blank into a wall (< 5.0m away)
					var fwd_pt: Vector3 = capture_cam.global_position - capture_cam.global_transform.basis.z * 5.0
					if _has_clear_los_points([fwd_pt]) or cam_try == 17:
						placed_ok = true
						break
				elif comp == "drone":
					drone_info = _sample_target_placement("drone", rng)
					if bool(drone_info.get("ok", false)):
						placed_ok = true
						break
				elif comp == "missile":
					missile_info = _sample_target_placement("missile", rng)
					if bool(missile_info.get("ok", false)):
						placed_ok = true
						break
				elif comp == "both":
					var left_first: bool = (rng.randi() % 2 == 0)
					var d_zone: Vector2 = Vector2(-0.72, -0.05) if left_first else Vector2(0.05, 0.72)
					var m_zone: Vector2 = Vector2(0.05, 0.72) if left_first else Vector2(-0.72, -0.05)
					drone_info = _sample_target_placement("drone", rng, Rect2(), d_zone)
					if bool(drone_info.get("ok", false)):
						missile_info = _sample_target_placement("missile", rng, drone_info["rect"], m_zone)
						if bool(missile_info.get("ok", false)):
							placed_ok = true
							break

			if not placed_ok:
				push_error("Failed to place aerial composition '%s' at %s" % [comp, fname])
				print("CAPTURE_PLACEMENT_ERROR: %s (%s)" % [fname, comp])
				get_tree().quit(3)
				return

			# Apply visible targets cleanly
			_drone_inst.visible = (comp == "drone" or comp == "both")
			if _drone_inst.visible:
				_drone_inst.global_transform = drone_info["transform"]
				if _drone_inst.has_method("set_rotor_angle"):
					_drone_inst.call("set_rotor_angle", rng.randf_range(0.0, TAU))

			_missile_inst.visible = (comp == "missile" or comp == "both")
			if _missile_inst.visible:
				_missile_inst.global_transform = missile_info["transform"]
				if _missile_inst.has_method("set_thruster_enabled"):
					_missile_inst.call("set_thruster_enabled", false)

			# Let renderer settle for clean 640x360 frame
			await get_tree().process_frame
			await RenderingServer.frame_post_draw

			var img: Image = clean_viewport.get_texture().get_image()
			if img == null or img.is_empty():
				push_error("CleanViewport returned empty image at %s" % fname)
				get_tree().quit(1)
				return
			if img.get_width() != CAPTURE_WIDTH or img.get_height() != CAPTURE_HEIGHT:
				img.resize(CAPTURE_WIDTH, CAPTURE_HEIGHT, Image.INTERPOLATE_LANCZOS)

			var abs_path: String = _output_dir.path_join(fname)
			var err: Error = img.save_jpg(abs_path, JPG_QUALITY)
			if err != OK:
				push_error("Failed to save %s (err=%d)" % [abs_path, err])
				get_tree().quit(1)
				return

			saved += 1
			counts[comp] = int(counts[comp]) + 1

			var entry: Dictionary = {
				"filename": fname,
				"session": prefix,
				"env": env_name,
				"session_label": String(sess["label"]),
				"composition": comp,
			}
			if _drone_inst.visible:
				var dr: Rect2 = drone_info["rect"]
				entry["drone_px"] = [roundf(dr.size.x), roundf(dr.size.y)]
				entry["drone_dist_m"] = snappedf(float(drone_info["dist"]), 0.01)
			if _missile_inst.visible:
				var mr: Rect2 = missile_info["rect"]
				entry["missile_px"] = [roundf(mr.size.x), roundf(mr.size.y)]
				entry["missile_dist_m"] = snappedf(float(missile_info["dist"]), 0.01)
			manifest_entries.append(entry)

			progress_bar.value = float(saved)
			status_label.text = "Aerial Clean Capture: %d / %d  (%s | %s)" % [
				saved, total_frames, fname, comp.to_upper()
			]
			if saved % 25 == 0 or saved == total_frames:
				print("Saved %d / %d -> %s (%s)" % [saved, total_frames, fname, comp])

	# Save diagnostic capture manifest in results/ (NEVER in dataset/raw_aerial/)
	var manifest_payload := {
		"total_images": saved,
		"resolution": [CAPTURE_WIDTH, CAPTURE_HEIGHT],
		"seed": random_seed,
		"sessions": sessions.size(),
		"frames_per_session": FRAMES_PER_SESSION,
		"counts": counts,
		"images": manifest_entries,
	}
	var manifest_path: String = _results_dir.path_join("aerial_capture_manifest.json")
	var mf := FileAccess.open(manifest_path, FileAccess.WRITE)
	if mf != null:
		mf.store_string(JSON.stringify(manifest_payload, "\t"))
		mf.close()

	if _capture_closeups:
		await _capture_studio_closeups()

	print("AERIAL_CAPTURE_DONE saved=%d drone=%d missile=%d both=%d empty=%d dir=%s" % [
		saved, counts["drone"], counts["missile"], counts["both"], counts["empty"], _output_dir
	])
	status_label.text = "DONE: Saved %d clean 640x360 images to %s" % [saved, _output_dir]

	if auto_quit:
		await get_tree().create_timer(0.35).timeout
		get_tree().quit(0)


func _capture_studio_closeups() -> void:
	# Remove world geometry and build a clean studio backdrop inside CleanViewport
	# to capture 4 crisp closeup PNGs of `drone.glb` and `missile.glb`.
	if _current_world != null:
		world_holder.remove_child(_current_world)
		_current_world.queue_free()
		_current_world = null
		await get_tree().process_frame

	var studio := Node3D.new()
	studio.name = "CloseupStudio"
	world_holder.add_child(studio)

	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sm := ProceduralSkyMaterial.new()
	sm.sky_top_color = Color(0.14, 0.22, 0.34)
	sm.sky_horizon_color = Color(0.34, 0.44, 0.56)
	sm.ground_bottom_color = Color(0.12, 0.15, 0.20)
	sm.ground_horizon_color = Color(0.24, 0.30, 0.38)
	sky.sky_material = sm
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.74, 0.78, 0.84)
	env.ambient_light_energy = 0.62
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	var we := WorldEnvironment.new()
	we.environment = env
	studio.add_child(we)

	var key_light := DirectionalLight3D.new()
	key_light.light_color = Color(1.0, 0.97, 0.93)
	key_light.light_energy = 1.25
	key_light.rotation_degrees = Vector3(-38.0, 35.0, 0.0)
	studio.add_child(key_light)

	var rim_light := DirectionalLight3D.new()
	rim_light.light_color = Color(0.68, 0.84, 1.0)
	rim_light.light_energy = 0.65
	rim_light.rotation_degrees = Vector3(-18.0, -145.0, 0.0)
	studio.add_child(rim_light)

	var out_raw_dir: String = _results_dir.path_join("aerial_closeup_raw")
	DirAccess.make_dir_recursive_absolute(out_raw_dir)
	clean_viewport.size = Vector2i(960, 540)
	await get_tree().process_frame

	var shots: Array[Dictionary] = [
		{
			"file": "closeup_drone_front34.png",
			"target": "drone",
			"cam_pos": Vector3(0.54, 0.34, -0.64),
			"look_at": Vector3(0.0, 0.02, 0.0),
			"fov": 44.0,
		},
		{
			"file": "closeup_drone_side.png",
			"target": "drone",
			"cam_pos": Vector3(0.82, 0.08, -0.06),
			"look_at": Vector3(0.0, 0.01, 0.0),
			"fov": 40.0,
		},
		{
			"file": "closeup_missile_front34.png",
			"target": "missile",
			"cam_pos": Vector3(1.52, 0.62, -1.62),
			"look_at": Vector3(0.0, 0.0, -0.04),
			"fov": 44.0,
		},
		{
			"file": "closeup_missile_side.png",
			"target": "missile",
			"cam_pos": Vector3(2.38, 0.14, -0.02),
			"look_at": Vector3(0.0, 0.0, -0.02),
			"fov": 42.0,
		},
	]

	_drone_inst.global_transform = Transform3D.IDENTITY
	if _drone_inst.has_method("set_rotor_angle"):
		_drone_inst.call("set_rotor_angle", 0.45)
	_missile_inst.global_transform = Transform3D.IDENTITY
	if _missile_inst.has_method("set_thruster_enabled"):
		_missile_inst.call("set_thruster_enabled", false)

	for sh in shots:
		_drone_inst.visible = (String(sh["target"]) == "drone")
		_missile_inst.visible = (String(sh["target"]) == "missile")
		capture_cam.fov = float(sh["fov"])
		capture_cam.global_position = sh["cam_pos"]
		capture_cam.look_at(sh["look_at"], Vector3.UP)

		await get_tree().process_frame
		await RenderingServer.frame_post_draw

		var img: Image = clean_viewport.get_texture().get_image()
		if img != null and not img.is_empty():
			img.save_png(out_raw_dir.path_join(String(sh["file"])))

	print("AERIAL_CLOSEUPS_DONE dir=%s" % out_raw_dir)

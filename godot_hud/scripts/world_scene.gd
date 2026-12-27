extends Node3D
## Procedural 3D world for YOLO26 dataset capture and live HUD inference.
##
## Renders three distinct environments (envA, envB, envC) with per-session
## lighting/material/clutter shifts and spawns realistic procedural 3D meshes
## for the three canonical classes: `bottle`, `cup`, and `cell phone`.
##
## Always mounted inside a clean SubViewport so captured/streamed frames have
## zero HUD overlays.

const CaptureLogicScript := preload("res://scripts/capture_logic.gd")

enum CameraMode { FPS, DRONE }

const PITCH_MIN: float = -1.45
const PITCH_MAX: float = 1.35

@export var interactive_camera_enabled: bool = true:
	set(value):
		interactive_camera_enabled = value
		if not value:
			_auto_capture_grace_timer = 0.0
			_headless_mouse_captured = false
			if is_inside_tree() and Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED:
				Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)

@export var camera_mode: CameraMode = CameraMode.FPS
@export var move_speed: float = 1.6
@export var mouse_sensitivity: float = 0.0035
@export var key_look_speed: float = 1.6

@onready var camera: Camera3D = $Camera3D
@onready var world_env: WorldEnvironment = $WorldEnvironment
@onready var key_light: DirectionalLight3D = $KeyLight
@onready var fill_light: OmniLight3D = $FillLight
@onready var env_root: Node3D = $EnvironmentRoot
@onready var clutter_root: Node3D = $ClutterRoot
@onready var targets_root: Node3D = $TargetsRoot

var current_env: String = "envA"
var current_session_num: int = 1
var current_session_seed: int = 4201

var _table_top_y: float = 0.0
var _yaw: float = 0.0
var _pitch: float = -0.35
var _fps_eye_y: float = 0.58
var _user_unlocked_mouse: bool = false
var _headless_mouse_captured: bool = false
var _auto_capture_grace_timer: float = 1.5
var _last_handled_event_id: int = -1
var _default_cam_pos: Vector3 = Vector3(0.0, 0.58, 1.35)
var _default_cam_target: Vector3 = Vector3(0.0, 0.12, 0.0)


func _ready() -> void:
	_setup_world_environment()
	configure_session(current_env, current_session_num, current_session_seed)
	randomize_targets_interactive(current_session_seed + 11, false)
	reset_camera()
	if interactive_camera_enabled:
		capture_mouse()
		call_deferred("_deferred_auto_capture")


func _deferred_auto_capture() -> void:
	if interactive_camera_enabled and not _user_unlocked_mouse:
		capture_mouse()


func _notification(what: int) -> void:
	if not interactive_camera_enabled:
		return
	match what:
		NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_WM_WINDOW_FOCUS_IN:
			handle_window_focus_changed(true)
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			handle_window_focus_changed(false)


func handle_window_focus_changed(focused: bool) -> void:
	if not interactive_camera_enabled:
		return
	if focused:
		if not _user_unlocked_mouse:
			call_deferred("capture_mouse")
	else:
		release_mouse(false)


func capture_mouse() -> void:
	if not interactive_camera_enabled:
		return
	_user_unlocked_mouse = false
	_headless_mouse_captured = true
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)


func release_mouse(user_initiated: bool = false) -> void:
	if user_initiated:
		_user_unlocked_mouse = true
		_auto_capture_grace_timer = 0.0
	_headless_mouse_captured = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)


func toggle_mouse_capture() -> void:
	if not interactive_camera_enabled:
		return
	if is_mouse_captured():
		release_mouse(true)
	else:
		capture_mouse()


func is_mouse_captured() -> bool:
	if DisplayServer.get_name() == "headless":
		return _headless_mouse_captured
	return Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED


func is_drone_mode() -> bool:
	return camera_mode == CameraMode.DRONE


func get_camera_mode_name() -> String:
	return "DRONE" if camera_mode == CameraMode.DRONE else "FPS"


func toggle_camera_mode() -> void:
	if camera_mode == CameraMode.FPS:
		camera_mode = CameraMode.DRONE
	else:
		camera_mode = CameraMode.FPS
		if camera != null:
			_fps_eye_y = clampf(camera.position.y, 0.28, 1.35)
			camera.position.y = _fps_eye_y


func _setup_world_environment() -> void:
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.55, 0.58, 0.62)
	env.ambient_light_energy = 0.45
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	world_env.environment = env


func handle_camera_input(event: InputEvent) -> bool:
	if not interactive_camera_enabled or event == null:
		return false

	var eid: int = event.get_instance_id()
	if eid == _last_handled_event_id:
		return false

	if event is InputEventMouseMotion:
		if is_mouse_captured():
			_last_handled_event_id = eid
			var mm: InputEventMouseMotion = event
			_yaw -= mm.relative.x * mouse_sensitivity
			_pitch = clampf(_pitch - mm.relative.y * mouse_sensitivity, PITCH_MIN, PITCH_MAX)
			_apply_camera_angles()
			return true
		return false

	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and not is_mouse_captured():
			_last_handled_event_id = eid
			capture_mouse()
			return true
		return false

	if event is InputEventKey:
		var ke: InputEventKey = event
		if not ke.pressed or ke.echo:
			return false
		match ke.keycode:
			KEY_ESCAPE, KEY_TAB:
				_last_handled_event_id = eid
				toggle_mouse_capture()
				return true
			KEY_V:
				_last_handled_event_id = eid
				toggle_camera_mode()
				return true
			KEY_R:
				_last_handled_event_id = eid
				reset_camera()
				return true

	return false


func _input(event: InputEvent) -> void:
	if handle_camera_input(event):
		var vp: Viewport = get_viewport()
		if vp != null:
			vp.set_input_as_handled()


func _process(delta: float) -> void:
	if not interactive_camera_enabled:
		return

	if _auto_capture_grace_timer > 0.0:
		_auto_capture_grace_timer -= delta
		if not _user_unlocked_mouse and not is_mouse_captured():
			if DisplayServer.get_name() != "headless" and DisplayServer.window_is_focused():
				capture_mouse()

	var move_dir := Vector3.ZERO
	if camera_mode == CameraMode.FPS:
		var fwd_3d: Vector3 = -camera.global_transform.basis.z
		var forward := Vector3(fwd_3d.x, 0.0, fwd_3d.z)
		if forward.length_squared() > 0.0001:
			forward = forward.normalized()
		var right_3d: Vector3 = camera.global_transform.basis.x
		var right := Vector3(right_3d.x, 0.0, right_3d.z)
		if right.length_squared() > 0.0001:
			right = right.normalized()

		if Input.is_key_pressed(KEY_W):
			move_dir += forward
		if Input.is_key_pressed(KEY_S):
			move_dir -= forward
		if Input.is_key_pressed(KEY_D):
			move_dir += right
		if Input.is_key_pressed(KEY_A):
			move_dir -= right
	else:
		var forward: Vector3 = -camera.global_transform.basis.z
		var right: Vector3 = camera.global_transform.basis.x

		if Input.is_key_pressed(KEY_W):
			move_dir += forward
		if Input.is_key_pressed(KEY_S):
			move_dir -= forward
		if Input.is_key_pressed(KEY_D):
			move_dir += right
		if Input.is_key_pressed(KEY_A):
			move_dir -= right
		if Input.is_key_pressed(KEY_SPACE) or Input.is_key_pressed(KEY_E):
			move_dir += Vector3.UP
		if Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_Q):
			move_dir -= Vector3.UP

	if move_dir.length_squared() > 0.0001:
		camera.position += move_dir.normalized() * move_speed * delta
		camera.position.x = clampf(camera.position.x, -2.4, 2.4)
		camera.position.z = clampf(camera.position.z, -1.4, 2.8)
		if camera_mode == CameraMode.FPS:
			camera.position.y = _fps_eye_y
		else:
			camera.position.y = clampf(camera.position.y, 0.14, 1.85)

	var yaw_delta: float = 0.0
	var pitch_delta: float = 0.0
	if Input.is_key_pressed(KEY_LEFT):
		yaw_delta += key_look_speed * delta
	if Input.is_key_pressed(KEY_RIGHT):
		yaw_delta -= key_look_speed * delta
	if Input.is_key_pressed(KEY_UP):
		pitch_delta += key_look_speed * delta
	if Input.is_key_pressed(KEY_DOWN):
		pitch_delta -= key_look_speed * delta

	if absf(yaw_delta) > 0.0 or absf(pitch_delta) > 0.0:
		_yaw += yaw_delta
		_pitch = clampf(_pitch + pitch_delta, PITCH_MIN, PITCH_MAX)
		_apply_camera_angles()


func reset_camera() -> void:
	camera.position = _default_cam_pos
	_fps_eye_y = clampf(_default_cam_pos.y, 0.28, 1.35)
	camera.look_at(_default_cam_target, Vector3.UP)
	_sync_angles_from_camera()


func _sync_angles_from_camera() -> void:
	var euler: Vector3 = camera.rotation
	_pitch = clampf(euler.x, PITCH_MIN, PITCH_MAX)
	_yaw = euler.y


func _apply_camera_angles() -> void:
	camera.rotation = Vector3(_pitch, _yaw, 0.0)


func configure_session(env_name: String, session_num: int, session_seed: int) -> void:
	current_env = CaptureLogicScript.sanitize_env_name(env_name)
	current_session_num = maxi(1, session_num)
	current_session_seed = session_seed

	var rng := RandomNumberGenerator.new()
	rng.seed = session_seed

	_clear_children(env_root)
	_clear_children(clutter_root)

	_build_environment_room(current_env, rng)
	_build_session_clutter(current_env, rng)
	_configure_session_lighting(current_env, rng)

	# Vary default camera vantage slightly per session for interactive exploration.
	var az: float = rng.randf_range(-0.55, 0.55)
	var dist: float = rng.randf_range(1.15, 1.55)
	var cam_y: float = rng.randf_range(0.42, 0.72)
	_default_cam_pos = Vector3(sin(az) * dist, cam_y, cos(az) * dist)
	_default_cam_target = Vector3(rng.randf_range(-0.08, 0.08), 0.11, rng.randf_range(-0.08, 0.08))
	reset_camera()


func apply_capture_spec(spec: Dictionary) -> void:
	var env_name: String = String(spec.get("env_name", "envA"))
	var session_num: int = int(spec.get("session_num", 1))
	var session_seed: int = int(spec.get("session_seed", 4201))
	if env_name != current_env or session_num != current_session_num or session_seed != current_session_seed:
		configure_session(env_name, session_num, session_seed)

	var frame_seed: int = int(spec.get("frame_seed", 101))
	var is_empty: bool = bool(spec.get("is_empty", false))
	var classes_raw: Array = spec.get("classes", [])
	var classes: Array[String] = []
	for item in classes_raw:
		classes.append(String(item))
	var distance_band: String = String(spec.get("distance_band", "mid"))
	var occlude_pair: bool = bool(spec.get("occlude_pair", false))

	var rng := RandomNumberGenerator.new()
	rng.seed = frame_seed

	_clear_children(targets_root)
	_jitter_lighting_for_frame(current_env, rng)

	var cam_dist: float = 1.35
	match distance_band:
		"near":
			cam_dist = rng.randf_range(0.78, 1.05)
		"far":
			cam_dist = rng.randf_range(1.70, 2.25)
		_:
			cam_dist = rng.randf_range(1.12, 1.58)

	# Keep camera azimuth tied to session zone with per-frame variation so sessions stay distinct.
	var sess_rng := RandomNumberGenerator.new()
	sess_rng.seed = session_seed + 555
	var base_az: float = sess_rng.randf_range(-0.75, 0.75)
	var az: float = clampf(base_az + rng.randf_range(-0.48, 0.48), -1.08, 1.08)
	var cam_y: float = rng.randf_range(0.24, 0.92)
	var cam_pos := Vector3(sin(az) * cam_dist, cam_y, cos(az) * cam_dist)

	var look_target := Vector3(rng.randf_range(-0.22, 0.22), rng.randf_range(0.06, 0.16), rng.randf_range(-0.18, 0.18))
	camera.position = cam_pos

	if not is_empty and not classes.is_empty():
		var spawned_centers: Array[Vector3] = _spawn_targets_for_frame(classes, cam_pos, occlude_pair, rng)
		if not spawned_centers.is_empty():
			var avg := Vector3.ZERO
			for c in spawned_centers:
				avg += c
			avg /= float(spawned_centers.size())
			# Small deliberate framing offset so targets don't always sit dead-center.
			var frame_jitter: float = 0.12 if distance_band == "near" else 0.24
			look_target = avg + Vector3(
				rng.randf_range(-frame_jitter, frame_jitter),
				rng.randf_range(-0.06, 0.08),
				rng.randf_range(-frame_jitter * 0.6, frame_jitter * 0.6)
			)

	camera.look_at(look_target, Vector3.UP)
	# Subtle handheld camera roll for realism.
	camera.rotate_object_local(Vector3.FORWARD, rng.randf_range(-0.045, 0.045))
	_sync_angles_from_camera()


func randomize_targets_interactive(frame_seed: int, force_empty: bool = false) -> Array[String]:
	var rng := RandomNumberGenerator.new()
	rng.seed = frame_seed
	_clear_children(targets_root)
	_jitter_lighting_for_frame(current_env, rng)

	if force_empty:
		return []

	var n_targets: int = 1 + (rng.randi() % 3)
	var classes: Array[String] = []
	for i in range(n_targets):
		classes.append(CaptureLogicScript.CLASS_NAMES[rng.randi() % CaptureLogicScript.CLASS_NAMES.size()])
	_spawn_targets_for_frame(classes, camera.position, rng.randf() < 0.35, rng)
	return classes


func _clear_children(parent: Node) -> void:
	for child in parent.get_children():
		parent.remove_child(child)
		child.queue_free()


func _make_noise_material(
	base_color: Color,
	roughness: float,
	metallic: float,
	noise_seed: int,
	freq: float,
	tint_strength: float = 0.20
) -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.roughness = roughness
	mat.metallic = metallic

	var noise := FastNoiseLite.new()
	noise.seed = noise_seed
	noise.frequency = freq
	noise.noise_type = FastNoiseLite.TYPE_SIMPLEX

	# Generate synchronously via FastNoiseLite.get_image() so frame 0 of each
	# session is immediately textured with zero async NoiseTexture2D lag.
	var tex_size: int = 64
	var gray_img: Image = noise.get_image(tex_size, tex_size, false, false, true)
	var color_img: Image = Image.create(tex_size, tex_size, false, Image.FORMAT_RGB8)
	var dark_c: Color = base_color.darkened(tint_strength)
	var light_c: Color = base_color.lightened(tint_strength * 0.75)
	for y in range(tex_size):
		for x in range(tex_size):
			var v: float = gray_img.get_pixel(x, y).r
			color_img.set_pixel(x, y, dark_c.lerp(light_c, v))

	mat.albedo_texture = ImageTexture.create_from_image(color_img)
	mat.albedo_color = Color.WHITE
	return mat


func _build_environment_room(env_name: String, rng: RandomNumberGenerator) -> void:
	var table_color: Color
	var wall_color: Color
	var accent_color: Color
	var floor_color: Color
	var table_rough: float = 0.55

	match env_name:
		"envB":
			# Warm cafe / wood-and-brick lab environment.
			table_color = Color(
				rng.randf_range(0.24, 0.38),
				rng.randf_range(0.15, 0.24),
				rng.randf_range(0.10, 0.16)
			)
			wall_color = Color(
				rng.randf_range(0.45, 0.62),
				rng.randf_range(0.36, 0.48),
				rng.randf_range(0.28, 0.38)
			)
			accent_color = Color(
				rng.randf_range(0.55, 0.75),
				rng.randf_range(0.24, 0.36),
				rng.randf_range(0.14, 0.22)
			)
			floor_color = Color(0.18, 0.14, 0.12)
			table_rough = rng.randf_range(0.38, 0.65)
		"envC":
			# Cool dim tech / cyber workspace environment (balanced for gl_compatibility).
			table_color = Color(
				rng.randf_range(0.18, 0.28),
				rng.randf_range(0.21, 0.31),
				rng.randf_range(0.26, 0.36)
			)
			wall_color = Color(
				rng.randf_range(0.16, 0.25),
				rng.randf_range(0.20, 0.30),
				rng.randf_range(0.28, 0.40)
			)
			accent_color = Color(
				rng.randf_range(0.14, 0.28),
				rng.randf_range(0.50, 0.72),
				rng.randf_range(0.68, 0.88)
			)
			floor_color = Color(0.10, 0.13, 0.18)
			table_rough = rng.randf_range(0.32, 0.56)
		_:
			# envA: Bright natural daylight study/office desk (LDR-safe for gl_compatibility).
			table_color = Color(
				rng.randf_range(0.46, 0.58),
				rng.randf_range(0.38, 0.49),
				rng.randf_range(0.30, 0.40)
			)
			wall_color = Color(
				rng.randf_range(0.54, 0.66),
				rng.randf_range(0.56, 0.68),
				rng.randf_range(0.55, 0.66)
			)
			accent_color = Color(
				rng.randf_range(0.20, 0.38),
				rng.randf_range(0.44, 0.60),
				rng.randf_range(0.52, 0.68)
			)
			floor_color = Color(0.34, 0.31, 0.28)
			table_rough = rng.randf_range(0.52, 0.78)

	# Desk / table slab with top face at y = 0.0.
	var table := MeshInstance3D.new()
	var table_mesh := BoxMesh.new()
	table_mesh.size = Vector3(3.4, 0.08, 2.2)
	table.mesh = table_mesh
	table.position = Vector3(0.0, -0.04, 0.0)
	table.material_override = _make_noise_material(
		table_color, table_rough, 0.05, rng.randi(), rng.randf_range(0.015, 0.045), 0.22
	)
	env_root.add_child(table)
	_table_top_y = 0.0

	# Floor plane below desk.
	var floor_mi := MeshInstance3D.new()
	var floor_mesh := PlaneMesh.new()
	floor_mesh.size = Vector2(14.0, 14.0)
	floor_mi.mesh = floor_mesh
	floor_mi.position = Vector3(0.0, -0.78, 0.0)
	floor_mi.material_override = _make_noise_material(floor_color, 0.85, 0.0, rng.randi(), 0.04, 0.16)
	env_root.add_child(floor_mi)

	# Back wall + side walls (varied texture per session for distinct backgrounds).
	var wall_mat: StandardMaterial3D = _make_noise_material(
		wall_color, 0.85, 0.0, rng.randi(), rng.randf_range(0.02, 0.06), 0.18
	)
	var back_wall := MeshInstance3D.new()
	var back_mesh := BoxMesh.new()
	back_mesh.size = Vector3(10.0, 4.5, 0.12)
	back_wall.mesh = back_mesh
	back_wall.position = Vector3(0.0, 1.4, -2.0)
	back_wall.material_override = wall_mat
	env_root.add_child(back_wall)

	for side_sign in [-1.0, 1.0]:
		var side_wall := MeshInstance3D.new()
		var side_mesh := BoxMesh.new()
		side_mesh.size = Vector3(0.12, 4.5, 8.0)
		side_wall.mesh = side_mesh
		side_wall.position = Vector3(side_sign * 3.8, 1.4, 0.5)
		side_wall.material_override = wall_mat
		env_root.add_child(side_wall)

	# Session-unique architectural wall panels / posters / shelf stripes.
	var panel_count: int = 2 + (rng.randi() % 3)
	for p_idx in range(panel_count):
		var panel := MeshInstance3D.new()
		var p_mesh := BoxMesh.new()
		p_mesh.size = Vector3(
			rng.randf_range(0.55, 1.35),
			rng.randf_range(0.45, 1.15),
			0.04
		)
		panel.mesh = p_mesh
		panel.position = Vector3(
			rng.randf_range(-2.3, 2.3),
			rng.randf_range(0.45, 1.65),
			-1.91
		)
		var p_mat := StandardMaterial3D.new()
		var tint_shift: float = rng.randf_range(-0.22, 0.25)
		p_mat.albedo_color = accent_color.lightened(tint_shift) if tint_shift >= 0.0 else accent_color.darkened(-tint_shift)
		p_mat.roughness = rng.randf_range(0.35, 0.75)
		if env_name == "envC" and p_idx == 0:
			p_mat.emission_enabled = true
			p_mat.emission = accent_color
			p_mat.emission_energy_multiplier = 0.65
		panel.material_override = p_mat
		env_root.add_child(panel)

	# Optional desk mat under work area (varied per session).
	if rng.randf() < 0.70:
		var mat_mi := MeshInstance3D.new()
		var mat_mesh := BoxMesh.new()
		mat_mesh.size = Vector3(rng.randf_range(0.95, 1.55), 0.006, rng.randf_range(0.55, 0.85))
		mat_mi.mesh = mat_mesh
		mat_mi.position = Vector3(rng.randf_range(-0.20, 0.20), 0.003, rng.randf_range(-0.15, 0.15))
		var mat_mat := StandardMaterial3D.new()
		mat_mat.albedo_color = accent_color.darkened(rng.randf_range(0.25, 0.55))
		mat_mat.roughness = 0.85
		mat_mi.material_override = mat_mat
		env_root.add_child(mat_mi)


func _build_session_clutter(env_name: String, rng: RandomNumberGenerator) -> void:
	# Non-target desk props placed around the outer ring of the table to serve
	# as realistic background context and hard-negative distractors.
	var prop_slots: Array[Vector2] = [
		Vector2(-0.92, -0.58),
		Vector2(0.95, -0.55),
		Vector2(-1.05, 0.22),
		Vector2(1.02, 0.26),
		Vector2(0.02, -0.76),
	]

	for idx in range(prop_slots.size()):
		if rng.randf() > 0.72:
			continue
		var slot: Vector2 = prop_slots[idx]
		var pos := Vector3(
			slot.x + rng.randf_range(-0.12, 0.12),
			_table_top_y,
			slot.y + rng.randf_range(-0.10, 0.10)
		)
		var prop_type: int = (idx + rng.randi()) % 4
		match prop_type:
			0:
				_spawn_book_stack(pos, rng)
			1:
				_spawn_laptop_prop(pos, env_name, rng)
			2:
				_spawn_cardboard_box(pos, rng)
			_:
				_spawn_keyboard_prop(pos, rng)


func _spawn_book_stack(pos: Vector3, rng: RandomNumberGenerator) -> void:
	var stack := Node3D.new()
	stack.position = pos
	stack.rotation.y = rng.randf_range(-0.6, 0.6)
	var n_books: int = 1 + (rng.randi() % 3)
	var cur_y: float = 0.0
	for b in range(n_books):
		var h: float = rng.randf_range(0.022, 0.036)
		var book := MeshInstance3D.new()
		var bm := BoxMesh.new()
		bm.size = Vector3(rng.randf_range(0.18, 0.24), h, rng.randf_range(0.24, 0.30))
		book.mesh = bm
		book.position = Vector3(rng.randf_range(-0.015, 0.015), cur_y + h * 0.5, rng.randf_range(-0.015, 0.015))
		book.rotation.y = rng.randf_range(-0.15, 0.15)
		var mat := StandardMaterial3D.new()
		mat.albedo_color = Color.from_hsv(rng.randf(), rng.randf_range(0.25, 0.65), rng.randf_range(0.30, 0.78))
		mat.roughness = 0.78
		book.material_override = mat
		stack.add_child(book)
		cur_y += h
	clutter_root.add_child(stack)


func _spawn_laptop_prop(pos: Vector3, env_name: String, rng: RandomNumberGenerator) -> void:
	var laptop := Node3D.new()
	laptop.position = pos
	laptop.rotation.y = rng.randf_range(-0.7, 0.7)

	var body_mat := StandardMaterial3D.new()
	body_mat.albedo_color = Color(0.22, 0.24, 0.28) if env_name == "envC" else Color(0.68, 0.70, 0.74)
	body_mat.metallic = 0.45
	body_mat.roughness = 0.38

	var base := MeshInstance3D.new()
	var base_m := BoxMesh.new()
	base_m.size = Vector3(0.34, 0.014, 0.23)
	base.mesh = base_m
	base.position = Vector3(0.0, 0.007, 0.0)
	base.material_override = body_mat
	laptop.add_child(base)

	var lid := MeshInstance3D.new()
	var lid_m := BoxMesh.new()
	lid_m.size = Vector3(0.34, 0.22, 0.010)
	lid.mesh = lid_m
	lid.position = Vector3(0.0, 0.115, -0.118)
	lid.rotation.x = -0.22
	lid.material_override = body_mat
	laptop.add_child(lid)

	clutter_root.add_child(laptop)


func _spawn_cardboard_box(pos: Vector3, rng: RandomNumberGenerator) -> void:
	var box := MeshInstance3D.new()
	var bm := BoxMesh.new()
	var h: float = rng.randf_range(0.10, 0.18)
	bm.size = Vector3(rng.randf_range(0.16, 0.26), h, rng.randf_range(0.16, 0.26))
	box.mesh = bm
	box.position = Vector3(pos.x, pos.y + h * 0.5, pos.z)
	box.rotation.y = rng.randf_range(-0.8, 0.8)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(rng.randf_range(0.45, 0.62), rng.randf_range(0.34, 0.46), rng.randf_range(0.22, 0.30))
	mat.roughness = 0.88
	box.material_override = mat
	clutter_root.add_child(box)


func _spawn_keyboard_prop(pos: Vector3, rng: RandomNumberGenerator) -> void:
	var kb := MeshInstance3D.new()
	var km := BoxMesh.new()
	km.size = Vector3(0.38, 0.018, 0.13)
	kb.mesh = km
	kb.position = Vector3(pos.x, pos.y + 0.009, pos.z)
	kb.rotation.y = rng.randf_range(-0.35, 0.35)
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.14, 0.15, 0.18) if rng.randf() < 0.7 else Color(0.80, 0.81, 0.83)
	mat.roughness = 0.62
	kb.material_override = mat
	clutter_root.add_child(kb)


func _configure_session_lighting(env_name: String, rng: RandomNumberGenerator) -> void:
	var env: Environment = world_env.environment
	match env_name:
		"envB":
			key_light.light_color = Color(1.0, 0.86, 0.68)
			key_light.light_energy = rng.randf_range(0.95, 1.25)
			fill_light.light_color = Color(1.0, 0.78, 0.58)
			fill_light.light_energy = rng.randf_range(0.45, 0.75)
			env.ambient_light_color = Color(0.55, 0.44, 0.34)
			env.ambient_light_energy = rng.randf_range(0.32, 0.46)
		"envC":
			key_light.light_color = Color(0.76, 0.88, 1.0)
			key_light.light_energy = rng.randf_range(0.85, 1.15)
			fill_light.light_color = Color(0.36, 0.76, 1.0)
			fill_light.light_energy = rng.randf_range(0.60, 0.95)
			env.ambient_light_color = Color(0.30, 0.38, 0.54)
			env.ambient_light_energy = rng.randf_range(0.38, 0.52)
		_:
			key_light.light_color = Color(1.0, 0.98, 0.94)
			key_light.light_energy = rng.randf_range(0.80, 1.05)
			fill_light.light_color = Color(0.88, 0.94, 1.0)
			fill_light.light_energy = rng.randf_range(0.30, 0.50)
			env.ambient_light_color = Color(0.64, 0.68, 0.74)
			env.ambient_light_energy = rng.randf_range(0.28, 0.40)

	key_light.rotation_degrees = Vector3(
		rng.randf_range(-68.0, -32.0),
		rng.randf_range(-135.0, 135.0),
		0.0
	)
	fill_light.position = Vector3(
		rng.randf_range(-1.6, 1.6),
		rng.randf_range(0.8, 1.9),
		rng.randf_range(-0.6, 1.6)
	)
	fill_light.omni_range = 6.5


func _jitter_lighting_for_frame(env_name: String, rng: RandomNumberGenerator) -> void:
	var base_energy: float = 0.92
	if env_name == "envB":
		base_energy = 1.10
	elif env_name == "envC":
		base_energy = 1.00
	key_light.light_energy = base_energy * rng.randf_range(0.84, 1.14)


func _spawn_targets_for_frame(
	classes: Array[String],
	cam_pos: Vector3,
	occlude_pair: bool,
	rng: RandomNumberGenerator
) -> Array[Vector3]:
	var placed_xz: Array[Vector2] = []
	var centers: Array[Vector3] = []

	var cam_flat := Vector2(cam_pos.x, cam_pos.z)
	if cam_flat.length_squared() < 0.01:
		cam_flat = Vector2(0.0, 1.0)
	var to_cam: Vector2 = cam_flat.normalized()
	var cam_right := Vector2(-to_cam.y, to_cam.x)

	for idx in range(classes.size()):
		var cls_name: String = classes[idx]
		var pos_xz := Vector2.ZERO

		if idx == 1 and occlude_pair and placed_xz.size() >= 1:
			# Place second object slightly closer and partially overlapping along camera view ray.
			var first_xz: Vector2 = placed_xz[0]
			var lateral_sign: float = -1.0 if rng.randf() < 0.5 else 1.0
			pos_xz = first_xz + to_cam * rng.randf_range(0.11, 0.18) + cam_right * (lateral_sign * rng.randf_range(0.035, 0.085))
			pos_xz.x = clampf(pos_xz.x, -0.58, 0.58)
			pos_xz.y = clampf(pos_xz.y, -0.40, 0.40)
		else:
			var found: bool = false
			for _attempt in range(25):
				var cand := Vector2(rng.randf_range(-0.56, 0.56), rng.randf_range(-0.36, 0.36))
				var ok: bool = true
				for existing in placed_xz:
					if cand.distance_to(existing) < 0.17:
						ok = false
						break
				if ok:
					pos_xz = cand
					found = true
					break
			if not found:
				pos_xz = Vector2(-0.30 + float(idx) * 0.30, rng.randf_range(-0.20, 0.20))

		placed_xz.append(pos_xz)
		var world_pos := Vector3(pos_xz.x, _table_top_y, pos_xz.y)
		var center_y: float = 0.09
		match cls_name:
			"bottle":
				center_y = _spawn_bottle(world_pos, rng)
			"cup":
				center_y = _spawn_cup(world_pos, rng)
			"cell phone":
				center_y = _spawn_cell_phone(world_pos, rng)
		centers.append(Vector3(pos_xz.x, center_y, pos_xz.y))

	return centers


func _spawn_bottle(pos: Vector3, rng: RandomNumberGenerator) -> float:
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = rng.randf_range(0.0, TAU)

	var variant: int = rng.randi() % 3
	var scale_f: float = rng.randf_range(0.84, 1.18)
	var body_r: float = rng.randf_range(0.032, 0.042) * scale_f
	var body_h: float = rng.randf_range(0.14, 0.19) * scale_f
	var shoulder_h: float = rng.randf_range(0.032, 0.048) * scale_f
	var neck_r: float = body_r * rng.randf_range(0.34, 0.44)
	var neck_h: float = rng.randf_range(0.022, 0.035) * scale_f
	var cap_h: float = 0.018 * scale_f

	var body_mat := StandardMaterial3D.new()
	var cap_mat := StandardMaterial3D.new()
	var label_mat := StandardMaterial3D.new()

	if variant == 0:
		# Translucent plastic water bottle.
		body_mat.albedo_color = Color(0.76, 0.90, 0.98, 0.58)
		body_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		body_mat.roughness = 0.14
		body_mat.metallic = 0.05
		cap_mat.albedo_color = Color(0.10, 0.45, 0.90) if rng.randf() < 0.7 else Color(0.92, 0.92, 0.94)
		cap_mat.roughness = 0.42
		label_mat.albedo_color = Color.from_hsv(rng.randf_range(0.52, 0.64), 0.70, 0.85)
		label_mat.roughness = 0.45
	elif variant == 1:
		# Insulated matte/metallic thermos flask.
		body_mat.albedo_color = Color.from_hsv(rng.randf(), rng.randf_range(0.15, 0.72), rng.randf_range(0.22, 0.85))
		body_mat.roughness = rng.randf_range(0.22, 0.55)
		body_mat.metallic = rng.randf_range(0.25, 0.72)
		cap_mat.albedo_color = Color(0.15, 0.16, 0.18) if rng.randf() < 0.6 else Color(0.78, 0.80, 0.84)
		cap_mat.metallic = 0.45
		cap_mat.roughness = 0.30
		label_mat.albedo_color = Color(0.84, 0.86, 0.88)
		label_mat.metallic = 0.65
		label_mat.roughness = 0.25
	else:
		# Glossy amber/green glass bottle.
		body_mat.albedo_color = Color(0.16, 0.48, 0.22, 0.82) if rng.randf() < 0.5 else Color(0.55, 0.28, 0.08, 0.84)
		body_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		body_mat.roughness = 0.10
		cap_mat.albedo_color = Color(0.82, 0.68, 0.22)
		cap_mat.metallic = 0.70
		cap_mat.roughness = 0.28
		label_mat.albedo_color = Color(0.92, 0.88, 0.76)
		label_mat.roughness = 0.65

	var holder := Node3D.new()
	root.add_child(holder)

	# Main cylinder body.
	var body := MeshInstance3D.new()
	var body_m := CylinderMesh.new()
	body_m.top_radius = body_r
	body_m.bottom_radius = body_r * 0.98
	body_m.height = body_h
	body.mesh = body_m
	body.position.y = body_h * 0.5
	body.material_override = body_mat
	holder.add_child(body)

	# Tapered shoulder.
	var shoulder := MeshInstance3D.new()
	var sh_m := CylinderMesh.new()
	sh_m.top_radius = neck_r
	sh_m.bottom_radius = body_r
	sh_m.height = shoulder_h
	shoulder.mesh = sh_m
	shoulder.position.y = body_h + shoulder_h * 0.5
	shoulder.material_override = body_mat
	holder.add_child(shoulder)

	# Neck.
	var neck := MeshInstance3D.new()
	var nk_m := CylinderMesh.new()
	nk_m.top_radius = neck_r
	nk_m.bottom_radius = neck_r
	nk_m.height = neck_h
	neck.mesh = nk_m
	neck.position.y = body_h + shoulder_h + neck_h * 0.5
	neck.material_override = body_mat
	holder.add_child(neck)

	# Cap.
	var cap := MeshInstance3D.new()
	var cap_m := CylinderMesh.new()
	cap_m.top_radius = neck_r * 1.14
	cap_m.bottom_radius = neck_r * 1.14
	cap_m.height = cap_h
	cap.mesh = cap_m
	cap.position.y = body_h + shoulder_h + neck_h + cap_h * 0.5
	cap.material_override = cap_mat
	holder.add_child(cap)

	# Wrap-around label band.
	var band := MeshInstance3D.new()
	var band_m := CylinderMesh.new()
	band_m.top_radius = body_r * 1.02
	band_m.bottom_radius = body_r * 1.02
	band_m.height = body_h * 0.34
	band.mesh = band_m
	band.position.y = body_h * 0.52
	band.material_override = label_mat
	holder.add_child(band)

	var total_h: float = body_h + shoulder_h + neck_h + cap_h
	var center_y: float = total_h * 0.5
	if rng.randf() < 0.22:
		# Bottle lying horizontally on table.
		holder.rotation.z = PI * 0.5
		holder.position.y = body_r
		holder.position.x = total_h * 0.5
		center_y = body_r
	targets_root.add_child(root)
	return center_y


func _spawn_cup(pos: Vector3, rng: RandomNumberGenerator) -> float:
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = rng.randf_range(0.0, TAU)

	var variant: int = rng.randi() % 3
	var scale_f: float = rng.randf_range(0.85, 1.20)
	var holder := Node3D.new()
	root.add_child(holder)

	var cup_h: float = 0.10 * scale_f
	var top_r: float = 0.044 * scale_f
	var bot_r: float = 0.040 * scale_f

	if variant == 0:
		# Ceramic coffee mug with C-handle + dark interior recess.
		cup_h = rng.randf_range(0.092, 0.115) * scale_f
		top_r = rng.randf_range(0.040, 0.048) * scale_f
		bot_r = top_r * 0.95

		var mug_mat := StandardMaterial3D.new()
		mug_mat.albedo_color = Color.from_hsv(rng.randf(), rng.randf_range(0.08, 0.78), rng.randf_range(0.32, 0.94))
		mug_mat.roughness = rng.randf_range(0.18, 0.38)

		var body := MeshInstance3D.new()
		var bm := CylinderMesh.new()
		bm.top_radius = top_r
		bm.bottom_radius = bot_r
		bm.height = cup_h
		body.mesh = bm
		body.position.y = cup_h * 0.5
		body.material_override = mug_mat
		holder.add_child(body)

		# Dark interior coffee/shadow disk on top.
		var inner := MeshInstance3D.new()
		var im := CylinderMesh.new()
		im.top_radius = top_r * 0.84
		im.bottom_radius = top_r * 0.84
		im.height = 0.004
		inner.mesh = im
		inner.position.y = cup_h - 0.001
		var inner_mat := StandardMaterial3D.new()
		inner_mat.albedo_color = Color(0.12, 0.08, 0.05)
		inner_mat.roughness = 0.25
		inner.material_override = inner_mat
		holder.add_child(inner)

		# Mug C-handle using TorusMesh oriented vertically on the mug side.
		var handle := MeshInstance3D.new()
		var hm := TorusMesh.new()
		hm.inner_radius = cup_h * 0.18
		hm.outer_radius = cup_h * 0.28
		handle.mesh = hm
		handle.rotation.x = PI * 0.5
		handle.position = Vector3(top_r * 0.96, cup_h * 0.52, 0.0)
		handle.material_override = mug_mat
		holder.add_child(handle)
	elif variant == 1:
		# Paper coffee cup with sleeve and lid.
		cup_h = rng.randf_range(0.115, 0.145) * scale_f
		top_r = rng.randf_range(0.042, 0.048) * scale_f
		bot_r = top_r * 0.68

		var cup_mat := StandardMaterial3D.new()
		cup_mat.albedo_color = Color(0.94, 0.92, 0.88) if rng.randf() < 0.7 else Color(0.20, 0.52, 0.36)
		cup_mat.roughness = 0.78

		var body := MeshInstance3D.new()
		var bm := CylinderMesh.new()
		bm.top_radius = top_r
		bm.bottom_radius = bot_r
		bm.height = cup_h
		body.mesh = bm
		body.position.y = cup_h * 0.5
		body.material_override = cup_mat
		holder.add_child(body)

		# Cardboard grip sleeve.
		var sleeve := MeshInstance3D.new()
		var sm := CylinderMesh.new()
		var mid_r: float = lerpf(bot_r, top_r, 0.55)
		sm.top_radius = mid_r * 1.07
		sm.bottom_radius = lerpf(bot_r, top_r, 0.30) * 1.07
		sm.height = cup_h * 0.34
		sleeve.mesh = sm
		sleeve.position.y = cup_h * 0.45
		var sleeve_mat := StandardMaterial3D.new()
		sleeve_mat.albedo_color = Color(0.62, 0.46, 0.30)
		sleeve_mat.roughness = 0.88
		sleeve.material_override = sleeve_mat
		holder.add_child(sleeve)

		# Snap-on lid.
		var lid := MeshInstance3D.new()
		var lm := CylinderMesh.new()
		lm.top_radius = top_r * 1.02
		lm.bottom_radius = top_r * 1.08
		lm.height = 0.016 * scale_f
		lid.mesh = lm
		lid.position.y = cup_h + 0.008 * scale_f
		var lid_mat := StandardMaterial3D.new()
		lid_mat.albedo_color = Color(0.96, 0.96, 0.97) if rng.randf() < 0.55 else Color(0.14, 0.14, 0.16)
		lid_mat.roughness = 0.45
		lid.material_override = lid_mat
		holder.add_child(lid)
	else:
		# Glass tumbler with optional drink inside.
		cup_h = rng.randf_range(0.10, 0.135) * scale_f
		top_r = rng.randf_range(0.038, 0.045) * scale_f
		bot_r = top_r * 0.80

		var glass_mat := StandardMaterial3D.new()
		glass_mat.albedo_color = Color(0.82, 0.92, 0.96, 0.48)
		glass_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		glass_mat.roughness = 0.08

		var body := MeshInstance3D.new()
		var bm := CylinderMesh.new()
		bm.top_radius = top_r
		bm.bottom_radius = bot_r
		bm.height = cup_h
		body.mesh = bm
		body.position.y = cup_h * 0.5
		body.material_override = glass_mat
		holder.add_child(body)

		if rng.randf() < 0.70:
			var liq := MeshInstance3D.new()
			var lm := CylinderMesh.new()
			var fill_frac: float = rng.randf_range(0.35, 0.78)
			lm.top_radius = lerpf(bot_r, top_r, fill_frac) * 0.90
			lm.bottom_radius = bot_r * 0.90
			lm.height = cup_h * fill_frac
			liq.mesh = lm
			liq.position.y = lm.height * 0.5 + 0.004
			var liq_mat := StandardMaterial3D.new()
			liq_mat.albedo_color = Color(0.86, 0.55, 0.16, 0.85) if rng.randf() < 0.5 else Color(0.28, 0.14, 0.08, 0.90)
			liq_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
			liq_mat.roughness = 0.12
			liq.material_override = liq_mat
			holder.add_child(liq)

	targets_root.add_child(root)
	return cup_h * 0.5


func _spawn_cell_phone(pos: Vector3, rng: RandomNumberGenerator) -> float:
	var root := Node3D.new()
	root.position = pos
	root.rotation.y = rng.randf_range(0.0, TAU)

	var scale_f: float = rng.randf_range(0.90, 1.18)
	var phone_w: float = 0.075 * scale_f
	var phone_h: float = 0.155 * scale_f
	var phone_t: float = 0.009 * scale_f

	var phone := Node3D.new()
	root.add_child(phone)

	# Outer phone frame / case.
	var case_mat := StandardMaterial3D.new()
	var case_palette: Array[Color] = [
		Color(0.10, 0.11, 0.13),
		Color(0.22, 0.28, 0.42),
		Color(0.76, 0.78, 0.82),
		Color(0.58, 0.18, 0.22),
		Color(0.18, 0.36, 0.30),
	]
	case_mat.albedo_color = case_palette[rng.randi() % case_palette.size()]
	case_mat.metallic = rng.randf_range(0.25, 0.65)
	case_mat.roughness = rng.randf_range(0.20, 0.45)

	var body := MeshInstance3D.new()
	var bm := BoxMesh.new()
	bm.size = Vector3(phone_w, phone_h, phone_t)
	body.mesh = bm
	body.material_override = case_mat
	phone.add_child(body)

	# Front glass screen (+Z side).
	var screen_on: bool = rng.randf() < 0.55
	var screen := MeshInstance3D.new()
	var sm := BoxMesh.new()
	sm.size = Vector3(phone_w * 0.90, phone_h * 0.92, 0.0015)
	screen.mesh = sm
	screen.position = Vector3(0.0, 0.0, phone_t * 0.5 + 0.0008)
	var screen_mat := StandardMaterial3D.new()
	if screen_on:
		var ui_col: Color = Color.from_hsv(rng.randf(), rng.randf_range(0.35, 0.70), rng.randf_range(0.55, 0.88))
		screen_mat.albedo_color = ui_col
		screen_mat.emission_enabled = true
		screen_mat.emission = ui_col
		screen_mat.emission_energy_multiplier = rng.randf_range(0.45, 0.95)
		screen_mat.roughness = 0.10
	else:
		screen_mat.albedo_color = Color(0.04, 0.05, 0.07)
		screen_mat.roughness = 0.08
		screen_mat.metallic = 0.20
	screen.material_override = screen_mat
	phone.add_child(screen)

	# Simple UI bar accents when screen is on for visual realism.
	if screen_on:
		var bar := MeshInstance3D.new()
		var barm := BoxMesh.new()
		barm.size = Vector3(phone_w * 0.68, phone_h * 0.14, 0.001)
		bar.mesh = barm
		bar.position = Vector3(0.0, phone_h * 0.22, phone_t * 0.5 + 0.0018)
		var bar_mat := StandardMaterial3D.new()
		bar_mat.albedo_color = Color(0.95, 0.97, 1.0)
		bar_mat.emission_enabled = true
		bar_mat.emission = Color(0.92, 0.95, 1.0)
		bar_mat.emission_energy_multiplier = 0.70
		bar.material_override = bar_mat
		phone.add_child(bar)

	# Rear camera island (-Z side).
	var cam_island := MeshInstance3D.new()
	var cim := BoxMesh.new()
	cim.size = Vector3(phone_w * 0.36, phone_w * 0.38, 0.003)
	cam_island.mesh = cim
	cam_island.position = Vector3(-phone_w * 0.22, phone_h * 0.30, -(phone_t * 0.5 + 0.0015))
	var island_mat := StandardMaterial3D.new()
	island_mat.albedo_color = Color(0.06, 0.07, 0.09)
	island_mat.roughness = 0.20
	cam_island.material_override = island_mat
	phone.add_child(cam_island)

	var lens_mat := StandardMaterial3D.new()
	lens_mat.albedo_color = Color(0.02, 0.03, 0.05)
	lens_mat.metallic = 0.85
	lens_mat.roughness = 0.08
	for l_idx in range(2):
		var lens := MeshInstance3D.new()
		var lm := CylinderMesh.new()
		lm.top_radius = phone_w * 0.085
		lm.bottom_radius = phone_w * 0.085
		lm.height = 0.003
		lens.mesh = lm
		lens.rotation.x = PI * 0.5
		lens.position = Vector3(
			-phone_w * 0.22,
			phone_h * 0.34 - float(l_idx) * phone_w * 0.18,
			-(phone_t * 0.5 + 0.0032)
		)
		lens.material_override = lens_mat
		phone.add_child(lens)

	# Pose randomization: propped upright on stand, flat face-up, or flat face-down.
	var pose_roll: float = rng.randf()
	var center_y: float = phone_h * 0.5
	if pose_roll < 0.52:
		# Propped upright/angled toward desk front with a tiny dark back stand.
		var tilt_x: float = rng.randf_range(-0.32, -0.10)
		phone.rotation.x = tilt_x
		phone.position.y = phone_h * 0.5 * cos(tilt_x) + 0.003
		center_y = phone.position.y

		var stand := MeshInstance3D.new()
		var stm := BoxMesh.new()
		stm.size = Vector3(phone_w * 0.65, 0.045 * scale_f, 0.045 * scale_f)
		stand.mesh = stm
		stand.position = Vector3(0.0, 0.022 * scale_f, -0.026 * scale_f)
		var stand_mat := StandardMaterial3D.new()
		stand_mat.albedo_color = Color(0.16, 0.17, 0.20)
		stand_mat.roughness = 0.65
		stand.material_override = stand_mat
		root.add_child(stand)
	elif pose_roll < 0.80:
		# Lying flat screen-up.
		phone.rotation.x = -PI * 0.5
		phone.position.y = phone_t * 0.5 + 0.001
		center_y = 0.025
	else:
		# Lying flat screen-down (rear camera visible).
		phone.rotation.x = PI * 0.5
		phone.position.y = phone_t * 0.5 + 0.001
		center_y = 0.025

	targets_root.add_child(root)
	return center_y

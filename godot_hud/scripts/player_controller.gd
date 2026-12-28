extends CharacterBody3D
## Shared FPS + 6-DOF Drone player controller with TRUE captured mouse-look.
##
## Features:
## - ZERO Right-Click requirement: moving the mouse immediately rotates yaw/pitch
##   whenever captured (`InputEventMouseMotion` handled in `_input`).
## - Startup + deferred + window focus-in auto-capture (when Pause Menu is closed).
## - Left-Click recaptures unlocked mouse cleanly without firing `HIT`.
## - `V` toggles FPS (grounded CharacterBody3D with gravity & jump) <-> DRONE
##   (smooth 6-DOF flight + Space/E up, Ctrl/Q down, mouse wheel FOV zoom 35-75).
## - `Esc` opens/closes Pause Menu; `Tab` quick-toggles mouse capture.
## - `1/2/3` teleports (or switches lab env) and `R` randomizes props/NPCs.
## - Syncs `CleanFeedViewport/CleanCamera` transform & FOV every frame so YOLO26
##   always receives a clean 640x360 feed with zero HUD/menu overlays.

enum CameraMode { FPS, DRONE }

const PITCH_MIN: float = -1.42
const PITCH_MAX: float = 1.42
const MAIN_MENU_SCENE: String = "res://scenes/main_menu.tscn"
const MOUSE_RAD_PER_SENS_UNIT: float = 0.01

@export var clean_viewport_path: NodePath = NodePath("../CleanFeedViewport")
@export var clean_camera_path: NodePath = NodePath("../CleanFeedViewport/CleanCamera")
@export var hud_path: NodePath = NodePath("../HUDLayer/MainHUD")
@export var pause_menu_path: NodePath = NodePath("../HUDLayer/PauseMenu")
@export var world_controller_path: NodePath = NodePath("..")

@export var camera_mode: CameraMode = CameraMode.FPS
@export var eye_height: float = 1.68
@export var walk_speed: float = 3.8
@export var sprint_multiplier: float = 1.8
@export var sprint_speed: float = 6.84
@export var jump_velocity: float = 6.2
@export var gravity: float = 18.0

@export var drone_speed: float = 10.0
@export var drone_boost_speed: float = 20.0
@export var drone_damping: float = 6.0
@export var drone_min_y: float = 0.6
@export var drone_max_y: float = 95.0
@export var world_bound_xz: float = 135.0

@export var mouse_sensitivity: float = 0.25
@export var invert_y: bool = false
@export var zoom_sensitivity: float = 4.0
@export var key_look_speed: float = 1.8
@export var fov_min: float = 35.0
@export var fov_max: float = 100.0
@export var default_fov: float = 70.0

@onready var camera_pivot: Node3D = $CameraPivot
@onready var main_camera: Camera3D = $CameraPivot/MainCamera

var _clean_viewport: SubViewport
var _clean_camera: Camera3D
var _hud: Control
var _pause_menu: Control
var _world_controller: Node

var _yaw: float = 0.0
var _pitch: float = 0.0
var _paused: bool = false
var _user_unlocked_mouse: bool = false
var _headless_mouse_captured: bool = false
var _auto_capture_grace_timer: float = 1.5
var _drone_velocity: Vector3 = Vector3.ZERO
var _current_fov: float = 70.0
var _last_applied_base_fov: float = -1.0
var external_camera_override: bool = false


func _ready() -> void:
	add_to_group("player_controller")
	_clean_viewport = get_node_or_null(clean_viewport_path) as SubViewport
	_clean_camera = get_node_or_null(clean_camera_path) as Camera3D
	_hud = get_node_or_null(hud_path) as Control
	_pause_menu = get_node_or_null(pause_menu_path) as Control
	_world_controller = get_node_or_null(world_controller_path)

	if camera_pivot != null:
		camera_pivot.position = Vector3(0.0, eye_height, 0.0)
	_current_fov = clampf(default_fov, fov_min, fov_max)
	if main_camera != null:
		main_camera.current = true
		main_camera.fov = _current_fov

	# Share the main 3D world with the strictly clean 640x360 SubViewport (no 2D UI).
	if _clean_viewport != null:
		_clean_viewport.own_world_3d = false
		_clean_viewport.world_3d = get_viewport().world_3d
		_clean_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	if _clean_camera != null:
		_clean_camera.current = true
		_clean_camera.cull_mask = 1

	if _hud != null:
		_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
		_hud.set("space_fires_in_fps", false)
		_hud.set("pause_menu_enabled", true)

	_connect_pause_menu()
	_connect_window_focus()
	_connect_settings_manager()
	apply_settings_from_manager()
	_sync_angles_from_nodes()
	_sync_clean_camera()
	_sync_hud_state()

	capture_mouse()
	call_deferred("_deferred_auto_capture")


func _exit_tree() -> void:
	var sm: Node = _get_settings_manager()
	if sm != null and sm.has_signal("settings_changed"):
		if sm.is_connected("settings_changed", apply_settings_from_manager):
			sm.disconnect("settings_changed", apply_settings_from_manager)
	var win: Window = get_window()
	if win != null:
		if win.focus_entered.is_connected(_on_window_focus_in):
			win.focus_entered.disconnect(_on_window_focus_in)
		if win.focus_exited.is_connected(_on_window_focus_out):
			win.focus_exited.disconnect(_on_window_focus_out)


func _get_settings_manager() -> Node:
	var tree: SceneTree = get_tree()
	if tree == null or tree.root == null:
		return null
	return tree.root.get_node_or_null("SettingsManager")


func _connect_settings_manager() -> void:
	var sm: Node = _get_settings_manager()
	if sm != null and sm.has_signal("settings_changed"):
		if not sm.is_connected("settings_changed", apply_settings_from_manager):
			sm.connect("settings_changed", apply_settings_from_manager)


func apply_settings_from_manager() -> void:
	var sm: Node = _get_settings_manager()
	if sm == null:
		return
	mouse_sensitivity = float(sm.get("mouse_sensitivity"))
	invert_y = bool(sm.get("invert_y"))
	walk_speed = float(sm.get("fps_walk_speed"))
	sprint_multiplier = float(sm.get("fps_sprint_multiplier"))
	sprint_speed = walk_speed * sprint_multiplier
	drone_speed = float(sm.get("drone_fly_speed"))
	drone_boost_speed = drone_speed * 2.0
	drone_damping = float(sm.get("drone_smoothness"))
	zoom_sensitivity = float(sm.get("zoom_sensitivity"))

	var new_base_fov: float = clampf(float(sm.get("base_fov")), fov_min, fov_max)
	default_fov = new_base_fov
	if _last_applied_base_fov < 0.0 or not is_equal_approx(new_base_fov, _last_applied_base_fov) or camera_mode == CameraMode.FPS:
		_current_fov = new_base_fov
		if main_camera != null:
			main_camera.fov = _current_fov
	_last_applied_base_fov = new_base_fov
	_sync_clean_camera()


func _connect_pause_menu() -> void:
	if _pause_menu == null:
		return
	if _pause_menu.has_signal("resume_requested"):
		_pause_menu.connect("resume_requested", _on_pause_resume)
	if _pause_menu.has_signal("randomize_requested"):
		_pause_menu.connect("randomize_requested", _on_pause_randomize)
	if _pause_menu.has_signal("toggle_mode_requested"):
		_pause_menu.connect("toggle_mode_requested", _on_pause_toggle_mode)
	if _pause_menu.has_signal("main_menu_requested"):
		_pause_menu.connect("main_menu_requested", _on_pause_main_menu)
	if _pause_menu.has_signal("quit_requested"):
		_pause_menu.connect("quit_requested", _on_pause_quit)


func _connect_window_focus() -> void:
	var win: Window = get_window()
	if win != null:
		if not win.focus_entered.is_connected(_on_window_focus_in):
			win.focus_entered.connect(_on_window_focus_in)
		if not win.focus_exited.is_connected(_on_window_focus_out):
			win.focus_exited.connect(_on_window_focus_out)


func _deferred_auto_capture() -> void:
	if not _paused and not _user_unlocked_mouse:
		capture_mouse()


func _notification(what: int) -> void:
	match what:
		NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_WM_WINDOW_FOCUS_IN:
			_on_window_focus_in()
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_on_window_focus_out()


func _on_window_focus_in() -> void:
	if not _paused and not _user_unlocked_mouse:
		call_deferred("capture_mouse")


func _on_window_focus_out() -> void:
	release_mouse(false)


func capture_mouse() -> void:
	if _paused:
		return
	_user_unlocked_mouse = false
	_headless_mouse_captured = true
	Input.set_mouse_mode(Input.MOUSE_MODE_CAPTURED)
	_sync_hud_state()


func release_mouse(user_initiated: bool = false) -> void:
	if user_initiated:
		_user_unlocked_mouse = true
		_auto_capture_grace_timer = 0.0
	_headless_mouse_captured = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	_sync_hud_state()


func toggle_mouse_capture() -> void:
	if _paused:
		return
	if is_mouse_captured():
		release_mouse(true)
	else:
		capture_mouse()


func is_mouse_captured() -> bool:
	if DisplayServer.get_name() == "headless":
		return _headless_mouse_captured
	return Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED


func is_paused() -> bool:
	return _paused


func is_drone_mode() -> bool:
	return camera_mode == CameraMode.DRONE


func get_camera_mode_name() -> String:
	if external_camera_override and _world_controller != null and _world_controller.has_method("get_active_mode_label"):
		return String(_world_controller.call("get_active_mode_label"))
	return "DRONE" if camera_mode == CameraMode.DRONE else "FPS"


func set_external_camera_override(enabled: bool) -> void:
	external_camera_override = enabled
	velocity = Vector3.ZERO
	_drone_velocity = Vector3.ZERO
	if not enabled and main_camera != null:
		main_camera.current = true
		if _clean_camera != null:
			_clean_camera.cull_mask = 1
		_sync_clean_camera()
	if _pause_menu != null and _pause_menu.has_method("update_mode_label"):
		_pause_menu.call("update_mode_label", get_camera_mode_name())
	_sync_hud_state()


func set_paused(paused: bool) -> void:
	_paused = paused
	if _pause_menu != null and _pause_menu.has_method("set_menu_open"):
		_pause_menu.call("set_menu_open", _paused, get_camera_mode_name())
	if _paused:
		release_mouse(true)
	else:
		capture_mouse()
	_sync_hud_state()


func toggle_camera_mode() -> void:
	if camera_mode == CameraMode.FPS:
		camera_mode = CameraMode.DRONE
		_drone_velocity = Vector3.ZERO
		# Lift slightly off floor when entering Drone mode.
		if global_position.y < drone_min_y:
			global_position.y = drone_min_y
	else:
		camera_mode = CameraMode.FPS
		velocity = Vector3.ZERO
		_drone_velocity = Vector3.ZERO
		_current_fov = clampf(default_fov, fov_min, fov_max)
		if main_camera != null:
			main_camera.fov = _current_fov
		_snap_down_if_high_above_ground()
	if _pause_menu != null and _pause_menu.has_method("update_mode_label"):
		_pause_menu.call("update_mode_label", get_camera_mode_name())
	_sync_hud_state()
	_sync_clean_camera()


func set_camera_mode(mode: CameraMode) -> void:
	if camera_mode != mode:
		toggle_camera_mode()


func _snap_down_if_high_above_ground() -> void:
	if global_position.y <= 3.5:
		return
	var space_state: PhysicsDirectSpaceState3D = get_world_3d().direct_space_state
	if space_state == null:
		global_position.y = 0.20
		return
	var from_pt: Vector3 = global_position + Vector3(0.0, 0.5, 0.0)
	var to_pt: Vector3 = Vector3(global_position.x, -5.0, global_position.z)
	var query := PhysicsRayQueryParameters3D.create(from_pt, to_pt)
	query.exclude = [get_rid()]
	var hit: Dictionary = space_state.intersect_ray(query)
	if not hit.is_empty():
		var hit_pos: Vector3 = hit["position"]
		global_position.y = hit_pos.y + 0.05
	else:
		global_position.y = 0.20


func teleport_to(pos: Vector3, yaw_rad: float, pitch_rad: float, target_mode: CameraMode = CameraMode.FPS) -> void:
	camera_mode = target_mode
	global_position = pos
	velocity = Vector3.ZERO
	_drone_velocity = Vector3.ZERO
	_yaw = yaw_rad
	_pitch = clampf(pitch_rad, PITCH_MIN, PITCH_MAX)
	_apply_angles()
	_sync_clean_camera()
	_sync_hud_state()


func set_look_at_target(target_pos: Vector3) -> void:
	if camera_pivot == null:
		return
	var eye_world: Vector3 = global_position + Vector3(0.0, eye_height, 0.0)
	var diff: Vector3 = target_pos - eye_world
	var flat_len: float = Vector2(diff.x, diff.z).length()
	if flat_len > 0.0001:
		_yaw = atan2(-diff.x, -diff.z)
	_pitch = clampf(atan2(diff.y, maxf(flat_len, 0.0001)), PITCH_MIN, PITCH_MAX)
	_apply_angles()
	_sync_clean_camera()


func _sync_angles_from_nodes() -> void:
	_yaw = rotation.y
	if camera_pivot != null:
		_pitch = clampf(camera_pivot.rotation.x, PITCH_MIN, PITCH_MAX)


func _apply_angles() -> void:
	rotation.y = _yaw
	if camera_pivot != null:
		camera_pivot.rotation.x = _pitch


func _sync_clean_camera() -> void:
	if external_camera_override:
		return
	if _clean_camera == null or main_camera == null:
		return
	_clean_camera.global_transform = main_camera.global_transform
	_clean_camera.fov = main_camera.fov
	_clean_camera.near = main_camera.near
	_clean_camera.far = main_camera.far
	_clean_camera.cull_mask = 1


func _sync_hud_state() -> void:
	if _hud == null:
		return
	_hud.set("camera_mode_label", get_camera_mode_name())
	_hud.set("drone_mode_active", (not external_camera_override) and is_drone_mode())
	_hud.set("mouse_captured", is_mouse_captured())
	_hud.set("input_blocked", _paused)


func _input(event: InputEvent) -> void:
	if event == null:
		return

	if event is InputEventMouseMotion:
		if not external_camera_override and not _paused and is_mouse_captured():
			var mm: InputEventMouseMotion = event
			var sens_rad: float = mouse_sensitivity * MOUSE_RAD_PER_SENS_UNIT
			var y_sign: float = -1.0 if invert_y else 1.0
			_yaw -= mm.relative.x * sens_rad
			_pitch = clampf(_pitch - mm.relative.y * sens_rad * y_sign, PITCH_MIN, PITCH_MAX)
			_apply_angles()
			_sync_clean_camera()
			var vp: Viewport = get_viewport()
			if vp != null:
				vp.set_input_as_handled()
		return

	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if _paused:
			return
		# Left-Click when mouse unlocked -> capture immediately & consume click (NO fire HIT!)
		if mb.pressed and mb.button_index == MOUSE_BUTTON_LEFT and not is_mouse_captured():
			capture_mouse()
			var vp_c: Viewport = get_viewport()
			if vp_c != null:
				vp_c.set_input_as_handled()
			return
		# Drone FOV zoom via mouse wheel (controlled by SettingsManager.zoom_sensitivity)
		if not external_camera_override and mb.pressed and is_mouse_captured() and camera_mode == CameraMode.DRONE:
			if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
				_current_fov = clampf(_current_fov - zoom_sensitivity, fov_min, fov_max)
				if main_camera != null:
					main_camera.fov = _current_fov
				_sync_clean_camera()
				return
			if mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				_current_fov = clampf(_current_fov + zoom_sensitivity, fov_min, fov_max)
				if main_camera != null:
					main_camera.fov = _current_fov
				_sync_clean_camera()
				return
		return

	if event is InputEventKey:
		var ke: InputEventKey = event
		if not ke.pressed or ke.echo:
			return
		match ke.keycode:
			KEY_ESCAPE:
				if _paused and _pause_menu != null and _pause_menu.has_method("is_settings_open") and bool(_pause_menu.call("is_settings_open")):
					_pause_menu.call("close_settings_panel")
				else:
					set_paused(not _paused)
				var vp_e: Viewport = get_viewport()
				if vp_e != null:
					vp_e.set_input_as_handled()
			KEY_TAB:
				if not _paused:
					toggle_mouse_capture()
					var vp_t: Viewport = get_viewport()
					if vp_t != null:
						vp_t.set_input_as_handled()
			KEY_V:
				if not _paused:
					if _world_controller != null and _world_controller.has_method("handle_mode_toggle"):
						_world_controller.call("handle_mode_toggle", self)
					else:
						toggle_camera_mode()
					var vp_v: Viewport = get_viewport()
					if vp_v != null:
						vp_v.set_input_as_handled()
			KEY_R:
				if not _paused:
					_trigger_randomize()
					var vp_r: Viewport = get_viewport()
					if vp_r != null:
						vp_r.set_input_as_handled()
			KEY_1:
				if not _paused:
					_trigger_teleport(1)
			KEY_2:
				if not _paused:
					_trigger_teleport(2)
			KEY_3:
				if not _paused:
					_trigger_teleport(3)


func _process(delta: float) -> void:
	if _auto_capture_grace_timer > 0.0:
		_auto_capture_grace_timer -= delta
		if not _paused and not _user_unlocked_mouse and not is_mouse_captured():
			if DisplayServer.get_name() != "headless" and DisplayServer.window_is_focused():
				capture_mouse()

	if not _paused and not external_camera_override:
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
			_apply_angles()

	_sync_clean_camera()
	_sync_hud_state()


func _physics_process(delta: float) -> void:
	if _paused or external_camera_override:
		return

	if camera_mode == CameraMode.FPS:
		_step_fps_physics(delta)
	else:
		_step_drone_physics(delta)

	_sync_clean_camera()


func _step_fps_physics(delta: float) -> void:
	var fwd: Vector3 = -global_transform.basis.z
	fwd.y = 0.0
	if fwd.length_squared() > 0.0001:
		fwd = fwd.normalized()
	var right: Vector3 = global_transform.basis.x
	right.y = 0.0
	if right.length_squared() > 0.0001:
		right = right.normalized()

	var input_dir := Vector3.ZERO
	if Input.is_key_pressed(KEY_W):
		input_dir += fwd
	if Input.is_key_pressed(KEY_S):
		input_dir -= fwd
	if Input.is_key_pressed(KEY_D):
		input_dir += right
	if Input.is_key_pressed(KEY_A):
		input_dir -= right

	var speed: float = sprint_speed if Input.is_key_pressed(KEY_SHIFT) else walk_speed
	if input_dir.length_squared() > 0.0001:
		input_dir = input_dir.normalized()
		velocity.x = input_dir.x * speed
		velocity.z = input_dir.z * speed
	else:
		velocity.x = move_toward(velocity.x, 0.0, speed * 10.0 * delta)
		velocity.z = move_toward(velocity.z, 0.0, speed * 10.0 * delta)

	if not is_on_floor():
		velocity.y -= gravity * delta
	elif Input.is_key_pressed(KEY_SPACE):
		velocity.y = jump_velocity

	move_and_slide()
	global_position.x = clampf(global_position.x, -world_bound_xz, world_bound_xz)
	global_position.z = clampf(global_position.z, -world_bound_xz, world_bound_xz)
	if global_position.y < -3.0:
		global_position.y = 0.25
		velocity.y = 0.0


func _step_drone_physics(delta: float) -> void:
	var cam_basis: Basis = main_camera.global_transform.basis if main_camera != null else global_transform.basis
	var fwd: Vector3 = -cam_basis.z
	var right: Vector3 = cam_basis.x

	var input_dir := Vector3.ZERO
	if Input.is_key_pressed(KEY_W):
		input_dir += fwd
	if Input.is_key_pressed(KEY_S):
		input_dir -= fwd
	if Input.is_key_pressed(KEY_D):
		input_dir += right
	if Input.is_key_pressed(KEY_A):
		input_dir -= right
	if Input.is_key_pressed(KEY_SPACE) or Input.is_key_pressed(KEY_E):
		input_dir += Vector3.UP
	if Input.is_key_pressed(KEY_CTRL) or Input.is_key_pressed(KEY_Q):
		input_dir -= Vector3.UP

	var max_spd: float = drone_boost_speed if Input.is_key_pressed(KEY_SHIFT) else drone_speed
	var target_vel: Vector3 = input_dir.normalized() * max_spd if input_dir.length_squared() > 0.0001 else Vector3.ZERO
	var smooth_alpha: float = 1.0 - exp(-maxf(drone_damping, 0.1) * delta)
	_drone_velocity = _drone_velocity.lerp(target_vel, clampf(smooth_alpha, 0.0, 1.0))

	global_position += _drone_velocity * delta
	global_position.x = clampf(global_position.x, -world_bound_xz, world_bound_xz)
	global_position.z = clampf(global_position.z, -world_bound_xz, world_bound_xz)
	global_position.y = clampf(global_position.y, drone_min_y, drone_max_y)


func _trigger_randomize() -> void:
	if _world_controller != null and _world_controller.has_method("randomize_scene_props"):
		_world_controller.call("randomize_scene_props")


func _trigger_teleport(slot: int) -> void:
	if _world_controller != null and _world_controller.has_method("apply_teleport_preset"):
		_world_controller.call("apply_teleport_preset", slot, self)


func _on_pause_resume() -> void:
	set_paused(false)


func _on_pause_randomize() -> void:
	_trigger_randomize()
	set_paused(false)


func _on_pause_toggle_mode() -> void:
	if _world_controller != null and _world_controller.has_method("handle_mode_toggle"):
		_world_controller.call("handle_mode_toggle", self)
	else:
		toggle_camera_mode()


func _on_pause_main_menu() -> void:
	_paused = false
	Input.set_mouse_mode(Input.MOUSE_MODE_VISIBLE)
	get_tree().change_scene_to_file(MAIN_MENU_SCENE)


func _on_pause_quit() -> void:
	get_tree().quit()

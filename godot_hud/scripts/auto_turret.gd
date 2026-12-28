extends Node3D
## Autonomous Visual-Servoing Auto-Lock Turret (`auto_turret.gd`).
##
## STRICT ZERO-CHEATING INVARIANT:
## - Reads ONLY live YOLO26 detections delivered over UDP 5005 via `MainHUD`
##   (`x, y, w, h, conf, cls` in normalized 0..1 image space).
## - NEVER queries Godot 3D scene target node transforms or positions!
## - Uses pinhole-camera Image-Based Visual Servoing (IBVS) with PD damping,
##   deadzone, slew-rate clamping, sticky target locking, and patrol sweep.
## - Places all turret meshes/laser/muzzle FX on visual layer 2 so the coaxial
##   `OpticalCamera` / `CleanFeedViewport` (`cull_mask = 1`) sends a 100% clean,
##   zero-parallax, barrel-free 640x360 feed to YOLO26 `best.pt`.

const MOUSE_RAD_PER_SENS_UNIT: float = 0.01
const ASPECT_RATIO: float = 640.0 / 360.0
const FILTER_OPTIONS: Array[String] = ["", "bottle", "cup", "cell phone"]

@export var hud_path: NodePath = NodePath("../HUDLayer/MainHUD")
@export var clean_camera_path: NodePath = NodePath("../CleanFeedViewport/CleanCamera")

@export var auto_lock_enabled: bool = true
@export var auto_fire_enabled: bool = true
@export var track_conf_threshold: float = 0.42
@export var deadzone_norm: float = 0.018
@export var kp_yaw: float = 3.2
@export var kp_pitch: float = 3.0
@export var kd_damping: float = 0.20
@export var max_slew_rate: float = 1.65
@export var servo_accel: float = 9.0

@export var yaw_min_deg: float = -120.0
@export var yaw_max_deg: float = 120.0
@export var pitch_min_deg: float = -34.0
@export var pitch_max_deg: float = 28.0

@export var patrol_sweep_deg: float = 36.0
@export var patrol_speed: float = 0.34
@export var patrol_pitch_deg: float = -10.0
@export var target_hold_time: float = 0.45
@export var patrol_delay: float = 1.25
@export var auto_fire_cooldown: float = 1.35

@export var optical_fov_default: float = 38.0
@export var optical_fov_min: float = 22.0
@export var optical_fov_max: float = 72.0

@onready var base_model: Node3D = $BaseModel
@onready var yaw_pivot: Node3D = $YawPivot
@onready var pitch_pivot: Node3D = $YawPivot/PitchPivot
@onready var head_model: Node3D = $YawPivot/PitchPivot/HeadModel
@onready var optical_camera: Camera3D = $YawPivot/PitchPivot/OpticalCamera
@onready var turret_view_camera: Camera3D = $YawPivot/PitchPivot/TurretViewCamera
@onready var muzzle_point: Marker3D = $YawPivot/PitchPivot/MuzzlePoint
@onready var laser_beam: MeshInstance3D = $YawPivot/PitchPivot/LaserBeam
@onready var muzzle_flash: MeshInstance3D = $YawPivot/PitchPivot/MuzzleFlash

var _hud: Node
var _clean_camera: Camera3D
var _is_seated: bool = true
var _paused: bool = false
var _mouse_captured: bool = true

var _yaw: float = 0.0
var _pitch: float = deg_to_rad(-10.0)
var _yaw_vel: float = 0.0
var _pitch_vel: float = 0.0
var _prev_err_yaw: float = 0.0
var _prev_err_pitch: float = 0.0
var _has_prev_err: bool = false

var _filter_index: int = 0
var _tracked_cls: String = ""
var _tracked_conf: float = 0.0
var _tracked_uv: Vector2 = Vector2(0.5, 0.5)
var _time_since_target: float = 0.0
var _patrol_phase: float = 0.0
var _servo_state: String = "SCAN"

var _auto_fire_timer: float = 0.0
var _recoil_amount: float = 0.0
var _flash_timer: float = 0.0
var _head_rest_z: float = 0.0
var _current_fov: float = 38.0

var _mouse_sensitivity: float = 0.25
var _invert_y: bool = false
var _zoom_sensitivity: float = 4.0

var _laser_mat: StandardMaterial3D
var _flash_mat: StandardMaterial3D


func _ready() -> void:
	add_to_group("auto_turret")
	_hud = get_node_or_null(hud_path)
	_clean_camera = get_node_or_null(clean_camera_path) as Camera3D

	if head_model != null:
		_head_rest_z = head_model.position.z

	# Put ALL turret geometry & FX strictly on visual layer 2 so CleanCamera
	# (cull_mask = 1) NEVER sees turret barrel, housing, pedestal, or laser!
	if base_model != null:
		_set_layers_recursive(base_model, 2)
	if head_model != null:
		_set_layers_recursive(head_model, 2)
	if laser_beam != null:
		laser_beam.layers = 2
		_setup_laser_material()
	if muzzle_flash != null:
		muzzle_flash.layers = 2
		muzzle_flash.visible = false
		_setup_flash_material()

	_current_fov = clampf(optical_fov_default, optical_fov_min, optical_fov_max)
	if turret_view_camera != null:
		turret_view_camera.cull_mask = 0xFFFFFFFF
		turret_view_camera.fov = _current_fov
	if optical_camera != null:
		optical_camera.cull_mask = 1
		optical_camera.fov = _current_fov

	if _hud != null and _hud.has_signal("hud_event_emitted"):
		if not _hud.is_connected("hud_event_emitted", _on_hud_event):
			_hud.connect("hud_event_emitted", _on_hud_event)

	_connect_settings_manager()
	apply_settings_from_manager()
	_apply_pivot_angles()
	_sync_cameras()
	_update_visual_fx(0.0)


func _exit_tree() -> void:
	var sm: Node = _get_settings_manager()
	if sm != null and sm.has_signal("settings_changed"):
		if sm.is_connected("settings_changed", apply_settings_from_manager):
			sm.disconnect("settings_changed", apply_settings_from_manager)
	if _hud != null and _hud.has_signal("hud_event_emitted"):
		if _hud.is_connected("hud_event_emitted", _on_hud_event):
			_hud.disconnect("hud_event_emitted", _on_hud_event)


func _set_layers_recursive(node: Node, layer_mask: int) -> void:
	if node is VisualInstance3D:
		(node as VisualInstance3D).layers = layer_mask
	for child in node.get_children():
		_set_layers_recursive(child, layer_mask)


func _setup_laser_material() -> void:
	_laser_mat = StandardMaterial3D.new()
	_laser_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_laser_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_laser_mat.albedo_color = Color(0.15, 0.90, 1.0, 0.55)
	_laser_mat.emission_enabled = true
	_laser_mat.emission = Color(0.15, 0.90, 1.0)
	_laser_mat.emission_energy_multiplier = 2.2
	laser_beam.material_override = _laser_mat


func _setup_flash_material() -> void:
	_flash_mat = StandardMaterial3D.new()
	_flash_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_flash_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_flash_mat.albedo_color = Color(1.0, 0.68, 0.16, 0.92)
	_flash_mat.emission_enabled = true
	_flash_mat.emission = Color(1.0, 0.55, 0.10)
	_flash_mat.emission_energy_multiplier = 4.5
	muzzle_flash.material_override = _flash_mat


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
	_mouse_sensitivity = float(sm.get("mouse_sensitivity"))
	_invert_y = bool(sm.get("invert_y"))
	_zoom_sensitivity = float(sm.get("zoom_sensitivity"))


func set_seated(seated: bool) -> void:
	_is_seated = seated
	if turret_view_camera != null:
		turret_view_camera.current = seated
	if seated:
		_sync_cameras()
	elif _hud != null:
		_hud.set("turret_status_text", "")


func set_control_state(paused: bool, captured: bool) -> void:
	_paused = paused
	_mouse_captured = captured


func set_auto_lock_enabled(enabled: bool) -> void:
	auto_lock_enabled = enabled
	_yaw_vel = 0.0
	_pitch_vel = 0.0
	_has_prev_err = false
	_update_hud_telemetry()


func toggle_auto_lock() -> void:
	set_auto_lock_enabled(not auto_lock_enabled)


func toggle_auto_fire() -> void:
	auto_fire_enabled = not auto_fire_enabled
	_update_hud_telemetry()


func cycle_class_filter() -> void:
	_filter_index = (_filter_index + 1) % FILTER_OPTIONS.size()
	_tracked_cls = ""
	_has_prev_err = false
	_update_hud_telemetry()


func get_class_filter() -> String:
	return FILTER_OPTIONS[_filter_index]


func get_mode_label() -> String:
	return "TURRET AUTO" if auto_lock_enabled else "TURRET MANUAL"


func get_servo_state() -> String:
	return _servo_state


func get_yaw_rad() -> float:
	return _yaw


func get_pitch_rad() -> float:
	return _pitch


func reset_aim(yaw_deg: float = 0.0, pitch_deg: float = -7.5) -> void:
	_yaw = clampf(deg_to_rad(yaw_deg), deg_to_rad(yaw_min_deg), deg_to_rad(yaw_max_deg))
	_pitch = clampf(deg_to_rad(pitch_deg), deg_to_rad(pitch_min_deg), deg_to_rad(pitch_max_deg))
	_yaw_vel = 0.0
	_pitch_vel = 0.0
	_has_prev_err = false
	_time_since_target = 0.0
	_patrol_phase = 0.0
	_apply_pivot_angles()
	_sync_cameras()


func _input(event: InputEvent) -> void:
	if not _is_seated or _paused or event == null:
		return

	# True Mouse-Look in TURRET MANUAL mode (ZERO Right-Click requirement!)
	if event is InputEventMouseMotion:
		if not auto_lock_enabled and _mouse_captured:
			var mm: InputEventMouseMotion = event
			var sens_rad: float = _mouse_sensitivity * MOUSE_RAD_PER_SENS_UNIT
			var y_sign: float = -1.0 if _invert_y else 1.0
			_yaw = clampf(_yaw - mm.relative.x * sens_rad, deg_to_rad(yaw_min_deg), deg_to_rad(yaw_max_deg))
			_pitch = clampf(_pitch - mm.relative.y * sens_rad * y_sign, deg_to_rad(pitch_min_deg), deg_to_rad(pitch_max_deg))
			_apply_pivot_angles()
			_sync_cameras()
			var vp: Viewport = get_viewport()
			if vp != null:
				vp.set_input_as_handled()
		return

	# Optical FOV zoom via mouse wheel (always keeps TurretViewCamera & OpticalCamera synced!)
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.pressed and _mouse_captured:
			if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
				_current_fov = clampf(_current_fov - _zoom_sensitivity, optical_fov_min, optical_fov_max)
				_sync_cameras()
			elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
				_current_fov = clampf(_current_fov + _zoom_sensitivity, optical_fov_min, optical_fov_max)
				_sync_cameras()
		return


func _process(delta: float) -> void:
	if not _paused:
		if _auto_fire_timer > 0.0:
			_auto_fire_timer = maxf(0.0, _auto_fire_timer - delta)
		if _is_seated and auto_lock_enabled:
			step_visual_servoing(delta)
		elif _is_seated and not auto_lock_enabled:
			_servo_state = "MANUAL"
		else:
			_servo_state = "STANDBY"
	_update_visual_fx(delta)
	if _is_seated:
		_sync_cameras()
		_update_hud_telemetry()


func step_visual_servoing(delta: float) -> void:
	## Pure Image-Based Visual Servoing (IBVS) step reading ONLY live YOLO26
	## detections from `MainHUD` (received over UDP 5005).
	var safe_dt: float = clampf(delta, 0.001, 0.1)
	var dets: Array = []
	var link_ok: bool = false
	if _hud != null:
		link_ok = bool(_hud.call("is_link_active")) if _hud.has_method("is_link_active") else false
		if _hud.has_method("get_live_detections"):
			dets = _hud.call("get_live_detections")

	var chosen: Dictionary = _select_best_detection(dets) if link_ok else {}

	if not chosen.is_empty():
		_time_since_target = 0.0
		_tracked_cls = String(chosen["cls"])
		_tracked_conf = float(chosen["conf"])
		var det_x: float = clampf(float(chosen["x"]), 0.0, 1.0)
		var det_y: float = clampf(float(chosen["y"]), 0.0, 1.0)
		_tracked_uv = Vector2(det_x, det_y)

		var err_x: float = det_x - 0.5
		var err_y: float = det_y - 0.5

		# Pinhole camera projection: normalized image offset -> optical angular error (rad).
		var vfov_rad: float = deg_to_rad(_current_fov)
		var tan_half_v: float = tan(vfov_rad * 0.5)
		var tan_half_h: float = tan_half_v * ASPECT_RATIO

		# Positive err_x (right of center) -> decrease yaw (pan right).
		# Positive err_y (below center) -> decrease pitch (tilt down).
		var ang_err_yaw: float = 0.0 if absf(err_x) < deadzone_norm else -atan(2.0 * err_x * tan_half_h)
		var ang_err_pitch: float = 0.0 if absf(err_y) < deadzone_norm else -atan(2.0 * err_y * tan_half_v)

		var d_yaw: float = 0.0
		var d_pitch: float = 0.0
		if _has_prev_err:
			d_yaw = clampf((ang_err_yaw - _prev_err_yaw) / safe_dt, -4.0, 4.0)
			d_pitch = clampf((ang_err_pitch - _prev_err_pitch) / safe_dt, -4.0, 4.0)
		_prev_err_yaw = ang_err_yaw
		_prev_err_pitch = ang_err_pitch
		_has_prev_err = true

		var desired_yaw_vel: float = clampf(kp_yaw * ang_err_yaw + kd_damping * d_yaw, -max_slew_rate, max_slew_rate)
		var desired_pitch_vel: float = clampf(kp_pitch * ang_err_pitch + kd_damping * d_pitch, -max_slew_rate, max_slew_rate)

		var alpha: float = clampf(1.0 - exp(-servo_accel * safe_dt), 0.0, 1.0)
		_yaw_vel = lerpf(_yaw_vel, desired_yaw_vel, alpha)
		_pitch_vel = lerpf(_pitch_vel, desired_pitch_vel, alpha)

		_yaw = clampf(_yaw + _yaw_vel * safe_dt, deg_to_rad(yaw_min_deg), deg_to_rad(yaw_max_deg))
		_pitch = clampf(_pitch + _pitch_vel * safe_dt, deg_to_rad(pitch_min_deg), deg_to_rad(pitch_max_deg))

		var hud_locked: bool = _hud != null and _hud.has_method("is_locked") and bool(_hud.call("is_locked"))
		var hud_locking: bool = _hud != null and _hud.has_method("is_locking") and bool(_hud.call("is_locking"))
		if hud_locked:
			_servo_state = "LOCKED"
			if auto_fire_enabled and _auto_fire_timer <= 0.0 and _hud.has_method("request_fire"):
				_hud.call("request_fire")
				_auto_fire_timer = auto_fire_cooldown
		elif hud_locking:
			_servo_state = "LOCKING"
		else:
			_servo_state = "TRACKING"
	else:
		_time_since_target += safe_dt
		_has_prev_err = false
		if _time_since_target < target_hold_time:
			# Brief hold to absorb YOLO inference jitter without snapping away.
			_yaw_vel = move_toward(_yaw_vel, 0.0, servo_accel * safe_dt)
			_pitch_vel = move_toward(_pitch_vel, 0.0, servo_accel * safe_dt)
			_servo_state = "HOLD"
		elif _time_since_target < patrol_delay:
			_yaw_vel = move_toward(_yaw_vel, 0.0, servo_accel * safe_dt)
			_pitch_vel = move_toward(_pitch_vel, 0.0, servo_accel * safe_dt)
			_tracked_cls = ""
			_tracked_conf = 0.0
			_servo_state = "SCAN"
		else:
			# Smooth autonomous sinusoidal patrol sweep across the fortress firing lanes.
			_tracked_cls = ""
			_tracked_conf = 0.0
			_servo_state = "PATROL"
			_patrol_phase += safe_dt * patrol_speed
			var target_yaw: float = sin(_patrol_phase) * deg_to_rad(patrol_sweep_deg)
			var target_pitch: float = deg_to_rad(patrol_pitch_deg) + cos(_patrol_phase * 1.7) * deg_to_rad(2.2)
			var err_y_pat: float = target_yaw - _yaw
			var err_p_pat: float = target_pitch - _pitch
			_yaw_vel = lerpf(_yaw_vel, clampf(err_y_pat * 1.8, -0.75, 0.75), clampf(safe_dt * 4.0, 0.0, 1.0))
			_pitch_vel = lerpf(_pitch_vel, clampf(err_p_pat * 1.8, -0.45, 0.45), clampf(safe_dt * 4.0, 0.0, 1.0))
			_yaw = clampf(_yaw + _yaw_vel * safe_dt, deg_to_rad(yaw_min_deg), deg_to_rad(yaw_max_deg))
			_pitch = clampf(_pitch + _pitch_vel * safe_dt, deg_to_rad(pitch_min_deg), deg_to_rad(pitch_max_deg))

	_apply_pivot_angles()
	_sync_cameras()


func _select_best_detection(dets: Array) -> Dictionary:
	var filter_cls: String = get_class_filter()
	var best: Dictionary = {}
	var best_score: float = -1e9

	for item in dets:
		if not (item is Dictionary):
			continue
		var det: Dictionary = item
		var cls_name: String = String(det.get("cls", ""))
		var conf: float = float(det.get("conf", 0.0))
		if conf < track_conf_threshold:
			continue
		if not filter_cls.is_empty() and cls_name != filter_cls:
			continue
		var ux: float = float(det.get("x", 0.5))
		var uy: float = float(det.get("y", 0.5))
		var dist_center: float = Vector2(ux - 0.5, uy - 0.5).length()
		var score: float = conf * 1.6 - dist_center * 1.25
		# Sticky bonus prevents oscillation between equally confident targets.
		if not _tracked_cls.is_empty() and cls_name == _tracked_cls:
			var dist_prev: float = Vector2(ux - _tracked_uv.x, uy - _tracked_uv.y).length()
			if dist_prev < 0.25:
				score += 0.45 - dist_prev
		if score > best_score:
			best_score = score
			best = det
	return best


func _apply_pivot_angles() -> void:
	if yaw_pivot != null:
		yaw_pivot.rotation.y = _yaw
	if pitch_pivot != null:
		pitch_pivot.rotation.x = _pitch


func _sync_cameras() -> void:
	if turret_view_camera != null:
		turret_view_camera.fov = _current_fov
	if optical_camera != null:
		optical_camera.fov = _current_fov
		optical_camera.cull_mask = 1
	if _is_seated and _clean_camera != null and optical_camera != null:
		_clean_camera.global_transform = optical_camera.global_transform
		_clean_camera.fov = optical_camera.fov
		_clean_camera.near = optical_camera.near
		_clean_camera.far = optical_camera.far
		# Critical: exclude layer 2 (turret meshes/laser/muzzle flash) from YOLO26 feed!
		_clean_camera.cull_mask = 1


func _on_hud_event(event_name: String, _cls_name: String) -> void:
	if event_name == "hit":
		_play_fire_fx()


func _play_fire_fx() -> void:
	_recoil_amount = 0.22
	_flash_timer = 0.14
	if muzzle_flash != null:
		muzzle_flash.visible = true


func _update_visual_fx(delta: float) -> void:
	if _recoil_amount > 0.0:
		_recoil_amount = maxf(0.0, _recoil_amount - delta * 1.45)
	if head_model != null:
		head_model.position.z = _head_rest_z + _recoil_amount

	if _flash_timer > 0.0:
		_flash_timer = maxf(0.0, _flash_timer - delta)
		if muzzle_flash != null:
			muzzle_flash.visible = _flash_timer > 0.0
			var sc: float = 0.8 + (_flash_timer / 0.14) * 0.9
			muzzle_flash.scale = Vector3(sc, sc, sc * 1.4)
	elif muzzle_flash != null:
		muzzle_flash.visible = false

	if _laser_mat != null:
		var col: Color = Color(0.15, 0.90, 1.0, 0.45)
		if _flash_timer > 0.0:
			col = Color(1.0, 0.45, 0.10, 0.95)
		elif _servo_state == "LOCKED":
			col = Color(1.0, 0.18, 0.24, 0.85)
		elif _servo_state == "LOCKING" or _servo_state == "TRACKING":
			col = Color(1.0, 0.76, 0.14, 0.72)
		_laser_mat.albedo_color = col
		_laser_mat.emission = Color(col.r, col.g, col.b)


func _update_hud_telemetry() -> void:
	if _hud == null or not _is_seated:
		return
	var filt: String = "ALL" if get_class_filter().is_empty() else get_class_filter().to_upper()
	var af: String = "ON" if auto_fire_enabled else "OFF"
	var tgt_part: String = ""
	if not _tracked_cls.is_empty():
		tgt_part = " [%s %d%%]" % [_tracked_cls.to_upper(), int(round(_tracked_conf * 100.0))]

	var txt: String = "AUTO-TURRET: %s%s | AUTO-FIRE:%s | FILTER:%s | YAW:%+.0f° PITCH:%+.0f°" % [
		_servo_state,
		tgt_part,
		af,
		filt,
		rad_to_deg(_yaw),
		rad_to_deg(_pitch),
	]
	var col: Color = Color(0.15, 0.90, 1.0, 0.95)
	if _servo_state == "LOCKED":
		col = Color(1.0, 0.24, 0.28, 0.98)
	elif _servo_state == "LOCKING" or _servo_state == "TRACKING":
		col = Color(1.0, 0.78, 0.16, 0.98)
	elif _servo_state == "MANUAL":
		col = Color(0.24, 0.95, 0.56, 0.95)

	_hud.set("turret_status_text", txt)
	_hud.set("turret_status_color", col)

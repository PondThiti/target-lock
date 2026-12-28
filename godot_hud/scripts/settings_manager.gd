extends Node
## Persistent Sensitivity & Controls Settings singleton (Autoload: `SettingsManager`).
##
## Stores user preferences in `user://settings.cfg` via `ConfigFile`, clamps all
## parameters to safe bounds, saves automatically on change, and emits
## `settings_changed` immediately so active gameplay cameras react live.

signal settings_changed

const SETTINGS_PATH: String = "user://settings.cfg"
const SECTION: String = "controls"

const MIN_MOUSE_SENSITIVITY: float = 0.05
const MAX_MOUSE_SENSITIVITY: float = 1.50
const DEFAULT_MOUSE_SENSITIVITY: float = 0.25

const DEFAULT_INVERT_Y: bool = false

const MIN_FPS_WALK_SPEED: float = 1.5
const MAX_FPS_WALK_SPEED: float = 10.0
const DEFAULT_FPS_WALK_SPEED: float = 3.8

const MIN_FPS_SPRINT_MULTIPLIER: float = 1.2
const MAX_FPS_SPRINT_MULTIPLIER: float = 3.0
const DEFAULT_FPS_SPRINT_MULTIPLIER: float = 1.8

const MIN_DRONE_FLY_SPEED: float = 3.0
const MAX_DRONE_FLY_SPEED: float = 25.0
const DEFAULT_DRONE_FLY_SPEED: float = 10.0

const MIN_DRONE_SMOOTHNESS: float = 1.0
const MAX_DRONE_SMOOTHNESS: float = 15.0
const DEFAULT_DRONE_SMOOTHNESS: float = 6.0

const MIN_ZOOM_SENSITIVITY: float = 1.0
const MAX_ZOOM_SENSITIVITY: float = 10.0
const DEFAULT_ZOOM_SENSITIVITY: float = 4.0

const MIN_BASE_FOV: float = 50.0
const MAX_BASE_FOV: float = 100.0
const DEFAULT_BASE_FOV: float = 70.0

const MIN_TARGET_RESPAWN_DELAY: float = 1.0
const MAX_TARGET_RESPAWN_DELAY: float = 10.0
const DEFAULT_TARGET_RESPAWN_DELAY: float = 3.0

var config_path: String = SETTINGS_PATH
var _suppress_updates: bool = false

var mouse_sensitivity: float = DEFAULT_MOUSE_SENSITIVITY:
	set(value):
		var clamped: float = clampf(value, MIN_MOUSE_SENSITIVITY, MAX_MOUSE_SENSITIVITY)
		if is_equal_approx(mouse_sensitivity, clamped):
			return
		mouse_sensitivity = clamped
		_notify_changed()

var invert_y: bool = DEFAULT_INVERT_Y:
	set(value):
		if invert_y == value:
			return
		invert_y = value
		_notify_changed()

var fps_walk_speed: float = DEFAULT_FPS_WALK_SPEED:
	set(value):
		var clamped: float = clampf(value, MIN_FPS_WALK_SPEED, MAX_FPS_WALK_SPEED)
		if is_equal_approx(fps_walk_speed, clamped):
			return
		fps_walk_speed = clamped
		_notify_changed()

var fps_sprint_multiplier: float = DEFAULT_FPS_SPRINT_MULTIPLIER:
	set(value):
		var clamped: float = clampf(value, MIN_FPS_SPRINT_MULTIPLIER, MAX_FPS_SPRINT_MULTIPLIER)
		if is_equal_approx(fps_sprint_multiplier, clamped):
			return
		fps_sprint_multiplier = clamped
		_notify_changed()

var drone_fly_speed: float = DEFAULT_DRONE_FLY_SPEED:
	set(value):
		var clamped: float = clampf(value, MIN_DRONE_FLY_SPEED, MAX_DRONE_FLY_SPEED)
		if is_equal_approx(drone_fly_speed, clamped):
			return
		drone_fly_speed = clamped
		_notify_changed()

var drone_smoothness: float = DEFAULT_DRONE_SMOOTHNESS:
	set(value):
		var clamped: float = clampf(value, MIN_DRONE_SMOOTHNESS, MAX_DRONE_SMOOTHNESS)
		if is_equal_approx(drone_smoothness, clamped):
			return
		drone_smoothness = clamped
		_notify_changed()

var zoom_sensitivity: float = DEFAULT_ZOOM_SENSITIVITY:
	set(value):
		var clamped: float = clampf(value, MIN_ZOOM_SENSITIVITY, MAX_ZOOM_SENSITIVITY)
		if is_equal_approx(zoom_sensitivity, clamped):
			return
		zoom_sensitivity = clamped
		_notify_changed()

var base_fov: float = DEFAULT_BASE_FOV:
	set(value):
		var clamped: float = clampf(value, MIN_BASE_FOV, MAX_BASE_FOV)
		if is_equal_approx(base_fov, clamped):
			return
		base_fov = clamped
		_notify_changed()

var target_respawn_delay: float = DEFAULT_TARGET_RESPAWN_DELAY:
	set(value):
		var clamped: float = clampf(value, MIN_TARGET_RESPAWN_DELAY, MAX_TARGET_RESPAWN_DELAY)
		if is_equal_approx(target_respawn_delay, clamped):
			return
		target_respawn_delay = clamped
		_notify_changed()


func _ready() -> void:
	load_settings()


func _notify_changed() -> void:
	if _suppress_updates:
		return
	save_settings()
	settings_changed.emit()


func _apply_defaults_silent() -> void:
	mouse_sensitivity = DEFAULT_MOUSE_SENSITIVITY
	invert_y = DEFAULT_INVERT_Y
	fps_walk_speed = DEFAULT_FPS_WALK_SPEED
	fps_sprint_multiplier = DEFAULT_FPS_SPRINT_MULTIPLIER
	drone_fly_speed = DEFAULT_DRONE_FLY_SPEED
	drone_smoothness = DEFAULT_DRONE_SMOOTHNESS
	zoom_sensitivity = DEFAULT_ZOOM_SENSITIVITY
	base_fov = DEFAULT_BASE_FOV
	target_respawn_delay = DEFAULT_TARGET_RESPAWN_DELAY


func load_settings(path: String = "") -> Error:
	var target_path: String = config_path if path.is_empty() else path
	var cfg := ConfigFile.new()
	var err: Error = cfg.load(target_path)

	_suppress_updates = true
	if err == OK:
		mouse_sensitivity = float(cfg.get_value(SECTION, "mouse_sensitivity", DEFAULT_MOUSE_SENSITIVITY))
		invert_y = bool(cfg.get_value(SECTION, "invert_y", DEFAULT_INVERT_Y))
		fps_walk_speed = float(cfg.get_value(SECTION, "fps_walk_speed", DEFAULT_FPS_WALK_SPEED))
		fps_sprint_multiplier = float(cfg.get_value(SECTION, "fps_sprint_multiplier", DEFAULT_FPS_SPRINT_MULTIPLIER))
		drone_fly_speed = float(cfg.get_value(SECTION, "drone_fly_speed", DEFAULT_DRONE_FLY_SPEED))
		drone_smoothness = float(cfg.get_value(SECTION, "drone_smoothness", DEFAULT_DRONE_SMOOTHNESS))
		zoom_sensitivity = float(cfg.get_value(SECTION, "zoom_sensitivity", DEFAULT_ZOOM_SENSITIVITY))
		base_fov = float(cfg.get_value(SECTION, "base_fov", DEFAULT_BASE_FOV))
		target_respawn_delay = float(cfg.get_value(SECTION, "target_respawn_delay", DEFAULT_TARGET_RESPAWN_DELAY))
	else:
		_apply_defaults_silent()
	_suppress_updates = false

	settings_changed.emit()
	return err


func save_settings(path: String = "") -> Error:
	var target_path: String = config_path if path.is_empty() else path
	var cfg := ConfigFile.new()
	cfg.set_value(SECTION, "mouse_sensitivity", mouse_sensitivity)
	cfg.set_value(SECTION, "invert_y", invert_y)
	cfg.set_value(SECTION, "fps_walk_speed", fps_walk_speed)
	cfg.set_value(SECTION, "fps_sprint_multiplier", fps_sprint_multiplier)
	cfg.set_value(SECTION, "drone_fly_speed", drone_fly_speed)
	cfg.set_value(SECTION, "drone_smoothness", drone_smoothness)
	cfg.set_value(SECTION, "zoom_sensitivity", zoom_sensitivity)
	cfg.set_value(SECTION, "base_fov", base_fov)
	cfg.set_value(SECTION, "target_respawn_delay", target_respawn_delay)
	return cfg.save(target_path)


func reset_defaults() -> void:
	_suppress_updates = true
	_apply_defaults_silent()
	_suppress_updates = false
	save_settings()
	settings_changed.emit()


func get_settings_dict() -> Dictionary:
	return {
		"mouse_sensitivity": mouse_sensitivity,
		"invert_y": invert_y,
		"fps_walk_speed": fps_walk_speed,
		"fps_sprint_multiplier": fps_sprint_multiplier,
		"drone_fly_speed": drone_fly_speed,
		"drone_smoothness": drone_smoothness,
		"zoom_sensitivity": zoom_sensitivity,
		"base_fov": base_fov,
		"target_respawn_delay": target_respawn_delay,
	}

extends Node3D
## Controller for `test_lab.tscn` (ห้องทดลอง).
## Preserves the controlled `envA`/`envB`/`envC` benchmark room from `world_scene.tscn`
## while using the upgraded shared FPS/Drone true mouse-look `Player` and Pause Menu.

const CaptureLogicScript := preload("res://scripts/capture_logic.gd")

@onready var world_scene: Node = $WorldScene
@onready var player: Node = $Player
@onready var stream_bridge: Node = $LiveStreamBridge

var _env_index: int = 0
var _session_num: int = 1
var _target_seed: int = 2001


func _ready() -> void:
	if world_scene != null:
		world_scene.set("interactive_camera_enabled", false)
		var old_cam: Camera3D = world_scene.get_node_or_null("Camera3D") as Camera3D
		if old_cam != null:
			old_cam.current = false
	_apply_lab_env(0)
	_position_player_for_desk()


func _position_player_for_desk() -> void:
	if player != null and player.has_method("teleport_to"):
		# Floor is at y=-0.78 (same as world_scene.gd), desk top is y=0.0, eye_height=1.36 -> eye y=0.58!
		player.call("teleport_to", Vector3(0.0, -0.78, 1.55), 0.0, -0.30, 0)


func _apply_lab_env(env_idx: int) -> void:
	_env_index = clampi(env_idx, 0, CaptureLogicScript.ENVIRONMENTS.size() - 1)
	var env_name: String = CaptureLogicScript.ENVIRONMENTS[_env_index]
	var sess_seed: int = 42 * 1009 + _env_index * 131 + _session_num * 37
	if world_scene != null:
		world_scene.call("configure_session", env_name, _session_num, sess_seed)
		world_scene.call("randomize_targets_interactive", _target_seed, false)
	if stream_bridge != null:
		stream_bridge.set("scene_label", "TEST LAB (%s_s%02d)" % [env_name, _session_num])


func apply_teleport_preset(slot: int, _player_ref: Node) -> void:
	match slot:
		1:
			_apply_lab_env(0)  # envA
		2:
			_apply_lab_env(1)  # envB
		3:
			_apply_lab_env(2)  # envC
	_position_player_for_desk()


func randomize_scene_props() -> void:
	_target_seed += 1
	if world_scene != null and world_scene.has_method("randomize_targets_interactive"):
		world_scene.call("randomize_targets_interactive", _target_seed, false)


func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var ke: InputEventKey = event
	if not ke.pressed or ke.echo:
		return
	if player != null and player.has_method("is_paused") and bool(player.call("is_paused")):
		return
	match ke.keycode:
		KEY_F6:
			_apply_lab_env((_env_index + 1) % CaptureLogicScript.ENVIRONMENTS.size())
		KEY_F7:
			_session_num += 1
			_apply_lab_env(_env_index)
		KEY_F8:
			randomize_scene_props()

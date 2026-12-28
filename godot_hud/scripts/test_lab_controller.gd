extends Node3D
## Controller for `test_lab.tscn` (ห้องทดลอง).
## Preserves the controlled `envA`/`envB`/`envC` benchmark room, lighting, and
## clutter from `world_scene.tscn` while populating real destructible prefabs
## (`bottle.tscn`, `cup.tscn`, `cell_phone.tscn`) onto 6 desk spawn slots for
## shatter + 3.0-second random respawn testing.

const CaptureLogicScript := preload("res://scripts/capture_logic.gd")
const BOTTLE_SCENE := preload("res://scenes/prefabs/bottle.tscn")
const CUP_SCENE := preload("res://scenes/prefabs/cup.tscn")
const PHONE_SCENE := preload("res://scenes/prefabs/cell_phone.tscn")

@onready var world_scene: Node = $WorldScene
@onready var player: Node = $Player
@onready var stream_bridge: Node = $LiveStreamBridge
@onready var lab_targets: Node3D = $LabTargets
@onready var lab_spawns: Node3D = $LabTargetSpawns
@onready var respawn_manager: Node = $TargetRespawnManager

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
		# Keep world_scene's procedural TargetsRoot empty so TestLab manages real destructible prefabs.
		world_scene.call("randomize_targets_interactive", _target_seed, true)
	_spawn_destructible_desk_targets(_target_seed)
	if stream_bridge != null:
		stream_bridge.set("scene_label", "TEST LAB (%s_s%02d)" % [env_name, _session_num])


func _spawn_destructible_desk_targets(seed_val: int) -> void:
	if respawn_manager != null and respawn_manager.has_method("clear_pending_respawns"):
		respawn_manager.call("clear_pending_respawns")
	if lab_targets == null or lab_spawns == null:
		return

	for c in lab_targets.get_children():
		lab_targets.remove_child(c)
		c.queue_free()

	var markers: Array[Node3D] = []
	for child in lab_spawns.get_children():
		if child is Node3D:
			markers.append(child as Node3D)
	if markers.is_empty():
		return

	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val * 31 + 17

	# Guarantee all 3 classes on 3 desk slots, leaving the remaining 3 slots empty
	# so shattered targets randomly relocate onto unoccupied desk slots after 3.0 s.
	var slot_indices: Array[int] = []
	for i in range(markers.size()):
		slot_indices.append(i)
	for i in range(slot_indices.size() - 1, 0, -1):
		var j: int = rng.randi() % (i + 1)
		var tmp: int = slot_indices[i]
		slot_indices[i] = slot_indices[j]
		slot_indices[j] = tmp

	var classes: Array[String] = ["bottle", "cup", "cell phone"]
	var spawn_count: int = mini(3, slot_indices.size())
	for k in range(spawn_count):
		var cls_name: String = classes[k]
		var mk: Node3D = markers[slot_indices[k]]
		var inst: Node3D = _instantiate_target(cls_name, rng)
		if inst != null:
			lab_targets.add_child(inst)
			inst.global_position = mk.global_position
			inst.rotation.y = rng.randf_range(-0.35, 0.35)
			if cls_name == "cell phone":
				inst.rotation.x = -0.20

	if respawn_manager != null and respawn_manager.has_method("rescan_scene_targets"):
		respawn_manager.call("rescan_scene_targets")


func _instantiate_target(cls_name: String, rng: RandomNumberGenerator) -> Node3D:
	var scene: PackedScene = null
	match cls_name:
		"bottle":
			scene = BOTTLE_SCENE
		"cup":
			scene = CUP_SCENE
		"cell phone":
			scene = PHONE_SCENE
	if scene == null:
		return null
	var inst: Node3D = scene.instantiate() as Node3D
	if inst == null:
		return null
	inst.set("color_variant", rng.randi() % 3)
	var sc: float = rng.randf_range(0.96, 1.08)
	inst.scale = Vector3(sc, sc, sc)
	return inst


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
		world_scene.call("randomize_targets_interactive", _target_seed, true)
	_spawn_destructible_desk_targets(_target_seed)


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

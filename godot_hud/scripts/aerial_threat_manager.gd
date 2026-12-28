class_name AerialThreatManager
extends Node3D
## Optional Aerial Threats controller (`drone.tscn` & `missile.tscn`) for `fortress.tscn`.
##
## - Default `aerial_threats_enabled = false` so existing 3-class (`bottle`/`cup`/`cell phone`)
##   Fortress gameplay and regression tests stay 100% unaffected until toggled ON via `[M]`.
## - Toggling ON spawns 2 orbiting/hovering quadcopter drones + 1 incoming/crossing tactical
##   missile in the Fortress airspace within the Auto-Turret's pitch/yaw envelope.
## - Every aerial threat uses `TargetDestructible` (`owner_kind = "aerial"`) so manual
##   Left-Click or Turret Auto-Fire shatters it on impact (Layer-2 shards excluded from
##   `CleanCamera`) and respawns a random aerial threat after `3.0 s` via `TargetRespawnManager`.

const DRONE_PREFAB := preload("res://scenes/prefabs/aerial/drone.tscn")
const MISSILE_PREFAB := preload("res://scenes/prefabs/aerial/missile.tscn")

@export var aerial_threats_enabled: bool = false
@export var threat_seed: int = 4206

var _lanes: Array[Dictionary] = []
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()
var _threats_container: Node3D = null


func _ready() -> void:
	add_to_group("aerial_threat_manager")
	_rng.seed = threat_seed
	_threats_container = get_node_or_null("ActiveAerialThreats") as Node3D
	if _threats_container == null:
		_threats_container = Node3D.new()
		_threats_container.name = "ActiveAerialThreats"
		add_child(_threats_container)

	_init_lanes()
	if aerial_threats_enabled:
		spawn_default_wave()


func _init_lanes() -> void:
	# 3 non-overlapping Fortress airspace lanes well inside AutoTurret's sightlines
	# (AutoTurret sits at (0, ~2.1, 9.5) looking North -Z with pitch up to +28 deg).
	_lanes = [
		{
			"id": 0,
			"kind": "drone_orbit",
			"default_class": "drone",
			"center": Vector3(-5.8, 4.4, -4.5),
			"radius_x": 4.2,
			"radius_z": 2.8,
			"bob_amp": 0.55,
			"speed": 0.72,
			"phase": 0.3,
			"node": null,
		},
		{
			"id": 1,
			"kind": "drone_orbit",
			"default_class": "drone",
			"center": Vector3(6.2, 5.2, -7.2),
			"radius_x": 4.6,
			"radius_z": 3.0,
			"bob_amp": 0.65,
			"speed": -0.64,
			"phase": 2.1,
			"node": null,
		},
		{
			"id": 2,
			"kind": "missile_run",
			"default_class": "missile",
			"start": Vector3(-16.0, 6.8, -16.5),
			"end": Vector3(15.5, 4.2, -1.8),
			"speed": 5.8,
			"progress": 0.15,
			"node": null,
		},
	]


func is_enabled() -> bool:
	return aerial_threats_enabled


func toggle_enabled() -> bool:
	set_enabled(not aerial_threats_enabled)
	return aerial_threats_enabled


func set_enabled(enabled: bool) -> void:
	if aerial_threats_enabled == enabled:
		return
	aerial_threats_enabled = enabled
	if aerial_threats_enabled:
		spawn_default_wave()
	else:
		despawn_all()


func get_active_threat_count() -> int:
	var count: int = 0
	for lane in _lanes:
		var n: Node3D = lane["node"] as Node3D
		if n != null and is_instance_valid(n) and n.is_inside_tree() and n.visible:
			var d: Node = n.get_node_or_null("Destructible")
			if d == null or bool(d.get("is_intact")):
				count += 1
	return count


func get_active_threat_nodes() -> Array[Node3D]:
	var out: Array[Node3D] = []
	for lane in _lanes:
		var n: Node3D = lane["node"] as Node3D
		if n != null and is_instance_valid(n) and n.is_inside_tree() and n.visible:
			var d: Node = n.get_node_or_null("Destructible")
			if d == null or bool(d.get("is_intact")):
				out.append(n)
	return out


func spawn_default_wave() -> void:
	despawn_all(false)
	for lane in _lanes:
		_spawn_in_lane(lane, String(lane["default_class"]), true)


func randomize_active_threats() -> void:
	if not aerial_threats_enabled:
		return
	for lane in _lanes:
		lane["phase"] = _rng.randf_range(0.0, TAU)
		lane["progress"] = _rng.randf_range(0.05, 0.45)
	spawn_default_wave()


func despawn_all(clear_timers: bool = true) -> void:
	for lane in _lanes:
		var n: Node3D = lane["node"] as Node3D
		if n != null and is_instance_valid(n):
			if n.get_parent() != null:
				n.get_parent().remove_child(n)
			n.queue_free()
		lane["node"] = null

	if clear_timers:
		var scene_root: Node = get_parent()
		if scene_root != null:
			var rm: Node = scene_root.get_node_or_null("TargetRespawnManager")
			if rm != null and rm.has_method("clear_pending_aerial_respawns"):
				rm.call("clear_pending_aerial_respawns")


func on_aerial_target_shattered(dest: Node) -> void:
	if dest == null or not is_instance_valid(dest):
		return
	var slot_id: int = int(dest.get("spawn_slot_id"))
	if slot_id >= 0 and slot_id < _lanes.size():
		_lanes[slot_id]["node"] = null


func respawn_aerial_threat(prev_lane_id: int = -1) -> Node3D:
	if not aerial_threats_enabled:
		return null

	var unoccupied: Array[Dictionary] = []
	for lane in _lanes:
		var cur: Node3D = lane["node"] as Node3D
		if cur == null or not is_instance_valid(cur) or not cur.is_inside_tree():
			lane["node"] = null
			unoccupied.append(lane)
	if unoccupied.is_empty():
		return null

	var chosen: Dictionary = unoccupied[_rng.randi() % unoccupied.size()]
	if prev_lane_id >= 0 and prev_lane_id < _lanes.size():
		for u in unoccupied:
			if int(u["id"]) == prev_lane_id:
				chosen = u
				break

	# Pick randomly between `drone` and `missile` (biasing slightly toward the lane's natural trajectory)
	var new_cls: String = "drone" if (_rng.randi() % 2 == 0) else "missile"
	if String(chosen["kind"]) == "missile_run":
		_randomize_missile_corridor(chosen)
	else:
		chosen["phase"] = _rng.randf_range(0.0, TAU)
	return _spawn_in_lane(chosen, new_cls, true)


func _randomize_missile_corridor(lane: Dictionary) -> void:
	var left_to_right: bool = (_rng.randi() % 2 == 0)
	var x_sign: float = -1.0 if left_to_right else 1.0
	lane["start"] = Vector3(x_sign * _rng.randf_range(13.0, 18.0), _rng.randf_range(5.4, 8.2), _rng.randf_range(-18.5, -13.5))
	lane["end"] = Vector3(-x_sign * _rng.randf_range(11.0, 16.5), _rng.randf_range(3.6, 5.8), _rng.randf_range(-5.5, -1.0))
	lane["progress"] = 0.05


func _spawn_in_lane(lane: Dictionary, cls_name: String, with_pop_in: bool) -> Node3D:
	var prefab: PackedScene = DRONE_PREFAB if cls_name == "drone" else MISSILE_PREFAB
	var inst: Node3D = prefab.instantiate() as Node3D
	if inst == null:
		return null

	if cls_name == "drone":
		inst.set("spin_rotors", true)
	else:
		inst.set("enable_thruster_vfx", true)

	_threats_container.add_child(inst)
	lane["node"] = inst
	_apply_lane_pose(lane, inst, 0.0)

	var dest: Node = inst.get_node_or_null("Destructible")
	if dest != null:
		dest.set("owner_kind", "aerial")
		dest.set("owner_ref", self)
		dest.set("spawn_slot_id", int(lane["id"]))
		if with_pop_in and dest.has_method("play_pop_in"):
			dest.call("play_pop_in", Vector3.ONE, 0.20, true)

	return inst


func _process(delta: float) -> void:
	if not aerial_threats_enabled:
		return
	var scene_root: Node = get_parent()
	if scene_root != null:
		var player: Node = scene_root.get_node_or_null("Player")
		if player != null and player.has_method("is_paused") and bool(player.call("is_paused")):
			return
	step_aerial_motion(delta)


func step_aerial_motion(delta: float) -> void:
	var dt: float = maxf(0.0, delta)
	for lane in _lanes:
		var inst: Node3D = lane["node"] as Node3D
		if inst == null or not is_instance_valid(inst) or not inst.is_inside_tree() or not inst.visible:
			continue
		_apply_lane_pose(lane, inst, dt)


func _apply_lane_pose(lane: Dictionary, inst: Node3D, dt: float) -> void:
	var kind: String = String(lane["kind"])
	if kind == "drone_orbit":
		var phase: float = float(lane["phase"]) + float(lane["speed"]) * dt
		lane["phase"] = phase
		var center: Vector3 = lane["center"]
		var rx: float = float(lane["radius_x"])
		var rz: float = float(lane["radius_z"])
		var bob: float = float(lane["bob_amp"])
		var pos := Vector3(
			center.x + cos(phase) * rx,
			center.y + sin(phase * 1.7) * bob,
			center.z + sin(phase * 2.0) * (rz * 0.55)
		)
		var vel := Vector3(
			-sin(phase) * rx * float(lane["speed"]),
			cos(phase * 1.7) * bob * 1.7 * float(lane["speed"]),
			cos(phase * 2.0) * rz * 1.1 * float(lane["speed"])
		)
		inst.global_position = pos
		if vel.length_squared() > 0.001:
			var flat_dir := Vector3(vel.x, 0.0, vel.z)
			if flat_dir.length_squared() > 0.001:
				var yaw: float = atan2(-flat_dir.x, -flat_dir.z)
				var bank_roll: float = clampf(-float(lane["speed"]) * 0.24 * cos(phase), -0.32, 0.32)
				var pitch_tilt: float = clampf(-0.14, -0.22, 0.22)
				inst.rotation = Vector3(pitch_tilt, yaw, bank_roll)
	else:
		var start_p: Vector3 = lane["start"]
		var end_p: Vector3 = lane["end"]
		var seg_len: float = maxf(start_p.distance_to(end_p), 1.0)
		var prog: float = float(lane["progress"]) + (float(lane["speed"]) / seg_len) * dt
		if prog >= 1.0:
			_randomize_missile_corridor(lane)
			start_p = lane["start"]
			end_p = lane["end"]
			prog = float(lane["progress"])
		lane["progress"] = prog
		var pos_m: Vector3 = start_p.lerp(end_p, prog)
		var arc_y: float = sin(prog * PI) * 1.4
		pos_m.y += arc_y
		var next_p: Vector3 = start_p.lerp(end_p, minf(prog + 0.02, 1.0))
		next_p.y += sin(minf(prog + 0.02, 1.0) * PI) * 1.4
		inst.global_position = pos_m
		var dir_m: Vector3 = (next_p - pos_m).normalized()
		if dir_m.length_squared() > 0.001:
			var up_ref: Vector3 = Vector3.UP if absf(dir_m.dot(Vector3.UP)) < 0.94 else Vector3.RIGHT
			inst.basis = Basis.looking_at(dir_m, up_ref)

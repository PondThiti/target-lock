extends Node3D
## Aerial target prefab controller for `drone.tscn` and `missile.tscn`.
##
## Features:
## - Compatible with `TargetDestructible` (`shatter()`, `is_intact()`, `get_destructible()`).
## - Animates the 4 articulated quadcopter propeller nodes (`RotorFL/FR/RL/RR`) on `drone.glb`.
## - Isolates optional missile `ThrusterVFX` strictly on Visual Layer 2 (`layers = 2`,
##   `cast_shadow = OFF`) so the clean 640x360 optical sensor (`cull_mask = 1`) NEVER
##   sees flame glow or bloom artifacts.

const VFX_RENDER_LAYER: int = 2

@export var target_class: String = "drone"
@export_range(0, 2) var color_variant: int = 0
@export var spin_rotors: bool = true
@export var rotor_speed_rad: float = 34.0
@export var enable_thruster_vfx: bool = false

var _rotors: Array[Dictionary] = []
var _thruster_root: Node3D = null
var _thruster_outer: MeshInstance3D = null
var _thruster_inner: MeshInstance3D = null
var _vfx_phase: float = 0.0


func _ready() -> void:
	add_to_group("target_props")
	add_to_group("aerial_targets")
	set_meta("target_class", target_class)
	_discover_rotors()
	_configure_thruster_vfx()


func _discover_rotors() -> void:
	_rotors.clear()
	var model_root: Node = get_node_or_null("Model")
	if model_root == null:
		return
	var specs: Array[Array] = [
		["RotorFL", 1.0],
		["RotorFR", -1.0],
		["RotorRL", -1.0],
		["RotorRR", 1.0],
	]
	for sp in specs:
		var r_name: String = String(sp[0])
		var r_dir: float = float(sp[1])
		var r_node: Node3D = model_root.find_child(r_name, true, false) as Node3D
		if r_node != null:
			_rotors.append({"node": r_node, "dir": r_dir})


func _configure_thruster_vfx() -> void:
	_thruster_root = get_node_or_null("ThrusterVFX") as Node3D
	if _thruster_root == null:
		return
	_thruster_root.add_to_group("vfx_only_layer")
	_thruster_root.set_meta("vfx_only_layer", true)
	_thruster_root.visible = enable_thruster_vfx
	_thruster_outer = _thruster_root.get_node_or_null("FlameOuter") as MeshInstance3D
	_thruster_inner = _thruster_root.get_node_or_null("FlameInner") as MeshInstance3D
	_enforce_vfx_layer_recursive(_thruster_root)


func _enforce_vfx_layer_recursive(node: Node) -> void:
	node.add_to_group("vfx_only_layer")
	node.set_meta("vfx_only_layer", true)
	if node is VisualInstance3D:
		var vi: VisualInstance3D = node
		vi.layers = VFX_RENDER_LAYER
		vi.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	for child in node.get_children():
		_enforce_vfx_layer_recursive(child)


func _process(delta: float) -> void:
	var dt: float = maxf(0.0, delta)
	if spin_rotors and not _rotors.is_empty():
		for entry in _rotors:
			var r_node: Node3D = entry["node"] as Node3D
			if r_node != null and is_instance_valid(r_node):
				r_node.rotation.y += rotor_speed_rad * float(entry["dir"]) * dt

	if _thruster_root != null:
		_thruster_root.visible = enable_thruster_vfx and visible
		if _thruster_root.visible:
			_vfx_phase += dt * 42.0
			var pulse: float = 0.88 + 0.22 * sin(_vfx_phase)
			if _thruster_outer != null:
				_thruster_outer.scale = Vector3(1.0, pulse, 1.0)
			if _thruster_inner != null:
				_thruster_inner.scale = Vector3(0.95, 0.82 + 0.26 * cos(_vfx_phase * 1.3), 0.95)


func set_rotor_angle(angle_rad: float) -> void:
	if _rotors.is_empty():
		_discover_rotors()
	for entry in _rotors:
		var r_node: Node3D = entry["node"] as Node3D
		if r_node != null and is_instance_valid(r_node):
			r_node.rotation.y = angle_rad * float(entry["dir"])


func set_thruster_enabled(enabled: bool) -> void:
	enable_thruster_vfx = enabled
	if _thruster_root != null:
		_thruster_root.visible = enabled and visible


func get_rotor_count() -> int:
	if _rotors.is_empty():
		_discover_rotors()
	return _rotors.size()


func get_destructible() -> Node:
	return get_node_or_null("Destructible")


func is_intact() -> bool:
	var d: Node = get_destructible()
	if d != null:
		return bool(d.get("is_intact"))
	return visible


func shatter(hit_position: Vector3 = Vector3.ZERO, hit_direction: Vector3 = Vector3.FORWARD) -> bool:
	var d: Node = get_destructible()
	if d != null and d.has_method("shatter"):
		return bool(d.call("shatter", hit_position, hit_direction))
	visible = false
	return true

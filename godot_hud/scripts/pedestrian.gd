extends Node3D
## Articulated walking NYC pedestrian NPC holding real target prefabs
## (`bottle.tscn`, `cup.tscn`, `cell_phone.tscn`) or walking empty-handed (~20%).

const BOTTLE_SCENE := preload("res://scenes/prefabs/bottle.tscn")
const CUP_SCENE := preload("res://scenes/prefabs/cup.tscn")
const PHONE_SCENE := preload("res://scenes/prefabs/cell_phone.tscn")

const HELD_SCALE_MAP := {
	"bottle": 1.25,
	"cup": 1.30,
	"cell phone": 1.35,
}

@export var held_class: String = "cup"
@export var walk_speed: float = 1.45
@export var waypoints: PackedVector3Array = PackedVector3Array()
@export var jacket_color: Color = Color(0.20, 0.34, 0.52)
@export var pants_color: Color = Color(0.16, 0.18, 0.22)
@export var phase_offset: float = 0.0
@export var prop_variant: int = 0

var _wp_index: int = 0
var _walk_time: float = 0.0
var _flinch_timer: float = 0.0

var _torso: Node3D
var _head: Node3D
var _arm_l: Node3D
var _arm_r: Node3D
var _leg_l: Node3D
var _leg_r: Node3D
var _hand_anchor: Node3D
var _held_instance: Node3D


func _ready() -> void:
	add_to_group("nyc_pedestrians")
	_walk_time = phase_offset
	_bind_skeleton_nodes()
	_apply_outfit_colors()
	_equip_held_target(held_class, prop_variant)
	if waypoints.size() >= 2:
		_wp_index = 1


func _bind_skeleton_nodes() -> void:
	var model: Node = get_node_or_null("Model")
	if model == null:
		return
	_torso = _find_node_recursive(model, "Torso") as Node3D
	_head = _find_node_recursive(model, "Head") as Node3D
	_arm_l = _find_node_recursive(model, "ArmL") as Node3D
	_arm_r = _find_node_recursive(model, "ArmR") as Node3D
	_leg_l = _find_node_recursive(model, "LegL") as Node3D
	_leg_r = _find_node_recursive(model, "LegR") as Node3D
	_hand_anchor = get_node_or_null("HandAnchor") as Node3D


func _find_node_recursive(node: Node, target_name: String) -> Node:
	if node.name == target_name:
		return node
	for child in node.get_children():
		var found: Node = _find_node_recursive(child, target_name)
		if found != null:
			return found
	return null


func _apply_outfit_colors() -> void:
	var model: Node = get_node_or_null("Model")
	if model == null:
		return
	_recolor_mat(model, "PedJacket", jacket_color)
	_recolor_mat(model, "PedPants", pants_color)


func _recolor_mat(node: Node, mat_name: String, col: Color) -> void:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node
		var mesh: Mesh = mi.mesh
		if mesh != null:
			for s in range(mesh.get_surface_count()):
				var mat: Material = mi.get_active_material(s)
				if mat is StandardMaterial3D and mat.resource_name == mat_name:
					var dup: StandardMaterial3D = (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
					dup.albedo_color = col
					mi.set_surface_override_material(s, dup)
	for child in node.get_children():
		_recolor_mat(child, mat_name, col)


func _equip_held_target(cls_name: String, variant_idx: int) -> void:
	held_class = cls_name
	prop_variant = variant_idx
	if _held_instance != null and is_instance_valid(_held_instance):
		_held_instance.queue_free()
		_held_instance = null

	if _hand_anchor == null or cls_name.is_empty():
		return

	var scene: PackedScene = null
	match cls_name:
		"bottle":
			scene = BOTTLE_SCENE
		"cup":
			scene = CUP_SCENE
		"cell phone":
			scene = PHONE_SCENE
		_:
			return

	var inst: Node3D = scene.instantiate() as Node3D
	if inst == null:
		return
	inst.set("color_variant", variant_idx)
	var sc: float = float(HELD_SCALE_MAP.get(cls_name, 1.25))
	inst.scale = Vector3(sc, sc, sc)
	# Orient target cleanly outside the torso silhouette so YOLO26 sees it unobstructed.
	if cls_name == "cell phone":
		inst.position = Vector3(0.03, -0.02, 0.05)
		inst.rotation = Vector3(-0.22, 0.35, 0.0)
	elif cls_name == "cup":
		inst.position = Vector3(0.03, -0.04, 0.03)
		inst.rotation = Vector3(0.0, 0.45, 0.0)
	else:
		inst.position = Vector3(0.02, -0.06, 0.03)
		inst.rotation = Vector3(0.0, 0.0, 0.0)

	_hand_anchor.add_child(inst)
	_held_instance = inst

	var dest: Node = inst.get_node_or_null("Destructible")
	if dest != null:
		dest.set("owner_kind", "npc")
		dest.set("owner_ref", self)


func is_empty_handed() -> bool:
	if held_class.is_empty():
		return true
	if _held_instance == null or not is_instance_valid(_held_instance):
		return true
	var dest: Node = _held_instance.get_node_or_null("Destructible")
	if dest != null and not bool(dest.get("is_intact")):
		return true
	return false


func get_held_target() -> Node3D:
	if is_empty_handed():
		return null
	return _held_instance


func on_held_target_shattered(_dest: Node = null) -> void:
	# Shatter ONLY the held item — pedestrian stays alive, briefly flinches, and keeps walking empty-handed!
	held_class = ""
	_held_instance = null
	_flinch_timer = 0.45


func equip_respawned_target(cls_name: String, variant_idx: int) -> Node3D:
	_equip_held_target(cls_name, variant_idx)
	if _held_instance != null and is_instance_valid(_held_instance):
		var final_sc: Vector3 = _held_instance.scale
		var dest: Node = _held_instance.get_node_or_null("Destructible")
		if dest != null and dest.has_method("play_pop_in"):
			dest.call("play_pop_in", final_sc, 0.20, true)
	return _held_instance


func randomize_held_target(rng: RandomNumberGenerator) -> void:
	var roll: float = rng.randf()
	var choices: Array[String] = ["bottle", "cup", "cell phone"]
	if roll < 0.20:
		_equip_held_target("", 0)
	else:
		_equip_held_target(choices[rng.randi() % choices.size()], rng.randi() % 3)


func _process(delta: float) -> void:
	var moving: bool = false
	if waypoints.size() >= 2 and walk_speed > 0.01:
		var target_pt: Vector3 = waypoints[_wp_index]
		var to_target: Vector3 = target_pt - global_position
		to_target.y = 0.0
		var dist: float = to_target.length()
		if dist < 0.25:
			_wp_index = (_wp_index + 1) % waypoints.size()
		else:
			moving = true
			var dir: Vector3 = to_target / dist
			global_position += dir * minf(walk_speed * delta, dist)
			# Smooth yaw toward travel direction (+Z is pedestrian front)
			var desired_yaw: float = atan2(dir.x, dir.z)
			rotation.y = lerp_angle(rotation.y, desired_yaw, clampf(delta * 6.5, 0.0, 1.0))

	if moving:
		_walk_time += delta * walk_speed * 4.4
	else:
		_walk_time += delta * 1.4

	var swing: float = sin(_walk_time) * (0.52 if moving else 0.04)
	if _leg_l != null:
		_leg_l.rotation.x = swing
	if _leg_r != null:
		_leg_r.rotation.x = -swing
	if _arm_l != null:
		_arm_l.rotation.x = -swing * 0.78

	# Right arm holds the target clearly forward & out to the side at elbow/chest height.
	if _arm_r != null:
		if not held_class.is_empty():
			_arm_r.rotation.x = -1.12 + sin(_walk_time * 2.0) * 0.035
			_arm_r.rotation.z = 0.28
		else:
			_arm_r.rotation.x = swing * 0.78
			_arm_r.rotation.z = 0.0

	if _hand_anchor != null:
		# Keep HandAnchor tracking the raised right hand cleanly outside the jacket.
		var bob: float = sin(_walk_time * 2.0) * (0.015 if moving else 0.004)
		_hand_anchor.position = Vector3(0.42, 1.18 + bob, 0.45)

	if _flinch_timer > 0.0:
		_flinch_timer = maxf(0.0, _flinch_timer - delta)

	var flinch_ratio: float = clampf(_flinch_timer / 0.45, 0.0, 1.0)
	var flinch_wave: float = sin(flinch_ratio * PI)

	if _torso != null:
		_torso.position.y = 0.90 + absf(sin(_walk_time)) * (0.025 if moving else 0.0)
		_torso.rotation.x = -0.14 * flinch_wave
	if _head != null:
		_head.position.y = 1.48 + absf(sin(_walk_time)) * (0.025 if moving else 0.0)
		_head.rotation.x = -0.22 * flinch_wave

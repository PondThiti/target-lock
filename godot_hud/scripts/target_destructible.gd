class_name TargetDestructible
extends Node
## Reusable destructible target component attached to `bottle.tscn`, `cup.tscn`,
## and `cell_phone.tscn`.
##
## Responsibilities:
## - Places the target's `StaticBody3D` / `Area3D` on the dedicated `target_hit`
##   physics layer (`TARGET_HIT_PHYSICS_LAYER = 8`, layer 4) for clean shot raycasts.
## - Immediately hides the intact target mesh and disables collision on `shatter()`
##   so the target vanishes cleanly from YOLO26's 640x360 feed on the exact frame.
## - Spawns lightweight Layer-2-only `ShatterVFX` debris shards + glowing spark
##   (strictly excluded from `CleanCamera.cull_mask = 1`).
## - Drives a crisp 0.20 s pop-in scale animation (`0.1 -> 1.0`) when respawned.

const ShatterVFXScript := preload("res://scripts/shatter_vfx.gd")

const TARGET_HIT_PHYSICS_LAYER: int = 8  # Physics Layer 4 ("target_hit")
const VFX_RENDER_LAYER: int = 2          # Visual Layer 2 ("vfx_and_turret")

signal shattered(destructible: Node, target_class: String, hit_position: Vector3, hit_direction: Vector3)

var target_root: Node3D
var target_class: String = "bottle"
var color_variant: int = 0
var is_intact: bool = true

## Ownership metadata wired by `TargetRespawnManager` / `Pedestrian` / `MovingTargetRail`.
var owner_kind: String = "world"  # "world" | "npc" | "rail"
var owner_ref: Node = null
var spawn_slot_id: int = -1

var last_vfx_node: Node3D = null

var _pop_in_active: bool = false
var _pop_in_elapsed: float = 0.0
var _pop_in_duration: float = 0.20
var _pop_in_target_scale: Vector3 = Vector3.ONE


func _ready() -> void:
	add_to_group("destructible_targets")
	target_root = get_parent() as Node3D
	_sync_metadata()
	_configure_collision_bodies(true)
	_enforce_intact_visual_layer()


func _sync_metadata() -> void:
	if target_root == null:
		return
	var cls_v: Variant = target_root.get("target_class")
	if cls_v != null and not String(cls_v).is_empty():
		target_class = String(cls_v)
	elif target_root.has_meta("target_class"):
		target_class = String(target_root.get_meta("target_class"))
	var var_v: Variant = target_root.get("color_variant")
	if var_v != null:
		color_variant = int(var_v)


func _configure_collision_bodies(enabled: bool) -> void:
	if target_root == null:
		return
	_configure_collision_recursive(target_root, enabled)


func _configure_collision_recursive(node: Node, enabled: bool) -> void:
	if node is CollisionObject3D:
		var co: CollisionObject3D = node
		co.collision_layer = TARGET_HIT_PHYSICS_LAYER if enabled else 0
		co.collision_mask = 0
		co.set_meta("destructible_component", self)
	if node is CollisionShape3D:
		(node as CollisionShape3D).disabled = not enabled
	for child in node.get_children():
		_configure_collision_recursive(child, enabled)


func _enforce_intact_visual_layer() -> void:
	if target_root == null:
		return
	_set_visual_layer_recursive(target_root, 1)


func _set_visual_layer_recursive(node: Node, layer_mask: int) -> void:
	if node.name == "ThrusterVFX" or node.has_meta("vfx_only_layer") or node.is_in_group("vfx_only_layer"):
		return
	if node is VisualInstance3D:
		(node as VisualInstance3D).layers = layer_mask
	for child in node.get_children():
		_set_visual_layer_recursive(child, layer_mask)


func get_world_center() -> Vector3:
	if target_root == null or not target_root.is_inside_tree():
		return Vector3.ZERO
	var col_shape: CollisionShape3D = _find_first_collision_shape(target_root)
	if col_shape != null and col_shape.is_inside_tree():
		return col_shape.global_position
	var y_off: float = 0.12
	match target_class:
		"cup":
			y_off = 0.065
		"cell phone":
			y_off = 0.09
		"drone":
			y_off = 0.02
		"missile":
			y_off = 0.0
	return target_root.global_position + Vector3(0.0, y_off, 0.0)


func get_collider_rids() -> Array[RID]:
	var rids: Array[RID] = []
	if target_root != null:
		_collect_rids_recursive(target_root, rids)
	return rids


func _collect_rids_recursive(node: Node, out: Array[RID]) -> void:
	if node is CollisionObject3D:
		out.append((node as CollisionObject3D).get_rid())
	for child in node.get_children():
		_collect_rids_recursive(child, out)


func _find_first_collision_shape(node: Node) -> CollisionShape3D:
	if node is CollisionShape3D:
		return node as CollisionShape3D
	for child in node.get_children():
		var found: CollisionShape3D = _find_first_collision_shape(child)
		if found != null:
			return found
	return null


func are_colliders_disabled() -> bool:
	if target_root == null:
		return true
	return _check_colliders_disabled_recursive(target_root)


func _check_colliders_disabled_recursive(node: Node) -> bool:
	if node is CollisionShape3D:
		if not (node as CollisionShape3D).disabled:
			return false
	if node is CollisionObject3D:
		if (node as CollisionObject3D).collision_layer != 0:
			return false
	for child in node.get_children():
		if not _check_colliders_disabled_recursive(child):
			return false
	return true


func play_pop_in(final_scale: Vector3, duration: float = 0.20, with_vfx_ring: bool = true) -> void:
	if target_root == null:
		return
	_pop_in_target_scale = final_scale
	_pop_in_duration = maxf(0.05, duration)
	_pop_in_elapsed = 0.0
	_pop_in_active = true
	target_root.scale = final_scale * 0.1
	if with_vfx_ring and target_root.is_inside_tree():
		var vfx_parent: Node = _resolve_vfx_parent()
		if vfx_parent != null:
			ShatterVFXScript.spawn_respawn_ring(vfx_parent, target_root.global_position, final_scale.x)


func _process(delta: float) -> void:
	if not _pop_in_active or target_root == null:
		return
	_pop_in_elapsed += maxf(0.0, delta)
	var t: float = clampf(_pop_in_elapsed / _pop_in_duration, 0.0, 1.0)
	# Crisp ease-out cubic scale from 0.1 -> 1.0
	var eased: float = 1.0 - pow(1.0 - t, 3.0)
	target_root.scale = _pop_in_target_scale * lerpf(0.1, 1.0, eased)
	if t >= 1.0:
		target_root.scale = _pop_in_target_scale
		_pop_in_active = false


func shatter(hit_position: Vector3 = Vector3.ZERO, hit_direction: Vector3 = Vector3.FORWARD) -> bool:
	if not is_intact:
		return false
	is_intact = false
	_pop_in_active = false
	_sync_metadata()

	var origin: Vector3 = hit_position
	var floor_y: float = 0.0
	var scale_mult: float = 1.0
	if target_root != null and target_root.is_inside_tree():
		if origin == Vector3.ZERO:
			origin = get_world_center()
		floor_y = target_root.global_position.y
		if target_class == "drone" or target_class == "missile":
			floor_y = 0.0
		scale_mult = maxf(target_root.scale.x, 0.85)
		if target_class == "drone":
			scale_mult = maxf(scale_mult * 1.45, 1.45)
		elif target_class == "missile":
			scale_mult = maxf(scale_mult * 1.85, 1.85)
		# Immediately hide intact mesh & disable collision so YOLO26 drops the target
		# on the exact frame of shatter and the target cannot be double-hit.
		target_root.visible = false
	_configure_collision_bodies(false)

	var vfx_parent: Node = _resolve_vfx_parent()
	if vfx_parent != null:
		last_vfx_node = ShatterVFXScript.spawn_shatter(
			vfx_parent,
			origin,
			hit_direction,
			target_class,
			color_variant,
			floor_y,
			scale_mult
		)

	shattered.emit(self, target_class, origin, hit_direction)

	# Notify owning NPC, moving rail, or aerial threat manager directly if applicable.
	if owner_kind == "npc" and owner_ref != null and is_instance_valid(owner_ref):
		if owner_ref.has_method("on_held_target_shattered"):
			owner_ref.call("on_held_target_shattered", self)
	elif owner_kind == "rail" and owner_ref != null and is_instance_valid(owner_ref):
		if owner_ref.has_method("on_rail_target_shattered"):
			owner_ref.call("on_rail_target_shattered", self)
	elif owner_kind == "aerial" and owner_ref != null and is_instance_valid(owner_ref):
		if owner_ref.has_method("on_aerial_target_shattered"):
			owner_ref.call("on_aerial_target_shattered", self)

	# Notify scene TargetRespawnManager (even for dynamically spawned targets).
	var tree: SceneTree = get_tree()
	if tree != null:
		for mgr in tree.get_nodes_in_group("target_respawn_manager"):
			if mgr != null and is_instance_valid(mgr) and mgr.has_method("on_target_shattered"):
				mgr.call("on_target_shattered", self, target_class, origin, hit_direction)

	return true


func _resolve_vfx_parent() -> Node:
	var tree: SceneTree = get_tree()
	if tree == null:
		return null
	if tree.current_scene != null and is_instance_valid(tree.current_scene):
		return tree.current_scene
	# In headless SceneTree tests where scenes are added directly under `tree.root`,
	# climb to the top-level scene node under `tree.root` so VFX frees with the scene.
	var cur: Node = self
	while cur != null and cur.get_parent() != null and cur.get_parent() != tree.root:
		cur = cur.get_parent()
	if cur != null and cur != tree.root:
		return cur
	return tree.root

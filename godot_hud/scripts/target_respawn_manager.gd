class_name TargetRespawnManager
extends Node
## Manages shot hit resolution (3D raycast + YOLO26 Aim-Assist + LOS wall check),
## 3.0-second per-target respawn cooldown timers, and random target respawning
## across `fortress.tscn`, `nyc_city.tscn`, and `test_lab.tscn`.
##
## Rules:
## - Default respawn cooldown is strictly `3.0` seconds (optionally configurable
##   via `SettingsManager.target_respawn_delay`, clamped 1.0..10.0 s, default 3.0 s).
## - Each destroyed target gets an independent timer in `_pending_respawns`.
## - World/prop targets respawn as a random class (`bottle`/`cup`/`cell phone`)
##   at a random unoccupied spawn slot (preferring a different slot than where it
##   broke, and avoiding spawning inside the player's body) with a 0.20 s pop-in.
## - NPC-held targets shatter ONLY the held item (NPC keeps walking empty-handed)
##   and respawn into a random empty-handed NPC's hand (or unoccupied world slot
##   if no empty-handed NPC exists).
## - Pressing `R` (`clear_pending_respawns()` + `rescan_scene_targets()`) cancels
##   pending respawn timers and cleanly re-registers randomized scene targets.

const BOTTLE_SCENE := preload("res://scenes/prefabs/bottle.tscn")
const CUP_SCENE := preload("res://scenes/prefabs/cup.tscn")
const PHONE_SCENE := preload("res://scenes/prefabs/cell_phone.tscn")

const RESPAWN_DELAY_SEC: float = 3.0
const TARGET_CLASSES: Array[String] = ["bottle", "cup", "cell phone"]
const WORLD_SOLID_PHYSICS_LAYER: int = 1
const TARGET_HIT_PHYSICS_LAYER: int = 8
const RAY_RANGE_M: float = 80.0
const AIM_ASSIST_RADIUS_NORM: float = 0.08
const DEFAULT_ASPECT: float = 16.0 / 9.0

signal target_shattered_recorded(cls_name: String, total_destroyed: int)
signal target_respawned(target_node: Node3D, cls_name: String, respawn_kind: String)

@export var scene_kind: String = "fortress"  # "fortress" | "nyc" | "test_lab"
@export var hud_path: NodePath = NodePath("../HUDLayer/MainHUD")
@export var player_path: NodePath = NodePath("../Player")
@export var world_targets_container_path: NodePath = NodePath("../RangeTargets")
@export var default_target_scale_min: float = 1.32
@export var default_target_scale_max: float = 1.56
@export var min_player_respawn_dist: float = 1.15

var destroyed_count: int = 0
var respawned_count: int = 0
var last_shattered_class: String = ""
var last_respawned_target: Node3D = null
var last_respawn_kind: String = ""

var _hud: Node
var _player: Node3D
var _world_container: Node
var _slots: Array[Dictionary] = []
var _pending_respawns: Array[Dictionary] = []
var _rng: RandomNumberGenerator = RandomNumberGenerator.new()


func _ready() -> void:
	add_to_group("target_respawn_manager")
	_rng.randomize()
	_hud = get_node_or_null(hud_path)
	_player = get_node_or_null(player_path) as Node3D
	_world_container = get_node_or_null(world_targets_container_path)

	if _hud != null and _hud.has_signal("fire_attempted"):
		if not _hud.is_connected("fire_attempted", _on_hud_fire_attempted):
			_hud.connect("fire_attempted", _on_hud_fire_attempted)

	rescan_scene_targets()
	call_deferred("rescan_scene_targets")
	_sync_hud_indicator()


func _exit_tree() -> void:
	if _hud != null and _hud.has_signal("fire_attempted"):
		if _hud.is_connected("fire_attempted", _on_hud_fire_attempted):
			_hud.disconnect("fire_attempted", _on_hud_fire_attempted)


func get_respawn_delay() -> float:
	var tree: SceneTree = get_tree()
	if tree != null and tree.root != null:
		var sm: Node = tree.root.get_node_or_null("SettingsManager")
		if sm != null:
			var val: Variant = sm.get("target_respawn_delay")
			if val is float or val is int:
				return clampf(float(val), 1.0, 10.0)
	return RESPAWN_DELAY_SEC


func get_pending_respawn_count() -> int:
	return _pending_respawns.size()


func get_next_respawn_remaining() -> float:
	if _pending_respawns.is_empty():
		return 0.0
	var min_rem: float = 1e9
	for entry in _pending_respawns:
		min_rem = minf(min_rem, maxf(0.0, float(entry["remaining"])))
	return min_rem if min_rem < 1e8 else 0.0


func get_registered_slot_count() -> int:
	return _slots.size()


func get_unoccupied_slot_count() -> int:
	_prune_slot_occupants()
	var cnt: int = 0
	for slot in _slots:
		if slot["occupant"] == null:
			cnt += 1
	return cnt


func clear_pending_respawns() -> void:
	_pending_respawns.clear()
	_sync_hud_indicator()


func clear_pending_aerial_respawns() -> void:
	var kept: Array[Dictionary] = []
	for entry in _pending_respawns:
		if String(entry.get("source_kind", "")) != "aerial":
			kept.append(entry)
	_pending_respawns = kept
	_sync_hud_indicator()


func rescan_scene_targets() -> void:
	_slots.clear()
	var scene_root: Node = get_parent()
	if scene_root == null:
		return

	if _world_container == null and not String(world_targets_container_path).is_empty():
		_world_container = get_node_or_null(world_targets_container_path)

	var markers: Array[Node3D] = _collect_scene_spawn_markers(scene_root)
	var seen_ids: Dictionary = {}
	for mk in markers:
		if mk == null or not is_instance_valid(mk):
			continue
		var iid: int = mk.get_instance_id()
		if seen_ids.has(iid):
			continue
		seen_ids[iid] = true
		_slots.append({
			"id": _slots.size(),
			"marker": mk,
			"occupant": null,
		})

	# Map existing intact world targets onto their nearest spawn slots.
	var tree: SceneTree = get_tree()
	if tree == null:
		return
	for d_node in tree.get_nodes_in_group("destructible_targets"):
		if d_node == null or not is_instance_valid(d_node):
			continue
		if not scene_root.is_ancestor_of(d_node):
			continue
		if not bool(d_node.get("is_intact")):
			continue
		if String(d_node.get("owner_kind")) != "world":
			continue
		var t_root: Node3D = d_node.get("target_root") as Node3D
		if t_root == null or not t_root.is_inside_tree():
			continue
		var best_slot_idx: int = -1
		var best_dist: float = 0.55
		for slot in _slots:
			if slot["occupant"] != null:
				continue
			var mk3d: Node3D = slot["marker"] as Node3D
			if mk3d == null or not mk3d.is_inside_tree():
				continue
			var dist: float = t_root.global_position.distance_to(mk3d.global_position)
			if dist < best_dist:
				best_dist = dist
				best_slot_idx = int(slot["id"])
		if best_slot_idx >= 0:
			_slots[best_slot_idx]["occupant"] = t_root
			d_node.set("spawn_slot_id", best_slot_idx)


func _collect_scene_spawn_markers(scene_root: Node) -> Array[Node3D]:
	var out: Array[Node3D] = []
	var tree: SceneTree = get_tree()

	if scene_kind == "fortress":
		if tree != null:
			for n in tree.get_nodes_in_group("fortress_target_spawns"):
				if n is Node3D and scene_root.is_ancestor_of(n):
					out.append(n as Node3D)
	elif scene_kind == "nyc":
		var loft_spawns: Node = scene_root.get_node_or_null("CenterBlock/NYCLoftRoom/TargetSpawns")
		if loft_spawns != null:
			for c in loft_spawns.get_children():
				if c is Node3D:
					out.append(c as Node3D)
		if tree != null:
			for cafe in tree.get_nodes_in_group("cafe_tables"):
				if cafe == null or not scene_root.is_ancestor_of(cafe):
					continue
				for m_name in ["TargetSpawnA", "TargetSpawnB"]:
					var mk: Node3D = cafe.get_node_or_null(m_name) as Node3D
					if mk != null:
						out.append(mk)
	elif scene_kind == "test_lab":
		if tree != null:
			for n in tree.get_nodes_in_group("lab_target_spawns"):
				if n is Node3D and scene_root.is_ancestor_of(n):
					out.append(n as Node3D)
		if out.is_empty():
			var lab_spawns: Node = scene_root.get_node_or_null("LabTargetSpawns")
			if lab_spawns != null:
				for c in lab_spawns.get_children():
					if c is Node3D:
						out.append(c as Node3D)

	return out


func _process(delta: float) -> void:
	if _player != null and _player.has_method("is_paused") and bool(_player.call("is_paused")):
		return
	step_respawn_timers(delta)


func step_respawn_timers(delta: float) -> void:
	var dt: float = maxf(0.0, delta)
	if _pending_respawns.is_empty():
		return

	var ready_entries: Array[Dictionary] = []
	var still_pending: Array[Dictionary] = []
	for entry in _pending_respawns:
		var rem: float = float(entry["remaining"]) - dt
		entry["remaining"] = rem
		if rem <= 1e-6:
			ready_entries.append(entry)
		else:
			still_pending.append(entry)

	_pending_respawns = still_pending

	for ready in ready_entries:
		_execute_respawn(ready)

	_sync_hud_indicator()


func _on_hud_fire_attempted(was_hit: bool, hit_cls: String, locked_det_norm: Dictionary) -> void:
	if was_hit:
		# Locked HIT (manual Left-Click OR Auto-Turret Auto-Fire):
		# Primary 3D raycast + Aim-Assist Fallback using locked YOLO26 box + LOS check.
		resolve_and_shatter_shot(null, hit_cls, locked_det_norm, true)
	else:
		# Offline sandbox fallback (when YOLO26 bridge is NOT connected):
		# allow strict center-ray physical shatter on manual Left-Click without aim-assist.
		var link_active: bool = _hud != null and _hud.has_method("is_link_active") and bool(_hud.call("is_link_active"))
		if not link_active:
			resolve_and_shatter_shot(null, "", {}, false)


func get_active_camera() -> Camera3D:
	var scene_root: Node = get_parent()
	if scene_root != null and scene_root.has_method("is_in_turret_seat") and bool(scene_root.call("is_in_turret_seat")):
		var opt_cam: Camera3D = scene_root.get_node_or_null("AutoTurret/YawPivot/PitchPivot/OpticalCamera") as Camera3D
		if opt_cam != null:
			return opt_cam
	if _player != null:
		var p_cam: Camera3D = _player.get_node_or_null("CameraPivot/MainCamera") as Camera3D
		if p_cam != null:
			return p_cam
	var vp: Viewport = get_viewport()
	if vp != null:
		return vp.get_camera_3d()
	return null


func resolve_and_shatter_shot(
	camera: Camera3D = null,
	locked_cls: String = "",
	locked_det_norm: Dictionary = {},
	allow_aim_assist: bool = true
) -> Node:
	var cam: Camera3D = camera if camera != null else get_active_camera()
	if cam == null or not cam.is_inside_tree():
		return null

	var origin: Vector3 = cam.global_position
	var forward: Vector3 = -cam.global_transform.basis.z.normalized()
	var end_pt: Vector3 = origin + forward * RAY_RANGE_M

	var exclude_rids: Array[RID] = []
	if _player is CollisionObject3D:
		exclude_rids.append((_player as CollisionObject3D).get_rid())

	# 1. Primary 3D physics raycast from camera center forward (range 80m, solid + target_hit).
	var world_3d: World3D = cam.get_world_3d()
	if world_3d != null and world_3d.direct_space_state != null:
		var query := PhysicsRayQueryParameters3D.create(
			origin,
			end_pt,
			WORLD_SOLID_PHYSICS_LAYER | TARGET_HIT_PHYSICS_LAYER,
			exclude_rids
		)
		query.collide_with_bodies = true
		query.collide_with_areas = true
		var hit: Dictionary = world_3d.direct_space_state.intersect_ray(query)
		if not hit.is_empty():
			var collider: Object = hit.get("collider", null)
			var dest: Node = _extract_destructible_from_collider(collider)
			if dest != null and bool(dest.get("is_intact")):
				var hit_pos: Vector3 = hit.get("position", dest.call("get_world_center"))
				if bool(dest.call("shatter", hit_pos, forward)):
					return dest

	# 2. Aim-Assist Fallback for small/moving targets when YOLO26 detection is actively locked.
	if not allow_aim_assist:
		return null
	if locked_det_norm.is_empty() and locked_cls.is_empty():
		return null

	var bx: float = float(locked_det_norm.get("x", 0.5))
	var by: float = float(locked_det_norm.get("y", 0.5))
	var bw: float = maxf(float(locked_det_norm.get("w", 0.10)), 0.02)
	var bh: float = maxf(float(locked_det_norm.get("h", 0.12)), 0.02)
	var box_rect := Rect2(bx - bw * 0.5, by - bh * 0.5, bw, bh)
	var box_center := Vector2(bx, by)

	var aspect: float = _get_camera_aspect()
	var tan_half_v: float = tan(deg_to_rad(cam.fov) * 0.5)
	var tan_half_h: float = tan_half_v * aspect
	var cam_inv: Transform3D = cam.global_transform.affine_inverse()

	var scene_root: Node = get_parent()
	var best_dest: Node = null
	var best_pos: Vector3 = Vector3.ZERO
	var best_score: float = -1e9

	var tree: SceneTree = get_tree()
	if tree == null:
		return null

	for d_node in tree.get_nodes_in_group("destructible_targets"):
		if d_node == null or not is_instance_valid(d_node):
			continue
		if scene_root != null and not scene_root.is_ancestor_of(d_node):
			continue
		if not bool(d_node.get("is_intact")):
			continue
		var t_pos: Vector3 = d_node.call("get_world_center")
		var dist: float = origin.distance_to(t_pos)
		if dist < 0.08 or dist > RAY_RANGE_M:
			continue

		var local_pt: Vector3 = cam_inv * t_pos
		if local_pt.z >= -0.05:
			continue
		var ndc_x: float = local_pt.x / (-local_pt.z * tan_half_h)
		var ndc_y: float = -local_pt.y / (-local_pt.z * tan_half_v)
		var uv := Vector2(0.5 + ndc_x * 0.5, 0.5 + ndc_y * 0.5)
		if uv.x < -0.1 or uv.x > 1.1 or uv.y < -0.1 or uv.y > 1.1:
			continue

		var clamped_x: float = clampf(uv.x, box_rect.position.x, box_rect.end.x)
		var clamped_y: float = clampf(uv.y, box_rect.position.y, box_rect.end.y)
		var dist_to_box: float = uv.distance_to(Vector2(clamped_x, clamped_y))
		var inside_box: bool = box_rect.has_point(uv)
		if not inside_box and dist_to_box > AIM_ASSIST_RADIUS_NORM:
			continue

		# Strictly verify clear line-of-sight so we NEVER break targets behind solid walls!
		if not _has_clear_line_of_sight(world_3d, origin, t_pos, d_node, exclude_rids):
			continue

		var d_cls: String = String(d_node.get("target_class"))
		var cls_bonus: float = 2.5 if (not locked_cls.is_empty() and d_cls == locked_cls) else 0.0
		var box_bonus: float = 1.0 if inside_box else 0.0
		var center_dist: float = uv.distance_to(box_center)
		var score: float = cls_bonus + box_bonus - center_dist * 4.0 - dist * 0.015
		if score > best_score:
			best_score = score
			best_dest = d_node
			best_pos = t_pos

	if best_dest != null:
		var hit_dir: Vector3 = (best_pos - origin).normalized()
		if bool(best_dest.call("shatter", best_pos, hit_dir)):
			return best_dest
	return null


func _has_clear_line_of_sight(
	world_3d: World3D,
	origin: Vector3,
	target_pos: Vector3,
	dest: Node,
	base_exclude: Array[RID]
) -> bool:
	if world_3d == null or world_3d.direct_space_state == null:
		return true
	var ex: Array[RID] = base_exclude.duplicate()
	if dest.has_method("get_collider_rids"):
		var t_rids: Array = dest.call("get_collider_rids")
		for r in t_rids:
			ex.append(r)

	var los_query := PhysicsRayQueryParameters3D.create(origin, target_pos, WORLD_SOLID_PHYSICS_LAYER, ex)
	los_query.collide_with_bodies = true
	los_query.collide_with_areas = false
	var los_hit: Dictionary = world_3d.direct_space_state.intersect_ray(los_query)
	if los_hit.is_empty():
		return true
	# Allow grazing the table/stand surface directly beneath the target (< 0.14 m from center).
	var hit_p: Vector3 = los_hit["position"]
	return hit_p.distance_to(target_pos) <= 0.14


func _extract_destructible_from_collider(collider: Object) -> Node:
	if collider == null:
		return null
	if collider.has_meta("destructible_component"):
		var comp: Variant = collider.get_meta("destructible_component")
		if comp is Node and is_instance_valid(comp):
			return comp as Node
	if collider is Node:
		var p: Node = (collider as Node).get_parent()
		if p != null:
			var d: Node = p.get_node_or_null("Destructible")
			if d != null:
				return d
	return null


func _get_camera_aspect() -> float:
	var vp: Viewport = get_viewport()
	if vp != null:
		var sz: Vector2 = vp.get_visible_rect().size
		if sz.x > 1.0 and sz.y > 1.0:
			return sz.x / sz.y
	return DEFAULT_ASPECT


func on_target_shattered(
	dest: Node,
	cls_name: String,
	_hit_pos: Vector3,
	_hit_dir: Vector3
) -> void:
	if dest == null or not is_instance_valid(dest):
		return
	var scene_root: Node = get_parent()
	if scene_root != null and not scene_root.is_ancestor_of(dest):
		return

	destroyed_count += 1
	last_shattered_class = cls_name

	var source_kind: String = String(dest.get("owner_kind"))
	var prev_slot_id: int = int(dest.get("spawn_slot_id"))
	var owner_ref: Node = dest.get("owner_ref") as Node

	if source_kind == "world" and prev_slot_id >= 0 and prev_slot_id < _slots.size():
		_slots[prev_slot_id]["occupant"] = null

	var delay_sec: float = get_respawn_delay()
	_pending_respawns.append({
		"remaining": delay_sec,
		"source_kind": source_kind,
		"prev_slot_id": prev_slot_id,
		"prev_npc": owner_ref if source_kind == "npc" else null,
		"prev_rail": owner_ref if source_kind == "rail" else null,
		"prev_aerial": owner_ref if source_kind == "aerial" else null,
		"prev_class": cls_name,
	})

	# Clean up the hidden broken target node cleanly at end of frame so dead nodes never pile up.
	var t_root: Node = dest.get("target_root") as Node
	if t_root != null and is_instance_valid(t_root):
		t_root.queue_free()

	if _hud != null and _hud.has_method("notify_target_shattered"):
		_hud.call("notify_target_shattered", cls_name, destroyed_count)
	_sync_hud_indicator()
	target_shattered_recorded.emit(cls_name, destroyed_count)


func _execute_respawn(entry: Dictionary) -> void:
	var new_cls: String = TARGET_CLASSES[_rng.randi() % TARGET_CLASSES.size()]
	var new_variant: int = _rng.randi() % 3
	var source_kind: String = String(entry.get("source_kind", "world"))

	var spawned: Node3D = null
	var actual_kind: String = "world"

	if source_kind == "npc":
		var prev_npc: Node = entry.get("prev_npc", null)
		spawned = _respawn_into_empty_npc(new_cls, new_variant, prev_npc)
		if spawned != null:
			actual_kind = "npc"
		else:
			spawned = _respawn_into_world_slot(new_cls, new_variant, -1)
			actual_kind = "world"
	elif source_kind == "rail":
		var prev_rail: Node = entry.get("prev_rail", null)
		spawned = _respawn_onto_rail(new_cls, new_variant, prev_rail)
		if spawned != null:
			actual_kind = "rail"
		else:
			spawned = _respawn_into_world_slot(new_cls, new_variant, -1)
			actual_kind = "world"
	elif source_kind == "aerial":
		var prev_aerial: Node = entry.get("prev_aerial", null)
		if prev_aerial != null and is_instance_valid(prev_aerial) and prev_aerial.has_method("respawn_aerial_threat"):
			spawned = prev_aerial.call("respawn_aerial_threat", int(entry.get("prev_slot_id", -1))) as Node3D
			if spawned != null:
				actual_kind = "aerial"
				new_cls = String(spawned.get("target_class"))
	else:
		var prev_slot_id: int = int(entry.get("prev_slot_id", -1))
		spawned = _respawn_into_world_slot(new_cls, new_variant, prev_slot_id)
		actual_kind = "world"

	if spawned != null:
		respawned_count += 1
		last_respawned_target = spawned
		last_respawn_kind = actual_kind
		target_respawned.emit(spawned, new_cls, actual_kind)


func _respawn_into_empty_npc(cls_name: String, variant_idx: int, prev_npc: Node) -> Node3D:
	var tree: SceneTree = get_tree()
	var scene_root: Node = get_parent()
	if tree == null or scene_root == null:
		return null

	var preferred: Array[Node] = []
	var fallback: Array[Node] = []
	for ped in tree.get_nodes_in_group("nyc_pedestrians"):
		if ped == null or not is_instance_valid(ped) or not scene_root.is_ancestor_of(ped):
			continue
		if ped.has_method("is_empty_handed") and bool(ped.call("is_empty_handed")):
			if ped != prev_npc:
				preferred.append(ped)
			else:
				fallback.append(ped)

	var pool: Array[Node] = preferred if not preferred.is_empty() else fallback
	if pool.is_empty():
		return null

	var chosen: Node = pool[_rng.randi() % pool.size()]
	if chosen.has_method("equip_respawned_target"):
		return chosen.call("equip_respawned_target", cls_name, variant_idx) as Node3D
	return null


func _respawn_onto_rail(cls_name: String, variant_idx: int, prev_rail: Node) -> Node3D:
	if prev_rail != null and is_instance_valid(prev_rail):
		if prev_rail.has_method("is_target_empty") and bool(prev_rail.call("is_target_empty")):
			if prev_rail.has_method("spawn_respawned_target"):
				return prev_rail.call("spawn_respawned_target", cls_name, variant_idx) as Node3D

	var tree: SceneTree = get_tree()
	var scene_root: Node = get_parent()
	if tree == null or scene_root == null:
		return null
	for rail in tree.get_nodes_in_group("moving_target_rails"):
		if rail == null or not is_instance_valid(rail) or not scene_root.is_ancestor_of(rail):
			continue
		if rail.has_method("is_target_empty") and bool(rail.call("is_target_empty")):
			if rail.has_method("spawn_respawned_target"):
				return rail.call("spawn_respawned_target", cls_name, variant_idx) as Node3D
	return null


func _respawn_into_world_slot(cls_name: String, variant_idx: int, avoid_slot_id: int) -> Node3D:
	_prune_slot_occupants()
	if _slots.is_empty():
		rescan_scene_targets()
	if _slots.is_empty():
		return null

	var scene_root: Node = get_parent()
	var check_player: bool = _player != null and is_instance_valid(_player) and _player.is_inside_tree()
	if scene_root != null and scene_root.has_method("is_in_turret_seat") and bool(scene_root.call("is_in_turret_seat")):
		check_player = false

	var diff_far: Array[Dictionary] = []
	var same_far: Array[Dictionary] = []
	var diff_any: Array[Dictionary] = []
	var same_any: Array[Dictionary] = []

	for slot in _slots:
		if slot["occupant"] != null:
			continue
		var mk: Node3D = slot["marker"] as Node3D
		if mk == null or not is_instance_valid(mk) or not mk.is_inside_tree():
			continue
		var sid: int = int(slot["id"])
		var far_from_player: bool = true
		if check_player:
			var flat_a := Vector2(mk.global_position.x, mk.global_position.z)
			var flat_b := Vector2(_player.global_position.x, _player.global_position.z)
			if flat_a.distance_to(flat_b) < min_player_respawn_dist and absf(mk.global_position.y - _player.global_position.y) < 2.0:
				far_from_player = false
		if sid != avoid_slot_id:
			diff_any.append(slot)
			if far_from_player:
				diff_far.append(slot)
		else:
			same_any.append(slot)
			if far_from_player:
				same_far.append(slot)

	var pool: Array[Dictionary] = []
	if not diff_far.is_empty():
		pool = diff_far
	elif not diff_any.is_empty():
		pool = diff_any
	elif not same_far.is_empty():
		pool = same_far
	elif not same_any.is_empty():
		pool = same_any
	else:
		return null

	var chosen_slot: Dictionary = pool[_rng.randi() % pool.size()]
	var chosen_marker: Node3D = chosen_slot["marker"] as Node3D
	var chosen_id: int = int(chosen_slot["id"])

	var inst: Node3D = _instantiate_prefab(cls_name, variant_idx)
	if inst == null:
		return null

	var container: Node = _world_container if (_world_container != null and is_instance_valid(_world_container)) else scene_root
	if container == null:
		inst.free()
		return null

	var sc: float = _rng.randf_range(default_target_scale_min, default_target_scale_max)
	var final_scale := Vector3(sc, sc, sc)

	container.add_child(inst)
	inst.global_position = chosen_marker.global_position
	inst.rotation = Vector3.ZERO
	if cls_name == "cell phone":
		inst.rotation.y = _rng.randf_range(-0.38, 0.38)
		inst.rotation.x = -0.20
	else:
		inst.rotation.y = _rng.randf_range(-0.65, 0.65)
	inst.scale = final_scale

	chosen_slot["occupant"] = inst

	var dest: Node = inst.get_node_or_null("Destructible")
	if dest != null:
		dest.set("owner_kind", "world")
		dest.set("owner_ref", null)
		dest.set("spawn_slot_id", chosen_id)
		if dest.has_method("play_pop_in"):
			dest.call("play_pop_in", final_scale, 0.20, true)

	return inst


func _instantiate_prefab(cls_name: String, variant_idx: int) -> Node3D:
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
	inst.set("color_variant", clampi(variant_idx, 0, 2))
	return inst


func _prune_slot_occupants() -> void:
	for slot in _slots:
		var occ: Variant = slot["occupant"]
		if occ == null or not is_instance_valid(occ):
			slot["occupant"] = null
			continue
		var occ_node: Node = occ as Node
		if occ_node == null or not occ_node.is_inside_tree():
			slot["occupant"] = null
			continue
		var d: Node = occ_node.get_node_or_null("Destructible")
		if d != null and not bool(d.get("is_intact")):
			slot["occupant"] = null


func _sync_hud_indicator() -> void:
	if _hud != null and _hud.has_method("set_respawn_status"):
		_hud.call("set_respawn_status", _pending_respawns.size(), get_next_respawn_remaining(), destroyed_count)

extends Node3D
## Runtime controller for the baked New York City playable scene (`nyc_city.tscn`).
## Handles teleport presets (1: Loft Room, 2: Manhattan Street, 3: Drone Overlook)
## and live randomization (`R`) of table targets & pedestrian held items.

const BOTTLE_SCENE := preload("res://scenes/prefabs/bottle.tscn")
const CUP_SCENE := preload("res://scenes/prefabs/cup.tscn")
const PHONE_SCENE := preload("res://scenes/prefabs/cell_phone.tscn")

@export var city_seed: int = 42
@export var grid_size: int = 5

var _randomize_counter: int = 0


func _ready() -> void:
	var player: Node = get_node_or_null("Player")
	if player != null and player.has_method("teleport_to"):
		# Start inside the NYC Loft Room looking right at the dining table & Manhattan window!
		apply_teleport_preset(1, player)


func apply_teleport_preset(slot: int, player: Node) -> void:
	if player == null or not player.has_method("teleport_to"):
		return
	match slot:
		1:
			# Inside NYC Loft Room facing the dining table (bottle, cup, cell phone) + window.
			player.call("teleport_to", Vector3(-1.55, 0.18, 5.35), 0.0, -0.44, 0)
		2:
			# Manhattan South Sidewalk right outside Loft doorway looking down avenue cafés & NPCs.
			player.call("teleport_to", Vector3(1.20, 0.18, 10.45), -1.42, -0.14, 0)
		3:
			# Low Drone Overlook above Manhattan avenue looking down at taxis, café tables, and NPCs.
			player.call("teleport_to", Vector3(12.0, 12.5, 25.0), 0.45, -0.48, 1)


func randomize_scene_props() -> void:
	_randomize_counter += 1
	var rng := RandomNumberGenerator.new()
	rng.seed = city_seed * 1009 + _randomize_counter * 137

	var respawn_mgr: Node = get_node_or_null("TargetRespawnManager")
	if respawn_mgr != null and respawn_mgr.has_method("clear_pending_respawns"):
		respawn_mgr.call("clear_pending_respawns")

	# 1. Randomize targets on NYC Loft Room table & desk (guarantee all 3 classes on table).
	var loft: Node3D = get_node_or_null("CenterBlock/NYCLoftRoom") as Node3D
	if loft != null:
		var def_targets: Node = loft.get_node_or_null("DefaultTargets")
		if def_targets != null:
			for c in def_targets.get_children():
				def_targets.remove_child(c)
				c.queue_free()
			var spawns: Node = loft.get_node_or_null("TargetSpawns")
			if spawns != null:
				var markers: Array[Node] = spawns.get_children()
				var guaranteed: Array[String] = ["bottle", "cup", "cell phone"]
				for idx in range(markers.size()):
					var m: Node3D = markers[idx] as Node3D
					if m == null:
						continue
					var cls_name: String = guaranteed[idx] if idx < 3 else guaranteed[rng.randi() % 3]
					var inst: Node3D = _instantiate_target(cls_name, rng)
					if inst != null:
						inst.position = m.position + Vector3(rng.randf_range(-0.06, 0.06), 0.0, rng.randf_range(-0.06, 0.06))
						inst.rotation.y = rng.randf_range(-0.45, 0.45)
						if cls_name == "cell phone":
							inst.rotation.x = -0.18
						def_targets.add_child(inst)

	# 2. Randomize sidewalk cafe table targets.
	var dynamic_targets: Node = get_node_or_null("StreetTargets")
	if dynamic_targets != null:
		for c in dynamic_targets.get_children():
			dynamic_targets.remove_child(c)
			c.queue_free()
		var classes: Array[String] = ["bottle", "cup", "cell phone"]
		var idx_c: int = 0
		for table_node in get_tree().get_nodes_in_group("cafe_tables"):
			var t3d: Node3D = table_node as Node3D
			if t3d == null:
				continue
			for m_name in ["TargetSpawnA", "TargetSpawnB"]:
				var mk: Node3D = t3d.get_node_or_null(m_name) as Node3D
				if mk == null:
					continue
				if rng.randf() < 0.15 and idx_c >= 6:
					continue
				var cls_name: String = classes[idx_c % 3] if idx_c < 6 else classes[rng.randi() % 3]
				idx_c += 1
				var inst: Node3D = _instantiate_target(cls_name, rng)
				if inst != null:
					dynamic_targets.add_child(inst)
					inst.global_position = mk.global_position
					inst.rotation.y = rng.randf_range(0.0, TAU)
					if cls_name == "cell phone":
						inst.rotation.x = -0.18

	# 3. Randomize walking pedestrian held items (~80% carrying targets, ~20% empty-handed).
	for ped in get_tree().get_nodes_in_group("nyc_pedestrians"):
		if is_ancestor_of(ped) and ped.has_method("randomize_held_target"):
			ped.call("randomize_held_target", rng)

	if respawn_mgr != null and respawn_mgr.has_method("rescan_scene_targets"):
		respawn_mgr.call("rescan_scene_targets")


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
	var sc: float = rng.randf_range(1.10, 1.24)
	inst.scale = Vector3(sc, sc, sc)
	return inst

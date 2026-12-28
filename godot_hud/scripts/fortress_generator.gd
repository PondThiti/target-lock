class_name FortressGenerator
extends RefCounted
## Real Asset-Backed Fortress + Auto-Lock Turret Scene Builder & Disk Baker.
##
## Constructs an editable fortified tactical compound (`res://scenes/fortress.tscn`)
## using real `.tscn` Prefabs backed by `.glb` 3D assets and `.png` textures:
## - Perimeter crenellated concrete walls, 4 corner watchtowers, North main gate
## - Rotating comms radar dish & 4 courtyard floodlight masts
## - Elevated armored South Turret Bastion with walkable ramp & `AutoTurret`
## - Structured firing lanes: near pedestal row (bottle/cup/cell phone),
##   2 motorized moving target rails, mid-courtyard sandbags/crates,
##   parked armored vehicles, and patrolling personnel holding real target prefabs.

const DEFAULT_OUTPUT_PATH: String = "res://scenes/fortress.tscn"

const FORTRESS_WORLD_SCRIPT := preload("res://scripts/fortress_world_controller.gd")
const PLAYER_SCRIPT := preload("res://scripts/player_controller.gd")
const HUD_SCRIPT := preload("res://scripts/hud.gd")
const STREAM_SCRIPT := preload("res://scripts/live_stream_bridge.gd")
const RESPAWN_MANAGER_SCRIPT := preload("res://scripts/target_respawn_manager.gd")
const AERIAL_MANAGER_SCRIPT := preload("res://scripts/aerial_threat_manager.gd")
const PAUSE_MENU_SCENE := preload("res://scenes/pause_menu.tscn")

const PREFAB_TURRET := preload("res://scenes/prefabs/fortress/auto_turret.tscn")
const PREFAB_WALL := preload("res://scenes/prefabs/fortress/fortress_wall.tscn")
const PREFAB_TOWER := preload("res://scenes/prefabs/fortress/fortress_tower.tscn")
const PREFAB_GATE := preload("res://scenes/prefabs/fortress/fortress_gate.tscn")
const PREFAB_SANDBAG := preload("res://scenes/prefabs/fortress/sandbag_barricade.tscn")
const PREFAB_CRATE := preload("res://scenes/prefabs/fortress/crate_stack.tscn")
const PREFAB_STAND := preload("res://scenes/prefabs/fortress/target_stand.tscn")
const PREFAB_RAIL := preload("res://scenes/prefabs/fortress/moving_target_rail.tscn")
const PREFAB_RADAR := preload("res://scenes/prefabs/fortress/radar_dish.tscn")
const PREFAB_APC := preload("res://scenes/prefabs/fortress/armored_vehicle.tscn")
const PREFAB_FLOODLIGHT := preload("res://scenes/prefabs/fortress/floodlight_tower.tscn")

const PREFAB_PEDESTRIAN := preload("res://scenes/prefabs/pedestrian.tscn")
const PREFAB_BOTTLE := preload("res://scenes/prefabs/bottle.tscn")
const PREFAB_CUP := preload("res://scenes/prefabs/cup.tscn")
const PREFAB_PHONE := preload("res://scenes/prefabs/cell_phone.tscn")

const TEX_COURTYARD := preload("res://assets/textures/fortress/fortress_courtyard.png")
const TEX_CONCRETE := preload("res://assets/textures/fortress/fortress_concrete.png")
const TEX_HAZARD := preload("res://assets/textures/fortress/fortress_hazard.png")
const TEX_DIRT := preload("res://assets/textures/fortress/fortress_dirt.png")


static func generate_and_save_fortress(
	seed_val: int = 2026,
	output_path: String = DEFAULT_OUTPUT_PATH
) -> Dictionary:
	var build_result: Dictionary = build_fortress_node(seed_val)
	var root: Node3D = build_result["root"]
	var stats: Dictionary = build_result["stats"]

	_assign_owners_preserve_prefabs(root, root)

	var packed := PackedScene.new()
	var pack_err: Error = packed.pack(root)
	root.free()
	if pack_err != OK:
		return {
			"ok": false,
			"error": "PackedScene.pack failed with error %d" % pack_err,
			"path": "",
			"stats": stats,
		}

	var save_err: Error = ResourceSaver.save(packed, output_path)
	if save_err != OK:
		return {
			"ok": false,
			"error": "ResourceSaver.save failed with error %d" % save_err,
			"path": "",
			"stats": stats,
		}

	return {
		"ok": true,
		"error": "",
		"path": output_path,
		"stats": stats,
	}


static func build_fortress_node(seed_val: int = 2026) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val

	var root := Node3D.new()
	root.name = "FortressArena"
	root.set_script(FORTRESS_WORLD_SCRIPT)
	root.set("fortress_seed", seed_val)

	# 1. Daylight Sky & Front-Lit Tactical Sun (optimal brightness for YOLO26 best.pt)
	_build_environment(root)

	# 2. Ground Terrain, Paved Fortress Courtyard & Armored Turret Bastion
	var ground_root := Node3D.new()
	ground_root.name = "GroundAndBastion"
	root.add_child(ground_root)
	_build_ground_and_bastion(ground_root)

	# 3. Fortified Perimeter: Walls, Corner Watchtowers, North Gate, Floodlights, Radar
	var perim_root := Node3D.new()
	perim_root.name = "PerimeterFortifications"
	root.add_child(perim_root)
	var perim_counts: Dictionary = _build_perimeter(perim_root)

	# 4. Tactical Courtyard Structures, Cover, Vehicles, Target Stands & Moving Rails
	var range_root := Node3D.new()
	range_root.name = "TacticalCourtyard"
	root.add_child(range_root)
	var targets_root := Node3D.new()
	targets_root.name = "RangeTargets"
	root.add_child(targets_root)
	var rails_root := Node3D.new()
	rails_root.name = "MovingRails"
	root.add_child(rails_root)
	var range_counts: Dictionary = _build_courtyard_and_targets(range_root, targets_root, rails_root, rng)

	# 5. Patrolling Fortress Personnel (carrying real bottle/cup/cell phone prefabs)
	var peds_root := Node3D.new()
	peds_root.name = "PatrolPersonnel"
	root.add_child(peds_root)
	var ped_count: int = _spawn_patrol_personnel(peds_root, rng)

	# 6. Auto-Lock Turret mounted on Central South Bastion (y = 0.35m, z = 9.5m, facing North -Z)
	var turret: Node3D = PREFAB_TURRET.instantiate() as Node3D
	turret.name = "AutoTurret"
	turret.position = Vector3(0.0, 0.35, 9.5)
	turret.set("hud_path", NodePath("../HUDLayer/MainHUD"))
	turret.set("clean_camera_path", NodePath("../CleanFeedViewport/CleanCamera"))
	root.add_child(turret)

	# 7. Strictly Clean 640x360 Optical Sensor SubViewport (zero HUD/UI, cull_mask=1)
	var clean_vp := SubViewport.new()
	clean_vp.name = "CleanFeedViewport"
	clean_vp.size = Vector2i(640, 360)
	clean_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	root.add_child(clean_vp)

	var clean_cam := Camera3D.new()
	clean_cam.name = "CleanCamera"
	clean_cam.current = true
	clean_cam.cull_mask = 1
	clean_cam.fov = 38.0
	clean_cam.near = 0.08
	clean_cam.far = 220.0
	clean_vp.add_child(clean_cam)

	# 8. HUD Overlay Layer (MainHUD + PauseMenu, NEVER inside CleanFeedViewport)
	var hud_layer := CanvasLayer.new()
	hud_layer.name = "HUDLayer"
	root.add_child(hud_layer)

	var main_hud := Control.new()
	main_hud.name = "MainHUD"
	main_hud.set_script(HUD_SCRIPT)
	main_hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	main_hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	main_hud.set("transparent_backdrop", true)
	main_hud.set("space_fires_in_fps", false)
	main_hud.set("pause_menu_enabled", true)
	hud_layer.add_child(main_hud)

	var pause_menu: Control = PAUSE_MENU_SCENE.instantiate() as Control
	pause_menu.name = "PauseMenu"
	hud_layer.add_child(pause_menu)

	# 9. Shared FPS/Drone Player (for free-roam mode via V or 2/3)
	var player := CharacterBody3D.new()
	player.name = "Player"
	player.position = Vector3(-3.6, 0.45, 11.8)
	player.set_script(PLAYER_SCRIPT)
	player.set("world_bound_xz", 44.0)
	player.set("drone_max_y", 55.0)
	root.add_child(player)

	var p_col := CollisionShape3D.new()
	p_col.name = "CollisionShape3D"
	var cap := CapsuleShape3D.new()
	cap.radius = 0.34
	cap.height = 1.68
	p_col.shape = cap
	p_col.position = Vector3(0.0, 0.84, 0.0)
	player.add_child(p_col)

	var cam_pivot := Node3D.new()
	cam_pivot.name = "CameraPivot"
	cam_pivot.position = Vector3(0.0, 1.68, 0.0)
	player.add_child(cam_pivot)

	var player_cam := Camera3D.new()
	player_cam.name = "MainCamera"
	player_cam.current = false
	player_cam.fov = 70.0
	player_cam.near = 0.08
	player_cam.far = 220.0
	cam_pivot.add_child(player_cam)

	# 10. Live TCP :5007 Clean-Feed Stream Bridge
	var stream_bridge := Node.new()
	stream_bridge.name = "LiveStreamBridge"
	stream_bridge.set_script(STREAM_SCRIPT)
	stream_bridge.set("scene_label", "FORTRESS DEFENSE")
	stream_bridge.set("controls_hint", "[T]AUTO/MAN [F]AUTOFIRE [C]CLASS [M]AERIAL [V]VIEW [1]TURRET [2]FPS [3]DRONE [R]RANDOM [ESC]MENU")
	root.add_child(stream_bridge)

	# 11. Destructible Target Shatter & 3.0-Second Random Respawn Manager
	var respawn_mgr := Node.new()
	respawn_mgr.name = "TargetRespawnManager"
	respawn_mgr.set_script(RESPAWN_MANAGER_SCRIPT)
	respawn_mgr.set("scene_kind", "fortress")
	respawn_mgr.set("world_targets_container_path", NodePath("../RangeTargets"))
	respawn_mgr.set("default_target_scale_min", 1.38)
	respawn_mgr.set("default_target_scale_max", 1.62)
	respawn_mgr.set("min_player_respawn_dist", 1.25)
	root.add_child(respawn_mgr)

	# 12. Optional Aerial Threats Manager (toggled via [M], default OFF)
	var aerial_mgr := Node3D.new()
	aerial_mgr.name = "AerialThreatManager"
	aerial_mgr.set_script(AERIAL_MANAGER_SCRIPT)
	aerial_mgr.set("aerial_threats_enabled", false)
	aerial_mgr.set("threat_seed", seed_val + 2180)
	root.add_child(aerial_mgr)

	var stats := {
		"walls": int(perim_counts["walls"]),
		"towers": int(perim_counts["towers"]),
		"gates": int(perim_counts["gates"]),
		"props": int(range_counts["props"]),
		"targets": int(range_counts["targets"]),
		"moving_rails": int(range_counts["rails"]),
		"pedestrians": ped_count,
	}
	return {"root": root, "stats": stats}


static func _build_environment(root: Node3D) -> void:
	var env := Environment.new()
	env.background_mode = Environment.BG_SKY
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.22, 0.42, 0.72)
	sky_mat.sky_horizon_color = Color(0.64, 0.74, 0.84)
	sky_mat.ground_bottom_color = Color(0.20, 0.19, 0.18)
	sky_mat.ground_horizon_color = Color(0.42, 0.44, 0.48)
	sky_mat.sun_angle_max = 18.0
	sky.sky_material = sky_mat
	env.sky = sky
	# Calibrated for Godot GL Compatibility: AMBIENT_SOURCE_COLOR + ACES avoids whiteout!
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.64, 0.68, 0.74)
	env.ambient_light_energy = 0.46
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.fog_enabled = true
	env.fog_light_color = Color(0.66, 0.74, 0.84)
	env.fog_density = 0.0022

	var world_env := WorldEnvironment.new()
	world_env.name = "WorldEnvironment"
	world_env.environment = env
	root.add_child(world_env)

	# Single balanced tactical daylight sun front-lighting the courtyard targets cleanly.
	var sun := DirectionalLight3D.new()
	sun.name = "SunLight"
	sun.light_color = Color(1.0, 0.96, 0.90)
	sun.light_energy = 1.12
	sun.shadow_enabled = true
	sun.rotation_degrees = Vector3(-46.0, 28.0, 0.0)
	root.add_child(sun)


static func _build_ground_and_bastion(parent: Node3D) -> void:
	# Outer perimeter earth ground (150m x 150m at y = -0.06m, zero z-fighting with courtyard)
	var mat_dirt := StandardMaterial3D.new()
	mat_dirt.albedo_texture = TEX_DIRT
	mat_dirt.albedo_color = Color(0.72, 0.70, 0.66)
	mat_dirt.uv1_scale = Vector3(26.0, 26.0, 1.0)
	mat_dirt.roughness = 0.94
	_add_static_box(parent, "OuterTerrain", Vector3(150.0, 0.20, 150.0), Vector3(0.0, -0.16, 0.0), mat_dirt)

	# Fortress interior concrete courtyard slab (58m x 58m, top at y = 0.0m)
	var mat_yard := StandardMaterial3D.new()
	mat_yard.albedo_texture = TEX_COURTYARD
	mat_yard.albedo_color = Color(0.56, 0.58, 0.60)
	mat_yard.uv1_scale = Vector3(12.0, 12.0, 1.0)
	mat_yard.roughness = 0.88
	_add_static_box(parent, "FortressCourtyardSlab", Vector3(58.0, 0.20, 58.0), Vector3(0.0, -0.10, 0.0), mat_yard)

	# Concrete approach road outside North Main Gate
	_add_static_box(parent, "NorthApproachRoad", Vector3(10.0, 0.16, 36.0), Vector3(0.0, -0.08, -46.0), mat_yard)

	# South Elevated Armored Turret Bastion Deck (top at y = 0.35m)
	var mat_conc := StandardMaterial3D.new()
	mat_conc.albedo_texture = TEX_CONCRETE
	mat_conc.albedo_color = Color(0.58, 0.60, 0.63)
	mat_conc.uv1_scale = Vector3(3.0, 2.0, 1.0)
	mat_conc.roughness = 0.88
	_add_static_box(parent, "TurretBastionDeck", Vector3(11.0, 0.35, 7.0), Vector3(0.0, 0.175, 10.5), mat_conc)

	# Hazard border strips framing turret pad
	var mat_haz := StandardMaterial3D.new()
	mat_haz.albedo_texture = TEX_HAZARD
	mat_haz.albedo_color = Color(0.86, 0.86, 0.86)
	mat_haz.uv1_scale = Vector3(4.0, 1.0, 1.0)
	mat_haz.roughness = 0.56
	_add_static_box(parent, "BastionHazardFront", Vector3(11.0, 0.04, 0.42), Vector3(0.0, 0.365, 7.21), mat_haz)
	_add_static_box(parent, "BastionHazardLeft", Vector3(0.42, 0.04, 6.2), Vector3(-5.29, 0.365, 10.5), mat_haz)
	_add_static_box(parent, "BastionHazardRight", Vector3(0.42, 0.04, 6.2), Vector3(5.29, 0.365, 10.5), mat_haz)

	# Walkable concrete ramp onto bastion deck (south/left access)
	var ramp_mesh := BoxMesh.new()
	ramp_mesh.size = Vector3(3.0, 0.35, 2.2)
	var ramp_mi := MeshInstance3D.new()
	ramp_mi.name = "BastionRamp"
	ramp_mi.mesh = ramp_mesh
	ramp_mi.material_override = mat_conc
	ramp_mi.position = Vector3(-3.5, 0.10, 14.8)
	ramp_mi.rotation_degrees = Vector3(9.0, 0.0, 0.0)
	parent.add_child(ramp_mi)

	# Raised neutral concrete range bench for the near hero target pedestals (y = 0.65m -> crisp horizontal sightline!)
	_add_static_box(parent, "NearRangeBench", Vector3(8.2, 0.65, 1.25), Vector3(0.0, 0.325, 5.95), mat_conc)

	# Neutral tactical concrete range backstop panels
	var mat_back := StandardMaterial3D.new()
	mat_back.albedo_texture = TEX_CONCRETE
	mat_back.albedo_color = Color(0.56, 0.58, 0.61)
	mat_back.uv1_scale = Vector3(4.0, 1.5, 1.0)
	mat_back.roughness = 0.88
	_add_static_box(parent, "RangeBackstopLeft", Vector3(8.5, 3.2, 0.8), Vector3(-11.5, 1.6, -18.5), mat_back)
	_add_static_box(parent, "RangeBackstopRight", Vector3(8.5, 3.2, 0.8), Vector3(11.5, 1.6, -18.5), mat_back)


static func _build_perimeter(parent: Node3D) -> Dictionary:
	var wall_count: int = 0
	var tower_count: int = 0
	var gate_count: int = 0

	# 4 Corner Watchtowers
	var corners: Array[Vector3] = [
		Vector3(-28.0, 0.0, -28.0),
		Vector3(28.0, 0.0, -28.0),
		Vector3(-28.0, 0.0, 28.0),
		Vector3(28.0, 0.0, 28.0),
	]
	for ci in range(corners.size()):
		var tw: Node3D = PREFAB_TOWER.instantiate() as Node3D
		tw.name = "CornerTower_%02d" % (ci + 1)
		tw.position = corners[ci]
		parent.add_child(tw)
		tower_count += 1

	# Rotating Radar Dish mounted atop the NE Watchtower roof!
	var radar: Node3D = PREFAB_RADAR.instantiate() as Node3D
	radar.name = "FortressRadarDish"
	radar.position = Vector3(28.0, 8.62, -28.0)
	parent.add_child(radar)

	# North Main Gate at (0, 0, -28)
	var gate: Node3D = PREFAB_GATE.instantiate() as Node3D
	gate.name = "NorthMainGate"
	gate.position = Vector3(0.0, 0.0, -28.0)
	parent.add_child(gate)
	gate_count += 1

	# North walls flanking gate (x = -21, -13, +13, +21)
	for wx in [-21.0, -13.0, 13.0, 21.0]:
		var w: Node3D = PREFAB_WALL.instantiate() as Node3D
		wall_count += 1
		w.name = "NorthWall_%02d" % wall_count
		w.position = Vector3(wx, 0.0, -28.0)
		parent.add_child(w)

	# South walls (continuous wall behind turret bastion at z = +28)
	for wx in [-20.0, -12.0, -4.0, 4.0, 12.0, 20.0]:
		var w: Node3D = PREFAB_WALL.instantiate() as Node3D
		wall_count += 1
		w.name = "SouthWall_%02d" % wall_count
		w.position = Vector3(wx, 0.0, 28.0)
		w.rotation_degrees.y = 180.0
		parent.add_child(w)

	# West walls (x = -28) & East walls (x = +28)
	for wz in [-20.0, -12.0, -4.0, 4.0, 12.0, 20.0]:
		var wl: Node3D = PREFAB_WALL.instantiate() as Node3D
		wall_count += 1
		wl.name = "WestWall_%02d" % wall_count
		wl.position = Vector3(-28.0, 0.0, wz)
		wl.rotation_degrees.y = 90.0
		parent.add_child(wl)

		var wr: Node3D = PREFAB_WALL.instantiate() as Node3D
		wall_count += 1
		wr.name = "EastWall_%02d" % wall_count
		wr.position = Vector3(28.0, 0.0, wz)
		wr.rotation_degrees.y = -90.0
		parent.add_child(wr)

	# 4 Courtyard Floodlight Towers
	var flood_specs: Array = [
		[Vector3(-21.5, 0.0, -19.5), -135.0],
		[Vector3(21.5, 0.0, -19.5), 135.0],
		[Vector3(-21.5, 0.0, 19.5), -45.0],
		[Vector3(21.5, 0.0, 19.5), 45.0],
	]
	for fi in range(flood_specs.size()):
		var fl: Node3D = PREFAB_FLOODLIGHT.instantiate() as Node3D
		fl.name = "Floodlight_%02d" % (fi + 1)
		fl.position = flood_specs[fi][0]
		fl.rotation_degrees.y = float(flood_specs[fi][1])
		parent.add_child(fl)

	return {"walls": wall_count, "towers": tower_count, "gates": gate_count}


static func _build_courtyard_and_targets(
	range_root: Node3D,
	targets_root: Node3D,
	rails_root: Node3D,
	rng: RandomNumberGenerator
) -> Dictionary:
	var prop_count: int = 0
	var target_count: int = 0
	var rail_count: int = 0

	# 1. Hero Near Target Pedestals on the raised concrete bench (z = 5.95, ~3.95m from turret optical cam!)
	# Guaranteed 1 bottle (green), 1 cup (cyan), 1 cell phone (dark) right in turret's forward firing arc!
	var hero_stands: Array = [
		["HeroStand_Bottle", Vector3(-1.85, 0.65, 5.95), "bottle", 1, 1.58],
		["HeroStand_Cup", Vector3(0.00, 0.65, 5.95), "cup", 1, 1.65],
		["HeroStand_Phone", Vector3(1.85, 0.65, 5.95), "cell phone", 0, 1.66],
	]
	for spec in hero_stands:
		var stand: Node3D = PREFAB_STAND.instantiate() as Node3D
		stand.name = String(spec[0])
		stand.position = spec[1]
		range_root.add_child(stand)
		prop_count += 1

		var t_inst: Node3D = _instantiate_target(String(spec[2]), int(spec[3]), float(spec[4]))
		if t_inst != null:
			target_count += 1
			t_inst.name = "HeroTarget_%02d_%s" % [target_count, String(spec[2]).replace(" ", "_")]
			t_inst.position = (spec[1] as Vector3) + Vector3(0.0, 1.02, 0.0)
			if String(spec[2]) == "cell phone":
				t_inst.rotation.x = -0.18
			targets_root.add_child(t_inst)

	# 2. Secondary Angled Flanking Pedestals (left & right arcs for turret pan showcase!)
	var flank_stands: Array = [
		["FlankStand_Left", Vector3(-4.2, 0.65, 6.4), 25.0, "cup", 0, 1.62],
		["FlankStand_Right", Vector3(4.2, 0.65, 6.4), -25.0, "bottle", 2, 1.58],
	]
	for spec in flank_stands:
		var stand: Node3D = PREFAB_STAND.instantiate() as Node3D
		stand.name = String(spec[0])
		stand.position = spec[1]
		stand.rotation_degrees.y = float(spec[2])
		range_root.add_child(stand)
		prop_count += 1

		var t_inst: Node3D = _instantiate_target(String(spec[3]), int(spec[4]), float(spec[5]))
		if t_inst != null:
			target_count += 1
			t_inst.name = "FlankTarget_%02d_%s" % [target_count, String(spec[3]).replace(" ", "_")]
			t_inst.position = (spec[1] as Vector3) + Vector3(0.0, 1.02, 0.0)
			targets_root.add_child(t_inst)

	# 3. Two Motorized Moving Target Rails (live visual servoing on moving targets!)
	var rail_specs: Array = [
		["MovingRail_Near", Vector3(0.0, 0.0, 3.10), 3.4, 0.72, 0.55, "bottle", 2, 1.68],
		["MovingRail_Mid", Vector3(0.0, 0.0, -1.60), 4.0, 0.58, 1.85, "cell phone", 1, 1.72],
	]
	for rs in rail_specs:
		var rail: Node3D = PREFAB_RAIL.instantiate() as Node3D
		rail.name = String(rs[0])
		rail.position = rs[1]
		rail.set("travel_half_span", float(rs[2]))
		rail.set("move_speed", float(rs[3]))
		rail.set("phase_offset", float(rs[4]))
		rail.set("target_class", String(rs[5]))
		rail.set("color_variant", int(rs[6]))
		rail.set("target_scale", float(rs[7]))
		rails_root.add_child(rail)
		rail_count += 1

	# 4. Mid-Courtyard Tactical Sandbag Barricades (clean cover framing firing lanes)
	var sandbag_specs: Array = [
		[Vector3(-8.5, 0.0, 2.2), 16.0],
		[Vector3(8.5, 0.0, 2.2), -16.0],
		[Vector3(-10.5, 0.0, -6.5), 10.0],
		[Vector3(10.5, 0.0, -6.5), -10.0],
		[Vector3(-4.5, 0.0, -14.0), 8.0],
		[Vector3(4.5, 0.0, -14.0), -8.0],
		[Vector3(-7.8, 0.0, 10.2), 90.0],
		[Vector3(7.8, 0.0, 10.2), -90.0],
	]
	for si in range(sandbag_specs.size()):
		var sb: Node3D = PREFAB_SANDBAG.instantiate() as Node3D
		sb.name = "Sandbag_%02d" % (si + 1)
		sb.position = sandbag_specs[si][0]
		sb.rotation_degrees.y = float(sandbag_specs[si][1])
		range_root.add_child(sb)
		prop_count += 1

	# 5. Supply Crate Stacks with additional target props placed on top
	var crate_specs: Array = [
		[Vector3(-7.6, 0.0, -2.5), 18.0, "cup", "cell phone"],
		[Vector3(7.6, 0.0, -2.5), -18.0, "bottle", "cup"],
		[Vector3(-7.2, 0.0, -10.5), 8.0, "cell phone", "bottle"],
		[Vector3(7.2, 0.0, -10.5), -8.0, "bottle", "cell phone"],
	]
	for ci in range(crate_specs.size()):
		var cr: Node3D = PREFAB_CRATE.instantiate() as Node3D
		cr.name = "CrateStack_%02d" % (ci + 1)
		cr.position = crate_specs[ci][0]
		cr.rotation_degrees.y = float(crate_specs[ci][1])
		range_root.add_child(cr)
		prop_count += 1

		var yaw_r: float = deg_to_rad(float(crate_specs[ci][1]))
		var offsets: Array[Vector3] = [Vector3(-0.45, 0.95, 0.0), Vector3(0.18, 0.95, 0.0)]
		for oi in range(2):
			var cls_name: String = String(crate_specs[ci][2 + oi])
			var local_off: Vector3 = offsets[oi].rotated(Vector3.UP, yaw_r)
			var t_inst: Node3D = _instantiate_target(cls_name, (ci + oi) % 3, rng.randf_range(1.36, 1.48))
			if t_inst != null:
				target_count += 1
				t_inst.name = "CrateTarget_%02d_%s" % [target_count, cls_name.replace(" ", "_")]
				t_inst.position = (crate_specs[ci][0] as Vector3) + local_off
				t_inst.rotation.y = yaw_r
				if cls_name == "cell phone":
					t_inst.rotation.x = -0.22
				targets_root.add_child(t_inst)

	# 6. Two Parked Armored Vehicles flanking the courtyard
	var apc_specs: Array = [
		[Vector3(-17.5, 0.0, -8.0), 22.0],
		[Vector3(17.5, 0.0, -10.5), -28.0],
	]
	for ai in range(apc_specs.size()):
		var apc: Node3D = PREFAB_APC.instantiate() as Node3D
		apc.name = "ArmoredVehicle_%02d" % (ai + 1)
		apc.position = apc_specs[ai][0]
		apc.rotation_degrees.y = float(apc_specs[ai][1])
		range_root.add_child(apc)
		prop_count += 1

	# 7. Reserve Unoccupied Tactical Spawn Slots (bench flanks & barricade ledges)
	# so shattered targets immediately have alternative unoccupied slots to respawn into!
	var reserve_slots: Array = [
		["ReserveSpawn_BenchLeft", Vector3(-3.05, 0.65, 5.95)],
		["ReserveSpawn_BenchRight", Vector3(3.05, 0.65, 5.95)],
		["ReserveSpawn_SandbagL", Vector3(-8.50, 0.92, 2.20)],
		["ReserveSpawn_SandbagR", Vector3(8.50, 0.92, 2.20)],
		["ReserveSpawn_MidStandL", Vector3(-5.50, 0.65, 6.20)],
		["ReserveSpawn_MidStandR", Vector3(5.50, 0.65, 6.20)],
	]
	for rs_spec in reserve_slots:
		var mk := Marker3D.new()
		mk.name = String(rs_spec[0])
		mk.position = rs_spec[1]
		mk.add_to_group("fortress_target_spawns", true)
		range_root.add_child(mk)

	return {"props": prop_count, "targets": target_count, "rails": rail_count}


static func _spawn_patrol_personnel(peds_root: Node3D, rng: RandomNumberGenerator) -> int:
	var routes: Array[PackedVector3Array] = [
		# Cross-courtyard patrol lanes visible from the turret and FPS view
		PackedVector3Array([Vector3(-6.2, 0.0, -5.8), Vector3(6.2, 0.0, -5.8)]),
		PackedVector3Array([Vector3(6.5, 0.0, -9.2), Vector3(-6.5, 0.0, -9.2)]),
		PackedVector3Array([Vector3(-13.5, 0.0, -14.5), Vector3(13.5, 0.0, -14.5)]),
		PackedVector3Array([Vector3(-15.5, 0.0, 6.0), Vector3(-15.5, 0.0, -16.0)]),
		PackedVector3Array([Vector3(15.5, 0.0, -16.0), Vector3(15.5, 0.0, 6.0)]),
		PackedVector3Array([Vector3(-9.0, 0.0, -19.5), Vector3(9.0, 0.0, -19.5)]),
	]
	var held_classes: Array[String] = ["bottle", "cup", "cell phone", "cup", "bottle", ""]
	var uniform_colors: Array[Color] = [
		Color(0.24, 0.30, 0.22),
		Color(0.20, 0.24, 0.30),
		Color(0.32, 0.28, 0.22),
		Color(0.22, 0.28, 0.24),
		Color(0.26, 0.26, 0.28),
		Color(0.30, 0.26, 0.20),
	]

	for i in range(routes.size()):
		var route: PackedVector3Array = routes[i]
		var ped: Node3D = PREFAB_PEDESTRIAN.instantiate() as Node3D
		ped.name = "FortressGuard_%02d" % (i + 1)
		var start_pos: Vector3 = route[0].lerp(route[1], 0.25 + float(i % 3) * 0.22)
		ped.position = start_pos
		var dir: Vector3 = (route[1] - start_pos)
		dir.y = 0.0
		if dir.length_squared() > 0.001:
			ped.rotation.y = atan2(dir.x, dir.z)
		ped.set("held_class", held_classes[i])
		ped.set("walk_speed", rng.randf_range(1.15, 1.55))
		ped.set("waypoints", route)
		ped.set("jacket_color", uniform_colors[i % uniform_colors.size()])
		ped.set("pants_color", Color(0.15, 0.16, 0.18))
		ped.set("phase_offset", rng.randf_range(0.0, TAU))
		ped.set("prop_variant", i % 3)
		peds_root.add_child(ped)

	return routes.size()


static func _instantiate_target(cls_name: String, variant_idx: int, sc: float) -> Node3D:
	var scene: PackedScene = null
	match cls_name:
		"bottle":
			scene = PREFAB_BOTTLE
		"cup":
			scene = PREFAB_CUP
		"cell phone":
			scene = PREFAB_PHONE
	if scene == null:
		return null
	var inst: Node3D = scene.instantiate() as Node3D
	if inst == null:
		return null
	inst.set("color_variant", variant_idx)
	inst.scale = Vector3(sc, sc, sc)
	return inst


static func _add_static_box(
	parent: Node3D,
	node_name: String,
	size: Vector3,
	pos: Vector3,
	mat: Material
) -> void:
	var body := StaticBody3D.new()
	body.name = node_name
	body.position = pos
	parent.add_child(body)

	var mi := MeshInstance3D.new()
	mi.name = "Mesh"
	var bm := BoxMesh.new()
	bm.size = size
	mi.mesh = bm
	mi.material_override = mat
	body.add_child(mi)

	var col := CollisionShape3D.new()
	col.name = "CollisionShape3D"
	var shape := BoxShape3D.new()
	shape.size = size
	col.shape = shape
	body.add_child(col)


static func _assign_owners_preserve_prefabs(node: Node, root: Node) -> void:
	for child in node.get_children():
		child.owner = root
		if child.scene_file_path.is_empty():
			_assign_owners_preserve_prefabs(child, root)

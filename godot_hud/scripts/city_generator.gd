class_name CityGenerator
extends RefCounted
## Real Asset-Backed New York City Scene Generator & Disk Baker.
##
## Builds a complete Manhattan-style 3D city from real Prefab `.tscn` scenes
## (buildings, enterable NYC Loft Room, Central Park plaza, yellow taxis,
## street props, café tables, target props, and 22-32 articulated walking
## pedestrians), assigns scene owners cleanly, packs as `PackedScene`, and
## saves to `res://scenes/nyc_city.tscn` (or `user://generated_nyc_city.tscn`
## fallback if `res://` is read-only).

const DEFAULT_OUTPUT_PATH: String = "res://scenes/nyc_city.tscn"
const FALLBACK_OUTPUT_PATH: String = "user://generated_nyc_city.tscn"

const BLOCK_SIZE: float = 24.0
const ROAD_WIDTH: float = 10.0
const STRIDE: float = BLOCK_SIZE + ROAD_WIDTH  # 34.0m
const SIDEWALK_H: float = 0.16

const NYC_WORLD_SCRIPT := preload("res://scripts/nyc_world_controller.gd")
const PLAYER_SCRIPT := preload("res://scripts/player_controller.gd")
const HUD_SCRIPT := preload("res://scripts/hud.gd")
const STREAM_SCRIPT := preload("res://scripts/live_stream_bridge.gd")
const RESPAWN_MANAGER_SCRIPT := preload("res://scripts/target_respawn_manager.gd")
const PAUSE_MENU_SCENE := preload("res://scenes/pause_menu.tscn")

const PREFAB_LOFT := preload("res://scenes/prefabs/nyc_loft_room.tscn")
const PREFAB_BROWNSTONE := preload("res://scenes/prefabs/building_brownstone.tscn")
const PREFAB_WALKUP := preload("res://scenes/prefabs/building_brick_walkup.tscn")
const PREFAB_ARTDECO := preload("res://scenes/prefabs/building_artdeco.tscn")
const PREFAB_SKYSCRAPER := preload("res://scenes/prefabs/building_skyscraper.tscn")

const PREFAB_TAXI := preload("res://scenes/prefabs/nyc_taxi.tscn")
const PREFAB_LAMP := preload("res://scenes/prefabs/street_lamp.tscn")
const PREFAB_TRAFFIC := preload("res://scenes/prefabs/traffic_light.tscn")
const PREFAB_HYDRANT := preload("res://scenes/prefabs/fire_hydrant.tscn")
const PREFAB_SUBWAY := preload("res://scenes/prefabs/subway_entrance.tscn")
const PREFAB_BENCH := preload("res://scenes/prefabs/park_bench.tscn")
const PREFAB_CAFE := preload("res://scenes/prefabs/cafe_table.tscn")
const PREFAB_TREE := preload("res://scenes/prefabs/tree.tscn")
const PREFAB_BILLBOARD := preload("res://scenes/prefabs/billboard.tscn")
const PREFAB_PEDESTRIAN := preload("res://scenes/prefabs/pedestrian.tscn")

const PREFAB_BOTTLE := preload("res://scenes/prefabs/bottle.tscn")
const PREFAB_CUP := preload("res://scenes/prefabs/cup.tscn")
const PREFAB_PHONE := preload("res://scenes/prefabs/cell_phone.tscn")

const TEX_ROAD := preload("res://assets/textures/road_asphalt.png")
const TEX_CROSSWALK := preload("res://assets/textures/crosswalk.png")
const TEX_SIDEWALK := preload("res://assets/textures/sidewalk_concrete.png")


static func generate_and_save_city(
	seed_val: int = 42,
	grid_size: int = 5,
	output_path: String = DEFAULT_OUTPUT_PATH
) -> Dictionary:
	var clamped_grid: int = clampi(grid_size, 3, 7)
	if clamped_grid % 2 == 0:
		clamped_grid += 1

	var build_result: Dictionary = build_city_node(seed_val, clamped_grid)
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

	var saved_path: String = output_path
	var save_err: Error = ResourceSaver.save(packed, saved_path)
	if save_err != OK and saved_path != FALLBACK_OUTPUT_PATH:
		saved_path = FALLBACK_OUTPUT_PATH
		save_err = ResourceSaver.save(packed, saved_path)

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
		"path": saved_path,
		"stats": stats,
	}


static func build_city_node(seed_val: int = 42, grid_size: int = 5) -> Dictionary:
	var rng := RandomNumberGenerator.new()
	rng.seed = seed_val

	var half_g: int = grid_size / 2
	var total_span: float = float(grid_size) * STRIDE + ROAD_WIDTH

	var root := Node3D.new()
	root.name = "NYCCity"
	root.set_script(NYC_WORLD_SCRIPT)
	root.set("city_seed", seed_val)
	root.set("grid_size", grid_size)

	# 1. Sky, Sun & Atmospheric Lighting
	_build_environment(root)

	# 2. Ground Asphalt Slab + Textured Manhattan Avenues, Streets & Crosswalks
	var roads_root := Node3D.new()
	roads_root.name = "Roads"
	root.add_child(roads_root)
	_build_road_network(roads_root, grid_size, half_g, total_span)

	# 3. Navigable Manhattan Blocks (Sidewalks, Buildings, Center Loft Room, Central Park)
	var center_block_root := Node3D.new()
	center_block_root.name = "CenterBlock"
	root.add_child(center_block_root)

	var blocks_root := Node3D.new()
	blocks_root.name = "Blocks"
	root.add_child(blocks_root)

	var props_root := Node3D.new()
	props_root.name = "StreetProps"
	root.add_child(props_root)

	var targets_root := Node3D.new()
	targets_root.name = "StreetTargets"
	root.add_child(targets_root)

	var mat_sidewalk: StandardMaterial3D = _make_sidewalk_material()
	var mat_grass: StandardMaterial3D = _make_grass_material()
	var mat_curb_ramp: StandardMaterial3D = _make_sidewalk_material()

	var building_count: int = 0
	var prop_count: int = 0
	var street_target_count: int = 0
	var cafe_counter: int = 0

	for gx in range(-half_g, half_g + 1):
		for gz in range(-half_g, half_g + 1):
			var cx: float = float(gx) * STRIDE
			var cz: float = float(gz) * STRIDE
			var block_node := Node3D.new()
			block_node.name = "Block_%d_%d" % [gx + half_g, gz + half_g]
			block_node.position = Vector3(cx, 0.0, cz)
			blocks_root.add_child(block_node)

			_add_sidewalk_slab(block_node, mat_sidewalk, mat_curb_ramp)

			if gx == 0 and gz == 0:
				# HERO CENTER BLOCK: Enterable NYC Loft Room + Street Café + Subway + Brownstone
				var loft: Node3D = PREFAB_LOFT.instantiate() as Node3D
				loft.name = "NYCLoftRoom"
				loft.position = Vector3(0.0, SIDEWALK_H + 0.025, 4.4)
				center_block_root.add_child(loft)

				# Flanking classic NYC buildings behind the loft on center block
				var rear_left: Node3D = PREFAB_BROWNSTONE.instantiate() as Node3D
				rear_left.name = "CenterBrownstone"
				rear_left.position = Vector3(-5.6, SIDEWALK_H, -5.6)
				rear_left.rotation.y = PI
				center_block_root.add_child(rear_left)
				building_count += 1

				var rear_right: Node3D = PREFAB_WALKUP.instantiate() as Node3D
				rear_right.name = "CenterBrickWalkup"
				rear_right.position = Vector3(5.6, SIDEWALK_H, -5.6)
				rear_right.rotation.y = PI
				center_block_root.add_child(rear_right)
				building_count += 1

				# Subway entrance on west side of center block
				var subway: Node3D = PREFAB_SUBWAY.instantiate() as Node3D
				subway.name = "SubwayEntrance_Main"
				subway.position = Vector3(-9.2, SIDEWALK_H, 4.2)
				center_block_root.add_child(subway)
				prop_count += 1

				# Billboard on east corner of center block
				var bb: Node3D = PREFAB_BILLBOARD.instantiate() as Node3D
				bb.name = "Billboard_Midtown"
				bb.position = Vector3(8.5, SIDEWALK_H, 4.0)
				bb.rotation.y = -0.35
				bb.set("ad_variant", 1)
				center_block_root.add_child(bb)
				prop_count += 1

				# Hero Sidewalk Café Tables right outside the Loft Room with all 3 target classes!
				var hero_cafe_positions: Array[Vector3] = [
					Vector3(-4.8, SIDEWALK_H, 10.1),
					Vector3(4.2, SIDEWALK_H, 10.1),
					Vector3(7.4, SIDEWALK_H, 10.1),
				]
				var hero_pairs: Array = [
					["bottle", "cup"],
					["cup", "cell phone"],
					["cell phone", "bottle"],
				]
				for ci in range(hero_cafe_positions.size()):
					var cafe: Node3D = PREFAB_CAFE.instantiate() as Node3D
					cafe.name = "HeroCafeTable_%d" % (ci + 1)
					cafe.position = hero_cafe_positions[ci]
					props_root.add_child(cafe)
					prop_count += 1
					cafe_counter += 1
					street_target_count += _populate_cafe_targets(
						targets_root, cafe, hero_pairs[ci], rng, cafe_counter
					)
			elif gx == 1 and gz == 0:
				# CENTRAL PARK MINI-PLAZA (east of center block)
				var lawn := MeshInstance3D.new()
				lawn.name = "CentralParkLawn"
				var lm := BoxMesh.new()
				lm.size = Vector3(18.6, 0.06, 18.6)
				lawn.mesh = lm
				lawn.position = Vector3(0.0, SIDEWALK_H + 0.03, 0.0)
				lawn.material_override = mat_grass
				block_node.add_child(lawn)

				# Park trees, benches & picnic café tables
				var park_tree_positions: Array[Vector3] = [
					Vector3(-6.2, SIDEWALK_H + 0.05, -6.2),
					Vector3(6.2, SIDEWALK_H + 0.05, -6.2),
					Vector3(-6.2, SIDEWALK_H + 0.05, 6.2),
					Vector3(6.2, SIDEWALK_H + 0.05, 6.2),
					Vector3(0.0, SIDEWALK_H + 0.05, -2.5),
				]
				for ti in range(park_tree_positions.size()):
					var tr: Node3D = PREFAB_TREE.instantiate() as Node3D
					tr.name = "ParkTree_%d" % ti
					tr.position = park_tree_positions[ti]
					block_node.add_child(tr)
					prop_count += 1

				var park_benches: Array = [
					[Vector3(-3.2, SIDEWALK_H + 0.05, 3.0), 0.0],
					[Vector3(3.2, SIDEWALK_H + 0.05, 3.0), 0.0],
					[Vector3(-3.2, SIDEWALK_H + 0.05, -3.5), PI],
					[Vector3(3.2, SIDEWALK_H + 0.05, -3.5), PI],
				]
				for bi in range(park_benches.size()):
					var bp: Array = park_benches[bi]
					var bench: Node3D = PREFAB_BENCH.instantiate() as Node3D
					bench.name = "ParkBench_%d" % bi
					bench.position = bp[0]
					bench.rotation.y = bp[1]
					block_node.add_child(bench)
					prop_count += 1

				var park_cafes: Array[Vector3] = [
					Vector3(cx - 4.5, SIDEWALK_H, cz + 10.0),
					Vector3(cx + 0.0, SIDEWALK_H + 0.05, cz + 5.8),
					Vector3(cx + 4.5, SIDEWALK_H, cz + 10.0),
				]
				for pci in range(park_cafes.size()):
					var pcafe: Node3D = PREFAB_CAFE.instantiate() as Node3D
					pcafe.name = "ParkCafeTable_%d" % pci
					pcafe.position = park_cafes[pci]
					props_root.add_child(pcafe)
					prop_count += 1
					cafe_counter += 1
					street_target_count += _populate_cafe_targets(
						targets_root, pcafe, [], rng, cafe_counter
					)
			else:
				# Standard Manhattan City Block (varied real building prefabs)
				building_count += _populate_city_block_buildings(block_node, gx, gz, rng)

				# Add occasional sidewalk café tables & billboards on inner blocks
				if abs(gx) <= 1 and abs(gz) <= 1:
					var scafe: Node3D = PREFAB_CAFE.instantiate() as Node3D
					scafe.name = "SidewalkCafe_%d_%d" % [gx + half_g, gz + half_g]
					scafe.position = Vector3(cx + rng.randf_range(-4.0, 4.0), SIDEWALK_H, cz + 10.2)
					props_root.add_child(scafe)
					prop_count += 1
					cafe_counter += 1
					street_target_count += _populate_cafe_targets(
						targets_root, scafe, [], rng, cafe_counter
					)
					if rng.randf() < 0.55:
						var sbb: Node3D = PREFAB_BILLBOARD.instantiate() as Node3D
						sbb.name = "Billboard_%d_%d" % [gx + half_g, gz + half_g]
						sbb.position = Vector3(cx - 7.0, SIDEWALK_H, cz + 9.5)
						sbb.rotation.y = 0.0
						sbb.set("ad_variant", (gx + gz) & 1)
						props_root.add_child(sbb)
						prop_count += 1

			# Street corner props (lamps, traffic lights, hydrants, trees)
			prop_count += _populate_block_street_furniture(block_node, gx, gz, rng)

	# 4. Distant Manhattan Skyline Ring (for rich urban horizon in FPS & Drone modes)
	var skyline_root := Node3D.new()
	skyline_root.name = "SkylineRing"
	root.add_child(skyline_root)
	var ring_idx: int = half_g + 1
	for sx in range(-ring_idx, ring_idx + 1):
		for sz in range(-ring_idx, ring_idx + 1):
			if abs(sx) <= half_g and abs(sz) <= half_g:
				continue
			if (sx + sz) % 2 != 0 and abs(sx) != ring_idx:
				continue
			var b_scene: PackedScene = PREFAB_SKYSCRAPER if rng.randf() < 0.58 else PREFAB_ARTDECO
			var tower: Node3D = b_scene.instantiate() as Node3D
			tower.name = "Skyline_%d_%d" % [sx + ring_idx, sz + ring_idx]
			tower.position = Vector3(float(sx) * STRIDE, 0.0, float(sz) * STRIDE)
			var h_scale: float = rng.randf_range(0.85, 1.55)
			tower.scale = Vector3(1.15, h_scale, 1.15)
			tower.rotation.y = float(rng.randi() % 4) * PI * 0.5
			skyline_root.add_child(tower)
			building_count += 1

	# 5. Cruising Yellow NYC Taxis along Manhattan avenues & streets
	var taxis_root := Node3D.new()
	taxis_root.name = "Taxis"
	root.add_child(taxis_root)
	var taxi_count: int = _spawn_cruising_taxis(taxis_root, grid_size, half_g, rng)

	# 6. Articulated Walking Pedestrians (22-32 NPCs on sidewalks & crosswalks, ~80% carrying targets)
	var peds_root := Node3D.new()
	peds_root.name = "Pedestrians"
	root.add_child(peds_root)
	var ped_count: int = _spawn_walking_pedestrians(peds_root, grid_size, half_g, rng)

	# 7. Clean 640x360 SubViewport (strictly 3D world, zero HUD/menu overlays)
	var clean_vp := SubViewport.new()
	clean_vp.name = "CleanFeedViewport"
	clean_vp.size = Vector2i(640, 360)
	clean_vp.render_target_update_mode = SubViewport.UPDATE_ALWAYS
	clean_vp.own_world_3d = false
	root.add_child(clean_vp)

	var clean_cam := Camera3D.new()
	clean_cam.name = "CleanCamera"
	clean_cam.current = true
	clean_cam.cull_mask = 1
	clean_cam.fov = 55.0
	clean_cam.near = 0.05
	clean_cam.far = 280.0
	clean_vp.add_child(clean_cam)

	# 8. HUD & In-Game Pause Menu CanvasLayer (Main Viewport only)
	var hud_layer := CanvasLayer.new()
	hud_layer.name = "HUDLayer"
	root.add_child(hud_layer)

	var hud := Control.new()
	hud.name = "MainHUD"
	hud.set_anchors_preset(Control.PRESET_FULL_RECT)
	hud.mouse_filter = Control.MOUSE_FILTER_IGNORE
	hud.set_script(HUD_SCRIPT)
	hud.set("transparent_backdrop", true)
	hud.set("space_fires_in_fps", false)
	hud.set("pause_menu_enabled", true)
	hud_layer.add_child(hud)

	var pause_menu: Control = PAUSE_MENU_SCENE.instantiate() as Control
	pause_menu.name = "PauseMenu"
	hud_layer.add_child(pause_menu)

	# 9. Shared FPS/Drone Player Controller (starts inside NYC Loft Room)
	var player := CharacterBody3D.new()
	player.name = "Player"
	player.position = Vector3(-1.55, 0.18, 5.35)
	player.set_script(PLAYER_SCRIPT)
	player.set("world_bound_xz", maxf(65.0, float(half_g + 1) * STRIDE))
	root.add_child(player)

	var p_col := CollisionShape3D.new()
	p_col.name = "CollisionShape3D"
	var p_cap := CapsuleShape3D.new()
	p_cap.radius = 0.34
	p_cap.height = 1.75
	p_col.shape = p_cap
	p_col.position = Vector3(0.0, 0.875, 0.0)
	player.add_child(p_col)

	var pivot := Node3D.new()
	pivot.name = "CameraPivot"
	pivot.position = Vector3(0.0, 1.68, 0.0)
	player.add_child(pivot)

	var main_cam := Camera3D.new()
	main_cam.name = "MainCamera"
	main_cam.current = true
	main_cam.fov = 55.0
	main_cam.near = 0.05
	main_cam.far = 280.0
	pivot.add_child(main_cam)

	# 10. Clean Viewport TCP :5007 Live Stream Bridge
	var stream_node := Node.new()
	stream_node.name = "LiveStreamBridge"
	stream_node.set_script(STREAM_SCRIPT)
	stream_node.set("scene_label", "NYC %dx%d (SEED %d)" % [grid_size, grid_size, seed_val])
	root.add_child(stream_node)

	# 11. Destructible Target Shatter & 3.0-Second Random Respawn Manager
	var respawn_mgr := Node.new()
	respawn_mgr.name = "TargetRespawnManager"
	respawn_mgr.set_script(RESPAWN_MANAGER_SCRIPT)
	respawn_mgr.set("scene_kind", "nyc")
	respawn_mgr.set("world_targets_container_path", NodePath("../StreetTargets"))
	respawn_mgr.set("default_target_scale_min", 1.12)
	respawn_mgr.set("default_target_scale_max", 1.24)
	respawn_mgr.set("min_player_respawn_dist", 1.15)
	root.add_child(respawn_mgr)

	return {
		"root": root,
		"stats": {
			"seed": seed_val,
			"grid_size": grid_size,
			"buildings": building_count,
			"props": prop_count,
			"street_targets": street_target_count,
			"taxis": taxi_count,
			"pedestrians": ped_count,
		},
	}


static func _build_environment(root: Node3D) -> void:
	var env_node := WorldEnvironment.new()
	env_node.name = "WorldEnvironment"
	var env := Environment.new()
	var sky := Sky.new()
	var sky_mat := ProceduralSkyMaterial.new()
	sky_mat.sky_top_color = Color(0.24, 0.48, 0.82)
	sky_mat.sky_horizon_color = Color(0.72, 0.82, 0.92)
	sky_mat.ground_horizon_color = Color(0.46, 0.50, 0.56)
	sky_mat.ground_bottom_color = Color(0.18, 0.20, 0.24)
	sky.sky_material = sky_mat
	env.background_mode = Environment.BG_SKY
	env.sky = sky
	env.ambient_light_source = Environment.AMBIENT_SOURCE_COLOR
	env.ambient_light_color = Color(0.62, 0.68, 0.78)
	env.ambient_light_energy = 0.48
	env.tonemap_mode = Environment.TONE_MAPPER_ACES
	env.fog_enabled = true
	env.fog_light_color = Color(0.72, 0.80, 0.90)
	env.fog_density = 0.0022
	env_node.environment = env
	root.add_child(env_node)

	var sun := DirectionalLight3D.new()
	sun.name = "SunLight"
	sun.rotation_degrees = Vector3(-48.0, -35.0, 0.0)
	sun.light_color = Color(1.0, 0.96, 0.88)
	sun.light_energy = 1.25
	sun.shadow_enabled = true
	root.add_child(sun)


static func _build_road_network(roads_root: Node3D, grid_size: int, half_g: int, total_span: float) -> void:
	# Base asphalt ground + collision across entire city & skyline
	var ground_size: float = total_span + STRIDE * 2.4
	var ground_body := StaticBody3D.new()
	ground_body.name = "AsphaltGround"
	roads_root.add_child(ground_body)

	var ground_mi := MeshInstance3D.new()
	ground_mi.name = "BaseAsphaltMesh"
	var gm := BoxMesh.new()
	gm.size = Vector3(ground_size, 0.2, ground_size)
	ground_mi.mesh = gm
	ground_mi.position = Vector3(0.0, -0.1, 0.0)
	var base_mat := StandardMaterial3D.new()
	base_mat.albedo_color = Color(0.18, 0.19, 0.21)
	base_mat.roughness = 0.92
	ground_mi.material_override = base_mat
	ground_body.add_child(ground_mi)

	var ground_col := CollisionShape3D.new()
	ground_col.name = "BaseAsphaltCol"
	var gs := BoxShape3D.new()
	gs.size = Vector3(ground_size, 0.2, ground_size)
	ground_col.shape = gs
	ground_col.position = Vector3(0.0, -0.1, 0.0)
	ground_body.add_child(ground_col)

	var road_mat_ns := StandardMaterial3D.new()
	road_mat_ns.albedo_texture = TEX_ROAD
	road_mat_ns.roughness = 0.88
	road_mat_ns.uv1_scale = Vector3(1.0, float(grid_size) * 2.2, 1.0)

	var road_mat_ew := StandardMaterial3D.new()
	road_mat_ew.albedo_texture = TEX_ROAD
	road_mat_ew.roughness = 0.88
	road_mat_ew.uv1_scale = Vector3(1.0, float(grid_size) * 2.2, 1.0)

	var xwalk_mat := StandardMaterial3D.new()
	xwalk_mat.albedo_texture = TEX_CROSSWALK
	xwalk_mat.roughness = 0.85

	# North-South Avenues between block columns
	for i in range(-half_g, half_g + 2):
		var road_x: float = (float(i) - 0.5) * STRIDE
		var strip := MeshInstance3D.new()
		strip.name = "Avenue_NS_%d" % (i + half_g)
		var pm := PlaneMesh.new()
		pm.size = Vector2(ROAD_WIDTH, total_span)
		strip.mesh = pm
		strip.position = Vector3(road_x, 0.012, 0.0)
		strip.material_override = road_mat_ns
		roads_root.add_child(strip)

	# East-West Streets between block rows
	for j in range(-half_g, half_g + 2):
		var road_z: float = (float(j) - 0.5) * STRIDE
		var strip := MeshInstance3D.new()
		strip.name = "Street_EW_%d" % (j + half_g)
		var pm := PlaneMesh.new()
		pm.size = Vector2(ROAD_WIDTH, total_span)
		strip.mesh = pm
		strip.position = Vector3(0.0, 0.016, road_z)
		strip.rotation.y = PI * 0.5
		strip.material_override = road_mat_ew
		roads_root.add_child(strip)

	# Crisp white zebra crosswalk strips at inner intersections
	var xw_idx: int = 0
	for ix in range(-half_g, half_g + 2):
		var rx: float = (float(ix) - 0.5) * STRIDE
		for iz in range(-half_g, half_g + 2):
			var rz: float = (float(iz) - 0.5) * STRIDE
			if absf(rx) > float(half_g + 1) * STRIDE or absf(rz) > float(half_g + 1) * STRIDE:
				continue
			for offset_z in [-5.8, 5.8]:
				var xw := MeshInstance3D.new()
				xw.name = "Crosswalk_%d" % xw_idx
				xw_idx += 1
				var qm := PlaneMesh.new()
				qm.size = Vector2(ROAD_WIDTH - 0.6, 2.4)
				xw.mesh = qm
				xw.position = Vector3(rx, 0.022, rz + offset_z)
				xw.material_override = xwalk_mat
				roads_root.add_child(xw)


static func _make_sidewalk_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = TEX_SIDEWALK
	mat.roughness = 0.90
	mat.uv1_scale = Vector3(6.0, 6.0, 1.0)
	return mat


static func _make_grass_material() -> StandardMaterial3D:
	var mat := StandardMaterial3D.new()
	mat.albedo_color = Color(0.22, 0.48, 0.20)
	mat.roughness = 0.94
	return mat


static func _add_sidewalk_slab(block_node: Node3D, mat_sidewalk: StandardMaterial3D, mat_ramp: StandardMaterial3D) -> void:
	var body := StaticBody3D.new()
	body.name = "SidewalkBody"
	block_node.add_child(body)

	var mi := MeshInstance3D.new()
	mi.name = "SidewalkMesh"
	var bm := BoxMesh.new()
	bm.size = Vector3(BLOCK_SIZE, SIDEWALK_H, BLOCK_SIZE)
	mi.mesh = bm
	mi.position = Vector3(0.0, SIDEWALK_H * 0.5, 0.0)
	mi.material_override = mat_sidewalk
	body.add_child(mi)

	var col := CollisionShape3D.new()
	col.name = "SidewalkCol"
	var bs := BoxShape3D.new()
	bs.size = Vector3(BLOCK_SIZE, SIDEWALK_H, BLOCK_SIZE)
	col.shape = bs
	col.position = Vector3(0.0, SIDEWALK_H * 0.5, 0.0)
	body.add_child(col)

	# Low walkable apron bevels around sidewalk perimeter so FPS player glides effortlessly onto curbs
	var apron_col := CollisionShape3D.new()
	apron_col.name = "CurbStepCol"
	var ab := BoxShape3D.new()
	ab.size = Vector3(BLOCK_SIZE + 0.6, SIDEWALK_H * 0.45, BLOCK_SIZE + 0.6)
	apron_col.shape = ab
	apron_col.position = Vector3(0.0, SIDEWALK_H * 0.225, 0.0)
	body.add_child(apron_col)

	var _unused := mat_ramp  # keeps signature clean if curb ramp visual added later


static func _populate_city_block_buildings(block_node: Node3D, gx: int, gz: int, rng: RandomNumberGenerator) -> int:
	var count: int = 0
	var archetype: int = rng.randi() % 4
	if abs(gx) >= 2 or abs(gz) >= 2:
		archetype = rng.randi() % 2  # taller towers on outer Manhattan ring

	if archetype == 0:
		# Single Midtown Glass Skyscraper
		var sky: Node3D = PREFAB_SKYSCRAPER.instantiate() as Node3D
		sky.name = "Skyscraper"
		sky.position = Vector3(0.0, SIDEWALK_H, 0.0)
		sky.scale = Vector3(1.0, rng.randf_range(0.75, 1.25), 1.0)
		sky.rotation.y = float(rng.randi() % 4) * PI * 0.5
		block_node.add_child(sky)
		count += 1
	elif archetype == 1:
		# Iconic Art Deco Setback Tower
		var deco: Node3D = PREFAB_ARTDECO.instantiate() as Node3D
		deco.name = "ArtDecoTower"
		deco.position = Vector3(0.0, SIDEWALK_H, 0.0)
		deco.scale = Vector3(1.0, rng.randf_range(0.85, 1.20), 1.0)
		deco.rotation.y = float(rng.randi() % 4) * PI * 0.5
		block_node.add_child(deco)
		count += 1
	elif archetype == 2:
		# Twin NYC Brownstone Rowhouses + Brick Walkup
		var bs_positions: Array[Vector3] = [Vector3(-4.6, SIDEWALK_H, 2.2), Vector3(4.6, SIDEWALK_H, 2.2)]
		for bi in range(bs_positions.size()):
			var bs: Node3D = PREFAB_BROWNSTONE.instantiate() as Node3D
			bs.name = "Brownstone_%d" % bi
			bs.position = bs_positions[bi]
			bs.scale = Vector3(0.84, rng.randf_range(0.92, 1.12), 0.84)
			block_node.add_child(bs)
			count += 1
		var wu: Node3D = PREFAB_WALKUP.instantiate() as Node3D
		wu.name = "BrickWalkup_Rear"
		wu.position = Vector3(0.0, SIDEWALK_H, -4.8)
		wu.scale = Vector3(1.15, 1.0, 0.68)
		wu.rotation.y = PI
		block_node.add_child(wu)
		count += 1
	else:
		# Lower Manhattan Brick Walkup + Subway corner or plaza
		var wu1: Node3D = PREFAB_WALKUP.instantiate() as Node3D
		wu1.name = "BrickWalkup_A"
		wu1.position = Vector3(-3.2, SIDEWALK_H, -2.0)
		wu1.scale = Vector3(0.95, rng.randf_range(0.90, 1.18), 1.15)
		block_node.add_child(wu1)
		count += 1
		var bs2: Node3D = PREFAB_BROWNSTONE.instantiate() as Node3D
		bs2.name = "Brownstone_B"
		bs2.position = Vector3(5.2, SIDEWALK_H, -1.6)
		bs2.scale = Vector3(0.74, 0.95, 1.05)
		bs2.rotation.y = PI * 0.5
		block_node.add_child(bs2)
		count += 1
	return count


static func _populate_block_street_furniture(block_node: Node3D, gx: int, gz: int, rng: RandomNumberGenerator) -> int:
	var count: int = 0
	# Corner street lamps (SE and NW corners)
	var lamp_a: Node3D = PREFAB_LAMP.instantiate() as Node3D
	lamp_a.name = "StreetLamp_SE"
	lamp_a.position = Vector3(10.8, SIDEWALK_H, 10.8)
	lamp_a.rotation.y = 0.0
	block_node.add_child(lamp_a)
	count += 1

	var lamp_b: Node3D = PREFAB_LAMP.instantiate() as Node3D
	lamp_b.name = "StreetLamp_NW"
	lamp_b.position = Vector3(-10.8, SIDEWALK_H, -10.8)
	lamp_b.rotation.y = PI
	block_node.add_child(lamp_b)
	count += 1

	# Traffic light on SW corner of inner blocks
	if abs(gx) <= 1 and abs(gz) <= 1:
		var tl: Node3D = PREFAB_TRAFFIC.instantiate() as Node3D
		tl.name = "TrafficLight_SW"
		tl.position = Vector3(-10.6, SIDEWALK_H, 10.6)
		tl.rotation.y = PI * 0.5
		block_node.add_child(tl)
		count += 1

	# Fire hydrant near sidewalk edge
	if (gx + gz) % 2 == 0:
		var hyd: Node3D = PREFAB_HYDRANT.instantiate() as Node3D
		hyd.name = "FireHydrant"
		hyd.position = Vector3(10.6, SIDEWALK_H, 7.6)
		block_node.add_child(hyd)
		count += 1

	# Street tree on sidewalk (avoid blocking Loft doorway on center block!)
	if not (gx == 0 and gz == 0) and not (gx == 1 and gz == 0):
		var tree: Node3D = PREFAB_TREE.instantiate() as Node3D
		tree.name = "SidewalkTree"
		tree.position = Vector3(-10.2, SIDEWALK_H, -2.0 + rng.randf_range(-2.5, 2.5))
		block_node.add_child(tree)
		count += 1

	return count


static func _populate_cafe_targets(
	targets_root: Node3D,
	cafe: Node3D,
	forced_classes: Array,
	rng: RandomNumberGenerator,
	cafe_id: int
) -> int:
	var count: int = 0
	var all_classes: Array[String] = ["bottle", "cup", "cell phone"]
	var spawn_offsets: Array[Vector3] = [
		Vector3(-0.15, 0.76, 0.04),
		Vector3(0.16, 0.76, -0.05),
	]
	for idx in range(spawn_offsets.size()):
		var cls_name: String = ""
		if idx < forced_classes.size():
			cls_name = String(forced_classes[idx])
		else:
			cls_name = all_classes[(cafe_id + idx + rng.randi()) % all_classes.size()]

		var scene: PackedScene = _target_scene_for_class(cls_name)
		if scene == null:
			continue
		var inst: Node3D = scene.instantiate() as Node3D
		inst.name = "CafeTarget_%d_%d" % [cafe_id, idx]
		inst.position = cafe.position + spawn_offsets[idx]
		inst.rotation.y = rng.randf_range(-0.5, 0.5)
		if cls_name == "cell phone":
			inst.rotation.x = -0.18
		inst.set("color_variant", (cafe_id + idx) % 3)
		var sc: float = 1.18
		inst.scale = Vector3(sc, sc, sc)
		targets_root.add_child(inst)
		count += 1
	return count


static func _target_scene_for_class(cls_name: String) -> PackedScene:
	match cls_name:
		"bottle":
			return PREFAB_BOTTLE
		"cup":
			return PREFAB_CUP
		"cell phone":
			return PREFAB_PHONE
	return null


static func _spawn_cruising_taxis(taxis_root: Node3D, grid_size: int, half_g: int, rng: RandomNumberGenerator) -> int:
	var max_coord: float = (float(half_g) + 0.5) * STRIDE
	# Closed rectangular avenue loops (offset ±2.4m into right-hand lane!)
	var loops: Array[PackedVector3Array] = [
		PackedVector3Array([
			Vector3(-14.6, 0.02, 14.6),
			Vector3(19.4, 0.02, 14.6),
			Vector3(19.4, 0.02, -14.6),
			Vector3(-14.6, 0.02, -14.6),
		]),
		PackedVector3Array([
			Vector3(14.6, 0.02, 19.4),
			Vector3(-19.4, 0.02, 19.4),
			Vector3(-19.4, 0.02, -19.4),
			Vector3(14.6, 0.02, -19.4),
		]),
		PackedVector3Array([
			Vector3(-max_coord + 2.4, 0.02, max_coord - 2.4),
			Vector3(max_coord - 2.4, 0.02, max_coord - 2.4),
			Vector3(max_coord - 2.4, 0.02, -max_coord + 2.4),
			Vector3(-max_coord + 2.4, 0.02, -max_coord + 2.4),
		]),
	]

	var total_taxis: int = 8 if grid_size <= 3 else (10 if grid_size == 5 else 12)
	for ti in range(total_taxis):
		var loop: PackedVector3Array = loops[ti % loops.size()]
		var seg: int = ti % loop.size()
		var p0: Vector3 = loop[seg]
		var p1: Vector3 = loop[(seg + 1) % loop.size()]
		var frac: float = rng.randf_range(0.12, 0.85)

		# Rotate waypoints so taxi starts moving cleanly toward p1
		var rotated := PackedVector3Array()
		for k in range(loop.size()):
			rotated.append(loop[(seg + k) % loop.size()])

		var taxi: Node3D = PREFAB_TAXI.instantiate() as Node3D
		taxi.name = "NYCTaxi_%02d" % (ti + 1)
		taxi.position = p0.lerp(p1, frac)
		var dir: Vector3 = (p1 - p0).normalized()
		taxi.rotation.y = atan2(dir.x, dir.z)
		taxi.set("waypoints", rotated)
		taxi.set("cruise_speed", rng.randf_range(6.2, 8.8))
		taxis_root.add_child(taxi)
	return total_taxis


static func _spawn_walking_pedestrians(peds_root: Node3D, grid_size: int, half_g: int, rng: RandomNumberGenerator) -> int:
	var target_count: int = 22 if grid_size <= 3 else (28 if grid_size == 5 else 32)
	var jacket_palette: Array[Color] = [
		Color(0.18, 0.30, 0.48),
		Color(0.52, 0.20, 0.18),
		Color(0.18, 0.38, 0.26),
		Color(0.32, 0.28, 0.24),
		Color(0.62, 0.48, 0.22),
		Color(0.24, 0.24, 0.30),
		Color(0.46, 0.24, 0.42),
	]
	var pants_palette: Array[Color] = [
		Color(0.14, 0.16, 0.22),
		Color(0.22, 0.20, 0.18),
		Color(0.18, 0.26, 0.38),
		Color(0.12, 0.12, 0.14),
	]
	var classes: Array[String] = ["bottle", "cup", "cell phone"]

	# Build sidewalk perimeter + crosswalk patrol loops around center & nearby blocks.
	var routes: Array[PackedVector3Array] = [
		# Route 0: Hero south sidewalk right outside NYCLoftRoom & CentralPark (crossing avenue!)
		PackedVector3Array([
			Vector3(-9.5, SIDEWALK_H, 11.1),
			Vector3(9.5, SIDEWALK_H, 11.1),
			Vector3(24.5, SIDEWALK_H, 11.1),
			Vector3(43.0, SIDEWALK_H, 11.1),
			Vector3(43.0, SIDEWALK_H, 23.0),
			Vector3(24.5, SIDEWALK_H, 23.0),
			Vector3(9.5, SIDEWALK_H, 23.0),
			Vector3(-9.5, SIDEWALK_H, 23.0),
		]),
		# Route 1: Center block full sidewalk loop
		PackedVector3Array([
			Vector3(-11.1, SIDEWALK_H, 11.1),
			Vector3(11.1, SIDEWALK_H, 11.1),
			Vector3(11.1, SIDEWALK_H, -11.1),
			Vector3(-11.1, SIDEWALK_H, -11.1),
		]),
		# Route 2: Central Park block loop
		PackedVector3Array([
			Vector3(23.0, SIDEWALK_H, 11.1),
			Vector3(44.8, SIDEWALK_H, 11.1),
			Vector3(44.8, SIDEWALK_H, -11.1),
			Vector3(23.0, SIDEWALK_H, -11.1),
		]),
		# Route 3: South block loop across avenue from Loft
		PackedVector3Array([
			Vector3(-11.1, SIDEWALK_H, 23.0),
			Vector3(11.1, SIDEWALK_H, 23.0),
			Vector3(11.1, SIDEWALK_H, 44.8),
			Vector3(-11.1, SIDEWALK_H, 44.8),
		]),
		# Route 4: West block loop
		PackedVector3Array([
			Vector3(-44.8, SIDEWALK_H, 11.1),
			Vector3(-23.0, SIDEWALK_H, 11.1),
			Vector3(-23.0, SIDEWALK_H, -11.1),
			Vector3(-44.8, SIDEWALK_H, -11.1),
		]),
		# Route 5: North block loop
		PackedVector3Array([
			Vector3(-11.1, SIDEWALK_H, -23.0),
			Vector3(11.1, SIDEWALK_H, -23.0),
			Vector3(11.1, SIDEWALK_H, -44.8),
			Vector3(-11.1, SIDEWALK_H, -44.8),
		]),
	]

	for pi in range(target_count):
		var route_idx: int = 0 if pi < 6 else (pi % routes.size())
		var route: PackedVector3Array = routes[route_idx]
		var seg: int = pi % route.size()
		var p0: Vector3 = route[seg]
		var p1: Vector3 = route[(seg + 1) % route.size()]
		var t: float = rng.randf_range(0.10, 0.88)

		# Hero first 3 pedestrians start right outside Loft storefront on the south sidewalk!
		var spawn_pos: Vector3 = p0.lerp(p1, t)
		if pi == 0:
			spawn_pos = Vector3(-2.6, SIDEWALK_H, 11.1)
			seg = 0
		elif pi == 1:
			spawn_pos = Vector3(2.8, SIDEWALK_H, 11.1)
			seg = 0
		elif pi == 2:
			spawn_pos = Vector3(6.8, SIDEWALK_H, 11.1)
			seg = 0

		var rotated := PackedVector3Array()
		for k in range(route.size()):
			rotated.append(route[(seg + k) % route.size()])

		# ~80% hold a real target prefab (first 3 guaranteed bottle/cup/cell phone!), ~20% empty-handed
		var held_cls: String = ""
		if pi < 3:
			held_cls = classes[pi]
		elif (pi % 5) != 4:
			held_cls = classes[pi % 3]

		var ped: Node3D = PREFAB_PEDESTRIAN.instantiate() as Node3D
		ped.name = "Pedestrian_%02d" % (pi + 1)
		ped.position = spawn_pos
		var dir: Vector3 = (rotated[1] - spawn_pos)
		dir.y = 0.0
		if dir.length_squared() > 0.001:
			ped.rotation.y = atan2(dir.x, dir.z)
		ped.set("held_class", held_cls)
		ped.set("walk_speed", rng.randf_range(1.25, 1.75))
		ped.set("waypoints", rotated)
		ped.set("jacket_color", jacket_palette[pi % jacket_palette.size()])
		ped.set("pants_color", pants_palette[pi % pants_palette.size()])
		ped.set("phase_offset", rng.randf_range(0.0, TAU))
		ped.set("prop_variant", pi % 3)
		peds_root.add_child(ped)

	var _unused_half := half_g
	return target_count


static func _assign_owners_preserve_prefabs(node: Node, root: Node) -> void:
	for child in node.get_children():
		child.owner = root
		if child.scene_file_path.is_empty():
			_assign_owners_preserve_prefabs(child, root)

class_name ShatterVFX
extends Node3D
## Lightweight 3D shatter debris shards, glowing impact spark/ring, and spawn
## pop-in ring VFX strictly isolated on visual layer 2 (`VFX_RENDER_LAYER = 2`)
## so the clean 640x360 SubViewport camera (`cull_mask = 1`) NEVER sees debris
## or flashes in frames streamed to YOLO26 `best.pt`.

const VFX_RENDER_LAYER: int = 2
const GRAVITY: float = 14.5
const SPARK_DURATION: float = 0.18
const RESPAWN_RING_DURATION: float = 0.24

var _shards: Array[Dictionary] = []
var _elapsed: float = 0.0
var _max_lifetime: float = 0.88
var _floor_y: float = 0.0

var _spark_core: MeshInstance3D
var _spark_ring: MeshInstance3D
var _spark_core_mat: StandardMaterial3D
var _spark_ring_mat: StandardMaterial3D

var _respawn_only: bool = false
var _respawn_ring: MeshInstance3D
var _respawn_ring_mat: StandardMaterial3D


static func spawn_shatter(
	parent: Node,
	world_pos: Vector3,
	hit_dir: Vector3,
	target_class: String,
	color_variant: int = 0,
	floor_y: float = 0.0,
	scale_mult: float = 1.0
) -> Node3D:
	var vfx: Node3D = new()
	vfx.name = "ShatterVFX"
	vfx.call("_setup_shatter", world_pos, hit_dir, target_class, color_variant, floor_y, scale_mult)
	if parent != null:
		parent.add_child(vfx)
		vfx.global_position = world_pos
	return vfx


static func spawn_respawn_ring(parent: Node, world_pos: Vector3, scale_mult: float = 1.0) -> Node3D:
	var vfx: Node3D = new()
	vfx.name = "RespawnPopVFX"
	vfx.call("_setup_respawn_ring", scale_mult)
	if parent != null:
		parent.add_child(vfx)
		vfx.global_position = world_pos
	return vfx


func _setup_shatter(
	world_pos: Vector3,
	hit_dir: Vector3,
	target_class: String,
	color_variant: int,
	floor_y: float,
	scale_mult: float
) -> void:
	_respawn_only = false
	_floor_y = floor_y
	add_to_group("shatter_vfx")

	var rng := RandomNumberGenerator.new()
	rng.randomize()

	var palette: Array[Dictionary] = _palette_for_target(target_class, color_variant)
	var shard_count: int = rng.randi_range(8, 12)
	var base_dir: Vector3 = hit_dir.normalized() if hit_dir.length_squared() > 0.0001 else Vector3(0.0, 0.25, -1.0)
	var s_mult: float = clampf(scale_mult, 0.75, 2.0)

	_max_lifetime = 0.72
	for i in range(shard_count):
		var p_entry: Dictionary = palette[i % palette.size()]
		var shard := MeshInstance3D.new()
		shard.name = "Shard_%02d" % i
		shard.layers = VFX_RENDER_LAYER
		shard.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF

		if (i % 3) == 0:
			var pm := PrismMesh.new()
			pm.size = Vector3(
				rng.randf_range(0.022, 0.048) * s_mult,
				rng.randf_range(0.022, 0.052) * s_mult,
				rng.randf_range(0.008, 0.022) * s_mult
			)
			shard.mesh = pm
		else:
			var bm := BoxMesh.new()
			bm.size = Vector3(
				rng.randf_range(0.018, 0.048) * s_mult,
				rng.randf_range(0.016, 0.046) * s_mult,
				rng.randf_range(0.007, 0.020) * s_mult
			)
			shard.mesh = bm

		var mat := StandardMaterial3D.new()
		var col: Color = p_entry["color"]
		mat.albedo_color = col
		mat.roughness = float(p_entry.get("roughness", 0.35))
		mat.metallic = float(p_entry.get("metallic", 0.10))
		mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
		if bool(p_entry.get("emissive", false)):
			mat.emission_enabled = true
			mat.emission = Color(col.r, col.g, col.b)
			mat.emission_energy_multiplier = 1.2
		shard.material_override = mat

		# Distribute shards around impact center and burst outward + slightly along hit direction.
		var angle: float = (float(i) / float(shard_count)) * TAU + rng.randf_range(-0.35, 0.35)
		var radial := Vector3(cos(angle), 0.0, sin(angle))
		var local_offset := Vector3(
			rng.randf_range(-0.045, 0.045),
			rng.randf_range(-0.045, 0.065),
			rng.randf_range(-0.045, 0.045)
		) * s_mult
		shard.position = local_offset
		shard.rotation = Vector3(
			rng.randf_range(0.0, TAU),
			rng.randf_range(0.0, TAU),
			rng.randf_range(0.0, TAU)
		)
		add_child(shard)

		var vel: Vector3 = (
			radial * rng.randf_range(1.5, 3.8)
			+ base_dir * rng.randf_range(0.8, 2.4)
			+ Vector3(0.0, rng.randf_range(1.4, 3.6), 0.0)
		)
		var ang_vel := Vector3(
			rng.randf_range(-16.0, 16.0),
			rng.randf_range(-16.0, 16.0),
			rng.randf_range(-16.0, 16.0)
		)
		var life: float = rng.randf_range(0.72, 0.90)
		_max_lifetime = maxf(_max_lifetime, life)

		_shards.append({
			"node": shard,
			"mat": mat,
			"base_alpha": col.a,
			"vel": vel,
			"ang_vel": ang_vel,
			"life": life,
			"floor_local_y": _floor_y - world_pos.y + 0.012,
		})

	# Brief glowing impact spark core & expanding shock ring (0.18 s, Layer 2 only!)
	_spark_core = MeshInstance3D.new()
	_spark_core.name = "ImpactSparkCore"
	_spark_core.layers = VFX_RENDER_LAYER
	_spark_core.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var sp_mesh := SphereMesh.new()
	sp_mesh.radius = 0.055 * s_mult
	sp_mesh.height = 0.11 * s_mult
	sp_mesh.radial_segments = 10
	sp_mesh.rings = 6
	_spark_core.mesh = sp_mesh
	_spark_core_mat = StandardMaterial3D.new()
	_spark_core_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_spark_core_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_spark_core_mat.albedo_color = Color(1.0, 0.78, 0.24, 0.95)
	_spark_core_mat.emission_enabled = true
	_spark_core_mat.emission = Color(1.0, 0.56, 0.12)
	_spark_core_mat.emission_energy_multiplier = 3.8
	_spark_core.material_override = _spark_core_mat
	add_child(_spark_core)

	_spark_ring = MeshInstance3D.new()
	_spark_ring.name = "ImpactSparkRing"
	_spark_ring.layers = VFX_RENDER_LAYER
	_spark_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 0.065 * s_mult
	ring_mesh.outer_radius = 0.095 * s_mult
	ring_mesh.rings = 16
	ring_mesh.ring_segments = 8
	_spark_ring.mesh = ring_mesh
	_spark_ring_mat = StandardMaterial3D.new()
	_spark_ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_spark_ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_spark_ring_mat.albedo_color = Color(0.24, 0.94, 1.0, 0.92)
	_spark_ring_mat.emission_enabled = true
	_spark_ring_mat.emission = Color(0.24, 0.94, 1.0)
	_spark_ring_mat.emission_energy_multiplier = 3.2
	_spark_ring.material_override = _spark_ring_mat
	add_child(_spark_ring)


func _setup_respawn_ring(scale_mult: float) -> void:
	_respawn_only = true
	_max_lifetime = RESPAWN_RING_DURATION
	add_to_group("shatter_vfx")

	var s_mult: float = clampf(scale_mult, 0.8, 1.8)
	_respawn_ring = MeshInstance3D.new()
	_respawn_ring.name = "RespawnHoloRing"
	_respawn_ring.layers = VFX_RENDER_LAYER
	_respawn_ring.cast_shadow = GeometryInstance3D.SHADOW_CASTING_SETTING_OFF
	var ring_mesh := TorusMesh.new()
	ring_mesh.inner_radius = 0.075 * s_mult
	ring_mesh.outer_radius = 0.105 * s_mult
	ring_mesh.rings = 18
	ring_mesh.ring_segments = 8
	_respawn_ring.mesh = ring_mesh
	_respawn_ring_mat = StandardMaterial3D.new()
	_respawn_ring_mat.shading_mode = BaseMaterial3D.SHADING_MODE_UNSHADED
	_respawn_ring_mat.transparency = BaseMaterial3D.TRANSPARENCY_ALPHA
	_respawn_ring_mat.albedo_color = Color(0.20, 0.96, 0.72, 0.88)
	_respawn_ring_mat.emission_enabled = true
	_respawn_ring_mat.emission = Color(0.20, 0.96, 0.72)
	_respawn_ring_mat.emission_energy_multiplier = 2.8
	_respawn_ring.material_override = _respawn_ring_mat
	add_child(_respawn_ring)


func get_shard_nodes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = []
	for s in _shards:
		var mi: MeshInstance3D = s["node"] as MeshInstance3D
		if mi != null and is_instance_valid(mi):
			out.append(mi)
	return out


func get_all_vfx_meshes() -> Array[MeshInstance3D]:
	var out: Array[MeshInstance3D] = get_shard_nodes()
	if _spark_core != null and is_instance_valid(_spark_core):
		out.append(_spark_core)
	if _spark_ring != null and is_instance_valid(_spark_ring):
		out.append(_spark_ring)
	if _respawn_ring != null and is_instance_valid(_respawn_ring):
		out.append(_respawn_ring)
	return out


func _process(delta: float) -> void:
	step_vfx(delta)


func step_vfx(delta: float) -> void:
	var dt: float = maxf(0.0, delta)
	_elapsed += dt

	if _respawn_only:
		var t_r: float = clampf(_elapsed / RESPAWN_RING_DURATION, 0.0, 1.0)
		if _respawn_ring != null and _respawn_ring_mat != null:
			var sc_r: float = lerpf(0.35, 1.95, t_r)
			_respawn_ring.scale = Vector3(sc_r, 1.0, sc_r)
			_respawn_ring.position.y = t_r * 0.16
			var c_r: Color = _respawn_ring_mat.albedo_color
			c_r.a = (1.0 - t_r) * 0.88
			_respawn_ring_mat.albedo_color = c_r
		if _elapsed >= _max_lifetime:
			queue_free()
		return

	# Animate brief impact spark & ring (0.18 s)
	if _spark_core != null and _spark_ring != null:
		if _elapsed < SPARK_DURATION:
			var ts: float = _elapsed / SPARK_DURATION
			var core_sc: float = lerpf(1.35, 0.12, ts)
			_spark_core.scale = Vector3(core_sc, core_sc, core_sc)
			var cc: Color = _spark_core_mat.albedo_color
			cc.a = (1.0 - ts) * 0.95
			_spark_core_mat.albedo_color = cc

			var ring_sc: float = lerpf(0.45, 2.8, ts)
			_spark_ring.scale = Vector3(ring_sc, ring_sc, ring_sc)
			var rc: Color = _spark_ring_mat.albedo_color
			rc.a = (1.0 - ts) * 0.92
			_spark_ring_mat.albedo_color = rc
		else:
			_spark_core.visible = false
			_spark_ring.visible = false

	# Animate debris shards with gravity, spin, ground bounce, and tail fade-out.
	for i in range(_shards.size()):
		var entry: Dictionary = _shards[i]
		var mi: MeshInstance3D = entry["node"]
		if mi == null or not is_instance_valid(mi):
			continue
		var life: float = float(entry["life"])
		if _elapsed >= life:
			mi.visible = false
			continue

		var vel: Vector3 = entry["vel"]
		vel.y -= GRAVITY * dt
		var pos: Vector3 = mi.position + vel * dt
		var floor_ly: float = float(entry["floor_local_y"])
		if pos.y < floor_ly:
			pos.y = floor_ly
			if vel.y < 0.0:
				vel.y = -vel.y * 0.36
				vel.x *= 0.64
				vel.z *= 0.64
				entry["ang_vel"] = (entry["ang_vel"] as Vector3) * 0.65
		mi.position = pos
		entry["vel"] = vel

		var ang: Vector3 = entry["ang_vel"]
		mi.rotation += ang * dt

		var rem: float = life - _elapsed
		if rem < 0.25:
			var fade: float = clampf(rem / 0.25, 0.0, 1.0)
			var mat: StandardMaterial3D = entry["mat"]
			var c: Color = mat.albedo_color
			c.a = float(entry["base_alpha"]) * fade
			mat.albedo_color = c
			var sc_f: float = lerpf(0.30, 1.0, fade)
			mi.scale = Vector3(sc_f, sc_f, sc_f)

	if _elapsed >= _max_lifetime:
		queue_free()


func _palette_for_target(target_class: String, color_variant: int) -> Array[Dictionary]:
	match target_class:
		"bottle":
			if color_variant == 1:
				return [
					{"color": Color(0.20, 0.64, 0.30, 0.86), "roughness": 0.14, "metallic": 0.05},
					{"color": Color(0.92, 0.86, 0.72, 0.95), "roughness": 0.55, "metallic": 0.0},
					{"color": Color(0.45, 0.84, 0.54, 0.78), "roughness": 0.12, "metallic": 0.08},
				]
			elif color_variant == 2:
				return [
					{"color": Color(0.18, 0.36, 0.56, 0.96), "roughness": 0.26, "metallic": 0.55},
					{"color": Color(0.76, 0.80, 0.86, 0.95), "roughness": 0.22, "metallic": 0.65},
					{"color": Color(0.15, 0.17, 0.20, 0.95), "roughness": 0.35, "metallic": 0.30},
				]
			return [
				{"color": Color(0.58, 0.86, 0.98, 0.74), "roughness": 0.10, "metallic": 0.08},
				{"color": Color(0.14, 0.50, 0.94, 0.94), "roughness": 0.32, "metallic": 0.05},
				{"color": Color(0.84, 0.94, 1.00, 0.78), "roughness": 0.12, "metallic": 0.05},
			]
		"cup":
			if color_variant == 1:
				return [
					{"color": Color(0.18, 0.52, 0.74, 0.98), "roughness": 0.28, "metallic": 0.04},
					{"color": Color(0.88, 0.92, 0.95, 0.96), "roughness": 0.35, "metallic": 0.0},
					{"color": Color(0.22, 0.14, 0.08, 0.92), "roughness": 0.30, "metallic": 0.0},
				]
			elif color_variant == 2:
				return [
					{"color": Color(0.92, 0.88, 0.80, 0.98), "roughness": 0.32, "metallic": 0.0},
					{"color": Color(0.76, 0.68, 0.56, 0.95), "roughness": 0.45, "metallic": 0.0},
					{"color": Color(0.18, 0.12, 0.08, 0.92), "roughness": 0.30, "metallic": 0.0},
				]
			return [
				{"color": Color(0.86, 0.30, 0.22, 0.98), "roughness": 0.28, "metallic": 0.04},
				{"color": Color(0.94, 0.88, 0.82, 0.96), "roughness": 0.36, "metallic": 0.0},
				{"color": Color(0.20, 0.12, 0.08, 0.92), "roughness": 0.32, "metallic": 0.0},
			]
		"cell phone":
			var screen_cols: Array[Color] = [
				Color(0.24, 0.62, 0.96, 0.92),
				Color(0.22, 0.78, 0.58, 0.92),
				Color(0.74, 0.44, 0.90, 0.92),
			]
			var sc: Color = screen_cols[clampi(color_variant, 0, screen_cols.size() - 1)]
			return [
				{"color": Color(0.10, 0.12, 0.16, 0.98), "roughness": 0.22, "metallic": 0.72},
				{"color": sc, "roughness": 0.10, "metallic": 0.20, "emissive": true},
				{"color": Color(0.32, 0.36, 0.44, 0.96), "roughness": 0.25, "metallic": 0.78},
			]
		"drone":
			return [
				{"color": Color(0.14, 0.16, 0.20, 0.98), "roughness": 0.40, "metallic": 0.30},
				{"color": Color(0.98, 0.76, 0.08, 0.98), "roughness": 0.32, "metallic": 0.08},
				{"color": Color(0.96, 0.44, 0.08, 0.96), "roughness": 0.28, "metallic": 0.15, "emissive": true},
				{"color": Color(0.62, 0.68, 0.74, 0.96), "roughness": 0.25, "metallic": 0.80},
			]
		"missile":
			return [
				{"color": Color(0.84, 0.86, 0.88, 0.98), "roughness": 0.38, "metallic": 0.30},
				{"color": Color(0.88, 0.20, 0.12, 0.98), "roughness": 0.34, "metallic": 0.18},
				{"color": Color(0.22, 0.25, 0.29, 0.98), "roughness": 0.42, "metallic": 0.55},
				{"color": Color(1.00, 0.64, 0.12, 0.95), "roughness": 0.20, "metallic": 0.10, "emissive": true},
			]
		_:
			return [
				{"color": Color(0.85, 0.88, 0.92, 0.95), "roughness": 0.35, "metallic": 0.1},
			]

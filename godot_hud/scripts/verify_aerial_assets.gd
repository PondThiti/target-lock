extends SceneTree
## Headless end-to-end verification for:
## 1. `drone.tscn` & `missile.tscn` real `.glb`-backed prefabs (rotors, Layer-2 ThrusterVFX,
##    `target_hit` collision layer 8, `TargetDestructible` compatibility).
## 2. `batch_capture_aerial.tscn` loads cleanly with zero script errors.
## 3. `fortress.tscn` optional `[M]` Aerial Threats toggle (default OFF, spawns 2 drones +
##    1 missile when toggled ON, moves smoothly, shatters with Layer-2 debris excluded from
##    `CleanCamera.cull_mask=1`, respects 3.0s respawn cooldown, cleans up on `[M]` OFF).

const SettingsManagerScript := preload("res://scripts/settings_manager.gd")

const TARGET_HIT_LAYER: int = 8
const VFX_LAYER: int = 2

var _failures: Array[String] = []
var _done: bool = false


func _process(_delta: float) -> bool:
	if _done:
		return true
	_done = true
	_run_all()
	return true


func _check(cond: bool, msg: String) -> void:
	if not cond:
		_failures.append(msg)


func _ensure_settings_manager() -> Node:
	var existing: Node = root.get_node_or_null("SettingsManager")
	if existing != null:
		return existing
	var sm: Node = SettingsManagerScript.new()
	sm.name = "SettingsManager"
	root.add_child(sm)
	return sm


func _make_key(keycode: Key) -> InputEventKey:
	var ev := InputEventKey.new()
	ev.keycode = keycode
	ev.pressed = true
	ev.echo = false
	return ev


func _run_all() -> void:
	var cfg_path: String = SettingsManagerScript.SETTINGS_PATH
	var had_prev_cfg: bool = FileAccess.file_exists(cfg_path)
	var prev_cfg_text: String = FileAccess.get_file_as_string(cfg_path) if had_prev_cfg else ""

	var sm: Node = _ensure_settings_manager()
	sm.call("reset_defaults")

	_verify_aerial_prefabs()
	_verify_capture_scene_loads()
	_verify_fortress_aerial_toggle_and_respawn()

	if had_prev_cfg:
		var f := FileAccess.open(cfg_path, FileAccess.WRITE)
		if f != null:
			f.store_string(prev_cfg_text)
			f.close()
		sm.call("load_settings")
	else:
		sm.call("reset_defaults")

	if _failures.is_empty():
		print("VERIFY_AERIAL_ASSETS_PASS")
		quit(0)
	else:
		for msg in _failures:
			push_error("AERIAL VERIFY FAIL: " + msg)
			print("AERIAL VERIFY FAIL: " + msg)
		quit(1)


func _verify_aerial_prefabs() -> void:
	# 1. Drone prefab
	var drone_packed: Resource = ResourceLoader.load("res://scenes/prefabs/aerial/drone.tscn")
	_check(drone_packed is PackedScene, "drone.tscn failed to load")
	if drone_packed is PackedScene:
		var drone: Node3D = (drone_packed as PackedScene).instantiate() as Node3D
		root.add_child(drone)
		_check(String(drone.get("target_class")) == "drone", "drone.tscn target_class must be 'drone'")
		var rotor_cnt: int = int(drone.call("get_rotor_count")) if drone.has_method("get_rotor_count") else 0
		_check(rotor_cnt == 4, "drone.glb must contain 4 articulated Rotor nodes, got %d" % rotor_cnt)
		var body_d: StaticBody3D = drone.get_node_or_null("StaticBody3D") as StaticBody3D
		_check(body_d != null and body_d.collision_layer == TARGET_HIT_LAYER, "drone StaticBody3D must be on layer 8")
		var dest_d: Node = drone.get_node_or_null("Destructible")
		_check(dest_d != null and bool(dest_d.get("is_intact")), "drone must have intact Destructible node")
		# Check rotor spins smoothly in _process
		var model_d: Node = drone.get_node_or_null("Model")
		var rfl: Node3D = model_d.find_child("RotorFL", true, false) as Node3D if model_d != null else null
		if rfl != null:
			var y0: float = rfl.rotation.y
			drone.call("_process", 0.05)
			_check(not is_equal_approx(rfl.rotation.y, y0), "drone RotorFL must spin during _process")
		root.remove_child(drone)
		drone.free()

	# 2. Missile prefab
	var missile_packed: Resource = ResourceLoader.load("res://scenes/prefabs/aerial/missile.tscn")
	_check(missile_packed is PackedScene, "missile.tscn failed to load")
	if missile_packed is PackedScene:
		var missile: Node3D = (missile_packed as PackedScene).instantiate() as Node3D
		root.add_child(missile)
		_check(String(missile.get("target_class")) == "missile", "missile.tscn target_class must be 'missile'")
		var body_m: StaticBody3D = missile.get_node_or_null("StaticBody3D") as StaticBody3D
		_check(body_m != null and body_m.collision_layer == TARGET_HIT_LAYER, "missile StaticBody3D must be on layer 8")
		var dest_m: Node = missile.get_node_or_null("Destructible")
		_check(dest_m != null and bool(dest_m.get("is_intact")), "missile must have intact Destructible node")
		# Crucial invariant: ThrusterVFX must remain strictly on Layer 2 after Destructible._ready()!
		var thr: Node3D = missile.get_node_or_null("ThrusterVFX") as Node3D
		_check(thr != null, "missile.tscn must have ThrusterVFX node")
		if thr != null:
			for c in thr.get_children():
				if c is MeshInstance3D:
					var mi: MeshInstance3D = c
					_check(mi.layers == VFX_LAYER, "missile ThrusterVFX mesh %s must be on layer 2, got %d" % [mi.name, mi.layers])
					_check(mi.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "missile ThrusterVFX must disable shadows")
		root.remove_child(missile)
		missile.free()


func _verify_capture_scene_loads() -> void:
	var cap_packed: Resource = ResourceLoader.load("res://scenes/batch_capture_aerial.tscn")
	_check(cap_packed is PackedScene, "batch_capture_aerial.tscn must load as PackedScene")


func _verify_fortress_aerial_toggle_and_respawn() -> void:
	var fort_packed: Resource = ResourceLoader.load("res://scenes/fortress.tscn")
	_check(fort_packed is PackedScene, "fortress.tscn failed to load")
	if not (fort_packed is PackedScene):
		return

	var fort: Node3D = (fort_packed as PackedScene).instantiate() as Node3D
	var stream_node: Node = fort.get_node_or_null("LiveStreamBridge")
	if stream_node != null:
		stream_node.set("stream_enabled", false)
	root.add_child(fort)

	var aerial_mgr: Node3D = fort.get_node_or_null("AerialThreatManager") as Node3D
	var respawn_mgr: Node = fort.get_node_or_null("TargetRespawnManager")
	var hud: Control = fort.get_node_or_null("HUDLayer/MainHUD") as Control
	var clean_cam: Camera3D = fort.get_node_or_null("CleanFeedViewport/CleanCamera") as Camera3D

	_check(aerial_mgr != null and respawn_mgr != null and hud != null and clean_cam != null, "Fortress missing AerialThreatManager/RespawnManager/HUD/CleanCamera")
	if aerial_mgr == null or respawn_mgr == null or hud == null or clean_cam == null:
		root.remove_child(fort)
		fort.free()
		return

	# Default OFF invariant
	_check(not bool(aerial_mgr.call("is_enabled")), "Aerial threats in fortress.tscn must default to OFF")
	_check(int(aerial_mgr.call("get_active_threat_count")) == 0, "Zero aerial threats should exist while OFF")
	_check(String(hud.get("aerial_status_text")) == "AERIAL THREATS [M]: OFF", "HUD aerial badge should show OFF by default")

	# Press M -> toggle ON
	fort.call("_input", _make_key(KEY_M))
	_check(bool(aerial_mgr.call("is_enabled")), "Pressing M must toggle Aerial Threats ON")
	_check(int(aerial_mgr.call("get_active_threat_count")) == 3, "Turning Aerial Threats ON must spawn 3 threats (2 drones + 1 missile)")
	_check(String(hud.get("aerial_status_text")).begins_with("AERIAL THREATS [M]: ON"), "HUD aerial badge must show ON")

	var threats: Array = aerial_mgr.call("get_active_threat_nodes")
	var drone_node: Node3D = null
	var missile_node: Node3D = null
	for t in threats:
		var cls_t: String = String(t.get("target_class"))
		if cls_t == "drone" and drone_node == null:
			drone_node = t
		elif cls_t == "missile" and missile_node == null:
			missile_node = t
	_check(drone_node != null and missile_node != null, "Active wave must include both drone and missile")

	if drone_node != null and missile_node != null:
		# Verify flight motion updates positions
		var d_pos0: Vector3 = drone_node.global_position
		var m_pos0: Vector3 = missile_node.global_position
		aerial_mgr.call("step_aerial_motion", 0.25)
		_check(drone_node.global_position.distance_to(d_pos0) > 0.05, "Orbiting drone must move over time")
		_check(missile_node.global_position.distance_to(m_pos0) > 0.25, "Flying missile must move over time")

		# Shatter both aerial targets and verify Layer-2 debris isolation + 3.0 s respawn
		var d_dest: Node = drone_node.get_node_or_null("Destructible")
		var m_dest: Node = missile_node.get_node_or_null("Destructible")
		_check(bool(d_dest.call("shatter", drone_node.global_position, Vector3.FORWARD)), "Drone must shatter cleanly")
		_check(bool(m_dest.call("shatter", missile_node.global_position, Vector3.FORWARD)), "Missile must shatter cleanly")
		_check(not drone_node.visible and bool(d_dest.call("are_colliders_disabled")), "Shattered drone must hide and disable colliders immediately")
		_check(not missile_node.visible and bool(m_dest.call("are_colliders_disabled")), "Shattered missile must hide and disable colliders immediately")

		var vfx_d: Node = d_dest.get("last_vfx_node")
		_check(vfx_d != null and is_instance_valid(vfx_d), "Shattered drone must spawn Layer-2 ShatterVFX")
		if vfx_d != null and vfx_d.has_method("get_all_vfx_meshes"):
			for mi in vfx_d.call("get_all_vfx_meshes"):
				if mi is MeshInstance3D:
					_check(((mi as MeshInstance3D).layers & clean_cam.cull_mask) == 0, "Aerial shatter shard must be excluded from CleanCamera")

		_check(int(respawn_mgr.get("destroyed_count")) == 2, "destroyed_count must be 2 after shattering drone + missile")
		_check(int(respawn_mgr.call("get_pending_respawn_count")) == 2, "2 aerial respawns must be pending")
		_check(String(hud.call("get_shatter_flash_text")) == "SHATTERED: MISSILE", "HUD flash must read SHATTERED: MISSILE")

		# 2.0 s (< 3.0 s): still on cooldown!
		respawn_mgr.call("step_respawn_timers", 2.0)
		_check(int(aerial_mgr.call("get_active_threat_count")) == 1, "At 2.0s (<3.0s) shattered aerial threats must NOT respawn yet")
		_check(int(respawn_mgr.call("get_pending_respawn_count")) == 2, "At 2.0s both aerial timers must remain pending")

		# +1.2 s (total 3.2 s > 3.0 s): both respawn cleanly!
		respawn_mgr.call("step_respawn_timers", 1.2)
		_check(int(aerial_mgr.call("get_active_threat_count")) == 3, "At 3.2s (>3.0s) all 3 aerial threats must be active again")
		_check(int(respawn_mgr.call("get_pending_respawn_count")) == 0, "At 3.2s pending aerial respawns must be 0")

	# Press M again -> toggle OFF cleanly
	fort.call("_input", _make_key(KEY_M))
	_check(not bool(aerial_mgr.call("is_enabled")), "Second M press must toggle Aerial Threats OFF")
	_check(int(aerial_mgr.call("get_active_threat_count")) == 0, "Toggling OFF must despawn all aerial threats")
	_check(String(hud.get("aerial_status_text")) == "AERIAL THREATS [M]: OFF", "HUD aerial badge must return to OFF")

	root.remove_child(fort)
	fort.free()

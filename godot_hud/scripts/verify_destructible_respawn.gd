extends SceneTree
## Headless end-to-end verification for Destructible Shatter Targets +
## 3.0-Second Random Respawn across `fortress.tscn`, `nyc_city.tscn`,
## and `test_lab.tscn`.
##
## Verifies:
## 1. SettingsManager.target_respawn_delay defaults strictly to 3.0 s (clamped 1..10 s).
## 2. Fortress (`fortress.tscn`):
##    - CleanCamera.cull_mask == 1 and OpticalCamera.cull_mask == 1.
##    - World target + NPC-held target + moving rail target shatter cleanly:
##      * intact mesh hides immediately, colliders disable immediately
##      * 8..12 debris shards + impact spark/ring spawn strictly on Visual Layer 2
##        (`(layers & clean_cam.cull_mask) == 0`, `cast_shadow == OFF`)
##      * NPC stays alive, becomes empty-handed, keeps walking cleanly
##      * destroyed_count increments and HUD displays valid formatted strings
##        (`TARGETS SHATTERED: %d`, `RESPAWN IN: %.1fs (%d pending)`, `SHATTERED: %s`)
##    - Solid-wall Line-of-Sight guard: Aim-Assist NEVER breaks a target behind a solid wall.
##    - Strict 3.0 s cooldown: at 2.0 s (< 3.0 s), ZERO targets have respawned;
##      at 3.2 s (> 3.0 s), ALL targets respawn with valid class (`bottle`/`cup`/`cell phone`),
##      intact mesh, enabled `target_hit` collision (layer 8), unoccupied slots / empty NPC hands.
##    - `R` (randomize) cancels pending respawn timers cleanly.
## 3. NYC City (`nyc_city.tscn`) & Test Lab (`test_lab.tscn`):
##    - CleanCamera.cull_mask == 1, shatter + Layer-2 VFX + 2.0 s hold + 3.2 s random respawn
##      (including NYC walking pedestrian held-item shatter/respawn & Test Lab desk relocation).

const SettingsManagerScript := preload("res://scripts/settings_manager.gd")

const VALID_CLASSES: Array[String] = ["bottle", "cup", "cell phone"]
const VFX_LAYER: int = 2
const TARGET_HIT_LAYER: int = 8

var _failures: Array[String] = []
var _phase: int = 0
var _had_prev_cfg: bool = false
var _prev_cfg_text: String = ""
var _sm: Node = null
var _fort: Node3D = null
var _los_wall: StaticBody3D = null
var _behind_target: Node3D = null


func _physics_process(_delta: float) -> bool:
	if _phase == 0:
		_phase = 1
		_setup_and_prepare_fortress()
		return false
	if _phase == 1:
		_phase = 2
		# Wait one full physics tick so Bullet/GodotPhysics3D indexes all StaticBody3D colliders!
		return false
	if _phase == 2:
		_phase = 3
		_run_all()
		return true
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


func _verify_vfx_layer_isolation(vfx_node: Node, clean_cam: Camera3D, label: String) -> void:
	_check(vfx_node != null and is_instance_valid(vfx_node), "%s must spawn ShatterVFX node" % label)
	if vfx_node == null or not is_instance_valid(vfx_node):
		return
	var shards: Array = vfx_node.call("get_shard_nodes") if vfx_node.has_method("get_shard_nodes") else []
	_check(shards.size() >= 8 and shards.size() <= 12, "%s must spawn 8..12 shards, got %d" % [label, shards.size()])
	var all_meshes: Array = vfx_node.call("get_all_vfx_meshes") if vfx_node.has_method("get_all_vfx_meshes") else []
	_check(all_meshes.size() >= shards.size() + 2, "%s must include impact spark core & ring meshes" % label)
	for mi in all_meshes:
		if mi is MeshInstance3D:
			var m3: MeshInstance3D = mi
			_check(m3.layers == VFX_LAYER, "%s VFX mesh %s must be on layer %d, got %d" % [label, m3.name, VFX_LAYER, m3.layers])
			_check((m3.layers & clean_cam.cull_mask) == 0, "%s VFX mesh %s must be excluded from CleanCamera.cull_mask (%d)" % [label, m3.name, clean_cam.cull_mask])
			_check(m3.cast_shadow == GeometryInstance3D.SHADOW_CASTING_SETTING_OFF, "%s VFX mesh %s must disable shadow casting" % [label, m3.name])


func _verify_intact_target_collider(target_root: Node3D, label: String) -> void:
	_check(target_root != null and is_instance_valid(target_root), "%s target_root must be valid" % label)
	if target_root == null or not is_instance_valid(target_root):
		return
	_check(target_root.visible, "%s respawned target must be visible" % label)
	var dest: Node = target_root.get_node_or_null("Destructible")
	_check(dest != null and bool(dest.get("is_intact")), "%s respawned target must have intact Destructible" % label)
	var cls_name: String = String(target_root.get("target_class"))
	_check(VALID_CLASSES.has(cls_name), "%s respawned class '%s' must be valid" % [label, cls_name])
	var body: StaticBody3D = target_root.get_node_or_null("StaticBody3D") as StaticBody3D
	_check(body != null and body.collision_layer == TARGET_HIT_LAYER, "%s respawned StaticBody3D must have collision_layer==%d" % [label, TARGET_HIT_LAYER])
	if body != null:
		var col: CollisionShape3D = body.get_node_or_null("CollisionShape3D") as CollisionShape3D
		_check(col != null and not col.disabled, "%s respawned CollisionShape3D must be enabled" % label)


func _setup_and_prepare_fortress() -> void:
	var cfg_path: String = SettingsManagerScript.SETTINGS_PATH
	_had_prev_cfg = FileAccess.file_exists(cfg_path)
	_prev_cfg_text = FileAccess.get_file_as_string(cfg_path) if _had_prev_cfg else ""

	_sm = _ensure_settings_manager()
	_verify_respawn_setting(_sm)
	_sm.call("reset_defaults")

	var packed: Resource = ResourceLoader.load("res://scenes/fortress.tscn")
	_check(packed is PackedScene, "fortress.tscn failed to load")
	if not (packed is PackedScene):
		return

	_fort = (packed as PackedScene).instantiate() as Node3D
	var stream_node: Node = _fort.get_node_or_null("LiveStreamBridge")
	if stream_node != null:
		stream_node.set("stream_enabled", false)
	root.add_child(_fort)

	# Aim turret directly at HeroTarget_02_cup (y=1.78, z=5.95 from OpticalCamera y=2.58, z=9.92 -> pitch -11.4 deg).
	var turret: Node3D = _fort.get_node_or_null("AutoTurret") as Node3D
	if turret != null:
		turret.call("reset_aim", 0.0, -11.4)

	# Also place a test solid wall + hidden bottle behind it off to the right (+45 deg)
	# so the physics server indexes it by phase 2 for a genuine wall-blocking LOS test!
	var opt_cam: Camera3D = _fort.get_node_or_null("AutoTurret/YawPivot/PitchPivot/OpticalCamera") as Camera3D
	if opt_cam != null:
		var side_dir: Vector3 = Vector3(1.0, 0.0, -1.0).normalized()
		_los_wall = StaticBody3D.new()
		_los_wall.name = "TestSolidWall"
		_los_wall.collision_layer = 1
		var w_col := CollisionShape3D.new()
		var w_box := BoxShape3D.new()
		w_box.size = Vector3(3.5, 3.5, 0.5)
		w_col.shape = w_box
		_los_wall.add_child(w_col)
		_fort.add_child(_los_wall)
		_los_wall.global_position = opt_cam.global_position + side_dir * 2.2
		_los_wall.look_at(opt_cam.global_position, Vector3.UP)

		_behind_target = preload("res://scenes/prefabs/bottle.tscn").instantiate() as Node3D
		_behind_target.name = "BehindWallBottle"
		_fort.add_child(_behind_target)
		_behind_target.global_position = opt_cam.global_position + side_dir * 4.4 + Vector3(0.0, -0.12, 0.0)


func _run_all() -> void:
	_verify_fortress_destructible_and_respawn()
	_verify_nyc_destructible_and_respawn()
	_verify_test_lab_destructible_and_respawn()

	var cfg_path: String = SettingsManagerScript.SETTINGS_PATH
	if _had_prev_cfg:
		var f := FileAccess.open(cfg_path, FileAccess.WRITE)
		if f != null:
			f.store_string(_prev_cfg_text)
			f.close()
		_sm.call("load_settings")
	else:
		_sm.call("reset_defaults")

	if _failures.is_empty():
		print("VERIFY_DESTRUCTIBLE_RESPAWN_PASS")
		quit(0)
	else:
		for msg in _failures:
			push_error("DESTRUCTIBLE VERIFY FAIL: " + msg)
			print("DESTRUCTIBLE VERIFY FAIL: " + msg)
		quit(1)


func _verify_respawn_setting(sm: Node) -> void:
	sm.call("reset_defaults")
	_check(is_equal_approx(float(sm.get("target_respawn_delay")), 3.0),
		"SettingsManager.target_respawn_delay default must strictly be 3.0 s")
	sm.set("target_respawn_delay", 0.1)
	_check(is_equal_approx(float(sm.get("target_respawn_delay")), 1.0),
		"target_respawn_delay lower clamp must be 1.0 s")
	sm.set("target_respawn_delay", 45.0)
	_check(is_equal_approx(float(sm.get("target_respawn_delay")), 10.0),
		"target_respawn_delay upper clamp must be 10.0 s")
	sm.call("reset_defaults")


func _verify_fortress_destructible_and_respawn() -> void:
	if _fort == null:
		return
	var fort: Node3D = _fort

	var mgr: Node = fort.get_node_or_null("TargetRespawnManager")
	var hud: Control = fort.get_node_or_null("HUDLayer/MainHUD") as Control
	var clean_cam: Camera3D = fort.get_node_or_null("CleanFeedViewport/CleanCamera") as Camera3D
	var opt_cam: Camera3D = fort.get_node_or_null("AutoTurret/YawPivot/PitchPivot/OpticalCamera") as Camera3D
	var player: Node = fort.get_node_or_null("Player")
	var targets_root: Node = fort.get_node_or_null("RangeTargets")
	var peds_root: Node = fort.get_node_or_null("PatrolPersonnel")
	var rails_root: Node = fort.get_node_or_null("MovingRails")

	_check(mgr != null and hud != null and clean_cam != null and opt_cam != null, "Fortress missing TargetRespawnManager/HUD/Cameras")
	if mgr == null or hud == null or clean_cam == null or opt_cam == null:
		root.remove_child(fort)
		fort.free()
		return

	_check(clean_cam.cull_mask == 1, "Fortress CleanCamera.cull_mask must be 1")
	_check(opt_cam.cull_mask == 1, "Fortress OpticalCamera.cull_mask must be 1")
	_check(is_equal_approx(float(mgr.call("get_respawn_delay")), 3.0), "Fortress default respawn delay must be 3.0 s")
	_check(int(mgr.call("get_registered_slot_count")) >= 15, "Fortress must register >= 15 world spawn slots (including reserve slots)")
	_check(int(mgr.call("get_unoccupied_slot_count")) >= 4, "Fortress must start with >= 4 unoccupied reserve slots")

	# 1. Shatter a world target via Auto-Turret locked HIT -> HUD fire_attempted -> Aim-Assist/Raycast!
	var world_target: Node3D = targets_root.get_child(1) as Node3D  # HeroTarget_02_cup right in front of turret!
	var world_dest: Node = world_target.get_node_or_null("Destructible")
	_check(world_dest != null and bool(world_dest.get("is_intact")), "Fortress hero target must start intact")
	var orig_slot_id: int = int(world_dest.get("spawn_slot_id"))
	_check(orig_slot_id >= 0, "Fortress hero target must be bound to a valid spawn_slot_id")

	# Aim turret optical cam directly onto HeroTarget_02_cup & simulate a locked YOLO26 HIT packet.
	var turret: Node3D = fort.get_node_or_null("AutoTurret") as Node3D
	if turret != null:
		turret.call("reset_aim", 0.0, -11.4)
	var locked_pkt: String = JSON.stringify({
		"v": 1, "frame": 1, "ts": 0.1,
		"detections": [{"cls": String(world_target.get("target_class")), "conf": 0.91, "x": 0.5, "y": 0.5, "w": 0.16, "h": 0.20}]
	})
	for i in range(11):
		hud.call("inject_detection_packet", locked_pkt)
		hud.call("_process", 0.1)
	_check(bool(hud.call("is_locked")), "HUD must lock before firing shot")
	hud.call("request_fire")
	hud.call("_process", 0.05)

	_check(int(mgr.get("destroyed_count")) == 1, "Locked HIT on Fortress target must increment destroyed_count to 1, got %d" % int(mgr.get("destroyed_count")))
	_check(not bool(world_dest.get("is_intact")), "Shot world target must no longer be intact")
	_check(not world_target.visible, "Shot world target must immediately become invisible for YOLO26 clean feed")
	_check(bool(world_dest.call("are_colliders_disabled")), "Shot world target colliders must immediately disable")
	_verify_vfx_layer_isolation(world_dest.get("last_vfx_node"), clean_cam, "FortressWorldTarget")

	# Verify HUD shatter counter, respawn countdown badge, and 0.6s hit-confirm flash formatting!
	var counter_txt: String = String(hud.call("get_shattered_counter_text"))
	var badge_txt: String = String(hud.call("get_respawn_badge_text"))
	var flash_txt: String = String(hud.call("get_shatter_flash_text"))
	_check(counter_txt == "TARGETS SHATTERED: 1", "HUD counter expected 'TARGETS SHATTERED: 1', got '%s'" % counter_txt)
	_check(badge_txt.begins_with("RESPAWN IN:") and badge_txt.contains("1 pending"), "HUD respawn badge invalid: '%s'" % badge_txt)
	_check(flash_txt.begins_with("SHATTERED: "), "HUD shatter flash invalid: '%s'" % flash_txt)

	# 2. Pick a Fortress patrolling guard holding a target & shatter ONLY the held item!
	var armed_ped: Node3D = null
	for p in peds_root.get_children():
		if p.has_method("is_empty_handed") and not bool(p.call("is_empty_handed")):
			armed_ped = p as Node3D
			break
	_check(armed_ped != null, "Fortress must have at least one patrolling guard holding a target")
	var held_target: Node3D = armed_ped.call("get_held_target") as Node3D if armed_ped != null else null
	var held_dest: Node = held_target.get_node_or_null("Destructible") if held_target != null else null
	_check(held_dest != null and String(held_dest.get("owner_kind")) == "npc", "Guard held target must have owner_kind == 'npc'")

	if held_dest != null:
		_check(bool(held_dest.call("shatter", held_dest.call("get_world_center"), Vector3.FORWARD)), "NPC held target shatter must return true")
		_check(is_instance_valid(armed_ped) and armed_ped.is_inside_tree(), "Guard NPC must stay alive when held item shatters")
		_check(bool(armed_ped.call("is_empty_handed")), "Guard NPC must become empty-handed immediately after held item shatters")
		_check(not held_target.visible and bool(held_dest.call("are_colliders_disabled")), "Shattered NPC held item must hide & disable collider")
		_verify_vfx_layer_isolation(held_dest.get("last_vfx_node"), clean_cam, "FortressNPCHeldTarget")
		# Step NPC _process to confirm empty-handed walking + flinch runs cleanly with 0 errors.
		armed_ped.call("_process", 0.05)

	# 3. Shatter a moving rail target too!
	var rail_node: Node3D = rails_root.get_child(0) as Node3D
	var rail_target: Node3D = rail_node.call("get_current_target") as Node3D if rail_node != null else null
	var rail_dest: Node = rail_target.get_node_or_null("Destructible") if rail_target != null else null
	_check(rail_dest != null and String(rail_dest.get("owner_kind")) == "rail", "Moving rail target must have owner_kind == 'rail'")
	if rail_dest != null:
		_check(bool(rail_dest.call("shatter", rail_dest.call("get_world_center"), Vector3.FORWARD)), "Rail target shatter must return true")
		_check(bool(rail_node.call("is_target_empty")), "Moving rail must report empty while waiting respawn")

	_check(int(mgr.get("destroyed_count")) == 3, "destroyed_count must be 3 after world+NPC+rail shatter")
	_check(int(mgr.call("get_pending_respawn_count")) == 3, "3 independent respawn timers must be queued")

	# 4. Advance 2.0 s (< 3.0 s): STRICTLY verify NONE have respawned yet!
	var spawned_records: Array[Dictionary] = []
	mgr.connect("target_respawned", func(t: Node3D, cls_n: String, kind: String) -> void:
		spawned_records.append({"node": t, "cls": cls_n, "kind": kind})
	)

	mgr.call("step_respawn_timers", 1.0)
	mgr.call("step_respawn_timers", 1.0)
	_check(spawned_records.is_empty(), "NO target may respawn at 2.0 s (< 3.0 s cooldown), got %d" % spawned_records.size())
	_check(int(mgr.call("get_pending_respawn_count")) == 3, "All 3 targets must still be pending at 2.0 s")
	_check(is_equal_approx(float(mgr.call("get_next_respawn_remaining")), 1.0),
		"Remaining cooldown at 2.0 s must be ~1.0 s, got %.2f" % float(mgr.call("get_next_respawn_remaining")))

	# Advance HUD past 0.6s flash to confirm shatter flash clears cleanly & zero format errors.
	hud.call("_process", 0.7)
	_check(String(hud.call("get_shatter_flash_text")).is_empty(), "0.6 s shatter flash must expire after 0.7 s")

	# 5. Advance another 1.2 s (total 3.2 s > 3.0 s): ALL 3 must respawn cleanly!
	mgr.call("step_respawn_timers", 1.2)
	_check(spawned_records.size() == 3, "All 3 targets must respawn after 3.2 s total, got %d" % spawned_records.size())
	_check(int(mgr.call("get_pending_respawn_count")) == 0, "Pending respawn queue must be empty after 3.2 s")
	_check(String(hud.call("get_respawn_badge_text")).is_empty(), "HUD respawn badge must hide when 0 pending")

	var saw_world: bool = false
	var saw_npc: bool = false
	var saw_rail: bool = false
	for rec in spawned_records:
		var t_node: Node3D = rec["node"] as Node3D
		var kind: String = String(rec["kind"])
		_verify_intact_target_collider(t_node, "FortressRespawn_" + kind)
		if kind == "world":
			saw_world = true
			var d: Node = t_node.get_node_or_null("Destructible")
			_check(int(d.get("spawn_slot_id")) != orig_slot_id,
				"Respawned world target should prefer a different unoccupied slot when reserve slots exist")
		elif kind == "npc":
			saw_npc = true
		elif kind == "rail":
			saw_rail = true
			_check(not bool(rail_node.call("is_target_empty")), "Moving rail must hold respawned target after 3.2 s")
	_check(saw_world and saw_npc and saw_rail, "Fortress must respawn world, NPC-held, and rail targets cleanly")

	# 6. Verify solid wall Line-of-Sight check (target hidden behind solid wall must NOT break via Raycast OR Aim-Assist!)
	if turret != null and _behind_target != null and is_instance_valid(_behind_target):
		# Aim turret straight through TestSolidWall toward BehindWallBottle (-45 deg yaw, 0 deg pitch).
		turret.call("reset_aim", -45.0, 0.0)
		var blocked_hit: Variant = mgr.call(
			"resolve_and_shatter_shot",
			opt_cam,
			"bottle",
			{"cls": "bottle", "conf": 0.92, "x": 0.5, "y": 0.5, "w": 0.18, "h": 0.24},
			true
		)
		var behind_dest: Node = _behind_target.get_node_or_null("Destructible")
		_check(blocked_hit == null, "Shot through solid wall must NOT shatter BehindWallBottle")
		_check(behind_dest != null and bool(behind_dest.get("is_intact")), "BehindWallBottle behind solid wall must remain intact")
		_behind_target.free()
		_behind_target = null
	if _los_wall != null and is_instance_valid(_los_wall):
		_los_wall.free()
		_los_wall = null

	# 7. Verify `R` (randomize) cancels pending respawn timers cleanly!
	var any_target: Node3D = targets_root.get_child(0) as Node3D
	if any_target != null and any_target.has_method("shatter"):
		any_target.call("shatter", any_target.global_position, Vector3.FORWARD)
		_check(int(mgr.call("get_pending_respawn_count")) >= 1, "Precondition: pending respawn queued before pressing R")
		if player != null:
			player.call("_input", _make_key(KEY_R))
		_check(int(mgr.call("get_pending_respawn_count")) == 0, "Pressing R must clear pending respawn timers")

	# 8. Verify switching to FPS mode keeps CleanCamera.cull_mask == 1 (Layer 2 VFX always excluded!)
	if player != null:
		player.call("_input", _make_key(KEY_V))
		_check(clean_cam.cull_mask == 1, "Fortress CleanCamera.cull_mask must stay 1 in FPS mode too")

	root.remove_child(fort)
	fort.free()


func _verify_nyc_destructible_and_respawn() -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/nyc_city.tscn")
	_check(packed is PackedScene, "nyc_city.tscn failed to load")
	if not (packed is PackedScene):
		return

	var nyc: Node3D = (packed as PackedScene).instantiate() as Node3D
	var stream_node: Node = nyc.get_node_or_null("LiveStreamBridge")
	if stream_node != null:
		stream_node.set("stream_enabled", false)
	root.add_child(nyc)

	var mgr: Node = nyc.get_node_or_null("TargetRespawnManager")
	var clean_cam: Camera3D = nyc.get_node_or_null("CleanFeedViewport/CleanCamera") as Camera3D
	var peds_root: Node = nyc.get_node_or_null("Pedestrians")
	var loft_targets: Node = nyc.get_node_or_null("CenterBlock/NYCLoftRoom/DefaultTargets")

	_check(mgr != null and clean_cam != null and peds_root != null and loft_targets != null,
		"nyc_city.tscn missing TargetRespawnManager / CleanCamera / Pedestrians / Loft DefaultTargets")
	if mgr == null or clean_cam == null or peds_root == null or loft_targets == null:
		root.remove_child(nyc)
		nyc.free()
		return

	_check(clean_cam.cull_mask == 1, "NYC CleanCamera.cull_mask must be 1 to exclude Layer 2 shatter VFX")
	_check(int(mgr.call("get_registered_slot_count")) >= 15, "NYC must register Loft + Cafe spawn slots")

	# Shatter a Loft Room target AND a walking NYC pedestrian's held target!
	var loft_target: Node3D = loft_targets.get_child(0) as Node3D
	var loft_dest: Node = loft_target.get_node_or_null("Destructible")
	_check(loft_dest != null and bool(loft_dest.call("shatter", loft_dest.call("get_world_center"), Vector3.FORWARD)),
		"NYC Loft target must shatter cleanly")
	_verify_vfx_layer_isolation(loft_dest.get("last_vfx_node"), clean_cam, "NYCLoftTarget")

	var armed_ped: Node3D = null
	for p in peds_root.get_children():
		if p.has_method("is_empty_handed") and not bool(p.call("is_empty_handed")):
			armed_ped = p as Node3D
			break
	_check(armed_ped != null, "NYC must have armed walking pedestrians")
	if armed_ped != null:
		var held_t: Node3D = armed_ped.call("get_held_target") as Node3D
		var held_d: Node = held_t.get_node_or_null("Destructible") if held_t != null else null
		_check(held_d != null and bool(held_d.call("shatter", held_d.call("get_world_center"), Vector3.FORWARD)),
			"NYC pedestrian held target must shatter cleanly")
		_check(is_instance_valid(armed_ped) and bool(armed_ped.call("is_empty_handed")),
			"NYC pedestrian must remain alive & empty-handed after shatter")
		_verify_vfx_layer_isolation(held_d.get("last_vfx_node"), clean_cam, "NYCPedTarget")

	# 2.0 s check -> still pending
	mgr.call("step_respawn_timers", 2.0)
	_check(int(mgr.call("get_pending_respawn_count")) == 2, "NYC targets must stay on cooldown at 2.0 s")
	_check(int(mgr.get("respawned_count")) == 0, "NYC must have 0 respawns at 2.0 s")

	# 3.2 s total -> both respawn cleanly!
	mgr.call("step_respawn_timers", 1.2)
	_check(int(mgr.call("get_pending_respawn_count")) == 0, "NYC pending respawns must complete at 3.2 s")
	_check(int(mgr.get("respawned_count")) == 2, "NYC must respawn both shattered targets at 3.2 s")
	_verify_intact_target_collider(mgr.get("last_respawned_target") as Node3D, "NYCRespawnedTarget")

	root.remove_child(nyc)
	nyc.free()


func _verify_test_lab_destructible_and_respawn() -> void:
	var packed: Resource = ResourceLoader.load("res://scenes/test_lab.tscn")
	_check(packed is PackedScene, "test_lab.tscn failed to load")
	if not (packed is PackedScene):
		return

	var lab: Node3D = (packed as PackedScene).instantiate() as Node3D
	var stream_node: Node = lab.get_node_or_null("LiveStreamBridge")
	if stream_node != null:
		stream_node.set("stream_enabled", false)
	root.add_child(lab)

	var mgr: Node = lab.get_node_or_null("TargetRespawnManager")
	var clean_cam: Camera3D = lab.get_node_or_null("CleanFeedViewport/CleanCamera") as Camera3D
	var lab_targets: Node = lab.get_node_or_null("LabTargets")

	_check(mgr != null and clean_cam != null and lab_targets != null,
		"test_lab.tscn missing TargetRespawnManager / CleanCamera / LabTargets")
	if mgr == null or clean_cam == null or lab_targets == null:
		root.remove_child(lab)
		lab.free()
		return

	_check(clean_cam.cull_mask == 1, "TestLab CleanCamera.cull_mask must be 1")
	_check(int(mgr.call("get_registered_slot_count")) == 6, "TestLab must register 6 desk spawn slots")
	_check(lab_targets.get_child_count() == 3, "TestLab must spawn 3 destructible desk targets initially")
	_check(int(mgr.call("get_unoccupied_slot_count")) == 3, "TestLab must have 3 empty desk slots for relocation")

	var first_target: Node3D = lab_targets.get_child(0) as Node3D
	var dest: Node = first_target.get_node_or_null("Destructible")
	var orig_slot: int = int(dest.get("spawn_slot_id"))
	_check(bool(dest.call("shatter", dest.call("get_world_center"), Vector3.FORWARD)), "TestLab desk target must shatter")
	_verify_vfx_layer_isolation(dest.get("last_vfx_node"), clean_cam, "TestLabDeskTarget")

	mgr.call("step_respawn_timers", 2.0)
	_check(int(mgr.get("respawned_count")) == 0, "TestLab must NOT respawn before 3.0 s")

	mgr.call("step_respawn_timers", 1.2)
	_check(int(mgr.get("respawned_count")) == 1, "TestLab must respawn after 3.2 s")
	var respawned: Node3D = mgr.get("last_respawned_target") as Node3D
	_verify_intact_target_collider(respawned, "TestLabRespawnedTarget")
	if respawned != null:
		var rd: Node = respawned.get_node_or_null("Destructible")
		_check(int(rd.get("spawn_slot_id")) != orig_slot,
			"TestLab respawned target must relocate to a different unoccupied desk slot")

	root.remove_child(lab)
	lab.free()

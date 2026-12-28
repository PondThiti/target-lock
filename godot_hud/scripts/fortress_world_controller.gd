extends Node3D
## Runtime controller for the real asset-backed Fortress + Auto-Lock Turret scene (`fortress.tscn`).
##
## Features:
## - Starts seated in the Fortress Auto-Lock Turret (`TURRET AUTO` visual servoing via UDP 5005).
## - `T`: Toggle Auto-Lock Turret (`TURRET AUTO`) <-> Manual True Mouse-Look (`TURRET MANUAL`, 0 RMB).
## - `F`: Toggle Auto-Fire on 1.0s Lock (`ON`/`OFF`).
## - `C`: Cycle YOLO26 Target Class Filter (`ALL` / `BOTTLE` / `CUP` / `CELL PHONE`).
## - `V`: Cycle control views (`TURRET` -> `FPS` free-roam -> `DRONE` free-roam -> `TURRET`).
## - `1/2/3`: Instant presets (1: Turret Gunner Seat, 2: Courtyard FPS Walkaround, 3: Watchtower Drone).
## - `R`: Randomize target props on pedestals, crates, moving rails, and patrolling personnel.
## - `Esc`: Real Pause Menu + Live SettingsPanel.

const BOTTLE_SCENE := preload("res://scenes/prefabs/bottle.tscn")
const CUP_SCENE := preload("res://scenes/prefabs/cup.tscn")
const PHONE_SCENE := preload("res://scenes/prefabs/cell_phone.tscn")

@export var fortress_seed: int = 2026

@onready var auto_turret: Node3D = $AutoTurret
@onready var player: CharacterBody3D = $Player
@onready var hud: Control = $HUDLayer/MainHUD
@onready var pause_menu: Control = $HUDLayer/PauseMenu
@onready var aerial_manager: Node3D = get_node_or_null("AerialThreatManager") as Node3D

var _in_turret_seat: bool = true
var _randomize_counter: int = 0


func _ready() -> void:
	_enter_turret_seat()
	_refresh_aerial_status()


func _process(_delta: float) -> void:
	if auto_turret != null and player != null:
		var paused: bool = bool(player.call("is_paused")) if player.has_method("is_paused") else false
		var captured: bool = bool(player.call("is_mouse_captured")) if player.has_method("is_mouse_captured") else true
		if auto_turret.has_method("set_control_state"):
			auto_turret.call("set_control_state", paused, captured)
	_refresh_aerial_status()


func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var ke: InputEventKey = event
	if not ke.pressed or ke.echo:
		return
	if player != null and player.has_method("is_paused") and bool(player.call("is_paused")):
		return

	match ke.keycode:
		KEY_T:
			if not _in_turret_seat:
				_enter_turret_seat()
			elif auto_turret != null and auto_turret.has_method("toggle_auto_lock"):
				auto_turret.call("toggle_auto_lock")
				_refresh_mode_labels()
			var vp_t: Viewport = get_viewport()
			if vp_t != null:
				vp_t.set_input_as_handled()
		KEY_F:
			if auto_turret != null and auto_turret.has_method("toggle_auto_fire"):
				auto_turret.call("toggle_auto_fire")
			var vp_f: Viewport = get_viewport()
			if vp_f != null:
				vp_f.set_input_as_handled()
		KEY_C:
			if auto_turret != null and auto_turret.has_method("cycle_class_filter"):
				auto_turret.call("cycle_class_filter")
			var vp_c: Viewport = get_viewport()
			if vp_c != null:
				vp_c.set_input_as_handled()
		KEY_M:
			if aerial_manager != null and aerial_manager.has_method("toggle_enabled"):
				aerial_manager.call("toggle_enabled")
				_refresh_aerial_status()
			var vp_m: Viewport = get_viewport()
			if vp_m != null:
				vp_m.set_input_as_handled()


func _refresh_aerial_status() -> void:
	if hud == null or aerial_manager == null:
		return
	var enabled: bool = bool(aerial_manager.call("is_enabled")) if aerial_manager.has_method("is_enabled") else false
	if enabled:
		var active_cnt: int = int(aerial_manager.call("get_active_threat_count")) if aerial_manager.has_method("get_active_threat_count") else 0
		hud.set("aerial_status_text", "AERIAL THREATS [M]: ON (%d ACTIVE)" % active_cnt)
		hud.set("aerial_status_color", Color(1.0, 0.72, 0.16, 0.96))
	else:
		hud.set("aerial_status_text", "AERIAL THREATS [M]: OFF")
		hud.set("aerial_status_color", Color(0.55, 0.74, 0.84, 0.78))


func is_in_turret_seat() -> bool:
	return _in_turret_seat


func get_active_mode_label() -> String:
	if _in_turret_seat and auto_turret != null and auto_turret.has_method("get_mode_label"):
		return String(auto_turret.call("get_mode_label"))
	if player != null and player.has_method("is_drone_mode") and bool(player.call("is_drone_mode")):
		return "DRONE"
	return "FPS"


func _enter_turret_seat() -> void:
	_in_turret_seat = true
	if player != null and player.has_method("set_external_camera_override"):
		player.call("set_external_camera_override", true)
	if auto_turret != null and auto_turret.has_method("set_seated"):
		auto_turret.call("set_seated", true)
	_refresh_mode_labels()


func _exit_turret_seat(target_mode: int, pos: Vector3, yaw_rad: float, pitch_rad: float) -> void:
	_in_turret_seat = false
	if auto_turret != null and auto_turret.has_method("set_seated"):
		auto_turret.call("set_seated", false)
	if player != null:
		if player.has_method("set_external_camera_override"):
			player.call("set_external_camera_override", false)
		if player.has_method("teleport_to"):
			player.call("teleport_to", pos, yaw_rad, pitch_rad, target_mode)
	_refresh_mode_labels()


func _refresh_mode_labels() -> void:
	var mode_txt: String = get_active_mode_label()
	if pause_menu != null and pause_menu.has_method("update_mode_label"):
		pause_menu.call("update_mode_label", mode_txt)
	if hud != null:
		hud.set("camera_mode_label", mode_txt)
		hud.set("drone_mode_active", (not _in_turret_seat) and player != null and bool(player.call("is_drone_mode")))


func handle_mode_toggle(player_ref: Node) -> void:
	if _in_turret_seat:
		# Detach to FPS right behind the turret bastion so player can inspect turret + courtyard!
		_exit_turret_seat(0, Vector3(-3.6, 0.65, 11.8), -0.28, -0.10)
	elif player_ref != null and player_ref.has_method("is_drone_mode") and not bool(player_ref.call("is_drone_mode")):
		player_ref.call("toggle_camera_mode")  # FPS -> DRONE
		_refresh_mode_labels()
	else:
		# DRONE -> back into Turret Seat
		_enter_turret_seat()


func apply_teleport_preset(slot: int, _player_ref: Node) -> void:
	match slot:
		1:
			_enter_turret_seat()
		2:
			# Courtyard FPS walkaround inspecting turret + range targets
			_exit_turret_seat(0, Vector3(-4.2, 0.10, 8.6), -0.35, -0.08)
		3:
			# High Watchtower Drone Overlook across the entire Fortress compound
			_exit_turret_seat(1, Vector3(14.5, 11.5, 18.0), 0.52, -0.45)


func randomize_scene_props() -> void:
	_randomize_counter += 1
	var rng := RandomNumberGenerator.new()
	rng.seed = fortress_seed * 1009 + _randomize_counter * 173

	var respawn_mgr: Node = get_node_or_null("TargetRespawnManager")
	if respawn_mgr != null and respawn_mgr.has_method("clear_pending_respawns"):
		respawn_mgr.call("clear_pending_respawns")

	# 1. Randomize static range pedestals & crate targets (guarantee all 3 classes in near lane,
	# keeping reserve slots unoccupied so shattered targets relocate dynamically!).
	var targets_root: Node = get_node_or_null("RangeTargets")
	if targets_root != null:
		for c in targets_root.get_children():
			targets_root.remove_child(c)
			c.queue_free()

		var classes: Array[String] = ["bottle", "cup", "cell phone"]
		var idx: int = 0
		for marker in get_tree().get_nodes_in_group("fortress_target_spawns"):
			var m3d: Node3D = marker as Node3D
			if m3d == null or not is_ancestor_of(m3d):
				continue
			if m3d.name.begins_with("ReserveSpawn_"):
				continue
			var cls_name: String = classes[idx % 3] if idx < 6 else classes[rng.randi() % 3]
			idx += 1
			var inst: Node3D = _instantiate_target(cls_name, rng)
			if inst != null:
				targets_root.add_child(inst)
				inst.global_position = m3d.global_position
				inst.rotation.y = rng.randf_range(-0.35, 0.35)
				if cls_name == "cell phone":
					inst.rotation.x = -0.22

	# 2. Randomize moving rail targets
	for rail in get_tree().get_nodes_in_group("moving_target_rails"):
		if is_ancestor_of(rail) and rail.has_method("randomize_target"):
			rail.call("randomize_target", rng)

	# 3. Randomize patrolling personnel held items
	for ped in get_tree().get_nodes_in_group("nyc_pedestrians"):
		if is_ancestor_of(ped) and ped.has_method("randomize_held_target"):
			ped.call("randomize_held_target", rng)

	# 4. Re-randomize aerial threats if toggled ON
	if aerial_manager != null and aerial_manager.has_method("randomize_active_threats"):
		aerial_manager.call("randomize_active_threats")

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
	var sc: float = rng.randf_range(1.24, 1.38)
	inst.scale = Vector3(sc, sc, sc)
	return inst

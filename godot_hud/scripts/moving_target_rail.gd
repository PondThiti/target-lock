extends Node3D
## Motorized shooting-range rail sled moving a real target prefab
## (`bottle.tscn`, `cup.tscn`, or `cell_phone.tscn`) back and forth so
## YOLO26 + Auto-Lock Turret can demonstrate real-time moving target tracking.

const BOTTLE_SCENE := preload("res://scenes/prefabs/bottle.tscn")
const CUP_SCENE := preload("res://scenes/prefabs/cup.tscn")
const PHONE_SCENE := preload("res://scenes/prefabs/cell_phone.tscn")

@export var travel_half_span: float = 3.8
@export var move_speed: float = 0.95
@export var phase_offset: float = 0.0
@export var target_class: String = "bottle"
@export var color_variant: int = 0
@export var target_scale: float = 1.32

@onready var sled: Node3D = $Sled
@onready var target_mount: Marker3D = $Sled/TargetMount

var _time: float = 0.0
var _target_inst: Node3D


func _ready() -> void:
	add_to_group("moving_target_rails")
	_time = phase_offset
	_spawn_target(target_class, color_variant)
	_update_sled_position()


func _process(delta: float) -> void:
	if move_speed <= 0.0:
		return
	_time += delta * move_speed
	_update_sled_position()


func _update_sled_position() -> void:
	if sled == null:
		return
	sled.position.x = sin(_time) * travel_half_span


func randomize_target(rng: RandomNumberGenerator) -> void:
	var classes: Array[String] = ["bottle", "cup", "cell phone"]
	var new_cls: String = classes[rng.randi() % classes.size()]
	var new_var: int = rng.randi() % 3
	_spawn_target(new_cls, new_var)


func set_target_class(cls_name: String, variant_idx: int = 0) -> void:
	_spawn_target(cls_name, variant_idx)


func _spawn_target(cls_name: String, variant_idx: int) -> void:
	target_class = cls_name
	color_variant = variant_idx
	if _target_inst != null and is_instance_valid(_target_inst):
		_target_inst.queue_free()
		_target_inst = null

	if target_mount == null:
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
	inst.scale = Vector3(target_scale, target_scale, target_scale)
	if cls_name == "cell phone":
		# Slight upright stand tilt facing turret (+Z) for unmistakable smartphone silhouette.
		inst.rotation.x = -0.22
	target_mount.add_child(inst)
	_target_inst = inst

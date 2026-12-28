extends Node3D
## Cruising NYC yellow cab following a closed Manhattan road waypoint loop.

@export var cruise_speed: float = 7.2
@export var waypoints: PackedVector3Array = PackedVector3Array()

var _wp_index: int = 1


func _ready() -> void:
	add_to_group("nyc_taxis")
	if waypoints.size() >= 2:
		_wp_index = 1


func _process(delta: float) -> void:
	if waypoints.size() < 2 or cruise_speed <= 0.01:
		return
	var target: Vector3 = waypoints[_wp_index]
	var to_target: Vector3 = target - global_position
	to_target.y = 0.0
	var dist: float = to_target.length()
	if dist < 0.8:
		_wp_index = (_wp_index + 1) % waypoints.size()
		return
	var dir: Vector3 = to_target / dist
	global_position += dir * minf(cruise_speed * delta, dist)
	var desired_yaw: float = atan2(dir.x, dir.z)
	rotation.y = lerp_angle(rotation.y, desired_yaw, clampf(delta * 5.0, 0.0, 1.0))

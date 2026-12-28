extends Node3D
## Gentle continuous rotation for the Fortress perimeter radar dish.

@export var spin_speed_rad: float = 0.42


func _process(delta: float) -> void:
	var model: Node3D = get_node_or_null("Model") as Node3D
	if model != null:
		model.rotation.y += spin_speed_rad * delta
	else:
		rotation.y += spin_speed_rad * delta

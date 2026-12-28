extends Node3D
## Metadata & subtle visual variant controller for YOLO26 target prefabs
## (`bottle.tscn`, `cup.tscn`, `cell_phone.tscn`).

@export var target_class: String = "bottle"
@export_range(0, 2) var color_variant: int = 0
@export var propped_upright: bool = false


func _ready() -> void:
	add_to_group("target_props")
	set_meta("target_class", target_class)
	apply_variant(color_variant)


func get_destructible() -> Node:
	return get_node_or_null("Destructible")


func is_intact() -> bool:
	var d: Node = get_destructible()
	if d != null:
		return bool(d.get("is_intact"))
	return visible


func shatter(hit_position: Vector3 = Vector3.ZERO, hit_direction: Vector3 = Vector3.FORWARD) -> bool:
	var d: Node = get_destructible()
	if d != null and d.has_method("shatter"):
		return bool(d.call("shatter", hit_position, hit_direction))
	visible = false
	return true


func apply_variant(variant_idx: int) -> void:
	color_variant = clampi(variant_idx, 0, 2)
	var model_root: Node = get_node_or_null("Model")
	if model_root == null:
		return

	if target_class == "cup" and color_variant > 0:
		var palette: Array[Color] = [
			Color(0.86, 0.30, 0.22),
			Color(0.18, 0.52, 0.72),
			Color(0.90, 0.86, 0.78),
		]
		_tint_material_by_name(model_root, "CupCeramic", palette[color_variant])
	elif target_class == "bottle" and color_variant > 0:
		if color_variant == 1:
			_tint_material_by_name(model_root, "BottleBody", Color(0.20, 0.58, 0.28, 0.84))
			_tint_material_by_name(model_root, "BottleLabel", Color(0.92, 0.86, 0.72))
		elif color_variant == 2:
			_tint_material_by_name(model_root, "BottleBody", Color(0.18, 0.36, 0.54, 1.0))
			_tint_material_by_name(model_root, "BottleCap", Color(0.16, 0.17, 0.20))
	elif target_class == "cell phone" and color_variant > 0:
		var screen_palette: Array[Color] = [
			Color(0.24, 0.62, 0.92),
			Color(0.22, 0.74, 0.56),
			Color(0.72, 0.42, 0.86),
		]
		_tint_material_by_name(model_root, "PhoneScreen", screen_palette[color_variant], true)


func _tint_material_by_name(node: Node, mat_name: String, color: Color, also_emission: bool = false) -> void:
	if node is MeshInstance3D:
		var mi: MeshInstance3D = node
		var mesh: Mesh = mi.mesh
		if mesh != null:
			for s in range(mesh.get_surface_count()):
				var mat: Material = mi.get_active_material(s)
				if mat is StandardMaterial3D and mat.resource_name == mat_name:
					var dup: StandardMaterial3D = (mat as StandardMaterial3D).duplicate() as StandardMaterial3D
					dup.albedo_color = color
					if also_emission:
						dup.emission_enabled = true
						dup.emission = color * 0.85
					mi.set_surface_override_material(s, dup)
	for child in node.get_children():
		_tint_material_by_name(child, mat_name, color, also_emission)

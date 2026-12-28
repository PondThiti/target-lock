extends Node3D
## Applies Times Square billboard PNG texture (`nyc_billboard_1.png` or `nyc_billboard_2.png`).

const AD_TEX_1 := preload("res://assets/textures/nyc_billboard_1.png")
const AD_TEX_2 := preload("res://assets/textures/nyc_billboard_2.png")

@export_range(0, 1) var ad_variant: int = 0


func _ready() -> void:
	var panel_front: MeshInstance3D = get_node_or_null("SignFront") as MeshInstance3D
	var panel_back: MeshInstance3D = get_node_or_null("SignBack") as MeshInstance3D
	var tex: Texture2D = AD_TEX_1 if ad_variant == 0 else AD_TEX_2
	var mat := StandardMaterial3D.new()
	mat.albedo_texture = tex
	mat.emission_enabled = true
	mat.emission_texture = tex
	mat.emission_energy_multiplier = 0.55
	mat.roughness = 0.25
	if panel_front != null:
		panel_front.material_override = mat
	if panel_back != null:
		panel_back.material_override = mat

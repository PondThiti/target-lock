extends SceneTree
## Headless CLI baker to generate and save the real editable `res://scenes/nyc_city.tscn`.
## Run:
##   godot --headless --path godot_hud --script res://scripts/bake_nyc_city.gd -- --seed 42 --size 5

const CityGen := preload("res://scripts/city_generator.gd")


func _initialize() -> void:
	var seed_val: int = 42
	var grid_size: int = 5
	var out_path: String = CityGen.DEFAULT_OUTPUT_PATH

	var args: PackedStringArray = OS.get_cmdline_user_args()
	var i: int = 0
	while i < args.size():
		var flag: String = args[i]
		var next_val: String = args[i + 1] if (i + 1 < args.size()) else ""
		match flag:
			"--seed":
				if next_val.is_valid_int():
					seed_val = int(next_val)
					i += 1
			"--size":
				if next_val.is_valid_int():
					grid_size = int(next_val)
					i += 1
			"--out":
				if not next_val.is_empty():
					out_path = next_val
					i += 1
		i += 1

	var res: Dictionary = CityGen.generate_and_save_city(seed_val, grid_size, out_path)
	if bool(res.get("ok", false)):
		print("BAKE_NYC_PASS path=%s stats=%s" % [String(res["path"]), JSON.stringify(res["stats"])])
		quit(0)
	else:
		push_error("BAKE_NYC_FAIL: " + String(res.get("error", "unknown")))
		print("BAKE_NYC_FAIL: " + String(res.get("error", "unknown")))
		quit(1)

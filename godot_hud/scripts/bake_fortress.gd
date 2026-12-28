extends SceneTree
## Headless CLI baker to generate and save the real editable `res://scenes/fortress.tscn`.
## Run:
##   godot --headless --path godot_hud --script res://scripts/bake_fortress.gd -- --seed 2026

const FortressGen := preload("res://scripts/fortress_generator.gd")


func _initialize() -> void:
	var seed_val: int = 2026
	var out_path: String = FortressGen.DEFAULT_OUTPUT_PATH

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
			"--out":
				if not next_val.is_empty():
					out_path = next_val
					i += 1
		i += 1

	var res: Dictionary = FortressGen.generate_and_save_fortress(seed_val, out_path)
	if bool(res.get("ok", false)):
		print("BAKE_FORTRESS_PASS path=%s stats=%s" % [String(res["path"]), JSON.stringify(res["stats"])])
		quit(0)
	else:
		push_error("BAKE_FORTRESS_FAIL: " + String(res.get("error", "unknown")))
		print("BAKE_FORTRESS_FAIL: " + String(res.get("error", "unknown")))
		quit(1)

class_name CaptureLogic
extends RefCounted
## Pure GDScript utilities for clean dataset naming, path resolution, and
## deterministic multi-environment batch capture planning.
##
## Filenames follow `<env>_s<NN>_<####>.jpg` (ASCII-only, Windows/Label Studio
## safe), e.g. `envA_s01_0001.jpg`, compatible with `training/split.py`.

const CLASS_NAMES := ["bottle", "cup", "cell phone"]
const ENVIRONMENTS := ["envA", "envB", "envC"]
const DEFAULT_CAPTURE_WIDTH: int = 640
const DEFAULT_CAPTURE_HEIGHT: int = 360
const DEFAULT_EMPTY_RATIO: float = 0.08
const MIN_EMPTY_RATIO: float = 0.05
const MAX_EMPTY_RATIO: float = 0.10


static func format_filename(env_name: String, session_num: int, frame_num: int) -> String:
	var clean_env: String = sanitize_env_name(env_name)
	var safe_sess: int = maxi(1, session_num)
	var safe_frame: int = maxi(1, frame_num)
	return "%s_s%02d_%04d.jpg" % [clean_env, safe_sess, safe_frame]


static func sanitize_env_name(env_name: String) -> String:
	var out: String = ""
	for i in range(env_name.length()):
		var code: int = env_name.unicode_at(i)
		var is_digit: bool = code >= 48 and code <= 57
		var is_upper: bool = code >= 65 and code <= 90
		var is_lower: bool = code >= 97 and code <= 122
		if is_digit or is_upper or is_lower:
			out += env_name.substr(i, 1)
	if out.is_empty():
		return "envA"
	return out


static func is_valid_capture_filename(filename: String) -> bool:
	if filename.is_empty() or filename.contains(" ") or filename.contains("/") or filename.contains("\\"):
		return false
	for i in range(filename.length()):
		var code: int = filename.unicode_at(i)
		if code < 32 or code > 126:
			return false
	var regex := RegEx.new()
	if regex.compile("^[A-Za-z][A-Za-z0-9]*_s[0-9]{2,}_[0-9]{4,}\\.jpg$") != OK:
		return false
	return regex.search(filename) != null


static func extract_session_key(filename: String) -> String:
	var base: String = filename.get_file().get_basename()
	var parts: PackedStringArray = base.split("_")
	if parts.size() >= 3 and parts[1].begins_with("s"):
		return "%s_%s" % [parts[0], parts[1]]
	if parts.size() >= 2:
		return parts[0]
	return base


static func resolve_dataset_raw_dir(project_res_dir: String) -> String:
	var normalized: String = project_res_dir.replace("\\", "/")
	while normalized.ends_with("/") and normalized.length() > 1:
		normalized = normalized.substr(0, normalized.length() - 1)
	var repo_root: String = normalized.get_base_dir()
	return repo_root.path_join("dataset/raw")


static func scan_next_frame_index(dir_path: String, env_name: String, session_num: int) -> int:
	var dir: DirAccess = DirAccess.open(dir_path)
	if dir == null:
		return 1
	var prefix: String = "%s_s%02d_" % [sanitize_env_name(env_name), maxi(1, session_num)]
	var max_idx: int = 0
	dir.list_dir_begin()
	var fname: String = dir.get_next()
	while not fname.is_empty():
		if not dir.current_is_dir() and fname.begins_with(prefix) and fname.to_lower().ends_with(".jpg"):
			var stem: String = fname.get_basename()
			var num_part: String = stem.substr(prefix.length())
			if num_part.is_valid_int():
				max_idx = maxi(max_idx, int(num_part))
		fname = dir.get_next()
	dir.list_dir_end()
	return max_idx + 1


static func build_batch_plan(
	total_count: int = 300,
	seed: int = 42,
	sessions_per_env: int = 4,
	empty_ratio: float = DEFAULT_EMPTY_RATIO
) -> Array[Dictionary]:
	var count: int = maxi(1, total_count)
	var sess_per_env: int = maxi(1, sessions_per_env)
	var clamped_empty: float = clampf(empty_ratio, 0.0, 0.5)

	var total_sessions: int = ENVIRONMENTS.size() * sess_per_env
	var session_defs: Array[Dictionary] = []
	for e_idx in range(ENVIRONMENTS.size()):
		var env_name: String = ENVIRONMENTS[e_idx]
		for s_offset in range(sess_per_env):
			var s_num: int = s_offset + 1
			var s_seed: int = seed * 1009 + e_idx * 131 + s_num * 37
			session_defs.append({
				"env_name": env_name,
				"session_num": s_num,
				"session_seed": s_seed,
			})

	var target_empty: int = int(round(float(count) * clamped_empty))
	if clamped_empty > 0.0 and count >= 10:
		target_empty = maxi(1, target_empty)

	var rng := RandomNumberGenerator.new()
	rng.seed = seed

	# Distribute frames evenly across all sessions.
	var base_per_sess: int = floori(float(count) / float(total_sessions))
	var remainder: int = count - base_per_sess * total_sessions
	var sess_counts: Array[int] = []
	for i in range(total_sessions):
		sess_counts.append(base_per_sess + (1 if i < remainder else 0))

	# Choose which global indices are empty hard-negative frames, spread across sessions.
	var empty_flags: Array[bool] = []
	empty_flags.resize(count)
	empty_flags.fill(false)
	if target_empty > 0:
		var step_f: float = float(count) / float(target_empty)
		for k in range(target_empty):
			var idx: int = clampi(int(floor((float(k) + 0.5) * step_f)), 0, count - 1)
			empty_flags[idx] = true

	var distance_bands: Array[String] = ["near", "mid", "far"]
	var plan: Array[Dictionary] = []
	var global_idx: int = 0
	var non_empty_cursor: int = 0

	for s_idx in range(total_sessions):
		var sdef: Dictionary = session_defs[s_idx]
		var env_name: String = String(sdef["env_name"])
		var s_num: int = int(sdef["session_num"])
		var s_seed: int = int(sdef["session_seed"])
		var n_frames: int = sess_counts[s_idx]

		for f_idx in range(n_frames):
			var frame_num: int = f_idx + 1
			var is_empty: bool = empty_flags[global_idx]
			var classes: Array[String] = []
			var occlude_pair: bool = false

			if not is_empty:
				var primary_cls: String = CLASS_NAMES[non_empty_cursor % CLASS_NAMES.size()]
				var mode_roll: float = rng.randf()
				if mode_roll < 0.52:
					# Single-object clean shot.
					classes.append(primary_cls)
				elif mode_roll < 0.84:
					# Two-object shot (mix distinct classes or occasional duplicate).
					classes.append(primary_cls)
					var second_idx: int = (non_empty_cursor + 1 + (rng.randi() % 2)) % CLASS_NAMES.size()
					classes.append(CLASS_NAMES[second_idx])
					occlude_pair = rng.randf() < 0.45
				else:
					# Three-object cluttered shot (all 3 target classes).
					for c in CLASS_NAMES:
						classes.append(c)
					occlude_pair = rng.randf() < 0.55
				non_empty_cursor += 1

			var band: String = distance_bands[(global_idx + rng.randi() % 3) % distance_bands.size()]
			var frame_seed: int = seed * 7919 + s_idx * 997 + frame_num * 53 + 17

			plan.append({
				"env_name": env_name,
				"session_num": s_num,
				"session_seed": s_seed,
				"frame_num": frame_num,
				"filename": format_filename(env_name, s_num, frame_num),
				"frame_seed": frame_seed,
				"is_empty": is_empty,
				"classes": classes,
				"distance_band": band,
				"occlude_pair": occlude_pair,
			})
			global_idx += 1

	return plan

extends Node
## Interactive dataset capture & live TCP frame streamer from CleanViewport.
##
## Captures ONLY from `CleanViewport` (3D world camera, zero HUD overlays) and:
## - Saves raw `.jpg` frames directly into `<repo>/dataset/raw/` for manual
##   labeling in Label Studio (`F9` single shot, `F10` toggle 0.5s auto-capture).
## - Streams length-prefixed JPEG frames over local TCP (default 127.0.0.1:5007)
##   to `python -m bridge.main --source godot` (`F11` toggle).

const CaptureLogicScript := preload("res://scripts/capture_logic.gd")

@export var clean_viewport_path: NodePath = NodePath("../CleanViewportContainer/CleanViewport")
@export var world_scene_path: NodePath = NodePath("../CleanViewportContainer/CleanViewport/WorldScene")
@export var hud_path: NodePath = NodePath("../MainHUD")

@export var capture_jpg_quality: float = 0.90
@export var auto_capture_interval: float = 0.5

@export var stream_enabled: bool = true
@export var stream_host: String = "127.0.0.1"
@export var stream_port: int = 5007
@export var stream_fps: float = 15.0
@export var stream_jpg_quality: float = 0.80

var _clean_viewport: SubViewport
var _world: Node
var _hud: Node

var _env_index: int = 0
var _session_num: int = 1
var _next_frame_num: int = 1
var _saved_count: int = 0
var _output_dir: String = ""

var _auto_capture_active: bool = false
var _auto_capture_accum: float = 0.0
var _interactive_seed: int = 1001

var _tcp: StreamPeerTCP = StreamPeerTCP.new()
var _pending_tx: PackedByteArray = PackedByteArray()
var _stream_accum: float = 0.0
var _reconnect_accum: float = 1.0
var _stream_frames_sent: int = 0
var _last_saved_name: String = ""


func _ready() -> void:
	_parse_cli_args()
	_clean_viewport = get_node_or_null(clean_viewport_path) as SubViewport
	_world = get_node_or_null(world_scene_path)
	_hud = get_node_or_null(hud_path)

	if _clean_viewport != null:
		_clean_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS

	var proj_dir: String = ProjectSettings.globalize_path("res://")
	_output_dir = CaptureLogicScript.resolve_dataset_raw_dir(proj_dir)
	DirAccess.make_dir_recursive_absolute(_output_dir)

	var win: Window = get_window()
	if win != null:
		if not win.focus_entered.is_connected(_on_window_focus_entered):
			win.focus_entered.connect(_on_window_focus_entered)
		if not win.focus_exited.is_connected(_on_window_focus_exited):
			win.focus_exited.connect(_on_window_focus_exited)

	_apply_session_and_scan()
	_refresh_hud_banner()


func _parse_cli_args() -> void:
	var args: PackedStringArray = OS.get_cmdline_user_args()
	var i: int = 0
	while i < args.size():
		var flag: String = args[i]
		var next_val: String = args[i + 1] if (i + 1 < args.size()) else ""
		match flag:
			"--stream-host":
				if not next_val.is_empty():
					stream_host = next_val
					i += 1
			"--stream-port":
				if next_val.is_valid_int():
					stream_port = int(next_val)
					i += 1
			"--no-stream":
				stream_enabled = false
		i += 1


func _exit_tree() -> void:
	var win: Window = get_window()
	if win != null:
		if win.focus_entered.is_connected(_on_window_focus_entered):
			win.focus_entered.disconnect(_on_window_focus_entered)
		if win.focus_exited.is_connected(_on_window_focus_exited):
			win.focus_exited.disconnect(_on_window_focus_exited)
	if _tcp.get_status() != StreamPeerTCP.STATUS_NONE:
		_tcp.disconnect_from_host()


func _on_window_focus_entered() -> void:
	if _world != null and _world.has_method("handle_window_focus_changed"):
		_world.call("handle_window_focus_changed", true)


func _on_window_focus_exited() -> void:
	if _world != null and _world.has_method("handle_window_focus_changed"):
		_world.call("handle_window_focus_changed", false)


func _notification(what: int) -> void:
	if _world == null or not _world.has_method("handle_window_focus_changed"):
		return
	match what:
		NOTIFICATION_APPLICATION_FOCUS_IN, NOTIFICATION_WM_WINDOW_FOCUS_IN:
			_world.call("handle_window_focus_changed", true)
		NOTIFICATION_APPLICATION_FOCUS_OUT, NOTIFICATION_WM_WINDOW_FOCUS_OUT:
			_world.call("handle_window_focus_changed", false)


func _input(event: InputEvent) -> void:
	if _world != null and _world.has_method("handle_camera_input"):
		var forward_to_camera: bool = (event is InputEventMouseButton) or (event is InputEventMouseMotion)
		if not forward_to_camera and event is InputEventKey:
			var cam_ke: InputEventKey = event
			if cam_ke.pressed and not cam_ke.echo and (
				cam_ke.keycode == KEY_ESCAPE
				or cam_ke.keycode == KEY_TAB
				or cam_ke.keycode == KEY_V
				or cam_ke.keycode == KEY_R
			):
				forward_to_camera = true
		if forward_to_camera:
			var consumed: bool = bool(_world.call("handle_camera_input", event))
			if consumed:
				var vp: Viewport = get_viewport()
				if vp != null:
					vp.set_input_as_handled()
				_refresh_hud_banner()
				return

	if not (event is InputEventKey):
		return
	var ke: InputEventKey = event
	if not ke.pressed or ke.echo:
		return

	match ke.keycode:
		KEY_F6:
			_env_index = (_env_index + 1) % CaptureLogicScript.ENVIRONMENTS.size()
			_session_num = 1
			_apply_session_and_scan()
			_refresh_hud_banner()
		KEY_F7:
			_session_num += 1
			_apply_session_and_scan()
			_refresh_hud_banner()
		KEY_F8:
			_interactive_seed += 1
			if _world != null and _world.has_method("randomize_targets_interactive"):
				_world.call("randomize_targets_interactive", _interactive_seed, ke.shift_pressed)
			_refresh_hud_banner()
		KEY_F9:
			_capture_single_frame()
		KEY_F10:
			_auto_capture_active = not _auto_capture_active
			_auto_capture_accum = 0.0
			_refresh_hud_banner()
		KEY_F11:
			stream_enabled = not stream_enabled
			if not stream_enabled:
				_disconnect_stream()
			_refresh_hud_banner()


func _process(delta: float) -> void:
	if _auto_capture_active:
		_auto_capture_accum += delta
		if _auto_capture_accum >= auto_capture_interval:
			_auto_capture_accum -= auto_capture_interval
			_capture_single_frame()

	if stream_enabled:
		_step_stream(delta)

	_refresh_hud_banner()


func _current_env_name() -> String:
	return CaptureLogicScript.ENVIRONMENTS[_env_index]


func _apply_session_and_scan() -> void:
	var env_name: String = _current_env_name()
	_next_frame_num = CaptureLogicScript.scan_next_frame_index(_output_dir, env_name, _session_num)
	var sess_seed: int = 42 * 1009 + _env_index * 131 + _session_num * 37
	if _world != null and _world.has_method("configure_session"):
		_world.call("configure_session", env_name, _session_num, sess_seed)
	if _world != null and _world.has_method("randomize_targets_interactive"):
		_interactive_seed += 1
		_world.call("randomize_targets_interactive", _interactive_seed, false)


func _get_clean_image() -> Image:
	if _clean_viewport == null:
		return null
	var tex: ViewportTexture = _clean_viewport.get_texture()
	if tex == null:
		return null
	var img: Image = tex.get_image()
	if img == null or img.is_empty():
		return null
	return img


func _capture_single_frame() -> bool:
	var img: Image = _get_clean_image()
	if img == null:
		push_warning("CleanViewport image unavailable for capture.")
		return false

	DirAccess.make_dir_recursive_absolute(_output_dir)
	var fname: String = CaptureLogicScript.format_filename(_current_env_name(), _session_num, _next_frame_num)
	var abs_path: String = _output_dir.path_join(fname)
	var err: Error = img.save_jpg(abs_path, capture_jpg_quality)
	if err != OK:
		push_error("Failed to save clean frame to %s (err=%d)" % [abs_path, err])
		return false

	_last_saved_name = fname
	_next_frame_num += 1
	_saved_count += 1
	print("Captured clean frame: ", abs_path)
	return true


func _disconnect_stream() -> void:
	_pending_tx = PackedByteArray()
	if _tcp.get_status() != StreamPeerTCP.STATUS_NONE:
		_tcp.disconnect_from_host()


func _step_stream(delta: float) -> void:
	_tcp.poll()
	var st: StreamPeerTCP.Status = _tcp.get_status()

	if st == StreamPeerTCP.STATUS_NONE or st == StreamPeerTCP.STATUS_ERROR:
		_pending_tx = PackedByteArray()
		_reconnect_accum += delta
		if _reconnect_accum >= 1.0:
			_reconnect_accum = 0.0
			_tcp.disconnect_from_host()
			_tcp.connect_to_host(stream_host, stream_port)
		return

	if st == StreamPeerTCP.STATUS_CONNECTING:
		return

	if st != StreamPeerTCP.STATUS_CONNECTED:
		return

	if not _pending_tx.is_empty():
		_flush_pending()
		return

	var interval: float = 1.0 / maxf(1.0, stream_fps)
	_stream_accum += delta
	if _stream_accum < interval:
		return
	_stream_accum = 0.0

	var img: Image = _get_clean_image()
	if img == null:
		return

	var jpg: PackedByteArray = img.save_jpg_to_buffer(stream_jpg_quality)
	if jpg.is_empty():
		return

	var n: int = jpg.size()
	var packet := PackedByteArray([
		(n >> 24) & 0xFF,
		(n >> 16) & 0xFF,
		(n >> 8) & 0xFF,
		n & 0xFF,
	])
	packet.append_array(jpg)
	_pending_tx = packet
	_flush_pending()


func _flush_pending() -> void:
	if _pending_tx.is_empty():
		return
	var res: Array = _tcp.put_partial_data(_pending_tx)
	var err: int = int(res[0])
	var sent: int = int(res[1])
	if err != OK:
		_disconnect_stream()
		return
	if sent >= _pending_tx.size():
		_pending_tx = PackedByteArray()
		_stream_frames_sent += 1
	elif sent > 0:
		_pending_tx = _pending_tx.slice(sent)


func _refresh_hud_banner() -> void:
	if _hud == null:
		return
	var stream_state: String = "OFF"
	if stream_enabled:
		var st: StreamPeerTCP.Status = _tcp.get_status()
		if st == StreamPeerTCP.STATUS_CONNECTED:
			stream_state = "LIVE :%d (#%d)" % [stream_port, _stream_frames_sent]
		else:
			stream_state = "WAIT :%d" % stream_port

	var mode_label: String = "FPS"
	var drone_active: bool = false
	var captured: bool = Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED
	if _world != null:
		if _world.has_method("get_camera_mode_name"):
			mode_label = String(_world.call("get_camera_mode_name"))
		if _world.has_method("is_drone_mode"):
			drone_active = bool(_world.call("is_drone_mode"))
		if _world.has_method("is_mouse_captured"):
			captured = bool(_world.call("is_mouse_captured"))

	_hud.set("camera_mode_label", mode_label)
	_hud.set("drone_mode_active", drone_active)
	_hud.set("mouse_captured", captured)

	var auto_label: String = "AUTO:ON" if _auto_capture_active else "AUTO:OFF"
	var session_tag: String = "%s_s%02d" % [_current_env_name(), _session_num]
	var saved_suffix: String = " (%s)" % _last_saved_name if not _last_saved_name.is_empty() else ""
	var banner: String = "MODE:%s | %s | SAVED:%d%s | %s | STREAM:%s | [WASD+MOUSE]LOOK [V]MODE [ESC]UNLOCK [F6-F11]CAP" % [
		mode_label,
		session_tag,
		_saved_count,
		saved_suffix,
		auto_label,
		stream_state,
	]
	_hud.set("status_banner", banner)

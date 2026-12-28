extends Node
## Streams strictly clean 640x360 JPEG frames from `CleanFeedViewport` over TCP
## (`127.0.0.1:5007`) to `python -m bridge.main --source godot` and updates the
## HUD status banner without ever drawing UI inside the clean SubViewport.

@export var clean_viewport_path: NodePath = NodePath("../CleanFeedViewport")
@export var player_path: NodePath = NodePath("../Player")
@export var hud_path: NodePath = NodePath("../HUDLayer/MainHUD")
@export var scene_label: String = "NYC MANHATTAN"
@export var controls_hint: String = "[1]LOFT [2]STREET [3]DRONE [R]RANDOM [V]MODE [ESC]MENU"

@export var stream_enabled: bool = true
@export var stream_host: String = "127.0.0.1"
@export var stream_port: int = 5007
@export var stream_fps: float = 15.0
@export var stream_jpg_quality: float = 0.80

var _clean_viewport: SubViewport
var _player: Node
var _hud: Node

var _tcp: StreamPeerTCP = StreamPeerTCP.new()
var _pending_tx: PackedByteArray = PackedByteArray()
var _stream_accum: float = 0.0
var _reconnect_accum: float = 1.0
var _stream_frames_sent: int = 0


func _ready() -> void:
	_parse_cli_args()
	_clean_viewport = get_node_or_null(clean_viewport_path) as SubViewport
	_player = get_node_or_null(player_path)
	_hud = get_node_or_null(hud_path)
	if _clean_viewport != null:
		_clean_viewport.render_target_update_mode = SubViewport.UPDATE_ALWAYS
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
	_disconnect_stream()


func _input(event: InputEvent) -> void:
	if not (event is InputEventKey):
		return
	var ke: InputEventKey = event
	if not ke.pressed or ke.echo:
		return
	if ke.keycode == KEY_F11:
		stream_enabled = not stream_enabled
		if not stream_enabled:
			_disconnect_stream()
		_refresh_hud_banner()


func _process(delta: float) -> void:
	if stream_enabled:
		_step_stream(delta)
	_refresh_hud_banner()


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

	if _clean_viewport == null:
		return
	var tex: ViewportTexture = _clean_viewport.get_texture()
	if tex == null:
		return
	var img: Image = tex.get_image()
	if img == null or img.is_empty():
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
	if _player != null and _player.has_method("get_camera_mode_name"):
		mode_label = String(_player.call("get_camera_mode_name"))

	var banner: String = "%s | MODE:%s | CLEAN FEED 640x360:%s | %s" % [
		scene_label,
		mode_label,
		stream_state,
		controls_hint,
	]
	_hud.set("status_banner", banner)

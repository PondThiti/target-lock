extends Control
## Sci-Fi HUD controller for YOLO26 detections over UDP.
##
## Receives detections on listen_host:listen_port (default 127.0.0.1:5005),
## evaluates all lock/hit/score game logic via HudLogic, draws the sci-fi HUD,
## and sends lock/hit/idle events to target_host:target_port (default 127.0.0.1:5006).

const HudLogicScript := preload("res://scripts/hud_logic.gd")

signal detections_received(detections: Array, frame_id: int, ts: float)
signal hud_event_emitted(event_name: String, cls_name: String)
signal fire_attempted(was_hit: bool, hit_cls: String, locked_det_norm: Dictionary)

const SHATTER_BANNER_DURATION: float = 0.6

const COLOR_BG := Color(0.03, 0.05, 0.09, 0.90)
const COLOR_GRID := Color(0.10, 0.45, 0.58, 0.14)
const COLOR_PANEL_BG := Color(0.04, 0.08, 0.14, 0.78)
const COLOR_PANEL_BORDER := Color(0.15, 0.80, 0.95, 0.55)
const COLOR_CYAN := Color(0.15, 0.90, 1.00, 0.90)
const COLOR_CYAN_DIM := Color(0.15, 0.75, 0.88, 0.42)
const COLOR_AMBER := Color(1.00, 0.76, 0.14, 0.95)
const COLOR_RED := Color(1.00, 0.22, 0.28, 0.96)
const COLOR_GREEN := Color(0.20, 0.95, 0.55, 0.95)
const COLOR_TEXT := Color(0.88, 0.96, 1.00, 0.95)
const COLOR_TEXT_MUTED := Color(0.55, 0.74, 0.84, 0.85)

@export var listen_host: String = "127.0.0.1"
@export var listen_port: int = 5005
@export var target_host: String = "127.0.0.1"
@export var target_port: int = 5006
@export var transparent_backdrop: bool = false
@export var space_fires_in_fps: bool = true
@export var pause_menu_enabled: bool = false

var status_banner: String = ""
var turret_status_text: String = ""
var turret_status_color: Color = COLOR_CYAN
var aerial_status_text: String = ""
var aerial_status_color: Color = COLOR_TEXT_MUTED
var mouse_captured: bool = true
var input_blocked: bool = false
var camera_mode_label: String = "FPS"
var drone_mode_active: bool = false
var targets_shattered: int = 0
var respawn_pending_count: int = 0
var respawn_next_remaining: float = 0.0

var _logic: HudLogicScript = HudLogicScript.new()
var _rx_udp: PacketPeerUDP = PacketPeerUDP.new()
var _tx_udp: PacketPeerUDP = PacketPeerUDP.new()
var _rx_bound: bool = false
var _tx_ready: bool = false
var _fire_queued: bool = false
var _last_event_label: String = "IDLE"
var _shatter_flash_timer: float = 0.0
var _shatter_flash_cls: String = ""


func _ready() -> void:
	set_anchors_preset(Control.PRESET_FULL_RECT)
	mouse_filter = Control.MOUSE_FILTER_IGNORE

	var bind_err: Error = _rx_udp.bind(listen_port, listen_host)
	if bind_err == OK:
		_rx_bound = true
	else:
		push_error("HUD failed to bind UDP %s:%d (err=%d)" % [listen_host, listen_port, bind_err])

	var dest_err: Error = _tx_udp.set_dest_address(target_host, target_port)
	if dest_err == OK:
		_tx_ready = true
	else:
		push_error("HUD failed to set UDP target %s:%d (err=%d)" % [target_host, target_port, dest_err])


func _exit_tree() -> void:
	if _rx_bound:
		_rx_udp.close()
		_rx_bound = false
	if _tx_ready:
		_tx_udp.close()
		_tx_ready = false


func _is_mouse_currently_captured() -> bool:
	if DisplayServer.get_name() == "headless":
		return mouse_captured
	return Input.get_mouse_mode() == Input.MOUSE_MODE_CAPTURED


func _input(event: InputEvent) -> void:
	if input_blocked:
		return

	if event is InputEventMouseButton:
		var mouse_ev: InputEventMouseButton = event
		if mouse_ev.pressed and mouse_ev.button_index == MOUSE_BUTTON_LEFT:
			if _is_mouse_currently_captured():
				_fire_queued = true
		return

	if event is InputEventKey:
		var key_ev: InputEventKey = event
		if not key_ev.pressed or key_ev.echo:
			return
		if key_ev.keycode == KEY_SPACE:
			if space_fires_in_fps and not drone_mode_active:
				_fire_queued = true
			return
		if key_ev.keycode == KEY_ENTER or key_ev.keycode == KEY_KP_ENTER:
			if _is_mouse_currently_captured():
				_fire_queued = true
			return
		return

	if space_fires_in_fps and InputMap.has_action("fire") and event.is_action_pressed("fire", false):
		if _is_mouse_currently_captured():
			_fire_queued = true


func _process(delta: float) -> void:
	_poll_udp()

	if _shatter_flash_timer > 0.0:
		_shatter_flash_timer = maxf(0.0, _shatter_flash_timer - maxf(0.0, delta))

	var fire_now: bool = _fire_queued
	_fire_queued = false

	var vp_size: Vector2 = _get_hud_size()
	var events: Array[Dictionary] = _logic.step(delta, vp_size, fire_now)
	for ev in events:
		_send_event(ev)

	if fire_now:
		var fired_hit: bool = _logic.last_fire_was_hit
		var hit_cls_str: String = _logic.last_hit_cls if fired_hit else ""
		var det_copy: Dictionary = _logic.locked_det_norm.duplicate(true) if fired_hit else {}
		fire_attempted.emit(fired_hit, hit_cls_str, det_copy)

	queue_redraw()


func _poll_udp() -> void:
	if not _rx_bound:
		return
	while _rx_udp.get_available_packet_count() > 0:
		var raw: PackedByteArray = _rx_udp.get_packet()
		if raw.is_empty():
			continue
		var text: String = raw.get_string_from_utf8()
		inject_detection_packet(text)


func inject_detection_packet(json_text: String) -> bool:
	var ok: bool = _logic.apply_detection_packet(json_text)
	if ok:
		detections_received.emit(_logic.detections, _logic.last_frame, _logic.last_ts)
	return ok


func get_live_detections() -> Array[Dictionary]:
	return _logic.detections


func is_link_active() -> bool:
	return _logic.is_link_active()


func is_locked() -> bool:
	return _logic.is_locked


func is_locking() -> bool:
	return _logic.is_locking()


func get_locked_class() -> String:
	return _logic.locked_cls


func get_lock_progress() -> float:
	return _logic.lock_progress


func get_locked_detection_norm() -> Dictionary:
	return _logic.locked_det_norm.duplicate(true)


func notify_target_shattered(cls_name: String, total_shattered: int) -> void:
	targets_shattered = maxi(0, total_shattered)
	_shatter_flash_cls = cls_name
	_shatter_flash_timer = SHATTER_BANNER_DURATION


func set_respawn_status(pending_count: int, next_remaining_sec: float, total_shattered: int = -1) -> void:
	respawn_pending_count = maxi(0, pending_count)
	respawn_next_remaining = maxf(0.0, next_remaining_sec)
	if total_shattered >= 0:
		targets_shattered = total_shattered


func get_shattered_counter_text() -> String:
	return "TARGETS SHATTERED: %d" % targets_shattered


func get_respawn_badge_text() -> String:
	if respawn_pending_count <= 0:
		return ""
	return "RESPAWN IN: %.1fs (%d pending)" % [respawn_next_remaining, respawn_pending_count]


func get_shatter_flash_text() -> String:
	if _shatter_flash_timer <= 0.0 or _shatter_flash_cls.is_empty():
		return ""
	return "SHATTERED: %s" % _shatter_flash_cls.to_upper()


func request_fire() -> void:
	_fire_queued = true


func _send_event(ev: Dictionary) -> void:
	var event_name: String = String(ev.get("event", "idle"))
	var cls_name: String = String(ev.get("cls", ""))
	_last_event_label = event_name.to_upper()
	hud_event_emitted.emit(event_name, cls_name)
	if not _tx_ready:
		return
	var payload: String = HudLogicScript.build_event_packet(event_name, cls_name)
	var err: Error = _tx_udp.put_packet(payload.to_utf8_buffer())
	if err != OK:
		push_warning("HUD failed to send UDP event '%s' (err=%d)" % [event_name, err])


func _get_hud_size() -> Vector2:
	if size.x > 0.0 and size.y > 0.0:
		return size
	return get_viewport_rect().size


func _draw() -> void:
	var vp: Vector2 = _get_hud_size()
	var center: Vector2 = vp * 0.5
	var font: Font = ThemeDB.fallback_font

	_draw_backdrop_and_grid(vp)
	_draw_detections(vp, center, font)
	_draw_crosshair_and_lock(center, font)
	_draw_fire_fx(vp, center, font)
	_draw_shatter_flash(center, font)
	_draw_status_panels(vp, font)


func _draw_backdrop_and_grid(vp: Vector2) -> void:
	var grid_color: Color = COLOR_GRID
	if not transparent_backdrop:
		draw_rect(Rect2(Vector2.ZERO, vp), COLOR_BG, true)
	else:
		grid_color = Color(0.10, 0.45, 0.58, 0.08)

	var grid_step: float = 64.0
	var x: float = grid_step
	while x < vp.x:
		draw_line(Vector2(x, 0.0), Vector2(x, vp.y), grid_color, 1.0)
		x += grid_step
	var y: float = grid_step
	while y < vp.y:
		draw_line(Vector2(0.0, y), Vector2(vp.x, y), grid_color, 1.0)
		y += grid_step

	# Subtle outer tactical frame.
	var margin: float = 14.0
	var frame_rect := Rect2(margin, margin, vp.x - margin * 2.0, vp.y - margin * 2.0)
	draw_rect(frame_rect, Color(0.15, 0.85, 1.0, 0.20), false, 1.0)
	_draw_corner_brackets(frame_rect, Color(0.15, 0.90, 1.0, 0.55), 24.0, 2.0)


func _draw_detections(vp: Vector2, center: Vector2, font: Font) -> void:
	for det in _logic.detections:
		var cls_name: String = String(det["cls"])
		var conf: float = float(det["conf"])
		var rect: Rect2 = HudLogicScript.center_xywh_to_rect(
			float(det["x"]),
			float(det["y"]),
			float(det["w"]),
			float(det["h"]),
			vp
		)

		var qualifies: bool = conf >= HudLogicScript.LOCK_CONF_THRESHOLD and rect.has_point(center)
		var box_color: Color = COLOR_CYAN if conf >= HudLogicScript.LOCK_CONF_THRESHOLD else COLOR_CYAN_DIM
		var tag_prefix: String = ""

		if qualifies and _logic.is_locked and cls_name == _logic.locked_cls:
			box_color = COLOR_RED
			tag_prefix = "[LOCKED] "
		elif qualifies and _logic.is_locking() and cls_name == _logic.candidate_cls:
			box_color = COLOR_AMBER
			tag_prefix = "[LOCKING] "

		# Subtle interior tint + thin inner border + bright corner brackets.
		var fill_color := Color(box_color.r, box_color.g, box_color.b, 0.10)
		draw_rect(rect, fill_color, true)
		draw_rect(rect, Color(box_color.r, box_color.g, box_color.b, 0.35), false, 1.0)
		var bracket_len: float = clampf(minf(rect.size.x, rect.size.y) * 0.22, 10.0, 32.0)
		_draw_corner_brackets(rect, box_color, bracket_len, 2.8)

		# Class + confidence % label badge.
		var label_text: String = "%s%s %d%%" % [tag_prefix, cls_name.to_upper(), int(round(conf * 100.0))]
		var font_size: int = 14
		var text_size: Vector2 = font.get_string_size(
			label_text, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size
		)
		var pill_pad_x: float = 6.0
		var pill_h: float = 22.0
		var pill_w: float = text_size.x + pill_pad_x * 2.0
		var pill_x: float = clampf(rect.position.x, 18.0, maxf(18.0, vp.x - pill_w - 18.0))
		var pill_y: float = rect.position.y - pill_h - 4.0
		if pill_y < 18.0:
			pill_y = rect.position.y + 4.0

		var pill_rect := Rect2(pill_x, pill_y, pill_w, pill_h)
		draw_rect(pill_rect, Color(0.02, 0.05, 0.09, 0.85), true)
		draw_rect(pill_rect, box_color, false, 1.2)
		draw_string(
			font,
			Vector2(pill_x + pill_pad_x, pill_y + 16.0),
			label_text,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			font_size,
			box_color
		)


func _draw_crosshair_and_lock(center: Vector2, font: Font) -> void:
	var reticle_color: Color = COLOR_CYAN
	if _logic.is_locked:
		reticle_color = COLOR_RED
	elif _logic.is_locking():
		reticle_color = COLOR_AMBER

	var outer_r: float = 34.0
	var inner_gap: float = 10.0
	var tick_end: float = 46.0

	# Segmented outer reticle ring.
	draw_arc(center, outer_r, 0.0, TAU, 48, Color(reticle_color.r, reticle_color.g, reticle_color.b, 0.35), 1.5, true)

	# Four precision crosshair ticks + center dot.
	draw_line(center + Vector2(-tick_end, 0.0), center + Vector2(-inner_gap, 0.0), reticle_color, 2.0)
	draw_line(center + Vector2(inner_gap, 0.0), center + Vector2(tick_end, 0.0), reticle_color, 2.0)
	draw_line(center + Vector2(0.0, -tick_end), center + Vector2(0.0, -inner_gap), reticle_color, 2.0)
	draw_line(center + Vector2(0.0, inner_gap), center + Vector2(0.0, tick_end), reticle_color, 2.0)
	draw_circle(center, 2.5, reticle_color)

	# Circular lock progress arc around crosshair.
	var arc_r: float = outer_r + 8.0
	draw_arc(center, arc_r, 0.0, TAU, 48, Color(0.15, 0.85, 1.0, 0.14), 4.0, true)
	if _logic.lock_progress > 0.0:
		var start_angle: float = -PI * 0.5
		var end_angle: float = start_angle + TAU * _logic.lock_progress
		draw_arc(center, arc_r, start_angle, end_angle, 48, reticle_color, 4.0, true)

	# Compact horizontal lock progress bar & 0.00s / 1.00s readout below crosshair.
	var bar_w: float = 160.0
	var bar_h: float = 8.0
	var bar_pos := Vector2(center.x - bar_w * 0.5, center.y + 56.0)
	draw_rect(Rect2(bar_pos, Vector2(bar_w, bar_h)), Color(0.04, 0.09, 0.15, 0.85), true)
	draw_rect(Rect2(bar_pos, Vector2(bar_w * _logic.lock_progress, bar_h)), reticle_color, true)
	draw_rect(Rect2(bar_pos, Vector2(bar_w, bar_h)), Color(reticle_color.r, reticle_color.g, reticle_color.b, 0.65), false, 1.0)

	var lock_secs: float = _logic.lock_progress * HudLogicScript.LOCK_DURATION
	var status_line: String = "SCANNING  %.2fs / %.2fs" % [lock_secs, HudLogicScript.LOCK_DURATION]
	if _logic.is_locked:
		status_line = "LOCKED: %s  %.2fs / %.2fs" % [
			_logic.locked_cls.to_upper(),
			HudLogicScript.LOCK_DURATION,
			HudLogicScript.LOCK_DURATION,
		]
	elif _logic.is_locking():
		status_line = "LOCKING: %s  %.2fs / %.2fs" % [
			_logic.candidate_cls.to_upper(),
			lock_secs,
			HudLogicScript.LOCK_DURATION,
		]

	var text_w: float = font.get_string_size(status_line, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	draw_string(
		font,
		Vector2(center.x - text_w * 0.5, bar_pos.y + 24.0),
		status_line,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		13,
		reticle_color
	)


func _draw_fire_fx(vp: Vector2, center: Vector2, font: Font) -> void:
	if _logic.fire_fx_timer <= 0.0:
		return

	var t: float = 1.0 - clampf(_logic.fire_fx_timer / HudLogicScript.FIRE_FX_DURATION, 0.0, 1.0)
	var alpha: float = 1.0 - t

	if _logic.last_fire_was_hit:
		# Fiery hit flash across viewport + border flare.
		var flash_color := Color(1.0, 0.34, 0.08, alpha * 0.26)
		draw_rect(Rect2(Vector2.ZERO, vp), flash_color, true)
		draw_rect(Rect2(16.0, 16.0, vp.x - 32.0, vp.y - 32.0), Color(1.0, 0.50, 0.12, alpha * 0.90), false, 4.0)

		# Expanding shockwave ring + secondary recoil ring.
		var shock_r: float = lerpf(28.0, 165.0, t)
		var recoil_r: float = lerpf(16.0, 92.0, t)
		draw_arc(center, shock_r, 0.0, TAU, 56, Color(1.0, 0.45, 0.10, alpha * 0.95), lerpf(6.0, 1.5, t), true)
		draw_arc(center, recoil_r, 0.0, TAU, 48, Color(1.0, 0.92, 0.50, alpha * 0.90), lerpf(3.5, 1.0, t), true)

		# Rising hit points callout.
		var callout: String = "+%d  HIT! (%s)" % [_logic.last_hit_points, _logic.last_hit_cls.to_upper()]
		var cw: float = font.get_string_size(callout, HORIZONTAL_ALIGNMENT_LEFT, -1, 20).x
		draw_string(
			font,
			Vector2(center.x - cw * 0.5, center.y - 62.0 - t * 28.0),
			callout,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			20,
			Color(1.0, 0.85, 0.35, alpha)
		)
	else:
		# Subtle recoil ring when firing without lock (combo reset).
		var miss_r: float = lerpf(20.0, 68.0, t)
		draw_arc(center, miss_r, 0.0, TAU, 36, Color(0.85, 0.92, 1.0, alpha * 0.55), 2.0, true)
		var miss_txt: String = "NO LOCK - COMBO RESET"
		var mw: float = font.get_string_size(miss_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 14).x
		draw_string(
			font,
			Vector2(center.x - mw * 0.5, center.y - 60.0 - t * 14.0),
			miss_txt,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			14,
			Color(1.0, 0.65, 0.35, alpha)
		)


func _draw_shatter_flash(center: Vector2, font: Font) -> void:
	var txt: String = get_shatter_flash_text()
	if txt.is_empty():
		return
	var alpha: float = clampf(_shatter_flash_timer / SHATTER_BANNER_DURATION, 0.0, 1.0)
	var font_size: int = 16
	var tw: float = font.get_string_size(txt, HORIZONTAL_ALIGNMENT_LEFT, -1, font_size).x
	var pill_w: float = tw + 26.0
	var pill_h: float = 28.0
	var pill_x: float = center.x - pill_w * 0.5
	var pill_y: float = center.y + 96.0
	var pill_rect := Rect2(pill_x, pill_y, pill_w, pill_h)
	draw_rect(pill_rect, Color(0.06, 0.09, 0.14, 0.82 * alpha), true)
	draw_rect(pill_rect, Color(1.0, 0.62, 0.16, 0.96 * alpha), false, 1.8)
	draw_string(
		font,
		Vector2(center.x - tw * 0.5, pill_y + 19.5),
		txt,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		font_size,
		Color(1.0, 0.86, 0.36, alpha)
	)


func _draw_status_panels(vp: Vector2, font: Font) -> void:
	# Top-left: Score, Combo & Shattered Target counter.
	var score_panel := Rect2(26.0, 26.0, 268.0, 114.0)
	draw_rect(score_panel, COLOR_PANEL_BG, true)
	draw_rect(score_panel, COLOR_PANEL_BORDER, false, 1.5)
	draw_string(font, Vector2(40.0, 50.0), "YOLO26 TACTICAL HUD", HORIZONTAL_ALIGNMENT_LEFT, -1, 13, COLOR_CYAN)
	draw_string(font, Vector2(40.0, 80.0), "SCORE  %06d" % _logic.score, HORIZONTAL_ALIGNMENT_LEFT, -1, 22, COLOR_TEXT)
	var combo_color: Color = COLOR_AMBER if _logic.combo > 0 else COLOR_TEXT_MUTED
	draw_string(font, Vector2(40.0, 105.0), "COMBO  x%d" % _logic.combo, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, combo_color)
	var shat_color: Color = COLOR_GREEN if targets_shattered > 0 else COLOR_TEXT_MUTED
	draw_string(font, Vector2(40.0, 129.0), get_shattered_counter_text(), HORIZONTAL_ALIGNMENT_LEFT, -1, 13, shat_color)

	# Live respawn cooldown indicator pill (shown whenever >= 1 target is on cooldown).
	var respawn_txt: String = get_respawn_badge_text()
	if not respawn_txt.is_empty():
		var respawn_panel := Rect2(26.0, 146.0, 268.0, 28.0)
		draw_rect(respawn_panel, COLOR_PANEL_BG, true)
		draw_rect(respawn_panel, COLOR_AMBER, false, 1.4)
		draw_string(font, Vector2(38.0, 165.0), respawn_txt, HORIZONTAL_ALIGNMENT_LEFT, -1, 13, COLOR_AMBER)

	# Top-right: Packet status (LINK ACTIVE / NO SIGNAL) & state.
	var status_w: float = 270.0
	var status_panel := Rect2(vp.x - status_w - 26.0, 26.0, status_w, 92.0)
	draw_rect(status_panel, COLOR_PANEL_BG, true)
	draw_rect(status_panel, COLOR_PANEL_BORDER, false, 1.5)

	var active: bool = _logic.is_link_active()
	var led_color: Color = COLOR_GREEN if active else COLOR_RED
	var link_text: String = "LINK ACTIVE" if active else "NO SIGNAL"
	draw_circle(Vector2(status_panel.position.x + 20.0, 48.0), 6.0, led_color)
	draw_string(font, Vector2(status_panel.position.x + 34.0, 53.0), link_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 16, led_color)

	var state_text: String = "IDLE"
	var state_color: Color = COLOR_CYAN
	if _logic.is_locked:
		state_text = "LOCKED (%s)" % _logic.locked_cls.to_upper()
		state_color = COLOR_RED
	elif _logic.is_locking():
		state_text = "LOCKING (%s)" % _logic.candidate_cls.to_upper()
		state_color = COLOR_AMBER
	draw_string(
		font,
		Vector2(status_panel.position.x + 16.0, 79.0),
		"STATE: %s" % state_text,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		14,
		state_color
	)

	var detail_text: String = "RX %s:%d  |  TGT: %d  |  TX: %s" % [
		listen_host, listen_port, _logic.detections.size(), _last_event_label
	]
	if active:
		detail_text = "FRM #%d  |  TGT: %d  |  TX: %s" % [
			_logic.last_frame, _logic.detections.size(), _last_event_label
		]
	draw_string(
		font,
		Vector2(status_panel.position.x + 16.0, 103.0),
		detail_text,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		12,
		COLOR_TEXT_MUTED
	)

	# Optional capture / live stream status banner (drawn on HUD overlay only, never in CleanViewport).
	if not status_banner.is_empty():
		var bw: float = font.get_string_size(status_banner, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		var banner_rect := Rect2((vp.x - bw) * 0.5 - 10.0, vp.y - 62.0, bw + 20.0, 22.0)
		draw_rect(banner_rect, COLOR_PANEL_BG, true)
		draw_rect(banner_rect, COLOR_PANEL_BORDER, false, 1.0)
		draw_string(
			font,
			Vector2((vp.x - bw) * 0.5, vp.y - 47.0),
			status_banner,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			12,
			COLOR_CYAN
		)

	# Tiny mouse-unlock hint shown ONLY when cursor is unlocked (MOUSE_MODE_VISIBLE) and not paused.
	var top_pill_y: float = 28.0
	if not input_blocked and not _is_mouse_currently_captured():
		var unlock_hint: String = "CLICK SCREEN TO LOCK MOUSE | ESC: MENU" if pause_menu_enabled else "CLICK SCREEN TO LOCK MOUSE | ESC: UNLOCK"
		var uh_w: float = font.get_string_size(unlock_hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
		var pill_w: float = uh_w + 22.0
		var pill_h: float = 24.0
		var pill_rect := Rect2((vp.x - pill_w) * 0.5, top_pill_y, pill_w, pill_h)
		draw_rect(pill_rect, COLOR_PANEL_BG, true)
		draw_rect(pill_rect, COLOR_AMBER, false, 1.4)
		draw_string(
			font,
			Vector2((vp.x - uh_w) * 0.5, top_pill_y + 16.5),
			unlock_hint,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			13,
			COLOR_AMBER
		)
		top_pill_y += 30.0

	# Optional Auto-Lock Turret telemetry badge (top-center, drawn on HUD overlay only).
	if not turret_status_text.is_empty():
		var ts_w: float = font.get_string_size(turret_status_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
		var ts_pill_w: float = ts_w + 24.0
		var ts_pill_h: float = 24.0
		var ts_rect := Rect2((vp.x - ts_pill_w) * 0.5, top_pill_y, ts_pill_w, ts_pill_h)
		draw_rect(ts_rect, COLOR_PANEL_BG, true)
		draw_rect(ts_rect, turret_status_color, false, 1.5)
		draw_string(
			font,
			Vector2((vp.x - ts_w) * 0.5, top_pill_y + 16.5),
			turret_status_text,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			13,
			turret_status_color
		)
		top_pill_y += 28.0

	# Optional Aerial Threats toggle badge (shown in Fortress HUD overlay only).
	if not aerial_status_text.is_empty():
		var ae_w: float = font.get_string_size(aerial_status_text, HORIZONTAL_ALIGNMENT_LEFT, -1, 12).x
		var ae_pill_w: float = ae_w + 22.0
		var ae_pill_h: float = 22.0
		var ae_rect := Rect2((vp.x - ae_pill_w) * 0.5, top_pill_y, ae_pill_w, ae_pill_h)
		draw_rect(ae_rect, COLOR_PANEL_BG, true)
		draw_rect(ae_rect, aerial_status_color, false, 1.2)
		draw_string(
			font,
			Vector2((vp.x - ae_w) * 0.5, top_pill_y + 15.0),
			aerial_status_text,
			HORIZONTAL_ALIGNMENT_LEFT,
			-1,
			12,
			aerial_status_color
		)

	# Bottom hint bar.
	var fire_hint: String = "[LEFT CLICK] FIRE" if not space_fires_in_fps else "[LEFT CLICK / SPACE] FIRE"
	var esc_hint: String = "[ESC] MENU" if pause_menu_enabled else "[ESC/TAB] UNLOCK"
	var hint: String = "%s  |  [V] %s  |  [R] RANDOM  |  [1/2/3] WARP  |  %s  |  LOCK: >= 60%% 1.00s  |  UDP :%d/:%d" % [
		fire_hint, camera_mode_label, esc_hint, listen_port, target_port
	]
	if drone_mode_active:
		hint = "[LEFT CLICK] FIRE  |  [WASD + SPACE/E UP + CTRL/Q DOWN + WHEEL ZOOM] %s  |  [V] MODE  |  %s  |  UDP :%d/:%d" % [
			camera_mode_label, esc_hint, listen_port, target_port
		]
	var hw: float = font.get_string_size(hint, HORIZONTAL_ALIGNMENT_LEFT, -1, 13).x
	draw_string(
		font,
		Vector2((vp.x - hw) * 0.5, vp.y - 24.0),
		hint,
		HORIZONTAL_ALIGNMENT_LEFT,
		-1,
		13,
		COLOR_TEXT_MUTED
	)


func _draw_corner_brackets(rect: Rect2, color: Color, length: float, width: float) -> void:
	var x0: float = rect.position.x
	var y0: float = rect.position.y
	var x1: float = rect.end.x
	var y1: float = rect.end.y
	var l: float = minf(length, minf(rect.size.x * 0.5, rect.size.y * 0.5))

	# Top-left
	draw_line(Vector2(x0, y0), Vector2(x0 + l, y0), color, width)
	draw_line(Vector2(x0, y0), Vector2(x0, y0 + l), color, width)
	# Top-right
	draw_line(Vector2(x1, y0), Vector2(x1 - l, y0), color, width)
	draw_line(Vector2(x1, y0), Vector2(x1, y0 + l), color, width)
	# Bottom-left
	draw_line(Vector2(x0, y1), Vector2(x0 + l, y1), color, width)
	draw_line(Vector2(x0, y1), Vector2(x0, y1 - l), color, width)
	# Bottom-right
	draw_line(Vector2(x1, y1), Vector2(x1 - l, y1), color, width)
	draw_line(Vector2(x1, y1), Vector2(x1, y1 - l), color, width)

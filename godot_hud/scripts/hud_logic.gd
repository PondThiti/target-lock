class_name HudLogic
extends RefCounted
## Pure game-logic state machine for the YOLO26 Sci-Fi HUD.
##
## Contract summary:
## - Inbound detection packet (UDP 127.0.0.1:5005):
##   {"v":1,"frame":0,"ts":0.0,"detections":[{"cls":"cup","conf":0.0,"x":0.0,"y":0.0,"w":0.0,"h":0.0}]}
## - Outbound event packet (UDP 127.0.0.1:5006):
##   {"v":1,"event":"lock|hit|idle","cls":"cup"}
## - Lock rule: conf >= 0.6 and crosshair inside box continuously for 1.0 s.
##   Sends "lock" immediately on transition to LOCKED, and repeats "lock"
##   keepalive every 1.0 s while locked so the ESP32 2 s watchdog stays alive.
## - Hit rule: fire while locked -> combo += 1, score += 100 * combo, send "hit".
##   Firing when not locked resets combo = 0.
## - Timeout rule: after 0.5 s without a valid UDP packet, clear boxes, reset
##   lock timer, and send "idle" if previously locked.

const PROTOCOL_VERSION: int = 1
const LOCK_CONF_THRESHOLD: float = 0.6
const LOCK_DURATION: float = 1.0
const LOCK_HEARTBEAT_INTERVAL: float = 1.0
const PACKET_TIMEOUT: float = 0.5
const SCORE_PER_HIT: int = 100
const FIRE_FX_DURATION: float = 0.35
const TIME_EPSILON: float = 1e-6

var detections: Array[Dictionary] = []
var last_frame: int = -1
var last_ts: float = 0.0
var has_received_packet: bool = false
var time_since_packet: float = PACKET_TIMEOUT

var lock_timer: float = 0.0
var lock_progress: float = 0.0
var candidate_cls: String = ""
var is_locked: bool = false
var locked_cls: String = ""
var locked_rect: Rect2 = Rect2()
var locked_det_norm: Dictionary = {}
var lock_heartbeat_timer: float = 0.0

var score: int = 0
var combo: int = 0
var fire_fx_timer: float = 0.0
var last_fire_was_hit: bool = false
var last_hit_cls: String = ""
var last_hit_points: int = 0


static func center_xywh_to_rect(
	x: float, y: float, w: float, h: float, viewport_size: Vector2
) -> Rect2:
	var vw: float = viewport_size.x
	var vh: float = viewport_size.y
	return Rect2(
		(x - w * 0.5) * vw,
		(y - h * 0.5) * vh,
		w * vw,
		h * vh
	)


static func _is_number(value: Variant) -> bool:
	return value is int or value is float


static func parse_detection_packet(json_text: String) -> Dictionary:
	if json_text.is_empty():
		return {}

	var parsed: Variant = JSON.parse_string(json_text)
	if not (parsed is Dictionary):
		return {}

	var data: Dictionary = parsed
	if not data.has("v") or not _is_number(data["v"]):
		return {}
	if not is_equal_approx(float(data["v"]), float(PROTOCOL_VERSION)):
		return {}

	if not data.has("detections") or not (data["detections"] is Array):
		return {}

	var raw_detections: Array = data["detections"]
	var clean_detections: Array[Dictionary] = []
	for item in raw_detections:
		if not (item is Dictionary):
			continue
		var det: Dictionary = item
		if not (det.has("cls") and det["cls"] is String):
			continue
		if not (
			det.has("conf") and _is_number(det["conf"])
			and det.has("x") and _is_number(det["x"])
			and det.has("y") and _is_number(det["y"])
			and det.has("w") and _is_number(det["w"])
			and det.has("h") and _is_number(det["h"])
		):
			continue
		var w_val: float = float(det["w"])
		var h_val: float = float(det["h"])
		if w_val < 0.0 or h_val < 0.0:
			continue
		clean_detections.append({
			"cls": String(det["cls"]),
			"conf": float(det["conf"]),
			"x": float(det["x"]),
			"y": float(det["y"]),
			"w": w_val,
			"h": h_val,
		})

	var frame_val: int = 0
	if data.has("frame") and _is_number(data["frame"]):
		frame_val = int(data["frame"])

	var ts_val: float = 0.0
	if data.has("ts") and _is_number(data["ts"]):
		ts_val = float(data["ts"])

	return {
		"v": PROTOCOL_VERSION,
		"frame": frame_val,
		"ts": ts_val,
		"detections": clean_detections,
	}


static func make_event_dict(event_name: String, cls_name: String) -> Dictionary:
	return {
		"v": PROTOCOL_VERSION,
		"event": event_name,
		"cls": cls_name,
	}


static func build_event_packet(event_name: String, cls_name: String) -> String:
	return JSON.stringify(make_event_dict(event_name, cls_name))


func apply_detection_packet(json_text: String) -> bool:
	var parsed: Dictionary = parse_detection_packet(json_text)
	if parsed.is_empty():
		return false

	detections.clear()
	var parsed_dets: Array = parsed["detections"]
	for det in parsed_dets:
		if det is Dictionary:
			detections.append(det)

	last_frame = int(parsed["frame"])
	last_ts = float(parsed["ts"])
	has_received_packet = true
	time_since_packet = 0.0
	return true


func is_link_active() -> bool:
	return has_received_packet and (time_since_packet + TIME_EPSILON < PACKET_TIMEOUT)


func is_locking() -> bool:
	return (not is_locked) and lock_progress > 0.0 and not candidate_cls.is_empty()


func step(dt: float, viewport_size: Vector2, fire_pressed: bool) -> Array[Dictionary]:
	var safe_dt: float = maxf(0.0, dt)
	var events: Array[Dictionary] = []

	if fire_fx_timer > 0.0:
		fire_fx_timer = maxf(0.0, fire_fx_timer - safe_dt)

	if has_received_packet:
		time_since_packet += safe_dt

	# Packet timeout (>= 0.5 s without UDP packet) clears detections and drops lock.
	if (not has_received_packet) or (time_since_packet + TIME_EPSILON >= PACKET_TIMEOUT):
		detections.clear()
		_reset_lock_and_emit_idle(events)
		if fire_pressed:
			_trigger_miss()
		return events

	var crosshair: Vector2 = viewport_size * 0.5
	var target: Dictionary = _find_crosshair_target(crosshair, viewport_size)

	if target.is_empty():
		_reset_lock_and_emit_idle(events)
		if fire_pressed:
			_trigger_miss()
		return events

	var target_cls: String = String(target["cls"])
	var target_rect: Rect2 = target["rect"]

	# Class change resets lock timer and emits "idle" if previously locked.
	if not candidate_cls.is_empty() and target_cls != candidate_cls:
		_reset_lock_and_emit_idle(events)

	candidate_cls = target_cls
	locked_rect = target_rect
	locked_det_norm = target["det"]

	var was_locked: bool = is_locked
	if not is_locked:
		lock_timer += safe_dt
		lock_progress = clampf(lock_timer / LOCK_DURATION, 0.0, 1.0)
		if lock_timer + TIME_EPSILON >= LOCK_DURATION:
			lock_timer = LOCK_DURATION
			lock_progress = 1.0
			is_locked = true
			locked_cls = target_cls
			lock_heartbeat_timer = 0.0
			events.append(make_event_dict("lock", locked_cls))

	if fire_pressed:
		if is_locked:
			combo += 1
			var points: int = SCORE_PER_HIT * combo
			score += points
			last_fire_was_hit = true
			last_hit_cls = locked_cls
			last_hit_points = points
			fire_fx_timer = FIRE_FX_DURATION
			lock_heartbeat_timer = 0.0
			events.append(make_event_dict("hit", locked_cls))
		else:
			_trigger_miss()
	elif was_locked and is_locked:
		# Periodic 1.0 s lock keepalive keeps the ESP32 2 s watchdog alive while locked.
		lock_heartbeat_timer += safe_dt
		if lock_heartbeat_timer + TIME_EPSILON >= LOCK_HEARTBEAT_INTERVAL:
			lock_heartbeat_timer = 0.0
			events.append(make_event_dict("lock", locked_cls))

	return events


func _find_crosshair_target(crosshair: Vector2, viewport_size: Vector2) -> Dictionary:
	var best_det: Dictionary = {}
	var best_rect: Rect2 = Rect2()
	var best_conf: float = -1.0

	for det in detections:
		var conf: float = float(det["conf"])
		if conf < LOCK_CONF_THRESHOLD:
			continue
		var rect: Rect2 = center_xywh_to_rect(
			float(det["x"]),
			float(det["y"]),
			float(det["w"]),
			float(det["h"]),
			viewport_size
		)
		if not rect.has_point(crosshair):
			continue

		var det_cls: String = String(det["cls"])
		var better: bool = false
		if best_det.is_empty():
			better = true
		elif conf > best_conf + 1e-6:
			better = true
		elif is_equal_approx(conf, best_conf) and det_cls == candidate_cls:
			better = true

		if better:
			best_det = det
			best_rect = rect
			best_conf = conf

	if best_det.is_empty():
		return {}

	return {
		"cls": String(best_det["cls"]),
		"conf": best_conf,
		"rect": best_rect,
		"det": best_det,
	}


func _reset_lock_and_emit_idle(events: Array[Dictionary]) -> void:
	lock_timer = 0.0
	lock_progress = 0.0
	candidate_cls = ""
	locked_rect = Rect2()
	locked_det_norm = {}
	lock_heartbeat_timer = 0.0
	if is_locked:
		is_locked = false
		locked_cls = ""
		events.append(make_event_dict("idle", ""))


func _trigger_miss() -> void:
	combo = 0
	last_fire_was_hit = false
	last_hit_cls = ""
	last_hit_points = 0
	fire_fx_timer = FIRE_FX_DURATION

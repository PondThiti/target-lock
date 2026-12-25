"""UDP and Serial protocol constants, JSON schemas, and pure codec/validators."""

from __future__ import annotations

import json
import math
import numbers
import time
from typing import Any

from jsonschema import Draft202012Validator, ValidationError

PROTOCOL_VERSION: int = 1
DEFAULT_HOST: str = "127.0.0.1"
DEFAULT_SEND_PORT: int = 5005
DEFAULT_RECV_PORT: int = 5006

VALID_CLASSES: tuple[str, ...] = ("bottle", "cup", "cell phone")
VALID_EVENTS: tuple[str, ...] = ("lock", "hit", "idle")
EVENT_TO_SERIAL: dict[str, str] = {
    "lock": "LOCK\n",
    "hit": "HIT\n",
    "idle": "IDLE\n",
}

DETECTION_PACKET_SCHEMA: dict[str, Any] = {
    "$schema": "https://json-schema.org/draft/2020-12/schema",
    "type": "object",
    "additionalProperties": False,
    "required": ["v", "frame", "ts", "detections"],
    "properties": {
        "v": {"type": "integer", "const": PROTOCOL_VERSION},
        "frame": {"type": "integer", "minimum": 0},
        "ts": {"type": "number", "minimum": 0.0},
        "detections": {
            "type": "array",
            "items": {
                "type": "object",
                "additionalProperties": False,
                "required": ["cls", "conf", "x", "y", "w", "h"],
                "properties": {
                    "cls": {"type": "string", "enum": list(VALID_CLASSES)},
                    "conf": {"type": "number", "minimum": 0.0, "maximum": 1.0},
                    "x": {"type": "number", "minimum": 0.0, "maximum": 1.0},
                    "y": {"type": "number", "minimum": 0.0, "maximum": 1.0},
                    "w": {"type": "number", "minimum": 0.0, "maximum": 1.0},
                    "h": {"type": "number", "minimum": 0.0, "maximum": 1.0},
                },
            },
        },
    },
}

EVENT_PACKET_SCHEMA: dict[str, Any] = {
    "$schema": "https://json-schema.org/draft/2020-12/schema",
    "type": "object",
    "additionalProperties": False,
    "required": ["v", "event", "cls"],
    "properties": {
        "v": {"type": "integer", "const": PROTOCOL_VERSION},
        "event": {"type": "string", "enum": list(VALID_EVENTS)},
        "cls": {"type": "string", "enum": [*VALID_CLASSES, ""]},
    },
    "allOf": [
        {
            "if": {"properties": {"event": {"enum": ["lock", "hit"]}}},
            "then": {"properties": {"cls": {"enum": list(VALID_CLASSES)}}},
        }
    ],
}

_DETECTION_VALIDATOR = Draft202012Validator(DETECTION_PACKET_SCHEMA)
_EVENT_VALIDATOR = Draft202012Validator(EVENT_PACKET_SCHEMA)
_DETECTION_FLOAT_FIELDS = ("conf", "x", "y", "w", "h")


def _to_plain_float(value: Any) -> Any:
    """Convert non-bool real numbers (including numpy scalars) to Python float."""
    if isinstance(value, numbers.Real) and not isinstance(value, bool):
        return float(value)
    return value


def validate_detection_packet(payload: dict[str, Any]) -> None:
    """Validate a Python -> Godot detection packet; raise ValueError if invalid."""
    if not isinstance(payload, dict):
        raise ValueError("Detection packet must be a dict")
    try:
        _DETECTION_VALIDATOR.validate(payload)
    except ValidationError as exc:
        raise ValueError(f"Invalid detection packet: {exc.message}") from exc

    if not math.isfinite(payload["ts"]):
        raise ValueError("Invalid detection packet: 'ts' must be finite")
    for idx, det in enumerate(payload["detections"]):
        for key in _DETECTION_FLOAT_FIELDS:
            if not math.isfinite(det[key]):
                raise ValueError(
                    f"Invalid detection packet: detections[{idx}].{key} must be finite"
                )


def validate_event_packet(payload: dict[str, Any]) -> None:
    """Validate a Godot -> Python event packet; raise ValueError if invalid."""
    if not isinstance(payload, dict):
        raise ValueError("Event packet must be a dict")
    try:
        _EVENT_VALIDATOR.validate(payload)
    except ValidationError as exc:
        raise ValueError(f"Invalid event packet: {exc.message}") from exc


def build_detection_packet(
    frame: int,
    detections: list[dict[str, Any]],
    ts: float | None = None,
) -> dict[str, Any]:
    """Construct and validate a Contract v1 detection packet."""
    if not isinstance(detections, list):
        raise ValueError("detections must be a list of dicts")

    normalized_detections: list[dict[str, Any]] = []
    for item in detections:
        if not isinstance(item, dict):
            raise ValueError("Each detection item must be a dict")
        det_copy = dict(item)
        for key in _DETECTION_FLOAT_FIELDS:
            if key in det_copy:
                det_copy[key] = _to_plain_float(det_copy[key])
        normalized_detections.append(det_copy)

    timestamp = time.time() if ts is None else _to_plain_float(ts)
    packet: dict[str, Any] = {
        "v": PROTOCOL_VERSION,
        "frame": frame,
        "ts": timestamp,
        "detections": normalized_detections,
    }
    validate_detection_packet(packet)
    return packet


def encode_packet(payload: dict[str, Any]) -> bytes:
    """Validate and serialize a detection or event packet to compact UTF-8 JSON bytes."""
    if not isinstance(payload, dict):
        raise ValueError("Packet payload must be a dict")

    if "detections" in payload:
        validate_detection_packet(payload)
    elif "event" in payload:
        validate_event_packet(payload)
    else:
        raise ValueError("Unknown packet payload: missing 'detections' or 'event'")

    try:
        return json.dumps(payload, separators=(",", ":"), allow_nan=False).encode("utf-8")
    except (TypeError, ValueError) as exc:
        raise ValueError(f"Failed to encode packet: {exc}") from exc


def decode_event_packet(raw: bytes) -> dict[str, Any]:
    """Decode and validate a Godot -> Python UDP event packet."""
    if not isinstance(raw, (bytes, bytearray)):
        raise ValueError("Raw event packet must be bytes")
    try:
        text = bytes(raw).decode("utf-8")
    except UnicodeDecodeError as exc:
        raise ValueError(f"Invalid UTF-8 in event packet: {exc}") from exc

    try:
        payload = json.loads(text)
    except json.JSONDecodeError as exc:
        raise ValueError(f"Invalid JSON in event packet: {exc}") from exc

    validate_event_packet(payload)
    return payload


def event_to_serial_command(event: str) -> str:
    """Map a validated HUD event string to its ESP32 serial command."""
    if not isinstance(event, str) or event not in EVENT_TO_SERIAL:
        raise ValueError(f"Unsupported event: {event!r}")
    return EVENT_TO_SERIAL[event]

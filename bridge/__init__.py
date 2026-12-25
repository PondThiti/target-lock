"""Python bridge package for YOLO26 -> Godot UDP -> ESP32 serial relay."""

from .protocol import (
    DEFAULT_HOST,
    DEFAULT_RECV_PORT,
    DEFAULT_SEND_PORT,
    EVENT_TO_SERIAL,
    PROTOCOL_VERSION,
    VALID_CLASSES,
    VALID_EVENTS,
)

__all__ = [
    "DEFAULT_HOST",
    "DEFAULT_RECV_PORT",
    "DEFAULT_SEND_PORT",
    "EVENT_TO_SERIAL",
    "PROTOCOL_VERSION",
    "VALID_CLASSES",
    "VALID_EVENTS",
]

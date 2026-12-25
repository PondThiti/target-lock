"""JSON schema and Contract validation tests for UDP and Serial payloads."""

from __future__ import annotations

import json
import unittest

from bridge.protocol import (
    DEFAULT_HOST,
    DEFAULT_RECV_PORT,
    DEFAULT_SEND_PORT,
    EVENT_TO_SERIAL,
    PROTOCOL_VERSION,
    VALID_CLASSES,
    VALID_EVENTS,
    build_detection_packet,
    decode_event_packet,
    encode_packet,
    event_to_serial_command,
    validate_detection_packet,
    validate_event_packet,
)


class TestContractConstants(unittest.TestCase):
    def test_contract_ports_and_classes(self) -> None:
        self.assertEqual(PROTOCOL_VERSION, 1)
        self.assertEqual(DEFAULT_HOST, "127.0.0.1")
        self.assertEqual(DEFAULT_SEND_PORT, 5005)
        self.assertEqual(DEFAULT_RECV_PORT, 5006)
        self.assertEqual(VALID_CLASSES, ("bottle", "cup", "cell phone"))
        self.assertEqual(VALID_EVENTS, ("lock", "hit", "idle"))
        self.assertEqual(
            EVENT_TO_SERIAL,
            {"lock": "LOCK\n", "hit": "HIT\n", "idle": "IDLE\n"},
        )

    def test_event_to_serial_command(self) -> None:
        self.assertEqual(event_to_serial_command("lock"), "LOCK\n")
        self.assertEqual(event_to_serial_command("hit"), "HIT\n")
        self.assertEqual(event_to_serial_command("idle"), "IDLE\n")
        with self.assertRaises(ValueError):
            event_to_serial_command("fire")


class TestDetectionSchema(unittest.TestCase):
    def test_valid_detection_packet_roundtrip(self) -> None:
        pkt = build_detection_packet(
            frame=42,
            ts=1234.5,
            detections=[
                {"cls": "cup", "conf": 0.91, "x": 0.5, "y": 0.5, "w": 0.25, "h": 0.3},
                {"cls": "cell phone", "conf": 0.65, "x": 0.2, "y": 0.8, "w": 0.1, "h": 0.2},
            ],
        )
        validate_detection_packet(pkt)
        raw = encode_packet(pkt)
        decoded = json.loads(raw.decode("utf-8"))
        self.assertEqual(decoded["v"], 1)
        self.assertEqual(decoded["frame"], 42)
        self.assertEqual(len(decoded["detections"]), 2)

    def test_empty_detections_valid(self) -> None:
        pkt = build_detection_packet(frame=0, detections=[], ts=0.0)
        validate_detection_packet(pkt)

    def test_invalid_detection_packets_rejected(self) -> None:
        bad_cases = [
            {"v": 2, "frame": 0, "ts": 0.0, "detections": []},
            {"v": 1, "frame": -1, "ts": 0.0, "detections": []},
            {"v": 1, "frame": 0, "ts": 0.0},
            {
                "v": 1,
                "frame": 1,
                "ts": 1.0,
                "detections": [{"cls": "dog", "conf": 0.9, "x": 0.5, "y": 0.5, "w": 0.2, "h": 0.2}],
            },
            {
                "v": 1,
                "frame": 1,
                "ts": 1.0,
                "detections": [{"cls": "bottle", "conf": 1.2, "x": 0.5, "y": 0.5, "w": 0.2, "h": 0.2}],
            },
            {
                "v": 1,
                "frame": 1,
                "ts": 1.0,
                "detections": [{"cls": "bottle", "conf": 0.8, "x": 1.5, "y": 0.5, "w": 0.2, "h": 0.2}],
            },
            {
                "v": 1,
                "frame": 1,
                "ts": 1.0,
                "detections": [{"cls": "cup", "conf": 0.8, "x": 0.5, "y": 0.5, "w": -0.1, "h": 0.2}],
            },
            {
                "v": 1,
                "frame": 1,
                "ts": 1.0,
                "extra": True,
                "detections": [],
            },
        ]
        for payload in bad_cases:
            with self.assertRaises(ValueError, msg=f"Should reject {payload}"):
                validate_detection_packet(payload)


class TestEventSchema(unittest.TestCase):
    def test_valid_events(self) -> None:
        for payload in [
            {"v": 1, "event": "lock", "cls": "cup"},
            {"v": 1, "event": "hit", "cls": "bottle"},
            {"v": 1, "event": "idle", "cls": "cell phone"},
            {"v": 1, "event": "idle", "cls": ""},
        ]:
            validate_event_packet(payload)
            decoded = decode_event_packet(json.dumps(payload).encode("utf-8"))
            self.assertEqual(decoded, payload)

    def test_invalid_events_rejected(self) -> None:
        bad_payloads = [
            {"v": 2, "event": "lock", "cls": "cup"},
            {"v": 1, "event": "unknown", "cls": "cup"},
            {"v": 1, "event": "lock", "cls": ""},
            {"v": 1, "event": "hit", "cls": ""},
            {"v": 1, "event": "lock", "cls": "person"},
            {"v": 1, "event": "lock"},
        ]
        for payload in bad_payloads:
            with self.assertRaises(ValueError, msg=f"Should reject {payload}"):
                validate_event_packet(payload)

        with self.assertRaises(ValueError):
            decode_event_packet(b"{not-json")


if __name__ == "__main__":
    unittest.main()

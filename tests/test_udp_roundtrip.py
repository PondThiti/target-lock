"""UDP loopback round-trip and mock end-to-end contract tests."""

from __future__ import annotations

import json
import socket
import unittest

from bridge.detector import MockDetector
from bridge.main import BridgeApp
from bridge.protocol import validate_detection_packet
from bridge.serial_link import MockSerialLink


class _ContractHudHarness:
    """Reference harness mirroring godot_hud/scripts/hud_logic.gd contract rules."""

    LOCK_CONF = 0.6
    LOCK_DURATION = 1.0
    PACKET_TIMEOUT = 0.5

    def __init__(self, width: float = 1280.0, height: float = 720.0) -> None:
        self.width = width
        self.height = height
        self.detections: list[dict] = []
        self.time_since_packet = 0.0
        self.lock_timer = 0.0
        self.locking_cls = ""
        self.is_locked = False
        self.locked_cls = ""
        self.score = 0
        self.combo = 0

    def center_to_top_left(self, det: dict) -> tuple[float, float, float, float]:
        w = det["w"] * self.width
        h = det["h"] * self.height
        left = (det["x"] - det["w"] * 0.5) * self.width
        top = (det["y"] - det["h"] * 0.5) * self.height
        return left, top, w, h

    def on_packet(self, pkt: dict) -> None:
        validate_detection_packet(pkt)
        self.detections = list(pkt["detections"])
        self.time_since_packet = 0.0

    def step(self, dt: float, fire: bool = False) -> list[dict]:
        events: list[dict] = []
        self.time_since_packet += dt
        if self.time_since_packet >= self.PACKET_TIMEOUT:
            self.detections = []
            self.lock_timer = 0.0
            self.locking_cls = ""
            if self.is_locked:
                self.is_locked = False
                self.locked_cls = ""
                events.append({"v": 1, "event": "idle", "cls": ""})
            return events

        cx, cy = self.width * 0.5, self.height * 0.5
        target = None
        for det in self.detections:
            if det["conf"] < self.LOCK_CONF:
                continue
            left, top, w, h = self.center_to_top_left(det)
            if left <= cx <= left + w and top <= cy <= top + h:
                if target is None or det["conf"] > target["conf"]:
                    target = det

        if target is None:
            self.lock_timer = 0.0
            self.locking_cls = ""
            if self.is_locked:
                self.is_locked = False
                self.locked_cls = ""
                events.append({"v": 1, "event": "idle", "cls": ""})
        else:
            if target["cls"] != self.locking_cls:
                self.locking_cls = target["cls"]
                self.lock_timer = 0.0
                if self.is_locked:
                    self.is_locked = False
                    self.locked_cls = ""
                    events.append({"v": 1, "event": "idle", "cls": ""})
            self.lock_timer += dt
            if not self.is_locked and self.lock_timer >= self.LOCK_DURATION:
                self.is_locked = True
                self.locked_cls = target["cls"]
                events.append({"v": 1, "event": "lock", "cls": self.locked_cls})

        if fire:
            if self.is_locked:
                self.combo += 1
                self.score += 100 * self.combo
                events.append({"v": 1, "event": "hit", "cls": self.locked_cls})
            else:
                self.combo = 0
        return events


class TestUdpRoundTrip(unittest.TestCase):
    def test_mock_bridge_hud_serial_end_to_end(self) -> None:
        hud_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        hud_sock.bind(("127.0.0.1", 0))
        hud_sock.settimeout(1.0)
        hud_port = hud_sock.getsockname()[1]

        serial_sink = MockSerialLink()
        app = BridgeApp(
            detector=MockDetector(dwell_frames=60),
            serial_link=serial_sink,
            host="127.0.0.1",
            send_port=hud_port,
            recv_port=0,
            fps=60.0,
        )
        hud = _ContractHudHarness()

        try:
            app.start()
            bridge_recv_addr = ("127.0.0.1", app.recv_port)

            # 1) Stream 10 ticks * 0.1s = 1.0s to acquire lock, then fire twice for combo
            for tick in range(12):
                self.assertTrue(app.step())
                raw, _ = hud_sock.recvfrom(8192)
                pkt = json.loads(raw.decode("utf-8"))
                hud.on_packet(pkt)
                fire = tick in (10, 11)
                for ev in hud.step(0.1, fire=fire):
                    hud_sock.sendto(json.dumps(ev).encode("utf-8"), bridge_recv_addr)
                app.poll_events()

            self.assertTrue(hud.is_locked)
            self.assertEqual(hud.combo, 2)
            self.assertEqual(hud.score, 300)  # 100*1 + 100*2

            # 2) Inject malformed packet to ensure bridge ignores it cleanly
            hud_sock.sendto(b'{"v":99,"event":"bogus"}', bridge_recv_addr)
            app.poll_events()
            self.assertEqual(app.invalid_events, 1)

            # 3) Simulate 0.5s silence -> HUD clears boxes and emits IDLE
            for ev in hud.step(0.5, fire=False):
                hud_sock.sendto(json.dumps(ev).encode("utf-8"), bridge_recv_addr)
            app.poll_events()

            self.assertFalse(hud.is_locked)
            self.assertEqual(hud.detections, [])
            self.assertEqual(serial_sink.sent, ["LOCK\n", "HIT\n", "HIT\n", "IDLE\n"])
            self.assertEqual(app.stats["frames_sent"], 12)
            self.assertEqual(app.stats["events_received"], 4)
            self.assertEqual(app.stats["serial_sent"], 4)
        finally:
            app.stop()
            hud_sock.close()


if __name__ == "__main__":
    unittest.main()

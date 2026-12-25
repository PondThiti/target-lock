"""Mock serial and unplugged-board resilience tests."""

from __future__ import annotations

import tempfile
import unittest
from pathlib import Path

from bridge.serial_link import MockSerialLink, SerialLink


class _FakePort:
    def __init__(self, fail_after: int = 999) -> None:
        self.fail_after = fail_after
        self.writes: list[bytes] = []
        self.closed = False

    def write(self, data: bytes) -> int:
        if len(self.writes) >= self.fail_after:
            raise OSError("ESP32 USB cable unplugged")
        self.writes.append(data)
        return len(data)

    def flush(self) -> None:
        pass

    def close(self) -> None:
        self.closed = True


class TestMockAndResilientSerial(unittest.TestCase):
    def test_mock_serial_records_memory_and_log_file(self) -> None:
        with tempfile.TemporaryDirectory() as tmp:
            log_file = Path(tmp) / "serial.log"
            with MockSerialLink(log_path=str(log_file)) as sink:
                self.assertTrue(sink.is_connected)
                self.assertTrue(sink.send("LOCK\n"))
                self.assertTrue(sink.send("HIT"))
                self.assertTrue(sink.send("IDLE\n"))
                self.assertEqual(sink.sent, ["LOCK\n", "HIT\n", "IDLE\n"])
            self.assertFalse(sink.is_connected)
            self.assertFalse(sink.send("LOCK\n"))
            self.assertEqual(log_file.read_text(encoding="utf-8"), "LOCK\nHIT\nIDLE\n")

    def test_serial_link_survives_missing_port(self) -> None:
        link = SerialLink(port=None, baudrate=115200)
        self.assertFalse(link.is_connected)
        self.assertFalse(link.send("LOCK\n"))
        link.close()

    def test_serial_link_survives_unplug_and_reconnects(self) -> None:
        now = [100.0]
        attempts = [0]
        ports: list[_FakePort] = []

        def fake_factory(port: str, baudrate: int, timeout: float = 0.2) -> _FakePort:
            attempts[0] += 1
            if attempts[0] == 1:
                p = _FakePort(fail_after=1)
                ports.append(p)
                return p
            if attempts[0] == 2:
                raise OSError("Port COM9 not found")
            p = _FakePort(fail_after=10)
            ports.append(p)
            return p

        link = SerialLink(
            port="COM9",
            baudrate=115200,
            reconnect_interval=2.0,
            serial_factory=fake_factory,
            clock=lambda: now[0],
        )

        # First write succeeds on initial connection
        self.assertTrue(link.send("LOCK\n"))
        self.assertTrue(link.is_connected)
        self.assertEqual(ports[0].writes, [b"LOCK\n"])

        # Second write triggers simulated cable unplug -> returns False, no crash
        self.assertFalse(link.send("HIT\n"))
        self.assertFalse(link.is_connected)
        self.assertTrue(ports[0].closed)

        # Before reconnect_interval elapses, does not hammer factory
        now[0] += 0.5
        self.assertFalse(link.send("IDLE\n"))
        self.assertEqual(attempts[0], 1)

        # After reconnect_interval, attempt #2 fails gracefully
        now[0] += 2.0
        self.assertFalse(link.send("IDLE\n"))
        self.assertEqual(attempts[0], 2)

        # After next reconnect_interval, board is plugged back in and succeeds
        now[0] += 2.5
        self.assertTrue(link.send("LOCK\n"))
        self.assertTrue(link.is_connected)
        self.assertEqual(attempts[0], 3)
        self.assertEqual(ports[1].writes, [b"LOCK\n"])
        link.close()


if __name__ == "__main__":
    unittest.main()

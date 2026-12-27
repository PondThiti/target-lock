"""Mock serial, unplugged-board resilience, timeout, and bare ESP32 contract tests."""

from __future__ import annotations

import re
import tempfile
import unittest
from pathlib import Path

from bridge.serial_link import MockSerialLink, SerialLink

_FIRMWARE_INO = Path(__file__).resolve().parents[1] / "esp32_firmware" / "esp32_firmware.ino"


class _FakePort:
    def __init__(self, fail_after: int = 999, fail_exc: Exception | None = None) -> None:
        self.fail_after = fail_after
        self.fail_exc = fail_exc or OSError("ESP32 USB cable unplugged")
        self.writes: list[bytes] = []
        self.closed = False

    def write(self, data: bytes) -> int:
        if len(self.writes) >= self.fail_after:
            raise self.fail_exc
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

    def test_serial_link_relays_lock_hit_idle_and_handles_write_timeout(self) -> None:
        now = [10.0]
        captured_kwargs: list[dict[str, object]] = []
        ports: list[_FakePort] = []

        def fake_factory(
            port: str,
            baudrate: int,
            timeout: float = 0.0,
            write_timeout: float = 0.0,
        ) -> _FakePort:
            captured_kwargs.append(
                {
                    "port": port,
                    "baudrate": baudrate,
                    "timeout": timeout,
                    "write_timeout": write_timeout,
                }
            )
            fail_after = 3 if len(ports) == 0 else 10
            p = _FakePort(
                fail_after=fail_after,
                fail_exc=TimeoutError("Serial write timed out"),
            )
            ports.append(p)
            return p

        with SerialLink(
            port="COM3",
            baudrate=115200,
            reconnect_interval=2.0,
            timeout=0.25,
            serial_factory=fake_factory,
            clock=lambda: now[0],
        ) as link:
            self.assertEqual(
                captured_kwargs[0],
                {"port": "COM3", "baudrate": 115200, "timeout": 0.25, "write_timeout": 0.25},
            )
            self.assertTrue(link.send("LOCK\n"))
            self.assertTrue(link.send("HIT"))
            self.assertTrue(link.send("IDLE\n"))
            self.assertEqual(ports[0].writes, [b"LOCK\n", b"HIT\n", b"IDLE\n"])

            # Fourth write raises TimeoutError -> closed cleanly without crashing
            self.assertFalse(link.send("LOCK\n"))
            self.assertFalse(link.is_connected)
            self.assertTrue(ports[0].closed)

            # Respects reconnect_interval before retrying
            now[0] += 1.0
            self.assertFalse(link.send("IDLE\n"))
            self.assertEqual(len(ports), 1)

            # Reconnects cleanly after reconnect_interval elapses
            now[0] += 1.5
            self.assertTrue(link.send("IDLE\n"))
            self.assertTrue(link.is_connected)
            self.assertEqual(len(ports), 2)
            self.assertEqual(ports[1].writes, [b"IDLE\n"])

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

    def test_bare_esp32_firmware_contract_no_servo_or_blocking_delay(self) -> None:
        src = _FIRMWARE_INO.read_text(encoding="utf-8")

        # Bare ESP32 onboard LED only, zero external servo/buzzer libraries or pins
        self.assertIn("#define LED_PIN 2", src)
        for forbidden in ("ESP32Servo", "PIN_SERVO", "PIN_BUZZER", "tone(", "noTone("):
            self.assertNotIn(forbidden, src, msg=f"Forbidden external actuator token: {forbidden}")

        # Strip comments before checking for blocking delay() calls
        code_no_comments = re.sub(r"/\*.*?\*/", "", src, flags=re.DOTALL)
        code_no_comments = re.sub(r"//.*", "", code_no_comments)
        self.assertNotRegex(code_no_comments, r"\bdelay\s*\(")
        self.assertIn("millis()", code_no_comments)

        # Contract v1 commands, ACKs, startup banner, and watchdog timeout
        for token in (
            '"LOCK"',
            '"HIT"',
            '"IDLE"',
            '"READY"',
            '"ACK:LOCK"',
            '"ACK:HIT"',
            '"ACK:IDLE"',
            '"IDLE_TIMEOUT"',
            "WATCHDOG_TIMEOUT_MS",
            "HIT_BLINK_ON_MS",
            "HIT_BLINK_OFF_MS",
        ):
            self.assertIn(token, code_no_comments, msg=f"Missing firmware token: {token}")


if __name__ == "__main__":
    unittest.main()

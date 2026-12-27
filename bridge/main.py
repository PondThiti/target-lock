"""CLI entry point and BridgeApp relaying YOLO26 <-> Godot UDP <-> ESP32 Serial."""

from __future__ import annotations

import argparse
import logging
import socket
import time
from typing import Any, Protocol, Sequence

from .detector import WAIT_FOR_FRAME, GodotYoloDetector, MockDetector, YoloDetector
from .godot_source import DEFAULT_GODOT_FRAME_HOST, DEFAULT_GODOT_FRAME_PORT
from .protocol import (
    DEFAULT_HOST,
    DEFAULT_RECV_PORT,
    DEFAULT_SEND_PORT,
    build_detection_packet,
    decode_event_packet,
    encode_packet,
    event_to_serial_command,
)
from .serial_link import MockSerialLink, SerialLink

logger = logging.getLogger(__name__)


class DetectionSource(Protocol):
    def next_detections(self) -> list[dict[str, Any]] | None: ...
    def close(self) -> None: ...


class SerialSink(Protocol):
    def send(self, cmd: str) -> bool: ...
    def close(self) -> None: ...


class BridgeApp:
    """Stateless UDP/Serial relay bridge with zero game logic."""

    def __init__(
        self,
        detector: DetectionSource,
        serial_link: SerialSink,
        host: str = DEFAULT_HOST,
        send_port: int = DEFAULT_SEND_PORT,
        recv_port: int = DEFAULT_RECV_PORT,
        fps: float = 30.0,
        max_frames: int = 0,
    ) -> None:
        self.detector = detector
        self.serial_link = serial_link
        self.host = host
        self.send_port = int(send_port)
        self.recv_port = int(recv_port)
        self.fps = float(fps)
        self.max_frames = int(max_frames)

        self.frames_sent: int = 0
        self.events_received: int = 0
        self.serial_sent: int = 0
        self.invalid_events: int = 0

        self._send_sock: socket.socket | None = None
        self._recv_sock: socket.socket | None = None
        self._running: bool = False

    @property
    def is_running(self) -> bool:
        return self._running

    @property
    def stats(self) -> dict[str, int]:
        return {
            "frames_sent": self.frames_sent,
            "events_received": self.events_received,
            "serial_sent": self.serial_sent,
        }

    def start(self) -> None:
        if self._running:
            return

        send_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        recv_sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        try:
            recv_sock.bind((self.host, self.recv_port))
            recv_sock.setblocking(False)
            self.recv_port = int(recv_sock.getsockname()[1])
        except Exception:
            send_sock.close()
            recv_sock.close()
            raise

        self._send_sock = send_sock
        self._recv_sock = recv_sock
        self._running = True

    def poll_events(self) -> int:
        """Drain all pending non-blocking UDP event packets and relay to serial."""
        if self._recv_sock is None:
            return 0

        processed = 0
        while True:
            try:
                raw, _addr = self._recv_sock.recvfrom(4096)
            except BlockingIOError:
                break
            except ConnectionResetError:
                continue
            except OSError as exc:
                logger.warning("UDP receive error on port %d: %s", self.recv_port, exc)
                break

            try:
                event_pkt = decode_event_packet(raw)
                cmd = event_to_serial_command(event_pkt["event"])
            except ValueError as exc:
                self.invalid_events += 1
                logger.warning("Dropped invalid UDP event packet: %s", exc)
                continue

            self.events_received += 1
            processed += 1
            if self.serial_link.send(cmd):
                self.serial_sent += 1

        return processed

    def step(self) -> bool:
        """Execute one detection-send and event-relay cycle."""
        if not self._running:
            self.start()

        self.poll_events()

        if self.max_frames > 0 and self.frames_sent >= self.max_frames:
            return False

        detections = self.detector.next_detections()
        if detections is WAIT_FOR_FRAME:
            self.poll_events()
            return True
        if detections is None:
            return False

        packet = build_detection_packet(frame=self.frames_sent, detections=detections)
        raw = encode_packet(packet)

        assert self._send_sock is not None
        try:
            self._send_sock.sendto(raw, (self.host, self.send_port))
        except OSError as exc:
            logger.warning("UDP send failed to %s:%d: %s", self.host, self.send_port, exc)
            return False

        self.frames_sent += 1
        self.poll_events()
        return True

    def run(self) -> dict[str, int]:
        """Run the bridge loop until EOF, max_frames reached, or KeyboardInterrupt."""
        self.start()
        frame_period = (1.0 / self.fps) if self.fps > 0.0 else 0.0

        try:
            while self._running:
                t0 = time.monotonic()
                if not self.step():
                    break
                if self.max_frames > 0 and self.frames_sent >= self.max_frames:
                    break

                if frame_period > 0.0:
                    while self._running:
                        remaining = frame_period - (time.monotonic() - t0)
                        if remaining <= 0.0:
                            break
                        time.sleep(min(remaining, 0.01))
                        self.poll_events()
        except KeyboardInterrupt:
            logger.info("Bridge stopped by KeyboardInterrupt")
        finally:
            self.stop()

        return self.stats

    def stop(self) -> None:
        self._running = False

        if self._send_sock is not None:
            try:
                self._send_sock.close()
            finally:
                self._send_sock = None

        if self._recv_sock is not None:
            try:
                self._recv_sock.close()
            finally:
                self._recv_sock = None

        try:
            self.detector.close()
        except Exception:
            pass

        try:
            self.serial_link.close()
        except Exception:
            pass


def build_arg_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="python -m bridge.main",
        description="YOLO26 -> Godot UDP -> ESP32 serial relay bridge",
    )
    parser.add_argument(
        "--source",
        default="0",
        help="Camera index, video path, or 'godot' for live Godot clean viewport stream",
    )
    parser.add_argument(
        "--godot-frame-host",
        default=DEFAULT_GODOT_FRAME_HOST,
        help="TCP bind host when --source godot is used",
    )
    parser.add_argument(
        "--godot-frame-port",
        type=int,
        default=DEFAULT_GODOT_FRAME_PORT,
        help="TCP bind port when --source godot is used",
    )
    parser.add_argument("--weights", default="yolo26n.pt", help="YOLO weights path")
    parser.add_argument("--conf", type=float, default=0.25, help="Detection confidence")
    parser.add_argument(
        "--mock-detections",
        action="store_true",
        help="Use deterministic MockDetector instead of camera/YOLO",
    )
    parser.add_argument(
        "--mock-serial",
        action="store_true",
        help="Use MockSerialLink instead of real ESP32 serial port",
    )
    parser.add_argument(
        "--mock-serial-log",
        default=None,
        help="Optional log file path for MockSerialLink commands",
    )
    parser.add_argument(
        "--serial-port",
        default=None,
        help="ESP32 serial port (e.g. COM3 or /dev/ttyUSB0)",
    )
    parser.add_argument("--baud", type=int, default=115200, help="Serial baudrate")
    parser.add_argument("--host", default=DEFAULT_HOST, help="UDP host")
    parser.add_argument(
        "--send-port",
        type=int,
        default=DEFAULT_SEND_PORT,
        help="UDP port for Python -> Godot detections",
    )
    parser.add_argument(
        "--recv-port",
        type=int,
        default=DEFAULT_RECV_PORT,
        help="UDP port for Godot -> Python events",
    )
    parser.add_argument("--fps", type=float, default=30.0, help="Target send rate")
    parser.add_argument(
        "--max-frames",
        type=int,
        default=0,
        help="Maximum detection frames to send (0 = infinite)",
    )
    return parser


def main(argv: Sequence[str] | None = None) -> int:
    args = build_arg_parser().parse_args(argv)
    logging.basicConfig(
        level=logging.INFO,
        format="%(asctime)s [%(levelname)s] %(name)s: %(message)s",
    )

    detector: DetectionSource
    source_is_godot = isinstance(args.source, str) and args.source.strip().lower() == "godot"
    if source_is_godot and args.mock_detections:
        mock_det = MockDetector()
        detector = GodotYoloDetector(
            host=args.godot_frame_host,
            port=args.godot_frame_port,
            predictor=lambda _frame: mock_det.next_detections(),
        )
    elif source_is_godot:
        detector = GodotYoloDetector(
            host=args.godot_frame_host,
            port=args.godot_frame_port,
            weights=args.weights,
            conf=args.conf,
        )
    elif args.mock_detections:
        detector = MockDetector()
    else:
        detector = YoloDetector(
            source=args.source,
            weights=args.weights,
            conf=args.conf,
        )

    serial_link: SerialSink
    if args.mock_serial:
        serial_link = MockSerialLink(log_path=args.mock_serial_log)
    else:
        serial_link = SerialLink(port=args.serial_port, baudrate=args.baud)

    app = BridgeApp(
        detector=detector,
        serial_link=serial_link,
        host=args.host,
        send_port=args.send_port,
        recv_port=args.recv_port,
        fps=args.fps,
        max_frames=args.max_frames,
    )
    stats = app.run()
    logger.info(
        "Bridge finished: frames_sent=%d events_received=%d serial_sent=%d",
        stats["frames_sent"],
        stats["events_received"],
        stats["serial_sent"],
    )
    return 0


if __name__ == "__main__":
    raise SystemExit(main())

"""Local TCP length-prefixed JPEG frame receiver for Godot 4 CleanViewport."""

from __future__ import annotations

import logging
import socket
import struct
import threading
from typing import Any

import numpy as np

logger = logging.getLogger(__name__)

DEFAULT_GODOT_FRAME_HOST: str = "127.0.0.1"
DEFAULT_GODOT_FRAME_PORT: int = 5007
MAX_JPEG_FRAME_BYTES: int = 4 * 1024 * 1024
_HEADER_STRUCT = struct.Struct("!I")


def encode_jpeg_frame(jpeg_bytes: bytes) -> bytes:
    """Pack raw JPEG bytes with a 4-byte big-endian length header."""
    if not isinstance(jpeg_bytes, (bytes, bytearray)):
        raise TypeError("jpeg_bytes must be bytes")
    payload = bytes(jpeg_bytes)
    n = len(payload)
    if n <= 0 or n > MAX_JPEG_FRAME_BYTES:
        raise ValueError(
            f"JPEG frame size must be in 1..{MAX_JPEG_FRAME_BYTES} bytes, got {n}"
        )
    return _HEADER_STRUCT.pack(n) + payload


def decode_jpeg_bytes(jpeg_bytes: bytes) -> np.ndarray | None:
    """Decode raw JPEG bytes into a BGR numpy ndarray matching OpenCV format."""
    if not jpeg_bytes:
        return None
    import cv2

    buf = np.frombuffer(jpeg_bytes, dtype=np.uint8)
    frame = cv2.imdecode(buf, cv2.IMREAD_COLOR)
    if frame is None or frame.size == 0:
        return None
    return frame


def _recv_exact(conn: socket.socket, n_bytes: int, stop_event: threading.Event) -> bytes | None:
    chunks: list[bytes] = []
    remaining = n_bytes
    while remaining > 0 and not stop_event.is_set():
        try:
            chunk = conn.recv(min(remaining, 65536))
        except socket.timeout:
            continue
        except OSError:
            return None
        if not chunk:
            return None
        chunks.append(chunk)
        remaining -= len(chunk)
    if remaining != 0:
        return None
    return b"".join(chunks)


class GodotFrameReceiver:
    """Background TCP receiver that retains only the newest JPEG frame.

    Keeping only the most recent frame ensures zero queue buildup and sub-frame
    latency when Godot renders faster than YOLO inference.
    """

    def __init__(
        self,
        host: str = DEFAULT_GODOT_FRAME_HOST,
        port: int = DEFAULT_GODOT_FRAME_PORT,
    ) -> None:
        self.host: str = host
        self._requested_port: int = int(port)
        self._bound_port: int = int(port)

        self._server_sock: socket.socket | None = None
        self._client_sock: socket.socket | None = None
        self._thread: threading.Thread | None = None
        self._stop_event = threading.Event()
        self._lock = threading.Lock()
        self._cond = threading.Condition(self._lock)

        self._latest_jpeg: bytes | None = None
        self._frame_seq: int = 0
        self._consumed_seq: int = 0
        self._connected: bool = False

    @property
    def port(self) -> int:
        return self._bound_port

    @property
    def frames_received(self) -> int:
        with self._lock:
            return self._frame_seq

    @property
    def is_connected(self) -> bool:
        with self._lock:
            return self._connected

    def start(self) -> None:
        if self._server_sock is not None:
            return

        srv = socket.socket(socket.AF_INET, socket.SOCK_STREAM)
        srv.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
        try:
            srv.bind((self.host, self._requested_port))
            srv.listen(2)
            srv.settimeout(0.2)
            self._bound_port = int(srv.getsockname()[1])
        except Exception:
            srv.close()
            raise

        self._stop_event.clear()
        self._server_sock = srv
        self._thread = threading.Thread(
            target=self._serve_loop,
            args=(srv,),
            name="GodotFrameReceiver",
            daemon=True,
        )
        self._thread.start()
        logger.info(
            "Listening for Godot clean viewport frames on tcp://%s:%d",
            self.host,
            self._bound_port,
        )

    def _serve_loop(self, srv: socket.socket) -> None:
        while not self._stop_event.is_set():
            try:
                conn, addr = srv.accept()
            except socket.timeout:
                continue
            except OSError:
                break

            logger.info("Godot clean viewport connected from %s:%d", addr[0], addr[1])
            with self._lock:
                self._client_sock = conn
                self._connected = True
            conn.settimeout(0.25)

            try:
                while not self._stop_event.is_set():
                    header = _recv_exact(conn, _HEADER_STRUCT.size, self._stop_event)
                    if header is None:
                        break
                    (frame_len,) = _HEADER_STRUCT.unpack(header)
                    if frame_len <= 0 or frame_len > MAX_JPEG_FRAME_BYTES:
                        logger.warning(
                            "Invalid Godot JPEG frame length %d; resetting connection",
                            frame_len,
                        )
                        break
                    payload = _recv_exact(conn, frame_len, self._stop_event)
                    if payload is None:
                        break
                    with self._cond:
                        self._latest_jpeg = payload
                        self._frame_seq += 1
                        self._cond.notify_all()
            finally:
                with self._lock:
                    self._connected = False
                    if self._client_sock is conn:
                        self._client_sock = None
                try:
                    conn.close()
                except OSError:
                    pass
                logger.info("Godot clean viewport disconnected; waiting for reconnect")

    def read_latest_frame(self, timeout: float = 0.05) -> np.ndarray | None:
        """Wait up to ``timeout`` seconds for a newer frame and return BGR ndarray."""
        self.start()
        raw_jpeg: bytes | None = None
        with self._cond:
            if self._frame_seq == self._consumed_seq and not self._stop_event.is_set():
                self._cond.wait(timeout=max(0.0, float(timeout)))
            if self._frame_seq > self._consumed_seq and self._latest_jpeg is not None:
                raw_jpeg = self._latest_jpeg
                self._consumed_seq = self._frame_seq

        if raw_jpeg is None:
            return None

        frame = decode_jpeg_bytes(raw_jpeg)
        if frame is None:
            logger.warning("Dropped corrupt JPEG frame from Godot stream")
            return None
        return frame

    def close(self) -> None:
        self._stop_event.set()
        with self._cond:
            self._connected = False
            self._cond.notify_all()
            client = self._client_sock
            self._client_sock = None

        if client is not None:
            try:
                client.close()
            except OSError:
                pass

        srv = self._server_sock
        self._server_sock = None
        if srv is not None:
            try:
                srv.close()
            except OSError:
                pass

        if self._thread is not None and self._thread.is_alive():
            self._thread.join(timeout=1.0)
        self._thread = None

    def __enter__(self) -> GodotFrameReceiver:
        self.start()
        return self

    def __exit__(self, *_exc: Any) -> None:
        self.close()

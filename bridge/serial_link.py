"""Serial link abstraction with non-crashing reconnect and hardware-free mock."""

from __future__ import annotations

import inspect
import logging
import math
import time
from pathlib import Path
from typing import Any, Callable, TextIO

logger = logging.getLogger(__name__)


def _normalize_line(cmd: str) -> str:
    if not isinstance(cmd, str):
        raise TypeError(f"Serial command must be str, got {type(cmd).__name__}")
    return cmd if cmd.endswith("\n") else f"{cmd}\n"


def _default_serial_factory(port: str, baudrate: int, timeout: float) -> Any:
    """Lazy-import pyserial only when a real serial connection is requested."""
    import serial  # type: ignore[import-untyped]

    return serial.Serial(
        port=port,
        baudrate=baudrate,
        timeout=timeout,
        write_timeout=timeout,
    )


def _invoke_factory(
    factory: Callable[..., Any],
    port: str,
    baudrate: int,
    timeout: float,
) -> Any:
    """Call an injected serial_factory using only parameters it declares."""
    kwargs: dict[str, Any] = {}
    try:
        params = inspect.signature(factory).parameters
    except (TypeError, ValueError):
        params = {}

    if "timeout" in params:
        kwargs["timeout"] = timeout
    if "write_timeout" in params:
        kwargs["write_timeout"] = timeout
    return factory(port, baudrate, **kwargs)


class MockSerialLink:
    """In-memory and optional file-backed serial sink for hardware-free testing."""

    def __init__(self, log_path: str | None = None) -> None:
        self.log_path: Path | None = Path(log_path) if log_path else None
        self.sent: list[str] = []
        self._closed: bool = False
        self._file: TextIO | None = None
        if self.log_path is not None:
            if self.log_path.parent and str(self.log_path.parent) not in ("", "."):
                self.log_path.parent.mkdir(parents=True, exist_ok=True)
            self._file = self.log_path.open("a", encoding="utf-8")

    @property
    def is_connected(self) -> bool:
        return not self._closed

    def send(self, cmd: str) -> bool:
        line = _normalize_line(cmd)
        if self._closed:
            return False
        self.sent.append(line)
        if self._file is not None:
            self._file.write(line)
            self._file.flush()
        return True

    def close(self) -> None:
        self._closed = True
        if self._file is not None:
            try:
                self._file.close()
            finally:
                self._file = None

    def __enter__(self) -> MockSerialLink:
        return self

    def __exit__(self, *_exc: Any) -> None:
        self.close()


class SerialLink:
    """Resilient serial writer that survives missing ports and cable disconnects."""

    def __init__(
        self,
        port: str | None,
        baudrate: int = 115200,
        reconnect_interval: float = 2.0,
        serial_factory: Callable[..., Any] | None = None,
        timeout: float = 0.2,
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        self.port: str | None = port
        self.baudrate: int = baudrate
        self.reconnect_interval: float = max(0.0, float(reconnect_interval))
        self.timeout: float = timeout
        self._serial_factory = serial_factory
        self._clock = clock

        self._conn: Any | None = None
        self._last_attempt_ts: float = -math.inf
        self._last_warn_ts: float = -math.inf

        if self.port:
            self._try_connect(force=True)

    @property
    def is_connected(self) -> bool:
        if self._conn is None:
            return False
        return bool(getattr(self._conn, "is_open", True))

    def _warn_rate_limited(self, message: str, *args: Any) -> None:
        now = self._clock()
        interval = self.reconnect_interval if self.reconnect_interval > 0.0 else 1.0
        if now - self._last_warn_ts >= interval:
            self._last_warn_ts = now
            logger.warning(message, *args)

    def _close_handle(self) -> None:
        conn = self._conn
        self._conn = None
        if conn is not None:
            try:
                conn.close()
            except Exception:
                pass

    def _try_connect(self, force: bool = False) -> bool:
        if self.is_connected:
            return True
        if self._conn is not None:
            self._close_handle()
        if not self.port:
            self._warn_rate_limited("Serial port is not configured; dropping command")
            return False

        now = self._clock()
        if not force and (now - self._last_attempt_ts) < self.reconnect_interval:
            return False

        self._last_attempt_ts = now
        try:
            if self._serial_factory is None:
                conn = _default_serial_factory(self.port, self.baudrate, self.timeout)
            else:
                conn = _invoke_factory(
                    self._serial_factory,
                    self.port,
                    self.baudrate,
                    self.timeout,
                )
            if conn is None:
                raise OSError(f"Serial factory returned None for {self.port!r}")
            self._conn = conn
            logger.info("Connected to serial port %s @ %d baud", self.port, self.baudrate)
            return True
        except ImportError as exc:
            self._warn_rate_limited(
                "pyserial is not installed (%s); serial relay disabled", exc
            )
            return False
        except Exception as exc:
            self._warn_rate_limited(
                "Failed to open serial port %s: %s", self.port, exc
            )
            self._close_handle()
            return False

    def send(self, cmd: str) -> bool:
        line = _normalize_line(cmd)
        if not self.is_connected and not self._try_connect():
            return False

        conn = self._conn
        if conn is None:
            return False

        try:
            conn.write(line.encode("utf-8"))
            if hasattr(conn, "flush"):
                conn.flush()
            return True
        except Exception as exc:
            self._warn_rate_limited(
                "Serial write failed on %s (%s); closing handle for reconnect",
                self.port,
                exc,
            )
            self._close_handle()
            self._last_attempt_ts = self._clock()
            return False

    def close(self) -> None:
        self._close_handle()

    def __enter__(self) -> SerialLink:
        return self

    def __exit__(self, *_exc: Any) -> None:
        self.close()

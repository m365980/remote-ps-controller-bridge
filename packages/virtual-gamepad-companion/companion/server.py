"""Asyncio UDP IPC listener bridging VirtualGamepadDriver frames to a backend."""

from __future__ import annotations

import asyncio
import logging
import struct
import threading
import time
from dataclasses import dataclass

from .backends import VirtualGamepadBackend
from .protocol import (
    DEFAULT_HOST,
    DEFAULT_PORT,
    DEFAULT_WATCHDOG_MS,
    FrameHeaderError,
    FrameLengthError,
    FrameValidationError,
    VirtualGamepadFrame,
    decode_frame,
)
from .watchdog import DeadManWatchdog

logger = logging.getLogger(__name__)

# Optional 8-byte ACK format: magic "VA" (0x4156 LE), status (0=ok, 1=error),
# reserved uint8, uint32 LE sequenceNumber.
ACK_MAGIC = 0x4156
_ACK_STRUCT = struct.Struct("<HBBI")


@dataclass(frozen=True, slots=True)
class ServerStats:
    datagrams_received: int
    frames_applied: int
    neutral_frames_received: int
    length_errors: int
    header_errors: int
    validation_errors: int
    watchdog_resets: int
    last_sequence_number: int | None
    last_frame_age_ms: float | None


class _CompanionDatagramProtocol(asyncio.DatagramProtocol):
    def __init__(self, server: CompanionUdpServer) -> None:
        self._server = server

    def connection_made(self, transport: asyncio.BaseTransport) -> None:
        self._server._on_transport_ready(transport)  # type: ignore[arg-type]

    def datagram_received(self, data: bytes, addr: tuple[str | int, ...]) -> None:
        self._server._handle_datagram(data, addr)

    def error_received(self, exc: Exception) -> None:
        logger.warning("UDP socket error received: %s", exc)


class CompanionUdpServer:
    """Receives 48-byte LE binary frames over UDP and feeds them to a backend."""

    def __init__(
        self,
        backend: VirtualGamepadBackend,
        *,
        host: str = DEFAULT_HOST,
        port: int = DEFAULT_PORT,
        watchdog_ms: float = DEFAULT_WATCHDOG_MS,
        strict: bool = True,
        enable_ack: bool = False,
        verbose: bool = False,
    ) -> None:
        self._backend = backend
        self._host = host
        self._port = port
        self._strict = strict
        self._enable_ack = enable_ack
        self._verbose = verbose

        self._transport: asyncio.DatagramTransport | None = None
        self._bound_address: tuple[str, int] | None = None
        self._running = False

        self._stats_lock = threading.Lock()
        self._datagrams_received = 0
        self._frames_applied = 0
        self._neutral_frames_received = 0
        self._length_errors = 0
        self._header_errors = 0
        self._validation_errors = 0
        self._watchdog_resets = 0
        self._last_sequence_number: int | None = None
        self._last_frame_time: float | None = None

        self._watchdog = DeadManWatchdog(
            timeout_ms=watchdog_ms,
            on_timeout=self._on_watchdog_timeout,
            reason="watchdog_timeout",
        )

    @property
    def bound_address(self) -> tuple[str, int] | None:
        return self._bound_address

    @property
    def is_running(self) -> bool:
        return self._running

    @property
    def watchdog_ms(self) -> float:
        return self._watchdog.timeout_ms

    def get_stats(self) -> ServerStats:
        with self._stats_lock:
            age_ms = (
                None
                if self._last_frame_time is None
                else (time.monotonic() - self._last_frame_time) * 1000.0
            )
            return ServerStats(
                datagrams_received=self._datagrams_received,
                frames_applied=self._frames_applied,
                neutral_frames_received=self._neutral_frames_received,
                length_errors=self._length_errors,
                header_errors=self._header_errors,
                validation_errors=self._validation_errors,
                watchdog_resets=self._watchdog_resets,
                last_sequence_number=self._last_sequence_number,
                last_frame_age_ms=age_ms,
            )

    async def start(self) -> tuple[str, int]:
        if self._running:
            assert self._bound_address is not None
            return self._bound_address

        self._backend.open()
        loop = asyncio.get_running_loop()
        try:
            transport, _ = await loop.create_datagram_endpoint(
                lambda: _CompanionDatagramProtocol(self),
                local_addr=(self._host, self._port),
            )
        except Exception:
            self._backend.close()
            raise

        self._transport = transport
        sockname = transport.get_extra_info("sockname")
        self._bound_address = (str(sockname[0]), int(sockname[1]))
        self._running = True
        self._watchdog.start()
        logger.info(
            "Listening on udp://%s:%d (backend=%s, watchdog=%.0fms, strict=%s, ack=%s)",
            self._bound_address[0],
            self._bound_address[1],
            self._backend.name,
            self._watchdog.timeout_ms,
            self._strict,
            self._enable_ack,
        )
        return self._bound_address

    async def stop(self) -> None:
        if not self._running and self._transport is None:
            return
        self._running = False
        self._watchdog.stop()

        transport = self._transport
        self._transport = None
        if transport is not None:
            transport.close()

        self._backend.apply_neutral(reason="shutdown")
        self._backend.close()
        logger.info("Companion UDP server stopped cleanly.")

    def _on_transport_ready(self, transport: asyncio.DatagramTransport) -> None:
        self._transport = transport

    def _on_watchdog_timeout(self, reason: str) -> None:
        with self._stats_lock:
            self._watchdog_resets += 1
        logger.warning("Dead-man watchdog triggered (%s); forcing neutral safe state.", reason)
        self._backend.apply_neutral(reason=reason)

    def _send_ack(self, addr: tuple[str | int, ...], status: int, seq: int) -> None:
        if not self._enable_ack or self._transport is None:
            return
        try:
            self._transport.sendto(_ACK_STRUCT.pack(ACK_MAGIC, status, 0, seq & 0xFFFFFFFF), addr)
        except OSError:
            pass

    def _handle_datagram(self, data: bytes, addr: tuple[str | int, ...]) -> None:
        with self._stats_lock:
            self._datagrams_received += 1

        try:
            frame: VirtualGamepadFrame = decode_frame(data, strict=self._strict)
        except FrameLengthError as exc:
            with self._stats_lock:
                self._length_errors += 1
            logger.debug("Dropped datagram from %s: %s", addr, exc)
            self._send_ack(addr, 1, 0)
            return
        except FrameHeaderError as exc:
            with self._stats_lock:
                self._header_errors += 1
            logger.debug("Dropped datagram from %s: %s", addr, exc)
            self._send_ack(addr, 1, 0)
            return
        except FrameValidationError as exc:
            with self._stats_lock:
                self._validation_errors += 1
            logger.debug("Dropped invalid frame from %s: %s", addr, exc)
            self._send_ack(addr, 1, 0)
            return

        if frame.is_neutral_safe_state:
            # Explicit neutral frames reset the controller and disarm the watchdog
            # until the next active input arrives so idle sessions don't re-trip it.
            self._watchdog.disarm()
            self._backend.apply_frame(frame)
            with self._stats_lock:
                self._frames_applied += 1
                self._neutral_frames_received += 1
                self._last_sequence_number = frame.sequence_number
                self._last_frame_time = time.monotonic()
        else:
            self._watchdog.kick()
            self._backend.apply_frame(frame)
            with self._stats_lock:
                self._frames_applied += 1
                self._last_sequence_number = frame.sequence_number
                self._last_frame_time = time.monotonic()

        if self._verbose:
            logger.info(
                "seq=%d btn=0x%06x ls=(%d,%d) rs=(%d,%d) l2=%d r2=%d neutral=%s",
                frame.sequence_number,
                frame.buttons,
                frame.left_stick_x,
                frame.left_stick_y,
                frame.right_stick_x,
                frame.right_stick_y,
                frame.l2_trigger,
                frame.r2_trigger,
                frame.is_neutral_safe_state,
            )

        self._send_ack(addr, 0, frame.sequence_number)

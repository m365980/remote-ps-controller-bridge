"""Watchdog, localhost UDP server, and CLI tests."""

from __future__ import annotations

import asyncio
import socket
import struct
import time
import unittest

from companion.backends import LoopbackRecorderBackend
from companion.cli import build_parser
from companion.protocol import (
    ACCEL_ONE_G_RAW,
    Buttons,
    ControllerType,
    MotionVector,
    TouchPoint,
    VirtualGamepadFrame,
    create_neutral_frame,
    encode_frame,
)
from companion.server import ACK_MAGIC, CompanionUdpServer
from companion.watchdog import DeadManWatchdog


def _active_frame(seq: int, buttons: int = int(Buttons.CROSS)) -> VirtualGamepadFrame:
    return VirtualGamepadFrame(
        sequence_number=seq,
        buttons=buttons,
        left_stick_x=12345,
        left_stick_y=-12345,
        right_stick_x=0,
        right_stick_y=0,
        l2_trigger=200,
        r2_trigger=100,
        touch0=TouchPoint(active=True, id=3, x=100, y=200),
        touch1=TouchPoint(active=False, id=0, x=0, y=0),
        gyro=MotionVector(x=10, y=-20, z=30),
        accel=MotionVector(x=0, y=ACCEL_ONE_G_RAW, z=0),
        controller_type=int(ControllerType.DUALSENSE),
        is_neutral_safe_state=False,
    )


class WatchdogTests(unittest.TestCase):
    def test_fires_once_after_timeout_and_rearms_on_kick(self) -> None:
        events: list[str] = []
        wd = DeadManWatchdog(timeout_ms=50, on_timeout=events.append, poll_interval_ms=5)
        wd.start()
        try:
            # Before first kick, watchdog stays disarmed.
            time.sleep(0.09)
            self.assertEqual(events, [])

            wd.kick()
            time.sleep(0.09)
            self.assertEqual(len(events), 1)
            self.assertEqual(wd.trip_count, 1)

            # Should not fire repeatedly while still idle.
            time.sleep(0.09)
            self.assertEqual(len(events), 1)

            # Re-arm with a fresh kick -> fires again after timeout.
            wd.kick()
            time.sleep(0.09)
            self.assertEqual(len(events), 2)
        finally:
            wd.stop()
        self.assertFalse(wd.is_running)

    def test_invalid_timeout_rejected(self) -> None:
        with self.assertRaises(ValueError):
            DeadManWatchdog(timeout_ms=0)


class ServerUdpLoopbackTests(unittest.IsolatedAsyncioTestCase):
    async def test_receives_frames_rejects_bad_packets_and_triggers_120ms_watchdog(self) -> None:
        backend = LoopbackRecorderBackend()
        server = CompanionUdpServer(
            backend,
            host="127.0.0.1",
            port=0,
            watchdog_ms=120,
            enable_ack=True,
        )
        host, port = await server.start()
        sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
        sock.settimeout(0.5)
        try:
            # 1) Send valid active frame and verify decoded state + ACK.
            frame = _active_frame(seq=101, buttons=int(Buttons.CROSS | Buttons.R1))
            sock.sendto(encode_frame(frame), (host, port))
            ack_data, _ = await asyncio.to_thread(sock.recvfrom, 64)
            magic, status, _reserved, ack_seq = struct.unpack("<HBBI", ack_data)
            self.assertEqual((magic, status, ack_seq), (ACK_MAGIC, 0, 101))

            self.assertEqual(backend.frames_applied, 1)
            self.assertEqual(backend.last_frame.sequence_number, 101)
            self.assertEqual(backend.last_frame.buttons, int(Buttons.CROSS | Buttons.R1))
            self.assertEqual(backend.last_frame.left_stick_x, 12345)

            # 2) Send malformed length + bad magic packets (must not crash server).
            sock.sendto(b"short", (host, port))
            err_ack, _ = await asyncio.to_thread(sock.recvfrom, 64)
            self.assertEqual(struct.unpack("<HBBI", err_ack)[1], 1)

            bad_magic = bytearray(encode_frame(frame))
            bad_magic[0] = 0xFF
            sock.sendto(bytes(bad_magic), (host, port))
            err_ack2, _ = await asyncio.to_thread(sock.recvfrom, 64)
            self.assertEqual(struct.unpack("<HBBI", err_ack2)[1], 1)

            # 3) Wait past 120 ms dead-man watchdog timeout and confirm neutral reset.
            await asyncio.sleep(0.22)
            self.assertGreaterEqual(backend.neutral_count, 1)
            self.assertIn("watchdog_timeout", backend.neutral_reasons)
            self.assertTrue(backend.last_frame.is_neutral_safe_state)
            self.assertTrue(backend.last_frame.is_zeroed())

            # 4) Explicit neutral frame disarms watchdog cleanly.
            neutral = create_neutral_frame(seq := 202)
            sock.sendto(encode_frame(neutral), (host, port))
            ack_neutral, _ = await asyncio.to_thread(sock.recvfrom, 64)
            self.assertEqual(struct.unpack("<HBBI", ack_neutral), (ACK_MAGIC, 0, 0, seq))

            resets_before = server.get_stats().watchdog_resets
            await asyncio.sleep(0.18)
            stats = server.get_stats()
            self.assertEqual(stats.watchdog_resets, resets_before)
            self.assertEqual(stats.datagrams_received, 4)
            self.assertEqual(stats.frames_applied, 2)
            self.assertEqual(stats.neutral_frames_received, 1)
            self.assertEqual(stats.length_errors, 1)
            self.assertEqual(stats.header_errors, 1)
            self.assertEqual(stats.validation_errors, 0)
            self.assertEqual(stats.last_sequence_number, 202)
        finally:
            sock.close()
            await server.stop()

        self.assertFalse(backend.is_open)


class CliParserTests(unittest.TestCase):
    def test_defaults_and_overrides(self) -> None:
        parser = build_parser()
        defaults = parser.parse_args([])
        self.assertEqual(defaults.host, "127.0.0.1")
        self.assertEqual(defaults.port, 51920)
        self.assertEqual(defaults.backend, "auto")
        self.assertEqual(defaults.watchdog_ms, 120.0)
        self.assertFalse(defaults.verbose)
        self.assertFalse(defaults.ack)
        self.assertFalse(defaults.no_strict)

        parsed = parser.parse_args(
            [
                "--host",
                "0.0.0.0",
                "--port",
                "55555",
                "--backend",
                "loopback",
                "--watchdog-ms",
                "80",
                "--ack",
                "--verbose",
            ]
        )
        self.assertEqual(parsed.host, "0.0.0.0")
        self.assertEqual(parsed.port, 55555)
        self.assertEqual(parsed.backend, "loopback")
        self.assertEqual(parsed.watchdog_ms, 80.0)
        self.assertTrue(parsed.ack)
        self.assertTrue(parsed.verbose)


if __name__ == "__main__":
    unittest.main()

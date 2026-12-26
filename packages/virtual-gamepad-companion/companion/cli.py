"""Command-line entry point for the PS Bridge Virtual Gamepad Companion daemon."""

from __future__ import annotations

import argparse
import asyncio
import logging
import signal
import sys
from collections.abc import Sequence

from .backends import BackendError, create_backend
from .protocol import DEFAULT_HOST, DEFAULT_PORT, DEFAULT_WATCHDOG_MS
from .server import CompanionUdpServer

logger = logging.getLogger(__name__)


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="ps-bridge-companion",
        description=(
            "Receive 48-byte little-endian binary UDP IPC frames from PS Bridge "
            "VirtualGamepadDriver and emit them to a virtual DualShock 4 backend."
        ),
    )
    parser.add_argument(
        "--host",
        default=DEFAULT_HOST,
        help=f"UDP bind address (default: {DEFAULT_HOST}).",
    )
    parser.add_argument(
        "--port",
        type=int,
        default=DEFAULT_PORT,
        help=f"UDP bind port (default: {DEFAULT_PORT}).",
    )
    parser.add_argument(
        "--backend",
        choices=("auto", "windows-vigem", "linux-uinput", "loopback"),
        default="auto",
        help="Virtual gamepad output backend (default: auto).",
    )
    parser.add_argument(
        "--watchdog-ms",
        type=float,
        default=DEFAULT_WATCHDOG_MS,
        help=f"Dead-man neutral reset timeout in milliseconds (default: {DEFAULT_WATCHDOG_MS:.0f}).",
    )
    parser.add_argument(
        "--status-interval",
        type=float,
        default=0.0,
        help="Optional periodic stats log interval in seconds (0 disables).",
    )
    parser.add_argument(
        "--ack",
        action="store_true",
        help="Send an 8-byte binary ACK datagram back to the sender for each packet.",
    )
    parser.add_argument(
        "--no-strict",
        action="store_true",
        help="Relax reserved-field and forbidden-stick checks when decoding frames.",
    )
    parser.add_argument(
        "-v",
        "--verbose",
        action="store_true",
        help="Enable debug logging and per-frame telemetry output.",
    )
    return parser


async def _run_server(args: argparse.Namespace) -> int:
    try:
        backend = create_backend(args.backend)
    except (BackendError, ValueError) as exc:
        logger.error("%s", exc)
        return 2

    server = CompanionUdpServer(
        backend,
        host=args.host,
        port=args.port,
        watchdog_ms=args.watchdog_ms,
        strict=not args.no_strict,
        enable_ack=args.ack,
        verbose=args.verbose,
    )

    stop_event = asyncio.Event()
    loop = asyncio.get_running_loop()
    installed_signals: list[signal.Signals] = []

    def _request_shutdown(sig: signal.Signals) -> None:
        logger.info("Received %s; shutting down safely...", sig.name)
        stop_event.set()

    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            loop.add_signal_handler(sig, _request_shutdown, sig)
            installed_signals.append(sig)
        except NotImplementedError:
            # Windows ProactorEventLoop fallback.
            signal.signal(sig, lambda _s, _f, _sig=sig: loop.call_soon_threadsafe(_request_shutdown, _sig))

    try:
        await server.start()
    except (BackendError, OSError, ValueError) as exc:
        logger.error("Failed to start companion daemon: %s", exc)
        return 1

    status_task: asyncio.Task[None] | None = None
    if args.status_interval > 0:
        async def _status_loop() -> None:
            while not stop_event.is_set():
                try:
                    await asyncio.wait_for(stop_event.wait(), timeout=args.status_interval)
                except asyncio.TimeoutError:
                    stats = server.get_stats()
                    logger.info(
                        "stats rx=%d applied=%d neutral=%d len_err=%d hdr_err=%d val_err=%d watchdog_resets=%d last_seq=%s",
                        stats.datagrams_received,
                        stats.frames_applied,
                        stats.neutral_frames_received,
                        stats.length_errors,
                        stats.header_errors,
                        stats.validation_errors,
                        stats.watchdog_resets,
                        stats.last_sequence_number,
                    )

        status_task = asyncio.create_task(_status_loop())

    try:
        await stop_event.wait()
    finally:
        if status_task is not None:
            status_task.cancel()
            try:
                await status_task
            except asyncio.CancelledError:
                pass
        for sig in installed_signals:
            try:
                loop.remove_signal_handler(sig)
            except (NotImplementedError, ValueError):
                pass
        await server.stop()

    return 0


def main(argv: Sequence[str] | None = None) -> int:
    parser = build_parser()
    args = parser.parse_args(argv)

    if not (0 <= args.port <= 65535):
        parser.error(f"--port must be between 0 and 65535, got {args.port}")
    if args.watchdog_ms <= 0:
        parser.error(f"--watchdog-ms must be > 0, got {args.watchdog_ms}")
    if args.status_interval < 0:
        parser.error(f"--status-interval must be >= 0, got {args.status_interval}")

    logging.basicConfig(
        level=logging.DEBUG if args.verbose else logging.INFO,
        format="%(asctime)s %(levelname)s %(name)s: %(message)s",
    )

    try:
        return asyncio.run(_run_server(args))
    except KeyboardInterrupt:
        return 0


if __name__ == "__main__":
    sys.exit(main())

"""Independent dead-man safety watchdog timer for stuck-input prevention."""

from __future__ import annotations

import logging
import threading
import time
from collections.abc import Callable

logger = logging.getLogger(__name__)


class DeadManWatchdog:
    """Monitors packet arrival and fires ``on_timeout`` once per idle period.

    Runs on a dedicated daemon thread using ``time.monotonic()`` so neutral
    safe-state resets fire promptly even if the UDP event loop is momentarily
    stalled.
    """

    def __init__(
        self,
        timeout_ms: float = 120.0,
        on_timeout: Callable[[str], None] | None = None,
        *,
        poll_interval_ms: float | None = None,
        reason: str = "watchdog_timeout",
        clock: Callable[[], float] = time.monotonic,
    ) -> None:
        if timeout_ms <= 0:
            raise ValueError(f"timeout_ms must be > 0, got {timeout_ms}")
        self._timeout_s = timeout_ms / 1000.0
        default_poll_s = min(0.010, max(0.002, self._timeout_s / 8.0))
        self._poll_s = default_poll_s if poll_interval_ms is None else max(0.001, poll_interval_ms / 1000.0)
        self._on_timeout = on_timeout
        self._reason = reason
        self._clock = clock

        self._lock = threading.Lock()
        self._stop_event = threading.Event()
        self._thread: threading.Thread | None = None
        self._armed = False
        self._fired = False
        self._last_kick_s = 0.0
        self._trip_count = 0

    @property
    def timeout_ms(self) -> float:
        return self._timeout_s * 1000.0

    @property
    def trip_count(self) -> int:
        with self._lock:
            return self._trip_count

    @property
    def is_running(self) -> bool:
        return self._thread is not None and self._thread.is_alive()

    def start(self) -> None:
        with self._lock:
            if self._thread is not None and self._thread.is_alive():
                return
            self._stop_event.clear()
            self._thread = threading.Thread(
                target=self._run,
                name="ps-bridge-watchdog",
                daemon=True,
            )
            self._thread.start()

    def kick(self) -> None:
        """Record fresh frame arrival and (re-)arm the watchdog timer."""
        with self._lock:
            self._last_kick_s = self._clock()
            self._armed = True
            self._fired = False

    def disarm(self) -> None:
        """Temporarily disarm the watchdog without stopping the worker thread."""
        with self._lock:
            self._armed = False
            self._fired = False

    def stop(self, timeout_s: float = 1.0) -> None:
        self._stop_event.set()
        thread = self._thread
        self._thread = None
        if thread is not None and thread is not threading.current_thread():
            thread.join(timeout=timeout_s)

    def _run(self) -> None:
        while not self._stop_event.wait(timeout=self._poll_s):
            should_fire = False
            with self._lock:
                if self._armed and not self._fired:
                    elapsed = self._clock() - self._last_kick_s
                    if elapsed >= self._timeout_s:
                        self._fired = True
                        self._trip_count += 1
                        should_fire = True

            if should_fire and self._on_timeout is not None:
                try:
                    self._on_timeout(self._reason)
                except Exception:  # pragma: no cover - defensive logging
                    logger.exception("Dead-man watchdog timeout callback failed")

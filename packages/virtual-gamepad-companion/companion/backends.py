"""Virtual DualShock 4 backend implementations for Windows, Linux, and loopback testing."""

from __future__ import annotations

import importlib
import os
import sys
import threading
from abc import ABC, abstractmethod
from collections import deque
from dataclasses import dataclass
from typing import Any

from .protocol import (
    STICK_MAX,
    STICK_MIN,
    Buttons,
    VirtualGamepadFrame,
    create_neutral_frame,
)

# Sony DualShock 4 (CUH-ZCT2x v2) USB identifiers used by Linux uinput.
SONY_VENDOR_ID = 0x054C
DS4_V2_PRODUCT_ID = 0x09CC
DS4_USB_VERSION = 0x8111
BUS_USB = 0x03


class BackendError(RuntimeError):
    """Base exception for virtual gamepad backend failures."""


class BackendUnavailableError(BackendError):
    """Raised when a platform backend library or OS device is unavailable."""


def stick_to_uint8(value: int) -> int:
    """Map canonical signed stick [-32767, +32767] to DS4 unsigned byte [0, 255] (center=128)."""
    clamped = max(STICK_MIN, min(STICK_MAX, int(value)))
    if clamped == 0:
        return 128
    # Scale [-32767, +32767] -> [0, 255] with 0 -> 128 exact neutral.
    if clamped < 0:
        return max(0, round(128 + (clamped / 32767.0) * 128))
    return min(255, round(128 + (clamped / 32767.0) * 127))


def dpad_to_hat(buttons: int) -> tuple[int, int]:
    """Decode D-pad bits into (hat_x, hat_y) in {-1, 0, +1} with SOCD neutral cancellation."""
    up = (buttons & int(Buttons.DPAD_UP)) != 0
    down = (buttons & int(Buttons.DPAD_DOWN)) != 0
    left = (buttons & int(Buttons.DPAD_LEFT)) != 0
    right = (buttons & int(Buttons.DPAD_RIGHT)) != 0

    hat_x = 0
    if left and not right:
        hat_x = -1
    elif right and not left:
        hat_x = 1

    hat_y = 0
    if up and not down:
        hat_y = -1
    elif down and not up:
        hat_y = 1

    return (hat_x, hat_y)


class VirtualGamepadBackend(ABC):
    """Abstract interface for a virtual DualShock 4 output device."""

    name: str

    @abstractmethod
    def open(self) -> None:
        """Acquire the virtual controller device."""

    @abstractmethod
    def apply_frame(self, frame: VirtualGamepadFrame) -> None:
        """Apply a decoded controller state frame to the virtual device."""

    @abstractmethod
    def apply_neutral(self, reason: str = "watchdog") -> None:
        """Immediately release all buttons, center sticks, and zero triggers."""

    @abstractmethod
    def close(self) -> None:
        """Release the virtual device after emitting a neutral safe state."""

    def __enter__(self) -> VirtualGamepadBackend:
        self.open()
        return self

    def __exit__(self, *_exc: object) -> None:
        self.close()


class WindowsVigemBackend(VirtualGamepadBackend):
    """Virtual DualShock 4 backend powered by ``vgamepad`` + ViGEmBus v1.22+ on Windows.

    Pass ``vgamepad_module`` in tests to inject a fake module without requiring Windows.
    """

    name = "windows-vigem"

    def __init__(self, *, vgamepad_module: Any | None = None) -> None:
        self._vg_override = vgamepad_module
        self._vg: Any | None = None
        self._gamepad: Any | None = None
        self._lock = threading.Lock()
        self._button_map: list[tuple[int, Any]] = []
        self._special_map: list[tuple[int, Any]] = []
        self._dpad_map: dict[tuple[int, int], Any] = {}

    def open(self) -> None:
        with self._lock:
            if self._gamepad is not None:
                return
            if self._vg_override is not None:
                vg = self._vg_override
            else:
                try:
                    vg = importlib.import_module("vgamepad")
                except ImportError as exc:
                    raise BackendUnavailableError(
                        "Windows ViGEmBus backend requires the 'vgamepad' package and "
                        "ViGEmBus v1.22+ driver. Install with: "
                        "pip install 'ps-bridge-gamepad-companion[windows]'"
                    ) from exc

            try:
                gamepad = vg.VDS4Gamepad()
            except Exception as exc:
                raise BackendUnavailableError(
                    "Failed to create VDS4Gamepad via ViGEmBus. Verify ViGEmBus v1.22+ "
                    f"is installed and running: {exc}"
                ) from exc

            buttons_enum = vg.DS4_BUTTONS
            special_enum = vg.DS4_SPECIAL_BUTTONS
            dpad_enum = vg.DS4_DPAD_DIRECTIONS

            self._button_map = [
                (int(Buttons.CROSS), buttons_enum.DS4_BUTTON_CROSS),
                (int(Buttons.CIRCLE), buttons_enum.DS4_BUTTON_CIRCLE),
                (int(Buttons.SQUARE), buttons_enum.DS4_BUTTON_SQUARE),
                (int(Buttons.TRIANGLE), buttons_enum.DS4_BUTTON_TRIANGLE),
                (int(Buttons.L1), buttons_enum.DS4_BUTTON_SHOULDER_LEFT),
                (int(Buttons.R1), buttons_enum.DS4_BUTTON_SHOULDER_RIGHT),
                (int(Buttons.L2_DIGITAL), buttons_enum.DS4_BUTTON_TRIGGER_LEFT),
                (int(Buttons.R2_DIGITAL), buttons_enum.DS4_BUTTON_TRIGGER_RIGHT),
                (int(Buttons.L3), buttons_enum.DS4_BUTTON_THUMB_LEFT),
                (int(Buttons.R3), buttons_enum.DS4_BUTTON_THUMB_RIGHT),
                (int(Buttons.SHARE_CREATE), buttons_enum.DS4_BUTTON_SHARE),
                (int(Buttons.OPTIONS), buttons_enum.DS4_BUTTON_OPTIONS),
            ]
            self._special_map = [
                (int(Buttons.PS_HOME), special_enum.DS4_SPECIAL_BUTTON_PS),
                (int(Buttons.TOUCHPAD_CLICK), special_enum.DS4_SPECIAL_BUTTON_TOUCHPAD),
            ]
            self._dpad_map = {
                (0, 0): dpad_enum.DS4_BUTTON_DPAD_NONE,
                (0, -1): dpad_enum.DS4_BUTTON_DPAD_NORTH,
                (1, -1): dpad_enum.DS4_BUTTON_DPAD_NORTHEAST,
                (1, 0): dpad_enum.DS4_BUTTON_DPAD_EAST,
                (1, 1): dpad_enum.DS4_BUTTON_DPAD_SOUTHEAST,
                (0, 1): dpad_enum.DS4_BUTTON_DPAD_SOUTH,
                (-1, 1): dpad_enum.DS4_BUTTON_DPAD_SOUTHWEST,
                (-1, 0): dpad_enum.DS4_BUTTON_DPAD_WEST,
                (-1, -1): dpad_enum.DS4_BUTTON_DPAD_NORTHWEST,
            }

            self._vg = vg
            self._gamepad = gamepad
            self._reset_locked()

    def _require_gamepad(self) -> Any:
        if self._gamepad is None:
            raise BackendError("WindowsVigemBackend is not open")
        return self._gamepad

    def _reset_locked(self) -> None:
        gamepad = self._require_gamepad()
        gamepad.reset()
        gamepad.update()

    def apply_frame(self, frame: VirtualGamepadFrame) -> None:
        with self._lock:
            gamepad = self._require_gamepad()
            if frame.is_neutral_safe_state and frame.is_zeroed():
                self._reset_locked()
                return

            buttons = frame.buttons
            for mask, ds4_btn in self._button_map:
                if buttons & mask:
                    gamepad.press_button(button=ds4_btn)
                else:
                    gamepad.release_button(button=ds4_btn)

            for mask, special_btn in self._special_map:
                if buttons & mask:
                    gamepad.press_special_button(special_button=special_btn)
                else:
                    gamepad.release_special_button(special_button=special_btn)

            gamepad.directional_pad(direction=self._dpad_map[dpad_to_hat(buttons)])
            gamepad.left_joystick(x_value=frame.left_stick_x, y_value=frame.left_stick_y)
            gamepad.right_joystick(x_value=frame.right_stick_x, y_value=frame.right_stick_y)
            gamepad.left_trigger(value=frame.l2_trigger)
            gamepad.right_trigger(value=frame.r2_trigger)
            gamepad.update()

    def apply_neutral(self, reason: str = "watchdog") -> None:
        del reason
        with self._lock:
            if self._gamepad is None:
                return
            self._reset_locked()

    def close(self) -> None:
        with self._lock:
            if self._gamepad is None:
                return
            try:
                self._reset_locked()
            finally:
                self._gamepad = None
                self._vg = None


class LinuxUinputBackend(VirtualGamepadBackend):
    """Virtual DualShock 4 backend powered by Linux ``evdev.UInput`` (``/dev/uinput``).

    Creates a virtual USB HID device advertising Sony Interactive Entertainment
    DualShock 4 v2 identifiers (VID ``0x054C``, PID ``0x09CC``).
    Pass ``evdev_module`` and ``uinput_path`` in tests to inject a fake module.
    """

    name = "linux-uinput"

    def __init__(
        self,
        *,
        device_name: str = "PS Bridge Virtual DualShock 4",
        uinput_path: str = "/dev/uinput",
        evdev_module: Any | None = None,
    ) -> None:
        self._device_name = device_name
        self._uinput_path = uinput_path
        self._evdev_override = evdev_module
        self._ecodes: Any | None = None
        self._ui: Any | None = None
        self._lock = threading.Lock()
        self._button_map: list[tuple[int, int]] = []

    def open(self) -> None:
        with self._lock:
            if self._ui is not None:
                return
            if self._evdev_override is not None:
                evdev = self._evdev_override
            else:
                try:
                    evdev = importlib.import_module("evdev")
                except ImportError as exc:
                    raise BackendUnavailableError(
                        "Linux uinput backend requires the 'evdev' package. Install with: "
                        "pip install 'ps-bridge-gamepad-companion[linux]'"
                    ) from exc

                if not os.path.exists(self._uinput_path):
                    raise BackendUnavailableError(
                        f"{self._uinput_path} does not exist. Load the kernel module with: "
                        "sudo modprobe uinput"
                    )
                if not os.access(self._uinput_path, os.W_OK):
                    raise BackendUnavailableError(
                        f"No write permission for {self._uinput_path}. Add a udev rule "
                        "(see README.md) and ensure your user is in the 'input' group."
                    )

            ecodes = evdev.ecodes
            abs_info = evdev.AbsInfo

            self._button_map = [
                (int(Buttons.CROSS), ecodes.BTN_SOUTH),
                (int(Buttons.CIRCLE), ecodes.BTN_EAST),
                (int(Buttons.SQUARE), ecodes.BTN_WEST),
                (int(Buttons.TRIANGLE), ecodes.BTN_NORTH),
                (int(Buttons.L1), ecodes.BTN_TL),
                (int(Buttons.R1), ecodes.BTN_TR),
                (int(Buttons.L2_DIGITAL), ecodes.BTN_TL2),
                (int(Buttons.R2_DIGITAL), ecodes.BTN_TR2),
                (int(Buttons.SHARE_CREATE), ecodes.BTN_SELECT),
                (int(Buttons.OPTIONS), ecodes.BTN_START),
                (int(Buttons.PS_HOME), ecodes.BTN_MODE),
                (int(Buttons.L3), ecodes.BTN_THUMBL),
                (int(Buttons.R3), ecodes.BTN_THUMBR),
            ]

            capabilities = {
                ecodes.EV_KEY: [code for _, code in self._button_map],
                ecodes.EV_ABS: [
                    (ecodes.ABS_X, abs_info(value=128, min=0, max=255, fuzz=0, flat=15, resolution=0)),
                    (ecodes.ABS_Y, abs_info(value=128, min=0, max=255, fuzz=0, flat=15, resolution=0)),
                    (ecodes.ABS_Z, abs_info(value=0, min=0, max=255, fuzz=0, flat=0, resolution=0)),
                    (ecodes.ABS_RX, abs_info(value=128, min=0, max=255, fuzz=0, flat=15, resolution=0)),
                    (ecodes.ABS_RY, abs_info(value=128, min=0, max=255, fuzz=0, flat=15, resolution=0)),
                    (ecodes.ABS_RZ, abs_info(value=0, min=0, max=255, fuzz=0, flat=0, resolution=0)),
                    (ecodes.ABS_HAT0X, abs_info(value=0, min=-1, max=1, fuzz=0, flat=0, resolution=0)),
                    (ecodes.ABS_HAT0Y, abs_info(value=0, min=-1, max=1, fuzz=0, flat=0, resolution=0)),
                ],
            }

            try:
                ui = evdev.UInput(
                    capabilities,
                    name=self._device_name,
                    vendor=SONY_VENDOR_ID,
                    product=DS4_V2_PRODUCT_ID,
                    version=DS4_USB_VERSION,
                    bustype=getattr(ecodes, "BUS_USB", BUS_USB),
                )
            except Exception as exc:
                raise BackendUnavailableError(
                    f"Failed to initialize uinput device on {self._uinput_path}: {exc}"
                ) from exc

            self._ecodes = ecodes
            self._ui = ui
            self._write_neutral_locked()

    def _require_ui(self) -> tuple[Any, Any]:
        if self._ui is None or self._ecodes is None:
            raise BackendError("LinuxUinputBackend is not open")
        return self._ui, self._ecodes

    def _write_frame_locked(self, frame: VirtualGamepadFrame) -> None:
        ui, ecodes = self._require_ui()
        buttons = frame.buttons
        for mask, key_code in self._button_map:
            ui.write(ecodes.EV_KEY, key_code, 1 if (buttons & mask) else 0)

        hat_x, hat_y = dpad_to_hat(buttons)
        ui.write(ecodes.EV_ABS, ecodes.ABS_X, stick_to_uint8(frame.left_stick_x))
        ui.write(ecodes.EV_ABS, ecodes.ABS_Y, stick_to_uint8(frame.left_stick_y))
        ui.write(ecodes.EV_ABS, ecodes.ABS_RX, stick_to_uint8(frame.right_stick_x))
        ui.write(ecodes.EV_ABS, ecodes.ABS_RY, stick_to_uint8(frame.right_stick_y))
        ui.write(ecodes.EV_ABS, ecodes.ABS_Z, frame.l2_trigger)
        ui.write(ecodes.EV_ABS, ecodes.ABS_RZ, frame.r2_trigger)
        ui.write(ecodes.EV_ABS, ecodes.ABS_HAT0X, hat_x)
        ui.write(ecodes.EV_ABS, ecodes.ABS_HAT0Y, hat_y)
        ui.syn()

    def _write_neutral_locked(self) -> None:
        self._write_frame_locked(create_neutral_frame())

    def apply_frame(self, frame: VirtualGamepadFrame) -> None:
        with self._lock:
            self._write_frame_locked(frame)

    def apply_neutral(self, reason: str = "watchdog") -> None:
        del reason
        with self._lock:
            if self._ui is None:
                return
            self._write_neutral_locked()

    def close(self) -> None:
        with self._lock:
            if self._ui is None:
                return
            try:
                self._write_neutral_locked()
            finally:
                self._ui.close()
                self._ui = None
                self._ecodes = None


@dataclass(frozen=True, slots=True)
class RecordedEvent:
    kind: str  # "frame" | "neutral"
    frame: VirtualGamepadFrame
    reason: str = ""


class LoopbackRecorderBackend(VirtualGamepadBackend):
    """Cross-platform in-memory recorder backend for macOS development and CI verification."""

    name = "loopback"

    def __init__(self, *, max_history: int = 256) -> None:
        self._lock = threading.Lock()
        self._opened = False
        self._history: deque[RecordedEvent] = deque(maxlen=max_history)
        self._last_frame: VirtualGamepadFrame = create_neutral_frame()
        self._frames_applied = 0
        self._neutral_count = 0
        self._neutral_reasons: list[str] = []

    def open(self) -> None:
        with self._lock:
            self._opened = True

    def apply_frame(self, frame: VirtualGamepadFrame) -> None:
        with self._lock:
            if not self._opened:
                raise BackendError("LoopbackRecorderBackend is not open")
            self._last_frame = frame
            self._frames_applied += 1
            self._history.append(RecordedEvent(kind="frame", frame=frame))

    def apply_neutral(self, reason: str = "watchdog") -> None:
        neutral = create_neutral_frame()
        with self._lock:
            if not self._opened:
                return
            self._last_frame = neutral
            self._neutral_count += 1
            self._neutral_reasons.append(reason)
            self._history.append(RecordedEvent(kind="neutral", frame=neutral, reason=reason))

    def close(self) -> None:
        with self._lock:
            if self._opened:
                neutral = create_neutral_frame()
                self._last_frame = neutral
                self._neutral_count += 1
                self._neutral_reasons.append("close")
                self._history.append(RecordedEvent(kind="neutral", frame=neutral, reason="close"))
            self._opened = False

    @property
    def is_open(self) -> bool:
        with self._lock:
            return self._opened

    @property
    def last_frame(self) -> VirtualGamepadFrame:
        with self._lock:
            return self._last_frame

    @property
    def frames_applied(self) -> int:
        with self._lock:
            return self._frames_applied

    @property
    def neutral_count(self) -> int:
        with self._lock:
            return self._neutral_count

    @property
    def neutral_reasons(self) -> tuple[str, ...]:
        with self._lock:
            return tuple(self._neutral_reasons)

    @property
    def history(self) -> tuple[RecordedEvent, ...]:
        with self._lock:
            return tuple(self._history)


def create_backend(
    backend_name: str = "auto",
    *,
    platform_name: str | None = None,
    vgamepad_module: Any | None = None,
    evdev_module: Any | None = None,
) -> VirtualGamepadBackend:
    """Instantiate a backend by name (``auto``, ``windows-vigem``, ``linux-uinput``, ``loopback``)."""
    normalized = backend_name.strip().lower()
    if normalized == "loopback":
        return LoopbackRecorderBackend()
    if normalized == "windows-vigem":
        return WindowsVigemBackend(vgamepad_module=vgamepad_module)
    if normalized == "linux-uinput":
        return LinuxUinputBackend(evdev_module=evdev_module)
    if normalized == "auto":
        plat = sys.platform if platform_name is None else platform_name
        if plat == "win32":
            return WindowsVigemBackend(vgamepad_module=vgamepad_module)
        if plat.startswith("linux"):
            return LinuxUinputBackend(evdev_module=evdev_module)
        return LoopbackRecorderBackend()
    raise ValueError(
        f"Unknown backend '{backend_name}'. Choose from: auto, windows-vigem, linux-uinput, loopback."
    )

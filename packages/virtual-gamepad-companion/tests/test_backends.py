"""Backend mapping and selection tests using injected fake OS driver modules."""

from __future__ import annotations

import types
import unittest
from unittest import mock

from companion.backends import (
    DS4_V2_PRODUCT_ID,
    SONY_VENDOR_ID,
    BackendError,
    BackendUnavailableError,
    LinuxUinputBackend,
    LoopbackRecorderBackend,
    WindowsVigemBackend,
    create_backend,
    dpad_to_hat,
    stick_to_uint8,
)
from companion.protocol import (
    ACCEL_ONE_G_RAW,
    Buttons,
    ControllerType,
    MotionVector,
    TouchPoint,
    VirtualGamepadFrame,
    create_neutral_frame,
)


def _sample_frame(buttons: int = 0, **overrides: object) -> VirtualGamepadFrame:
    kwargs = dict(
        sequence_number=10,
        buttons=buttons,
        left_stick_x=16383,
        left_stick_y=-32767,
        right_stick_x=-16383,
        right_stick_y=32767,
        l2_trigger=128,
        r2_trigger=255,
        touch0=TouchPoint(True, 1, 400, 200),
        touch1=TouchPoint(False, 0, 0, 0),
        gyro=MotionVector(0, 0, 0),
        accel=MotionVector(0, ACCEL_ONE_G_RAW, 0),
        controller_type=int(ControllerType.DUALSENSE),
        is_neutral_safe_state=False,
    )
    kwargs.update(overrides)
    return VirtualGamepadFrame(**kwargs)  # type: ignore[arg-type]


def _make_fake_vgamepad() -> tuple[types.SimpleNamespace, list[tuple[str, object]]]:
    calls: list[tuple[str, object]] = []

    class FakeDS4Gamepad:
        def reset(self) -> None:
            calls.append(("reset", None))

        def update(self) -> None:
            calls.append(("update", None))

        def press_button(self, button: object) -> None:
            calls.append(("press_button", button))

        def release_button(self, button: object) -> None:
            calls.append(("release_button", button))

        def press_special_button(self, special_button: object) -> None:
            calls.append(("press_special_button", special_button))

        def release_special_button(self, special_button: object) -> None:
            calls.append(("release_special_button", special_button))

        def directional_pad(self, direction: object) -> None:
            calls.append(("directional_pad", direction))

        def left_joystick(self, x_value: int, y_value: int) -> None:
            calls.append(("left_joystick", (x_value, y_value)))

        def right_joystick(self, x_value: int, y_value: int) -> None:
            calls.append(("right_joystick", (x_value, y_value)))

        def left_trigger(self, value: int) -> None:
            calls.append(("left_trigger", value))

        def right_trigger(self, value: int) -> None:
            calls.append(("right_trigger", value))

    fake_vg = types.SimpleNamespace(
        VDS4Gamepad=FakeDS4Gamepad,
        DS4_BUTTONS=types.SimpleNamespace(
            DS4_BUTTON_CROSS="CROSS",
            DS4_BUTTON_CIRCLE="CIRCLE",
            DS4_BUTTON_SQUARE="SQUARE",
            DS4_BUTTON_TRIANGLE="TRIANGLE",
            DS4_BUTTON_SHOULDER_LEFT="L1",
            DS4_BUTTON_SHOULDER_RIGHT="R1",
            DS4_BUTTON_TRIGGER_LEFT="L2",
            DS4_BUTTON_TRIGGER_RIGHT="R2",
            DS4_BUTTON_THUMB_LEFT="L3",
            DS4_BUTTON_THUMB_RIGHT="R3",
            DS4_BUTTON_SHARE="SHARE",
            DS4_BUTTON_OPTIONS="OPTIONS",
        ),
        DS4_SPECIAL_BUTTONS=types.SimpleNamespace(
            DS4_SPECIAL_BUTTON_PS="PS",
            DS4_SPECIAL_BUTTON_TOUCHPAD="TOUCHPAD",
        ),
        DS4_DPAD_DIRECTIONS=types.SimpleNamespace(
            DS4_BUTTON_DPAD_NONE="NONE",
            DS4_BUTTON_DPAD_NORTH="N",
            DS4_BUTTON_DPAD_NORTHEAST="NE",
            DS4_BUTTON_DPAD_EAST="E",
            DS4_BUTTON_DPAD_SOUTHEAST="SE",
            DS4_BUTTON_DPAD_SOUTH="S",
            DS4_BUTTON_DPAD_SOUTHWEST="SW",
            DS4_BUTTON_DPAD_WEST="W",
            DS4_BUTTON_DPAD_NORTHWEST="NW",
        ),
    )
    return fake_vg, calls


def _make_fake_evdev() -> tuple[types.SimpleNamespace, dict[str, object]]:
    state: dict[str, object] = {"events": [], "syn_count": 0, "closed": False, "init_kwargs": None}

    class FakeAbsInfo:
        def __init__(self, value: int, min: int, max: int, fuzz: int, flat: int, resolution: int) -> None:
            self.value = value
            self.min = min
            self.max = max
            self.fuzz = fuzz
            self.flat = flat
            self.resolution = resolution

    class FakeUInput:
        def __init__(self, events: dict[int, object], **kwargs: object) -> None:
            state["capabilities"] = events
            state["init_kwargs"] = kwargs

        def write(self, etype: int, code: int, value: int) -> None:
            state["events"].append((etype, code, value))  # type: ignore[attr-defined]

        def syn(self) -> None:
            state["syn_count"] = int(state["syn_count"]) + 1  # type: ignore[arg-type]

        def close(self) -> None:
            state["closed"] = True

    ecodes = types.SimpleNamespace(
        EV_KEY=1,
        EV_ABS=3,
        BUS_USB=3,
        BTN_SOUTH=304,
        BTN_EAST=305,
        BTN_NORTH=307,
        BTN_WEST=308,
        BTN_TL=310,
        BTN_TR=311,
        BTN_TL2=312,
        BTN_TR2=313,
        BTN_SELECT=314,
        BTN_START=315,
        BTN_MODE=316,
        BTN_THUMBL=317,
        BTN_THUMBR=318,
        ABS_X=0,
        ABS_Y=1,
        ABS_Z=2,
        ABS_RX=3,
        ABS_RY=4,
        ABS_RZ=5,
        ABS_HAT0X=16,
        ABS_HAT0Y=17,
    )
    fake_evdev = types.SimpleNamespace(ecodes=ecodes, AbsInfo=FakeAbsInfo, UInput=FakeUInput)
    return fake_evdev, state


class HelperConversionTests(unittest.TestCase):
    def test_stick_to_uint8(self) -> None:
        self.assertEqual(stick_to_uint8(-32767), 0)
        self.assertEqual(stick_to_uint8(0), 128)
        self.assertEqual(stick_to_uint8(32767), 255)
        self.assertEqual(stick_to_uint8(-16384), 64)
        self.assertEqual(stick_to_uint8(16384), 192)

    def test_dpad_to_hat_with_socd_cancellation(self) -> None:
        self.assertEqual(dpad_to_hat(0), (0, 0))
        self.assertEqual(dpad_to_hat(int(Buttons.DPAD_UP)), (0, -1))
        self.assertEqual(dpad_to_hat(int(Buttons.DPAD_DOWN | Buttons.DPAD_RIGHT)), (1, 1))
        self.assertEqual(dpad_to_hat(int(Buttons.DPAD_LEFT | Buttons.DPAD_UP)), (-1, -1))
        # Opposing inputs cancel cleanly to neutral.
        self.assertEqual(dpad_to_hat(int(Buttons.DPAD_UP | Buttons.DPAD_DOWN)), (0, 0))
        self.assertEqual(dpad_to_hat(int(Buttons.DPAD_LEFT | Buttons.DPAD_RIGHT)), (0, 0))


class BackendTests(unittest.TestCase):
    def test_create_backend_auto_and_explicit(self) -> None:
        self.assertIsInstance(create_backend("auto", platform_name="darwin"), LoopbackRecorderBackend)
        self.assertIsInstance(create_backend("auto", platform_name="win32"), WindowsVigemBackend)
        self.assertIsInstance(create_backend("auto", platform_name="linux"), LinuxUinputBackend)
        self.assertIsInstance(create_backend("loopback"), LoopbackRecorderBackend)
        with self.assertRaises(ValueError):
            create_backend("nonexistent")

    def test_windows_backend_missing_dependency_raises_actionable_error(self) -> None:
        backend = WindowsVigemBackend()
        with mock.patch("companion.backends.importlib.import_module", side_effect=ImportError("no vgamepad")):
            with self.assertRaises(BackendUnavailableError) as ctx:
                backend.open()
        self.assertIn("vgamepad", str(ctx.exception))
        self.assertIn("ViGEmBus", str(ctx.exception))

    def test_windows_backend_maps_buttons_dpad_sticks_triggers_and_neutral(self) -> None:
        fake_vg, calls = _make_fake_vgamepad()
        backend = WindowsVigemBackend(vgamepad_module=fake_vg)
        with backend:
            calls.clear()
            frame = _sample_frame(
                buttons=int(
                    Buttons.CROSS
                    | Buttons.L1
                    | Buttons.PS_HOME
                    | Buttons.TOUCHPAD_CLICK
                    | Buttons.DPAD_UP
                    | Buttons.DPAD_RIGHT
                )
            )
            backend.apply_frame(frame)
            self.assertIn(("press_button", "CROSS"), calls)
            self.assertIn(("press_button", "L1"), calls)
            self.assertIn(("release_button", "CIRCLE"), calls)
            self.assertIn(("press_special_button", "PS"), calls)
            self.assertIn(("press_special_button", "TOUCHPAD"), calls)
            self.assertIn(("directional_pad", "NE"), calls)
            self.assertIn(("left_joystick", (16383, -32767)), calls)
            self.assertIn(("right_joystick", (-16383, 32767)), calls)
            self.assertIn(("left_trigger", 128), calls)
            self.assertIn(("right_trigger", 255), calls)
            self.assertEqual(calls[-1], ("update", None))

            calls.clear()
            backend.apply_neutral("watchdog")
            self.assertEqual(calls, [("reset", None), ("update", None)])

    def test_linux_backend_missing_evdev_raises_actionable_error(self) -> None:
        backend = LinuxUinputBackend()
        with mock.patch("companion.backends.importlib.import_module", side_effect=ImportError("no evdev")):
            with self.assertRaises(BackendUnavailableError) as ctx:
                backend.open()
        self.assertIn("evdev", str(ctx.exception))

    def test_linux_backend_missing_uinput_device_raises_actionable_error(self) -> None:
        fake_evdev, _ = _make_fake_evdev()
        backend = LinuxUinputBackend(uinput_path="/nonexistent/uinput")
        with mock.patch("companion.backends.importlib.import_module", return_value=fake_evdev):
            with self.assertRaises(BackendUnavailableError) as ctx:
                backend.open()
        self.assertIn("modprobe uinput", str(ctx.exception))

    def test_linux_backend_creates_sony_ds4_uinput_and_maps_events(self) -> None:
        fake_evdev, state = _make_fake_evdev()
        ecodes = fake_evdev.ecodes
        backend = LinuxUinputBackend(evdev_module=fake_evdev)
        with backend:
            kwargs = state["init_kwargs"]
            assert isinstance(kwargs, dict)
            self.assertEqual(kwargs["vendor"], SONY_VENDOR_ID)
            self.assertEqual(kwargs["product"], DS4_V2_PRODUCT_ID)

            state["events"].clear()  # type: ignore[attr-defined]
            frame = _sample_frame(
                buttons=int(Buttons.CROSS | Buttons.OPTIONS | Buttons.DPAD_DOWN | Buttons.DPAD_LEFT)
            )
            backend.apply_frame(frame)
            events = state["events"]
            self.assertIn((ecodes.EV_KEY, ecodes.BTN_SOUTH, 1), events)
            self.assertIn((ecodes.EV_KEY, ecodes.BTN_START, 1), events)
            self.assertIn((ecodes.EV_KEY, ecodes.BTN_EAST, 0), events)
            self.assertIn((ecodes.EV_ABS, ecodes.ABS_X, stick_to_uint8(16383)), events)
            self.assertIn((ecodes.EV_ABS, ecodes.ABS_Y, 0), events)
            self.assertIn((ecodes.EV_ABS, ecodes.ABS_Z, 128), events)
            self.assertIn((ecodes.EV_ABS, ecodes.ABS_RZ, 255), events)
            self.assertIn((ecodes.EV_ABS, ecodes.ABS_HAT0X, -1), events)
            self.assertIn((ecodes.EV_ABS, ecodes.ABS_HAT0Y, 1), events)
            self.assertGreaterEqual(int(state["syn_count"]), 2)  # type: ignore[arg-type]

        self.assertTrue(state["closed"])

    def test_loopback_recorder_lifecycle(self) -> None:
        backend = LoopbackRecorderBackend()
        with self.assertRaises(BackendError):
            backend.apply_frame(create_neutral_frame())

        backend.open()
        self.assertTrue(backend.is_open)
        frame = _sample_frame(buttons=int(Buttons.SQUARE))
        backend.apply_frame(frame)
        self.assertEqual(backend.frames_applied, 1)
        self.assertEqual(backend.last_frame, frame)

        backend.apply_neutral("test")
        self.assertEqual(backend.neutral_count, 1)
        self.assertEqual(backend.neutral_reasons, ("test",))
        self.assertTrue(backend.last_frame.is_neutral_safe_state)

        backend.close()
        self.assertFalse(backend.is_open)
        self.assertEqual(backend.neutral_count, 2)


if __name__ == "__main__":
    unittest.main()

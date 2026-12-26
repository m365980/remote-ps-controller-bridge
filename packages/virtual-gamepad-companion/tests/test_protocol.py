"""Byte-for-byte protocol parity tests against VirtualGamepadDriver.ts."""

from __future__ import annotations

import struct
import unittest

from companion.protocol import (
    ACCEL_ONE_G_RAW,
    ACTIVE_BUTTON_MASK,
    DEFAULT_HOST,
    DEFAULT_PORT,
    DEFAULT_WATCHDOG_MS,
    FLAG_NEUTRAL_SAFE_STATE,
    FLAG_TOUCH0_ACTIVE,
    FLAG_TOUCH1_ACTIVE,
    FRAME_SIZE,
    MAGIC,
    STICK_FORBIDDEN,
    STICK_MAX,
    STICK_MIN,
    VERSION,
    Buttons,
    ControllerType,
    FrameHeaderError,
    FrameLengthError,
    FrameValidationError,
    MotionVector,
    TouchPoint,
    VirtualGamepadFrame,
    create_neutral_frame,
    decode_frame,
    encode_frame,
)

# Raw struct mirroring VirtualGamepadDriver.ts encodeVirtualGamepadFrame()
_TS_WIRE_STRUCT = struct.Struct("<HBBIIhhhhBBHHHHhhhhhhBBB3s")


class ProtocolParityTests(unittest.TestCase):
    def test_constants_match_virtual_gamepad_driver(self) -> None:
        self.assertEqual(MAGIC, 0x4756)
        self.assertEqual(VERSION, 0x01)
        self.assertEqual(FRAME_SIZE, 48)
        self.assertEqual(_TS_WIRE_STRUCT.size, 48)
        self.assertEqual(DEFAULT_HOST, "127.0.0.1")
        self.assertEqual(DEFAULT_PORT, 51920)
        self.assertEqual(DEFAULT_WATCHDOG_MS, 120.0)
        self.assertEqual(ACTIVE_BUTTON_MASK, 0x007FFFFF)

    def test_magic_bytes_on_wire_are_vg(self) -> None:
        raw = encode_frame(create_neutral_frame())
        self.assertEqual(raw[0:2], b"VG")
        self.assertEqual(raw[2], 0x01)
        self.assertEqual(raw[3], FLAG_NEUTRAL_SAFE_STATE)
        self.assertEqual(raw[45:48], b"\x00\x00\x00")
        self.assertEqual(len(raw), 48)

    def test_decode_matches_ts_test_vector(self) -> None:
        # Matches packages/ps-bridge/test/virtual-gamepad-and-control.test.ts exactly.
        buttons = int(Buttons.CROSS | Buttons.TRIANGLE)
        raw = _TS_WIRE_STRUCT.pack(
            0x4756,
            0x01,
            FLAG_TOUCH0_ACTIVE,
            77,
            buttons,
            -12000,
            6000,
            1000,
            -2000,
            128,
            255,
            500,
            300,
            0,
            0,
            0,
            0,
            0,
            0,
            4096,
            0,
            int(ControllerType.DUALSENSE),
            2,
            0,
            b"\x00\x00\x00",
        )
        frame = decode_frame(raw)
        self.assertEqual(frame.sequence_number, 77)
        self.assertEqual(frame.buttons, buttons)
        self.assertTrue(frame.has_button(Buttons.CROSS))
        self.assertTrue(frame.has_button(Buttons.TRIANGLE))
        self.assertFalse(frame.has_button(Buttons.CIRCLE))
        self.assertEqual(frame.left_stick_x, -12000)
        self.assertEqual(frame.left_stick_y, 6000)
        self.assertEqual(frame.right_stick_x, 1000)
        self.assertEqual(frame.right_stick_y, -2000)
        self.assertEqual(frame.l2_trigger, 128)
        self.assertEqual(frame.r2_trigger, 255)
        self.assertEqual(frame.touch0, TouchPoint(active=True, id=2, x=500, y=300))
        self.assertEqual(frame.touch1, TouchPoint(active=False, id=0, x=0, y=0))
        self.assertEqual(frame.gyro, MotionVector(x=0, y=0, z=0))
        self.assertEqual(frame.accel, MotionVector(x=0, y=ACCEL_ONE_G_RAW, z=0))
        self.assertEqual(frame.controller_type, int(ControllerType.DUALSENSE))
        self.assertFalse(frame.is_neutral_safe_state)
        self.assertFalse(frame.is_zeroed())

    def test_neutral_frame_round_trip(self) -> None:
        neutral = create_neutral_frame(sequence_number=42)
        self.assertTrue(neutral.is_neutral_safe_state)
        self.assertTrue(neutral.is_zeroed())
        decoded = decode_frame(encode_frame(neutral))
        self.assertEqual(decoded, neutral)

    def test_full_23_button_sweep(self) -> None:
        all_buttons = list(Buttons)
        self.assertEqual(len(all_buttons), 23)
        combined = 0
        for idx, btn in enumerate(all_buttons):
            self.assertEqual(int(btn), 1 << idx)
            combined |= int(btn)
            frame = VirtualGamepadFrame(
                sequence_number=idx + 1,
                buttons=int(btn),
                left_stick_x=0,
                left_stick_y=0,
                right_stick_x=0,
                right_stick_y=0,
                l2_trigger=0,
                r2_trigger=0,
                touch0=TouchPoint(False, 0, 0, 0),
                touch1=TouchPoint(False, 0, 0, 0),
                gyro=MotionVector(0, 0, 0),
                accel=MotionVector(0, ACCEL_ONE_G_RAW, 0),
                controller_type=int(ControllerType.DUALSENSE_EDGE),
                is_neutral_safe_state=False,
            )
            decoded = decode_frame(encode_frame(frame))
            self.assertEqual(decoded.buttons, int(btn))
            self.assertTrue(decoded.has_button(btn))

        self.assertEqual(combined, ACTIVE_BUTTON_MASK)

    def test_stick_extrema_triggers_touchpad_and_imu_round_trip(self) -> None:
        frame = VirtualGamepadFrame(
            sequence_number=0xFFFFFFFF,
            buttons=ACTIVE_BUTTON_MASK,
            left_stick_x=STICK_MIN,
            left_stick_y=STICK_MAX,
            right_stick_x=STICK_MAX,
            right_stick_y=STICK_MIN,
            l2_trigger=255,
            r2_trigger=0,
            touch0=TouchPoint(active=True, id=127, x=1919, y=1079),
            touch1=TouchPoint(active=True, id=1, x=1919, y=941),
            gyro=MotionVector(x=-32000, y=32000, z=-12345),
            accel=MotionVector(x=4096, y=-4096, z=8192),
            controller_type=int(ControllerType.DS4_V2),
            is_neutral_safe_state=False,
            flags=FLAG_TOUCH0_ACTIVE | FLAG_TOUCH1_ACTIVE,
        )
        raw = encode_frame(frame)
        self.assertEqual(len(raw), 48)
        decoded = decode_frame(raw)
        self.assertEqual(decoded, frame)

    def test_rejects_truncated_and_oversized_frames(self) -> None:
        with self.assertRaises(FrameLengthError):
            decode_frame(b"")
        with self.assertRaises(FrameLengthError):
            decode_frame(b"\x00" * 47)
        with self.assertRaises(FrameLengthError):
            decode_frame(b"\x00" * 49)

    def test_rejects_bad_magic_and_version(self) -> None:
        valid = bytearray(encode_frame(create_neutral_frame()))

        bad_magic = bytearray(valid)
        bad_magic[0] = 0x00
        with self.assertRaises(FrameHeaderError):
            decode_frame(bad_magic)

        bad_version = bytearray(valid)
        bad_version[2] = 0x02
        with self.assertRaises(FrameHeaderError):
            decode_frame(bad_version)

    def test_strict_validation_rejects_reserved_and_forbidden_values(self) -> None:
        valid = bytearray(encode_frame(create_neutral_frame()))

        bad_flags = bytearray(valid)
        bad_flags[3] = 0x08
        with self.assertRaises(FrameValidationError):
            decode_frame(bad_flags)
        # Non-strict mode allows decoding unknown flags for forward compatibility.
        decode_frame(bad_flags, strict=False)

        bad_reserved = bytearray(valid)
        bad_reserved[47] = 0x01
        with self.assertRaises(FrameValidationError):
            decode_frame(bad_reserved)

        bad_buttons = bytearray(valid)
        struct.pack_into("<I", bad_buttons, 8, 0x00800000)
        with self.assertRaises(FrameValidationError):
            decode_frame(bad_buttons)

        bad_stick = bytearray(valid)
        struct.pack_into("<h", bad_stick, 12, STICK_FORBIDDEN)
        with self.assertRaises(FrameValidationError):
            decode_frame(bad_stick)
        self.assertEqual(decode_frame(bad_stick, strict=False).left_stick_x, STICK_FORBIDDEN)

        bad_touch_id = bytearray(valid)
        bad_touch_id[43] = 0x80
        with self.assertRaises(FrameValidationError):
            decode_frame(bad_touch_id)

    def test_encode_rejects_out_of_range_values(self) -> None:
        bad_stick = VirtualGamepadFrame(
            sequence_number=1,
            buttons=0,
            left_stick_x=STICK_FORBIDDEN,
            left_stick_y=0,
            right_stick_x=0,
            right_stick_y=0,
            l2_trigger=0,
            r2_trigger=0,
            touch0=TouchPoint(False, 0, 0, 0),
            touch1=TouchPoint(False, 0, 0, 0),
            gyro=MotionVector(0, 0, 0),
            accel=MotionVector(0, ACCEL_ONE_G_RAW, 0),
            controller_type=int(ControllerType.DUALSENSE),
            is_neutral_safe_state=False,
        )
        with self.assertRaises(FrameValidationError):
            encode_frame(bad_stick)


if __name__ == "__main__":
    unittest.main()

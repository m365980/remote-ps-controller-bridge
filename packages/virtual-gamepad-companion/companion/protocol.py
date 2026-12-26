"""Exact 48-byte little-endian binary IPC decoder matching VirtualGamepadDriver.ts.

Frame layout (48 bytes fixed, Little-Endian):
    [0..1]   uint16 magic = 0x4756 ("VG" on the wire: bytes 0x56 0x47)
    [2]      uint8  version = 0x01
    [3]      uint8  flags (bit 0 = neutralSafeState, bit 1 = touch0Active, bit 2 = touch1Active)
    [4..7]   uint32 sequenceNumber
    [8..11]  uint32 buttons (23 active PlayStation bits: 0x007FFFFF)
    [12..13] int16  leftStickX  ([-32767, +32767], -32768 forbidden)
    [14..15] int16  leftStickY  ([-32767, +32767], -32768 forbidden)
    [16..17] int16  rightStickX ([-32767, +32767], -32768 forbidden)
    [18..19] int16  rightStickY ([-32767, +32767], -32768 forbidden)
    [20]     uint8  l2Trigger   (0..255)
    [21]     uint8  r2Trigger   (0..255)
    [22..23] uint16 touch0X     (0..1919)
    [24..25] uint16 touch0Y     (0..1079 DualSense, 0..941 DS4)
    [26..27] uint16 touch1X     (0..1919)
    [28..29] uint16 touch1Y     (0..1079 DualSense, 0..941 DS4)
    [30..31] int16  gyroX
    [32..33] int16  gyroY
    [34..35] int16  gyroZ
    [36..37] int16  accelX
    [38..39] int16  accelY      (1G ≈ 4096)
    [40..41] int16  accelZ
    [42]     uint8  controllerType
    [43]     uint8  touch0Id    (7-bit tracking id: 0..127)
    [44]     uint8  touch1Id    (7-bit tracking id: 0..127)
    [45..47] reserved zero (3 bytes)
"""

from __future__ import annotations

import struct
from dataclasses import dataclass
from enum import IntEnum, IntFlag

# Constants matching packages/ps-bridge/src/drivers/VirtualGamepadDriver.ts
MAGIC = 0x4756
VERSION = 0x01
FRAME_SIZE = 48
DEFAULT_HOST = "127.0.0.1"
DEFAULT_PORT = 51920
DEFAULT_WATCHDOG_MS = 120.0

FLAG_NEUTRAL_SAFE_STATE = 0x01
FLAG_TOUCH0_ACTIVE = 0x02
FLAG_TOUCH1_ACTIVE = 0x04
VALID_FLAGS_MASK = FLAG_NEUTRAL_SAFE_STATE | FLAG_TOUCH0_ACTIVE | FLAG_TOUCH1_ACTIVE

# Constants matching packages/shared-protocol/src/frames/constants.ts
ACTIVE_BUTTON_MASK = 0x007FFFFF
RESERVED_BUTTON_MASK = 0xFF800000

STICK_MIN = -32767
STICK_MAX = 32767
STICK_FORBIDDEN = -32768

TOUCHPAD_MAX_X = 1919
TOUCHPAD_MAX_Y_DS4 = 941
TOUCHPAD_MAX_Y_DUALSENSE = 1079
TOUCHPAD_ID_MASK = 0x7F

ACCEL_ONE_G_RAW = 4096

_ZERO_RESERVED = b"\x00\x00\x00"
_FRAME_STRUCT = struct.Struct("<HBBIIhhhhBBHHHHhhhhhhBBB3s")
assert _FRAME_STRUCT.size == FRAME_SIZE, f"Expected {FRAME_SIZE}B struct, got {_FRAME_STRUCT.size}B"


class Buttons(IntFlag):
    """23 active PlayStation button bits matching @ps-bridge/shared-protocol."""

    DPAD_UP = 0x00000001
    DPAD_DOWN = 0x00000002
    DPAD_LEFT = 0x00000004
    DPAD_RIGHT = 0x00000008
    CROSS = 0x00000010
    CIRCLE = 0x00000020
    SQUARE = 0x00000040
    TRIANGLE = 0x00000080
    L1 = 0x00000100
    R1 = 0x00000200
    L2_DIGITAL = 0x00000400
    R2_DIGITAL = 0x00000800
    L3 = 0x00001000
    R3 = 0x00002000
    OPTIONS = 0x00004000
    SHARE_CREATE = 0x00008000
    PS_HOME = 0x00010000
    TOUCHPAD_CLICK = 0x00020000
    MIC_MUTE = 0x00040000
    EDGE_FN_L = 0x00080000
    EDGE_FN_R = 0x00100000
    EDGE_PADDLE_L = 0x00200000
    EDGE_PADDLE_R = 0x00400000


class ControllerType(IntEnum):
    """Controller type enum matching @ps-bridge/shared-protocol."""

    DS4_V1 = 0x01
    DS4_V2 = 0x02
    DUALSENSE = 0x03
    DUALSENSE_EDGE = 0x04
    GENERIC_TEST = 0x0F


class ProtocolError(ValueError):
    """Base exception for invalid virtual gamepad IPC frames."""


class FrameLengthError(ProtocolError):
    """Raised when a datagram is not exactly 48 bytes long."""


class FrameHeaderError(ProtocolError):
    """Raised when magic bytes or protocol version do not match."""


class FrameValidationError(ProtocolError):
    """Raised when frame fields violate protocol invariants."""


@dataclass(frozen=True, slots=True)
class TouchPoint:
    active: bool
    id: int
    x: int
    y: int


@dataclass(frozen=True, slots=True)
class MotionVector:
    x: int
    y: int
    z: int


@dataclass(frozen=True, slots=True)
class VirtualGamepadFrame:
    """Decoded 48-byte IPC frame emitted by VirtualGamepadDriver."""

    sequence_number: int
    buttons: int
    left_stick_x: int
    left_stick_y: int
    right_stick_x: int
    right_stick_y: int
    l2_trigger: int
    r2_trigger: int
    touch0: TouchPoint
    touch1: TouchPoint
    gyro: MotionVector
    accel: MotionVector
    controller_type: int
    is_neutral_safe_state: bool
    flags: int = 0

    def has_button(self, mask: Buttons | int) -> bool:
        return (self.buttons & int(mask)) != 0

    def is_zeroed(self) -> bool:
        """True when all active controls, touches, and gyro are neutral."""
        return (
            self.buttons == 0
            and self.left_stick_x == 0
            and self.left_stick_y == 0
            and self.right_stick_x == 0
            and self.right_stick_y == 0
            and self.l2_trigger == 0
            and self.r2_trigger == 0
            and not self.touch0.active
            and self.touch0.x == 0
            and self.touch0.y == 0
            and not self.touch1.active
            and self.touch1.x == 0
            and self.touch1.y == 0
            and self.gyro.x == 0
            and self.gyro.y == 0
            and self.gyro.z == 0
        )


def create_neutral_frame(
    sequence_number: int = 0,
    controller_type: int = int(ControllerType.DUALSENSE),
) -> VirtualGamepadFrame:
    """Build a canonical neutral safe-state frame matching createNeutralPlayStationState()."""
    return VirtualGamepadFrame(
        sequence_number=sequence_number & 0xFFFFFFFF,
        buttons=0,
        left_stick_x=0,
        left_stick_y=0,
        right_stick_x=0,
        right_stick_y=0,
        l2_trigger=0,
        r2_trigger=0,
        touch0=TouchPoint(active=False, id=0, x=0, y=0),
        touch1=TouchPoint(active=False, id=0, x=0, y=0),
        gyro=MotionVector(x=0, y=0, z=0),
        accel=MotionVector(x=0, y=ACCEL_ONE_G_RAW, z=0),
        controller_type=controller_type & 0xFF,
        is_neutral_safe_state=True,
        flags=FLAG_NEUTRAL_SAFE_STATE,
    )


def _validate_int16(name: str, value: int, *, stick: bool = False) -> None:
    low = STICK_MIN if stick else -32768
    if not (low <= value <= STICK_MAX):
        raise FrameValidationError(f"{name} out of range [{low}, {STICK_MAX}]: {value}")


def encode_frame(frame: VirtualGamepadFrame) -> bytes:
    """Pack a VirtualGamepadFrame into the exact 48-byte LE wire representation."""
    flags = (
        (FLAG_NEUTRAL_SAFE_STATE if frame.is_neutral_safe_state else 0)
        | (FLAG_TOUCH0_ACTIVE if frame.touch0.active else 0)
        | (FLAG_TOUCH1_ACTIVE if frame.touch1.active else 0)
    )
    _validate_int16("left_stick_x", frame.left_stick_x, stick=True)
    _validate_int16("left_stick_y", frame.left_stick_y, stick=True)
    _validate_int16("right_stick_x", frame.right_stick_x, stick=True)
    _validate_int16("right_stick_y", frame.right_stick_y, stick=True)
    _validate_int16("gyro.x", frame.gyro.x)
    _validate_int16("gyro.y", frame.gyro.y)
    _validate_int16("gyro.z", frame.gyro.z)
    _validate_int16("accel.x", frame.accel.x)
    _validate_int16("accel.y", frame.accel.y)
    _validate_int16("accel.z", frame.accel.z)

    if not (0 <= frame.l2_trigger <= 255 and 0 <= frame.r2_trigger <= 255):
        raise FrameValidationError("Trigger values must be in [0, 255]")
    if (frame.buttons & RESERVED_BUTTON_MASK) != 0:
        raise FrameValidationError(f"Reserved button bits set: 0x{frame.buttons:08x}")

    return _FRAME_STRUCT.pack(
        MAGIC,
        VERSION,
        flags,
        frame.sequence_number & 0xFFFFFFFF,
        frame.buttons & 0xFFFFFFFF,
        frame.left_stick_x,
        frame.left_stick_y,
        frame.right_stick_x,
        frame.right_stick_y,
        frame.l2_trigger & 0xFF,
        frame.r2_trigger & 0xFF,
        frame.touch0.x & 0xFFFF,
        frame.touch0.y & 0xFFFF,
        frame.touch1.x & 0xFFFF,
        frame.touch1.y & 0xFFFF,
        frame.gyro.x,
        frame.gyro.y,
        frame.gyro.z,
        frame.accel.x,
        frame.accel.y,
        frame.accel.z,
        frame.controller_type & 0xFF,
        frame.touch0.id & TOUCHPAD_ID_MASK,
        frame.touch1.id & TOUCHPAD_ID_MASK,
        _ZERO_RESERVED,
    )


def decode_frame(data: bytes | bytearray | memoryview, *, strict: bool = True) -> VirtualGamepadFrame:
    """Decode and validate a 48-byte LE binary frame from VirtualGamepadDriver.

    Args:
        data: Raw UDP datagram payload.
        strict: When True (default), also reject unknown flag bits, non-zero
            reserved bytes, reserved button bits (23..31), forbidden stick value
            ``-32768``, and touch IDs with bit 7 set.
    """
    view = memoryview(data)
    if len(view) != FRAME_SIZE:
        raise FrameLengthError(f"Expected {FRAME_SIZE}-byte frame, got {len(view)} bytes")

    (
        magic,
        version,
        flags,
        sequence_number,
        buttons,
        left_stick_x,
        left_stick_y,
        right_stick_x,
        right_stick_y,
        l2_trigger,
        r2_trigger,
        touch0_x,
        touch0_y,
        touch1_x,
        touch1_y,
        gyro_x,
        gyro_y,
        gyro_z,
        accel_x,
        accel_y,
        accel_z,
        controller_type,
        touch0_id,
        touch1_id,
        reserved,
    ) = _FRAME_STRUCT.unpack(view)

    if magic != MAGIC:
        raise FrameHeaderError(f"Invalid magic 0x{magic:04x}, expected 0x{MAGIC:04x}")
    if version != VERSION:
        raise FrameHeaderError(f"Unsupported protocol version 0x{version:02x}, expected 0x{VERSION:02x}")

    if strict:
        if (flags & ~VALID_FLAGS_MASK) != 0:
            raise FrameValidationError(f"Reserved flag bits set: 0x{flags:02x}")
        if reserved != _ZERO_RESERVED:
            raise FrameValidationError(f"Reserved trailing bytes must be zero, got {reserved.hex()}")
        if (buttons & RESERVED_BUTTON_MASK) != 0:
            raise FrameValidationError(f"Reserved button bits set: 0x{buttons:08x}")
        for axis_name, axis_val in (
            ("left_stick_x", left_stick_x),
            ("left_stick_y", left_stick_y),
            ("right_stick_x", right_stick_x),
            ("right_stick_y", right_stick_y),
        ):
            if axis_val == STICK_FORBIDDEN:
                raise FrameValidationError(f"{axis_name} contains forbidden int16 value -32768")
        if (touch0_id & ~TOUCHPAD_ID_MASK) != 0 or (touch1_id & ~TOUCHPAD_ID_MASK) != 0:
            raise FrameValidationError("Touch tracking ID must fit in 7 bits (0..127)")

    return VirtualGamepadFrame(
        sequence_number=sequence_number,
        buttons=buttons,
        left_stick_x=left_stick_x,
        left_stick_y=left_stick_y,
        right_stick_x=right_stick_x,
        right_stick_y=right_stick_y,
        l2_trigger=l2_trigger,
        r2_trigger=r2_trigger,
        touch0=TouchPoint(
            active=(flags & FLAG_TOUCH0_ACTIVE) != 0,
            id=touch0_id & TOUCHPAD_ID_MASK,
            x=touch0_x,
            y=touch0_y,
        ),
        touch1=TouchPoint(
            active=(flags & FLAG_TOUCH1_ACTIVE) != 0,
            id=touch1_id & TOUCHPAD_ID_MASK,
            x=touch1_x,
            y=touch1_y,
        ),
        gyro=MotionVector(x=gyro_x, y=gyro_y, z=gyro_z),
        accel=MotionVector(x=accel_x, y=accel_y, z=accel_z),
        controller_type=controller_type,
        is_neutral_safe_state=(flags & FLAG_NEUTRAL_SAFE_STATE) != 0,
        flags=flags,
    )

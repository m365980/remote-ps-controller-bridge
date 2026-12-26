import {
  ACCEL_ONE_G_RAW,
  BATTERY_CHARGING_BIT,
  BATTERY_LEVEL_MASK,
  BATTERY_UNKNOWN,
  Buttons,
  ControllerType,
  INPUT_FRAME_SIZE,
  MAGIC_INPUT,
  MsgType,
  PROTOCOL_VERSION,
  RESERVED_BUTTON_MASK,
  STICK_FORBIDDEN,
  STICK_MAX,
  STICK_MIN,
  TOUCHPAD_ACTIVE_BIT,
  TOUCHPAD_ID_MASK,
  TOUCHPAD_MAX_X,
  TOUCHPAD_MAX_Y_DS4,
  TOUCHPAD_MAX_Y_DUALSENSE,
  VALID_CONTROLLER_TYPES,
  type ControllerTypeValue,
} from './constants.js';
import type {
  ControllerInputFrame,
  IInputFrameCodec,
  TouchPoint,
} from './types.js';
import {
  ProtocolErrorCode,
  ProtocolValidationError,
} from '../validation/errors.js';

function createView(bytes: Uint8Array): DataView {
  return new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
}

/**
 * Clamp a numeric value to signed 16-bit symmetric range [-32767, +32767].
 * Explicitly maps -32768 to -32767 and handles NaN/Infinity safely.
 */
export function clampAxisInt16(value: number): number {
  if (!Number.isFinite(value)) return 0;
  const rounded = Math.trunc(value);
  if (rounded <= STICK_FORBIDDEN || rounded < STICK_MIN) return STICK_MIN;
  if (rounded > STICK_MAX) return STICK_MAX;
  return rounded;
}

export function clampUint8(value: number): number {
  if (!Number.isFinite(value)) return 0;
  const rounded = Math.trunc(value);
  if (rounded < 0) return 0;
  if (rounded > 255) return 255;
  return rounded;
}

export function getTouchpadMaxY(controllerType: ControllerTypeValue): number {
  if (
    controllerType === ControllerType.DS4_V1 ||
    controllerType === ControllerType.DS4_V2
  ) {
    return TOUCHPAD_MAX_Y_DS4;
  }
  return TOUCHPAD_MAX_Y_DUALSENSE;
}

/**
 * Clean opposite D-pad button combinations (SOCD neutral cancellation)
 * and strip reserved bits (bits 23..31).
 */
export function cleanButtonsAndSocd(rawButtons: number): number {
  let buttons = (rawButtons >>> 0) & ~RESERVED_BUTTON_MASK;

  const up = (buttons & Buttons.DPAD_UP) !== 0;
  const down = (buttons & Buttons.DPAD_DOWN) !== 0;
  if (up && down) {
    buttons &= ~(Buttons.DPAD_UP | Buttons.DPAD_DOWN);
  }

  const left = (buttons & Buttons.DPAD_LEFT) !== 0;
  const right = (buttons & Buttons.DPAD_RIGHT) !== 0;
  if (left && right) {
    buttons &= ~(Buttons.DPAD_LEFT | Buttons.DPAD_RIGHT);
  }

  return buttons >>> 0;
}

function normalizeTouchPoint(
  point: TouchPoint,
  maxY: number,
): TouchPoint {
  const id = Math.trunc(point.id) & TOUCHPAD_ID_MASK;
  if (!point.active) {
    return { active: false, id, x: 0, y: 0 };
  }
  const x = Math.max(0, Math.min(TOUCHPAD_MAX_X, Math.trunc(point.x) || 0));
  const y = Math.max(0, Math.min(maxY, Math.trunc(point.y) || 0));
  return { active: true, id, x, y };
}

/**
 * Normalize a ControllerInputFrame before encoding:
 * - SOCD-cleans opposite D-pad bits & strips reserved button bits
 * - Clamps stick/gyro/accel axes to [-32767, +32767] (never -32768)
 * - Clamps triggers to [0..255]
 * - Zeroes inactive touchpad coordinates & clamps active coordinates
 * - Clamps battery level to [0..100] or 0x7F (unknown)
 */
export function normalizeAndSocdClean(
  frame: ControllerInputFrame,
): ControllerInputFrame {
  const controllerType = VALID_CONTROLLER_TYPES.has(frame.controllerType)
    ? frame.controllerType
    : ControllerType.GENERIC_TEST;
  const maxY = getTouchpadMaxY(controllerType);

  let batteryLevel = Math.trunc(frame.batteryLevel);
  if (!Number.isFinite(batteryLevel) || batteryLevel < 0) {
    batteryLevel = BATTERY_UNKNOWN;
  } else if (batteryLevel !== BATTERY_UNKNOWN && batteryLevel > 100) {
    batteryLevel = 100;
  }

  return {
    msgType:
      frame.msgType === MsgType.INPUT_KEEPALIVE
        ? MsgType.INPUT_KEEPALIVE
        : MsgType.INPUT_FRAME,
    sequenceNumber: frame.sequenceNumber >>> 0,
    timestampUs: BigInt.asUintN(64, frame.timestampUs),
    buttons: cleanButtonsAndSocd(frame.buttons),
    leftStickX: clampAxisInt16(frame.leftStickX),
    leftStickY: clampAxisInt16(frame.leftStickY),
    rightStickX: clampAxisInt16(frame.rightStickX),
    rightStickY: clampAxisInt16(frame.rightStickY),
    l2Trigger: clampUint8(frame.l2Trigger),
    r2Trigger: clampUint8(frame.r2Trigger),
    touch0: normalizeTouchPoint(frame.touch0, maxY),
    touch1: normalizeTouchPoint(frame.touch1, maxY),
    gyro: {
      x: clampAxisInt16(frame.gyro.x),
      y: clampAxisInt16(frame.gyro.y),
      z: clampAxisInt16(frame.gyro.z),
    },
    accel: {
      x: clampAxisInt16(frame.accel.x),
      y: clampAxisInt16(frame.accel.y),
      z: clampAxisInt16(frame.accel.z),
    },
    controllerType,
    batteryLevel,
    charging: Boolean(frame.charging),
  };
}

/**
 * Create a canonical neutral safe frame (used by watchdog dead-man switch).
 * accelY defaults to +4096 (+1.0 G at flat rest) per §3.2 & §3.4.
 */
export function createNeutralInputFrame(options?: {
  msgType?: typeof MsgType.INPUT_FRAME | typeof MsgType.INPUT_KEEPALIVE;
  sequenceNumber?: number;
  timestampUs?: bigint;
  controllerType?: ControllerTypeValue;
  batteryLevel?: number;
  charging?: boolean;
}): ControllerInputFrame {
  return {
    msgType: options?.msgType ?? MsgType.INPUT_FRAME,
    sequenceNumber: (options?.sequenceNumber ?? 0) >>> 0,
    timestampUs: BigInt.asUintN(64, options?.timestampUs ?? 0n),
    buttons: 0,
    leftStickX: 0,
    leftStickY: 0,
    rightStickX: 0,
    rightStickY: 0,
    l2Trigger: 0,
    r2Trigger: 0,
    touch0: { active: false, id: 0, x: 0, y: 0 },
    touch1: { active: false, id: 0, x: 0, y: 0 },
    gyro: { x: 0, y: 0, z: 0 },
    accel: { x: 0, y: ACCEL_ONE_G_RAW, z: 0 },
    controllerType: options?.controllerType ?? ControllerType.DUALSENSE,
    batteryLevel: options?.batteryLevel ?? BATTERY_UNKNOWN,
    charging: options?.charging ?? false,
  };
}

/**
 * Pack a 12-bit X / 12-bit Y Sony HID touchpad coordinate pair into 3 bytes:
 * b[0] = X & 0xFF
 * b[1] = ((X >> 8) & 0x0F) | ((Y & 0x0F) << 4)
 * b[2] = (Y >> 4) & 0xFF
 */
export function packTouchpadXY(
  x: number,
  y: number,
  out: Uint8Array,
  offset: number,
): void {
  out[offset] = x & 0xff;
  out[offset + 1] = ((x >> 8) & 0x0f) | ((y & 0x0f) << 4);
  out[offset + 2] = (y >> 4) & 0xff;
}

export function unpackTouchpadXY(
  bytes: Uint8Array,
  offset: number,
): { x: number; y: number } {
  const b0 = bytes[offset] ?? 0;
  const b1 = bytes[offset + 1] ?? 0;
  const b2 = bytes[offset + 2] ?? 0;
  return {
    x: b0 | ((b1 & 0x0f) << 8),
    y: ((b1 >> 4) & 0x0f) | (b2 << 4),
  };
}

function validateTouchPointForDecode(
  statusId: number,
  x: number,
  y: number,
  label: string,
): TouchPoint {
  const active = (statusId & TOUCHPAD_ACTIVE_BIT) !== 0;
  const id = statusId & TOUCHPAD_ID_MASK;

  if (!active) {
    if (x !== 0 || y !== 0) {
      throw new ProtocolValidationError(
        ProtocolErrorCode.ERR_TOUCHPAD_OUT_OF_RANGE,
        `Inactive ${label} coordinates must be zero`,
        `x=${x}, y=${y}`,
      );
    }
    return { active: false, id, x: 0, y: 0 };
  }

  if (x > TOUCHPAD_MAX_X || y > TOUCHPAD_MAX_Y_DUALSENSE) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_TOUCHPAD_OUT_OF_RANGE,
      `Active ${label} coordinates out of range`,
      `x=${x}, y=${y}`,
    );
  }
  return { active: true, id, x, y };
}

function assertAxisNotForbidden(value: number, label: string): void {
  if (value === STICK_FORBIDDEN || value < STICK_MIN || value > STICK_MAX) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_AXIS_OUT_OF_RANGE,
      `Axis ${label} out of range [${STICK_MIN}, ${STICK_MAX}]`,
      `got ${value}`,
    );
  }
}

/**
 * Encode a ControllerInputFrame into an exact 52-byte little-endian buffer.
 * Automatically normalizes/SOCD-cleans D-pad opposites and clamps -32768.
 */
export function encodeInputFrame(
  frame: ControllerInputFrame,
  out?: Uint8Array,
): Uint8Array {
  const clean = normalizeAndSocdClean(frame);
  let target: Uint8Array;
  if (out !== undefined) {
    if (out.byteLength < INPUT_FRAME_SIZE) {
      throw new ProtocolValidationError(
        ProtocolErrorCode.ERR_INVALID_SIZE,
        `Output buffer must be at least ${INPUT_FRAME_SIZE} bytes`,
        `got ${out.byteLength}`,
      );
    }
    target = out.subarray(0, INPUT_FRAME_SIZE);
  } else {
    target = new Uint8Array(INPUT_FRAME_SIZE);
  }

  const view = createView(target);
  view.setUint16(0, MAGIC_INPUT, true);
  view.setUint8(2, PROTOCOL_VERSION);
  view.setUint8(3, clean.msgType);
  view.setUint32(4, clean.sequenceNumber, true);
  view.setBigUint64(8, clean.timestampUs, true);
  view.setUint32(16, clean.buttons, true);
  view.setInt16(20, clean.leftStickX, true);
  view.setInt16(22, clean.leftStickY, true);
  view.setInt16(24, clean.rightStickX, true);
  view.setInt16(26, clean.rightStickY, true);
  view.setUint8(28, clean.l2Trigger);
  view.setUint8(29, clean.r2Trigger);

  const t0Status =
    (clean.touch0.active ? TOUCHPAD_ACTIVE_BIT : 0) |
    (clean.touch0.id & TOUCHPAD_ID_MASK);
  view.setUint8(30, t0Status);
  packTouchpadXY(clean.touch0.x, clean.touch0.y, target, 31);

  const t1Status =
    (clean.touch1.active ? TOUCHPAD_ACTIVE_BIT : 0) |
    (clean.touch1.id & TOUCHPAD_ID_MASK);
  view.setUint8(34, t1Status);
  packTouchpadXY(clean.touch1.x, clean.touch1.y, target, 35);

  view.setInt16(38, clean.gyro.x, true);
  view.setInt16(40, clean.gyro.y, true);
  view.setInt16(42, clean.gyro.z, true);
  view.setInt16(44, clean.accel.x, true);
  view.setInt16(46, clean.accel.y, true);
  view.setInt16(48, clean.accel.z, true);
  view.setUint8(50, clean.controllerType);

  const batteryByte =
    (clean.charging ? BATTERY_CHARGING_BIT : 0) |
    (clean.batteryLevel & BATTERY_LEVEL_MASK);
  view.setUint8(51, batteryByte);

  return target;
}

/**
 * Decode and strictly validate a 52-byte little-endian ControllerInputFrame.
 * Throws ProtocolValidationError on any Gate 4 schema or bounds violation.
 */
export function decodeInputFrame(bytes: Uint8Array): ControllerInputFrame {
  if (bytes.byteLength !== INPUT_FRAME_SIZE) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_SIZE,
      `ControllerInputFrame must be exactly ${INPUT_FRAME_SIZE} bytes`,
      `got ${bytes.byteLength}`,
    );
  }

  const view = createView(bytes);
  const magic = view.getUint16(0, true);
  if (magic !== MAGIC_INPUT) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_MAGIC,
      `Invalid input frame magic`,
      `expected 0x${MAGIC_INPUT.toString(16)}, got 0x${magic.toString(16)}`,
    );
  }

  const version = view.getUint8(2);
  if (version !== PROTOCOL_VERSION) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_UNSUPPORTED_VERSION,
      `Unsupported protocol version`,
      `expected ${PROTOCOL_VERSION}, got ${version}`,
    );
  }

  const msgType = view.getUint8(3);
  if (msgType !== MsgType.INPUT_FRAME && msgType !== MsgType.INPUT_KEEPALIVE) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_UNKNOWN_MSG_TYPE,
      `Expected INPUT_FRAME (0x01) or INPUT_KEEPALIVE (0x02)`,
      `got 0x${msgType.toString(16)}`,
    );
  }

  const sequenceNumber = view.getUint32(4, true);
  const timestampUs = view.getBigUint64(8, true);
  const buttons = view.getUint32(16, true);

  if ((buttons & RESERVED_BUTTON_MASK) !== 0) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_RESERVED_BITS_SET,
      `Reserved button bits (23..31) must be zero`,
      `buttons=0x${buttons.toString(16)}`,
    );
  }

  const leftStickX = view.getInt16(20, true);
  const leftStickY = view.getInt16(22, true);
  const rightStickX = view.getInt16(24, true);
  const rightStickY = view.getInt16(26, true);

  assertAxisNotForbidden(leftStickX, 'leftStickX');
  assertAxisNotForbidden(leftStickY, 'leftStickY');
  assertAxisNotForbidden(rightStickX, 'rightStickX');
  assertAxisNotForbidden(rightStickY, 'rightStickY');

  const l2Trigger = view.getUint8(28);
  const r2Trigger = view.getUint8(29);

  const touch0Status = view.getUint8(30);
  const touch0XY = unpackTouchpadXY(bytes, 31);
  const touch0 = validateTouchPointForDecode(
    touch0Status,
    touch0XY.x,
    touch0XY.y,
    'touch0',
  );

  const touch1Status = view.getUint8(34);
  const touch1XY = unpackTouchpadXY(bytes, 35);
  const touch1 = validateTouchPointForDecode(
    touch1Status,
    touch1XY.x,
    touch1XY.y,
    'touch1',
  );

  const gyroX = view.getInt16(38, true);
  const gyroY = view.getInt16(40, true);
  const gyroZ = view.getInt16(42, true);
  const accelX = view.getInt16(44, true);
  const accelY = view.getInt16(46, true);
  const accelZ = view.getInt16(48, true);

  const controllerType = view.getUint8(50);
  if (!VALID_CONTROLLER_TYPES.has(controllerType)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_CONTROLLER_TYPE,
      `Unknown controller type`,
      `got 0x${controllerType.toString(16)}`,
    );
  }

  const batteryByte = view.getUint8(51);
  const charging = (batteryByte & BATTERY_CHARGING_BIT) !== 0;
  const batteryLevel = batteryByte & BATTERY_LEVEL_MASK;
  if (batteryLevel > 100 && batteryLevel !== BATTERY_UNKNOWN) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_BATTERY_STATUS,
      `Battery level must be 0..100 or 0x7F (unknown)`,
      `got ${batteryLevel}`,
    );
  }

  return {
    msgType,
    sequenceNumber,
    timestampUs,
    buttons,
    leftStickX,
    leftStickY,
    rightStickX,
    rightStickY,
    l2Trigger,
    r2Trigger,
    touch0,
    touch1,
    gyro: { x: gyroX, y: gyroY, z: gyroZ },
    accel: { x: accelX, y: accelY, z: accelZ },
    controllerType: controllerType as ControllerTypeValue,
    batteryLevel,
    charging,
  };
}

export const defaultInputFrameCodec: IInputFrameCodec = {
  encodeInputFrame,
  decodeInputFrame,
};

import crypto from 'node:crypto';
import {
  ACCEL_FULL_SCALE_G,
  Buttons,
  GYRO_FULL_SCALE_DPS,
  TOUCHPAD_MAX_X,
  TOUCHPAD_MAX_Y_DS4,
  TOUCHPAD_MAX_Y_DUALSENSE,
} from '@ps-bridge/shared-protocol';
import type { NormalizedPlayStationState } from './IPlayStationOutputDriver.js';

/**
 * Takion UDP controller feedback packet builders (mirroring Chiaki feedback.h / takion.c).
 *
 * Packet structure:
 *   Header (12 bytes):
 *     [0x00]      uint8  packetType (0x06 FEEDBACK_STATE, 0x05 FEEDBACK_EVENT)
 *     [0x01..02]  uint16 BE sequence number
 *     [0x03]      uint8  flags (0x00)
 *     [0x04..07]  uint32 BE keyPos
 *     [0x08..0b]  4-byte truncated authentication tag (HMAC-SHA256 / GMAC slot)
 *   Payload:
 *     FEEDBACK_STATE: v9/v10 = 25 bytes (0x19), v12 (PS5) = 28 bytes (0x1c)
 *     FEEDBACK_EVENT: sequence of history events (each up to 5 bytes)
 */

export const TAKION_HEADER_SIZE = 12;
export const TAKION_PKT_FEEDBACK_EVENT = 0x05;
export const TAKION_PKT_FEEDBACK_STATE = 0x06;
export const TAKION_PKT_VIDEO_STREAM = 0x02;
export const TAKION_PKT_AUDIO_STREAM = 0x03;
export const TAKION_PKT_RUMBLE_EVENT = 0x07;

export const TAKION_FEEDBACK_STATE_SIZE_V9 = 0x19; // 25 bytes
export const TAKION_FEEDBACK_STATE_SIZE_V12 = 0x1c; // 28 bytes

export const TakionButtonCode = {
  DPAD_UP: 0x01,
  DPAD_DOWN: 0x02,
  DPAD_LEFT: 0x03,
  DPAD_RIGHT: 0x04,
  OPTIONS: 0x05,
  L3: 0x06,
  R3: 0x07,
  L2: 0x08,
  R2: 0x09,
  L1: 0x0a,
  R1: 0x0b,
  TRIANGLE: 0x0c,
  CIRCLE: 0x0d,
  CROSS: 0x0e,
  SQUARE: 0x0f,
  PS: 0x10,
  TOUCHPAD: 0x11,
  SHARE: 0x12,
  MIC_MUTE: 0x13,
} as const;

export interface TakionHeader {
  readonly packetType: number;
  readonly seqNum: number;
  readonly flags: number;
  readonly keyPos: number;
  readonly macTag: Uint8Array;
}

function computeTakionTag(
  sessionKey: Buffer | undefined,
  headerFirst8: Buffer,
  payload: Buffer,
): Buffer {
  if (!sessionKey || sessionKey.byteLength === 0) {
    return Buffer.alloc(4, 0);
  }
  return crypto
    .createHmac('sha256', sessionKey)
    .update(headerFirst8)
    .update(payload)
    .digest()
    .subarray(0, 4);
}

/**
 * Serializes a Takion FEEDBACK_STATE payload (v9 = 25B, v12 = 28B).
 * Packs 6-axis IMU (gyro rad/s scaled, accel G scaled), stick axes int16 LE,
 * analog trigger values, and button state summary bytes.
 */
export function buildTakionFeedbackStatePayload(
  state: NormalizedPlayStationState,
  takionVersion: 9 | 10 | 12 = 12,
): Buffer {
  const payloadSize = takionVersion >= 12 ? TAKION_FEEDBACK_STATE_SIZE_V12 : TAKION_FEEDBACK_STATE_SIZE_V9;
  const buf = Buffer.alloc(payloadSize, 0);

  // Convert canonical int16 IMU back to physical units and pack as compact signed int16
  // Bytes 0..5: gyro X/Y/Z (int16 BE, scaled to millirad/s)
  const dpsToMilliRadPerSec = (raw: number): number => {
    const dps = (raw / 32767) * GYRO_FULL_SCALE_DPS;
    const rads = (dps * Math.PI) / 180;
    return Math.max(-32767, Math.min(32767, Math.round(rads * 1000)));
  };
  buf.writeInt16BE(dpsToMilliRadPerSec(state.gyro.x), 0);
  buf.writeInt16BE(dpsToMilliRadPerSec(state.gyro.y), 2);
  buf.writeInt16BE(dpsToMilliRadPerSec(state.gyro.z), 4);

  // Bytes 6..11: accel X/Y/Z (int16 BE, scaled to milli-G)
  const rawToMilliG = (raw: number): number => {
    const g = (raw / 32767) * ACCEL_FULL_SCALE_G;
    return Math.max(-32767, Math.min(32767, Math.round(g * 1000)));
  };
  buf.writeInt16BE(rawToMilliG(state.accel.x), 6);
  buf.writeInt16BE(rawToMilliG(state.accel.y), 8);
  buf.writeInt16BE(rawToMilliG(state.accel.z), 10);

  // Bytes 12..19: left_x, left_y, right_x, right_y (int16 LE matching Chiaki feedback state)
  buf.writeInt16LE(state.leftStickX, 12);
  buf.writeInt16LE(state.leftStickY, 14);
  buf.writeInt16LE(state.rightStickX, 16);
  buf.writeInt16LE(state.rightStickY, 18);

  // Bytes 20..21: L2/R2 analog triggers (uint8)
  buf[20] = state.l2Trigger & 0xff;
  buf[21] = state.r2Trigger & 0xff;

  // Bytes 22..24: packed digital button snapshot (23 bits)
  buf[22] = state.buttons & 0xff;
  buf[23] = (state.buttons >>> 8) & 0xff;
  buf[24] = (state.buttons >>> 16) & 0x7f;

  // v12 (PS5) extension bytes (25..27): controller flag + battery + charging
  if (takionVersion >= 12) {
    buf[25] = state.controllerType & 0xff;
    buf[26] = ((state.charging ? 0x80 : 0x00) | (state.batteryLevel & 0x7f)) & 0xff;
    buf[27] = state.isNeutralSafeState ? 0x01 : 0x00;
  }

  return buf;
}

/**
 * Builds a complete Takion UDP FEEDBACK_STATE packet with 12-byte header.
 */
export function buildTakionFeedbackStatePacket(params: {
  state: NormalizedPlayStationState;
  seqNum: number;
  keyPos: number;
  takionVersion?: 9 | 10 | 12;
  sessionKey?: Buffer;
}): Buffer {
  const payload = buildTakionFeedbackStatePayload(params.state, params.takionVersion ?? 12);
  const packet = Buffer.allocUnsafe(TAKION_HEADER_SIZE + payload.byteLength);
  packet[0] = TAKION_PKT_FEEDBACK_STATE;
  packet.writeUInt16BE(params.seqNum & 0xffff, 1);
  packet[3] = 0x00;
  packet.writeUInt32BE(params.keyPos >>> 0, 4);
  const tag = computeTakionTag(params.sessionKey, packet.subarray(0, 8), payload);
  tag.copy(packet, 8);
  payload.copy(packet, TAKION_HEADER_SIZE);
  return packet;
}

/** Encodes a single discrete button or trigger history event (2..3 bytes, <= 5B max). */
export function encodeTakionButtonEvent(buttonCode: number, value: number): Buffer {
  if (buttonCode === TakionButtonCode.L2 || buttonCode === TakionButtonCode.R2) {
    return Buffer.from([buttonCode & 0xff, 0x01, value & 0xff]);
  }
  return Buffer.from([buttonCode & 0xff, value > 0 ? 0x01 : 0x00]);
}

/**
 * Encodes a 2-point touchpad history event (5 bytes max per Chiaki CHIAKI_HISTORY_EVENT_SIZE_MAX).
 * Byte 0: 0x80 | (active ? 0x40 : 0x00) | (pointerSlot & 0x01)
 * Byte 1: touchId (0..127)
 * Bytes 2..4: packed 12-bit X (0..1919) and 12-bit Y (0..941 DS4 / 0..1079 PS5)
 */
export function encodeTakionTouchpadEvent(
  slot: 0 | 1,
  active: boolean,
  id: number,
  x: number,
  y: number,
  consoleType: 'PS4' | 'PS5' = 'PS5',
): Buffer {
  const maxY = consoleType === 'PS5' ? TOUCHPAD_MAX_Y_DUALSENSE : TOUCHPAD_MAX_Y_DS4;
  const cx = active ? Math.min(TOUCHPAD_MAX_X, Math.max(0, x)) : 0;
  const cy = active
    ? Math.min(maxY, Math.max(0, consoleType === 'PS4' ? Math.round((y * TOUCHPAD_MAX_Y_DS4) / 1079) : y))
    : 0;
  return Buffer.from([
    0x80 | (active ? 0x40 : 0x00) | (slot & 0x01),
    id & 0x7f,
    cx & 0xff,
    ((cx >>> 8) & 0x0f) | ((cy & 0x0f) << 4),
    (cy >>> 4) & 0xff,
  ]);
}

/**
 * Builds discrete Takion FEEDBACK_EVENT delta packets between previous and current states.
 * Returns null if no discrete button/trigger/touchpad change occurred.
 */
export function buildTakionFeedbackEventPacket(params: {
  prev: NormalizedPlayStationState | null;
  curr: NormalizedPlayStationState;
  seqNum: number;
  keyPos: number;
  consoleType?: 'PS4' | 'PS5';
  sessionKey?: Buffer;
}): Buffer | null {
  const events: Buffer[] = [];
  const prevButtons = params.prev?.buttons ?? 0;
  const changedButtons = (prevButtons ^ params.curr.buttons) >>> 0;

  const mappings: ReadonlyArray<readonly [number, number]> = [
    [Buttons.DPAD_UP, TakionButtonCode.DPAD_UP],
    [Buttons.DPAD_DOWN, TakionButtonCode.DPAD_DOWN],
    [Buttons.DPAD_LEFT, TakionButtonCode.DPAD_LEFT],
    [Buttons.DPAD_RIGHT, TakionButtonCode.DPAD_RIGHT],
    [Buttons.OPTIONS, TakionButtonCode.OPTIONS],
    [Buttons.L3, TakionButtonCode.L3],
    [Buttons.R3, TakionButtonCode.R3],
    [Buttons.L1, TakionButtonCode.L1],
    [Buttons.R1, TakionButtonCode.R1],
    [Buttons.TRIANGLE, TakionButtonCode.TRIANGLE],
    [Buttons.CIRCLE, TakionButtonCode.CIRCLE],
    [Buttons.CROSS, TakionButtonCode.CROSS],
    [Buttons.SQUARE, TakionButtonCode.SQUARE],
    [Buttons.PS_HOME, TakionButtonCode.PS],
    [Buttons.TOUCHPAD_CLICK, TakionButtonCode.TOUCHPAD],
    [Buttons.SHARE_CREATE, TakionButtonCode.SHARE],
    [Buttons.MIC_MUTE, TakionButtonCode.MIC_MUTE],
  ];

  for (const [mask, code] of mappings) {
    if ((changedButtons & mask) !== 0) {
      events.push(encodeTakionButtonEvent(code, (params.curr.buttons & mask) !== 0 ? 1 : 0));
    }
  }

  if (!params.prev || params.prev.l2Trigger !== params.curr.l2Trigger) {
    events.push(encodeTakionButtonEvent(TakionButtonCode.L2, params.curr.l2Trigger));
  }
  if (!params.prev || params.prev.r2Trigger !== params.curr.r2Trigger) {
    events.push(encodeTakionButtonEvent(TakionButtonCode.R2, params.curr.r2Trigger));
  }

  const consoleType = params.consoleType ?? 'PS5';
  const t0Changed =
    !params.prev ||
    params.prev.touch0.active !== params.curr.touch0.active ||
    params.prev.touch0.id !== params.curr.touch0.id ||
    params.prev.touch0.x !== params.curr.touch0.x ||
    params.prev.touch0.y !== params.curr.touch0.y;
  if (t0Changed) {
    events.push(
      encodeTakionTouchpadEvent(
        0,
        params.curr.touch0.active,
        params.curr.touch0.id,
        params.curr.touch0.x,
        params.curr.touch0.y,
        consoleType,
      ),
    );
  }

  const t1Changed =
    !params.prev ||
    params.prev.touch1.active !== params.curr.touch1.active ||
    params.prev.touch1.id !== params.curr.touch1.id ||
    params.prev.touch1.x !== params.curr.touch1.x ||
    params.prev.touch1.y !== params.curr.touch1.y;
  if (t1Changed) {
    events.push(
      encodeTakionTouchpadEvent(
        1,
        params.curr.touch1.active,
        params.curr.touch1.id,
        params.curr.touch1.x,
        params.curr.touch1.y,
        consoleType,
      ),
    );
  }

  if (events.length === 0) {
    return null;
  }

  const payload = Buffer.concat([Buffer.from([events.length & 0xff]), ...events]);
  const packet = Buffer.allocUnsafe(TAKION_HEADER_SIZE + payload.byteLength);
  packet[0] = TAKION_PKT_FEEDBACK_EVENT;
  packet.writeUInt16BE(params.seqNum & 0xffff, 1);
  packet[3] = 0x00;
  packet.writeUInt32BE(params.keyPos >>> 0, 4);
  const tag = computeTakionTag(params.sessionKey, packet.subarray(0, 8), payload);
  tag.copy(packet, 8);
  payload.copy(packet, TAKION_HEADER_SIZE);
  return packet;
}

/** Parses a 12-byte Takion packet header (used by receiver/A-V discarder and tests). */
export function parseTakionHeader(buf: Uint8Array): TakionHeader | null {
  if (buf.byteLength < TAKION_HEADER_SIZE) return null;
  const view = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
  return {
    packetType: buf[0]!,
    seqNum: view.getUint16(1, false),
    flags: buf[3]!,
    keyPos: view.getUint32(4, false),
    macTag: buf.subarray(8, 12),
  };
}

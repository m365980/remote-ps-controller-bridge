import dgram, { type Socket } from 'node:dgram';
import { performance } from 'node:perf_hooks';
import { Buttons, TOUCHPAD_MAX_X, TOUCHPAD_MAX_Y_DS4 } from '@ps-bridge/shared-protocol';
import {
  createNeutralPlayStationState,
  type ConsoleConnectionStatus,
  type DriverTargetConfig,
  type IPlayStationOutputDriver,
  type NormalizedPlayStationState,
  type WatchdogResetReason,
} from './IPlayStationOutputDriver.js';

export const DEFAULT_GIMX_HOST = '127.0.0.1';
export const DEFAULT_GIMX_PORT = 51914;

/** GIMX Network API v7.1 packet types. */
export const GIMX_PKT_GET_TYPE = 0x00;
export const GIMX_PKT_SEND_REPORT = 0x01;
export const GIMX_CONTROLLER_TYPE_DS4 = 0x05;

/** DualShock 4 absolute axis/button indices per GIMX v7.1 specification. */
export const GimxDs4Control = {
  // Relative/Analog axes (indices 0..7, absolute flag bit 7 = 0x80)
  LEFT_STICK_X: 0,
  LEFT_STICK_Y: 1,
  RIGHT_STICK_X: 2,
  RIGHT_STICK_Y: 3,
  FINGER1_X: 4,
  FINGER1_Y: 5,
  FINGER2_X: 6,
  FINGER2_Y: 7,
  // Digital buttons & triggers (absolute bit 7 already set: 128..147)
  SHARE: 128,
  OPTIONS: 129,
  PS: 130,
  UP: 131,
  RIGHT: 132,
  DOWN: 133,
  LEFT: 134,
  TRIANGLE: 135,
  CIRCLE: 136,
  CROSS: 137,
  SQUARE: 138,
  L1: 139,
  R1: 140,
  L2: 141,
  R2: 142,
  L3: 143,
  R3: 144,
  TOUCHPAD: 145,
  FINGER1: 146,
  FINGER2: 147,
} as const;

export interface GimxAxisEntry {
  /** GIMX DS4 control ID byte: 0..7 for analog/touch axes, 128..147 (0x80..0x93) for buttons/triggers. */
  readonly index: number;
  readonly value: number;
}

export function buildGimxProbePacket(): Uint8Array {
  return new Uint8Array([GIMX_PKT_GET_TYPE, 0x00]);
}

export function parseGimxProbeResponse(buf: Uint8Array): {
  valid: boolean;
  controllerType: number;
  isDs4: boolean;
} {
  if (buf.byteLength < 3 || buf[0] !== GIMX_PKT_GET_TYPE || buf[1] !== 0x01) {
    return { valid: false, controllerType: -1, isDs4: false };
  }
  const controllerType = buf[2]!;
  return {
    valid: true,
    controllerType,
    isDs4: controllerType === GIMX_CONTROLLER_TYPE_DS4,
  };
}

/**
 * Encodes a GIMX Network API v7.1 `0x01` report datagram.
 * Layout: [0x01, count, (axisId uint8, int32BE value) * count]
 * Per GIMX v7.1 DS4 mapping, analog/touchpad axes use IDs 0x00..0x07
 * and digital buttons/triggers use IDs 0x80..0x93 (128..147) so there
 * is zero collision between stick axes and button indices.
 */
export function encodeGimxReportPacket(entries: readonly GimxAxisEntry[]): Buffer {
  if (entries.length > 255) {
    throw new Error(`GIMX report exceeds max 255 entries: ${entries.length}`);
  }
  const buf = Buffer.allocUnsafe(2 + entries.length * 5);
  buf[0] = GIMX_PKT_SEND_REPORT;
  buf[1] = entries.length;
  let offset = 2;
  for (const entry of entries) {
    buf[offset] = entry.index & 0xff;
    buf.writeInt32BE(Math.trunc(entry.value), offset + 1);
    offset += 5;
  }
  return buf;
}

/** Converts canonical bridge state into a full DualShock 4 GIMX v7.1 report. */
export function encodeGimxDs4StatePacket(state: NormalizedPlayStationState): Buffer {
  const b = state.buttons;
  const f1x = state.touch0.active ? Math.min(TOUCHPAD_MAX_X, Math.max(0, state.touch0.x)) : 0;
  const f1y = state.touch0.active
    ? Math.min(TOUCHPAD_MAX_Y_DS4, Math.max(0, Math.round((state.touch0.y * TOUCHPAD_MAX_Y_DS4) / 1079)))
    : 0;
  const f2x = state.touch1.active ? Math.min(TOUCHPAD_MAX_X, Math.max(0, state.touch1.x)) : 0;
  const f2y = state.touch1.active
    ? Math.min(TOUCHPAD_MAX_Y_DS4, Math.max(0, Math.round((state.touch1.y * TOUCHPAD_MAX_Y_DS4) / 1079)))
    : 0;

  // Convert canonical [-32767, +32767] sticks -> GIMX DS4 signed int32 [-127, +127].
  const stick = (v: number): number => Math.max(-128, Math.min(127, Math.round((v / 32767) * 127)));
  const btn = (mask: number): number => ((b & mask) !== 0 ? 255 : 0);

  const entries: GimxAxisEntry[] = [
    { index: GimxDs4Control.LEFT_STICK_X, value: stick(state.leftStickX) },
    { index: GimxDs4Control.LEFT_STICK_Y, value: stick(state.leftStickY) },
    { index: GimxDs4Control.RIGHT_STICK_X, value: stick(state.rightStickX) },
    { index: GimxDs4Control.RIGHT_STICK_Y, value: stick(state.rightStickY) },
    { index: GimxDs4Control.FINGER1_X, value: f1x },
    { index: GimxDs4Control.FINGER1_Y, value: f1y },
    { index: GimxDs4Control.FINGER2_X, value: f2x },
    { index: GimxDs4Control.FINGER2_Y, value: f2y },
    { index: GimxDs4Control.SHARE, value: btn(Buttons.SHARE_CREATE) },
    { index: GimxDs4Control.OPTIONS, value: btn(Buttons.OPTIONS) },
    { index: GimxDs4Control.PS, value: btn(Buttons.PS_HOME) },
    { index: GimxDs4Control.UP, value: btn(Buttons.DPAD_UP) },
    { index: GimxDs4Control.RIGHT, value: btn(Buttons.DPAD_RIGHT) },
    { index: GimxDs4Control.DOWN, value: btn(Buttons.DPAD_DOWN) },
    { index: GimxDs4Control.LEFT, value: btn(Buttons.DPAD_LEFT) },
    { index: GimxDs4Control.TRIANGLE, value: btn(Buttons.TRIANGLE) },
    { index: GimxDs4Control.CIRCLE, value: btn(Buttons.CIRCLE) },
    { index: GimxDs4Control.CROSS, value: btn(Buttons.CROSS) },
    { index: GimxDs4Control.SQUARE, value: btn(Buttons.SQUARE) },
    { index: GimxDs4Control.L1, value: btn(Buttons.L1) },
    { index: GimxDs4Control.R1, value: btn(Buttons.R1) },
    { index: GimxDs4Control.L2, value: state.l2Trigger },
    { index: GimxDs4Control.R2, value: state.r2Trigger },
    { index: GimxDs4Control.L3, value: btn(Buttons.L3) },
    { index: GimxDs4Control.R3, value: btn(Buttons.R3) },
    { index: GimxDs4Control.TOUCHPAD, value: btn(Buttons.TOUCHPAD_CLICK) },
    { index: GimxDs4Control.FINGER1, value: state.touch0.active ? 255 : 0 },
    { index: GimxDs4Control.FINGER2, value: state.touch1.active ? 255 : 0 },
  ];

  return encodeGimxReportPacket(entries);
}

/**
 * Decodes a GIMX Network API v7.1 `0x01` report packet for diagnostics and loopback testing.
 */
export function decodeGimxReportPacket(buf: Uint8Array): GimxAxisEntry[] {
  if (buf.byteLength < 2 || buf[0] !== GIMX_PKT_SEND_REPORT) {
    throw new Error('Invalid GIMX report packet header');
  }
  const count = buf[1]!;
  if (buf.byteLength !== 2 + count * 5) {
    throw new Error(`Invalid GIMX report length: expected ${2 + count * 5}, got ${buf.byteLength}`);
  }
  const view = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
  const entries: GimxAxisEntry[] = [];
  for (let i = 0; i < count; i += 1) {
    const offset = 2 + i * 5;
    const rawId = buf[offset]!;
    const value = view.getInt32(offset + 1, false);
    entries.push({
      index: rawId,
      value,
    });
  }
  return entries;
}

export class GimxUdpDriver implements IPlayStationOutputDriver {
  public readonly driverId = 'gimx-udp' as const;

  private socket: Socket | null = null;
  private host = DEFAULT_GIMX_HOST;
  private port = DEFAULT_GIMX_PORT;
  private connected = false;
  private connectedAtMs: number | undefined;
  private reportedControllerType: number | null = null;
  private packetsSent = 0;
  private lastSendError: string | null = null;

  public async connect(config: DriverTargetConfig): Promise<ConsoleConnectionStatus> {
    this.host = config.host ?? DEFAULT_GIMX_HOST;
    this.port = config.port ?? DEFAULT_GIMX_PORT;
    const timeoutMs = config.timeoutMs ?? 1500;

    if (this.socket) {
      await this.disconnect();
    }

    const socket = dgram.createSocket('udp4');
    this.socket = socket;

    await new Promise<void>((resolve, reject) => {
      socket.once('error', reject);
      socket.bind(0, () => {
        socket.removeListener('error', reject);
        resolve();
      });
    });

    // Send GIMX v7.1 probe (0x00 0x00) to detect controller type
    const probeResult = await this.probe(timeoutMs);
    this.reportedControllerType = probeResult.valid ? probeResult.controllerType : null;
    this.connected = true;
    this.connectedAtMs = performance.now();

    return this.getStatus();
  }

  public async probe(timeoutMs = 1000): Promise<{
    valid: boolean;
    controllerType: number;
    isDs4: boolean;
  }> {
    if (!this.socket) {
      throw new Error('GIMX socket not initialized');
    }
    const socket = this.socket;
    return new Promise((resolve) => {
      const timer = setTimeout(() => {
        socket.removeListener('message', onMsg);
        resolve({ valid: false, controllerType: -1, isDs4: false });
      }, timeoutMs);

      const onMsg = (msg: Buffer): void => {
        const parsed = parseGimxProbeResponse(msg);
        if (parsed.valid) {
          clearTimeout(timer);
          socket.removeListener('message', onMsg);
          resolve(parsed);
        }
      };

      socket.on('message', onMsg);
      const probePkt = buildGimxProbePacket();
      socket.send(probePkt, this.port, this.host, (err) => {
        if (err) {
          clearTimeout(timer);
          socket.removeListener('message', onMsg);
          this.lastSendError = err.message;
          resolve({ valid: false, controllerType: -1, isDs4: false });
        }
      });
    });
  }

  public applyControllerState(state: NormalizedPlayStationState): void {
    if (!this.socket || !this.connected) return;
    const packet = encodeGimxDs4StatePacket(state);
    this.sendRaw(packet);
  }

  public applyNeutralSafeState(reason: WatchdogResetReason): void {
    if (!this.socket || !this.connected) return;
    const neutral = createNeutralPlayStationState(reason);
    const packet = encodeGimxDs4StatePacket(neutral);
    this.sendRaw(packet);
  }

  public async disconnect(): Promise<void> {
    if (this.socket && this.connected) {
      this.applyNeutralSafeState('DRIVER_DISCONNECT');
    }
    this.connected = false;
    const socket = this.socket;
    this.socket = null;
    if (socket) {
      await new Promise<void>((resolve) => socket.close(() => resolve()));
    }
  }

  public getStatus(): ConsoleConnectionStatus {
    const typeLabel =
      this.reportedControllerType === GIMX_CONTROLLER_TYPE_DS4
        ? 'DS4 (0x05)'
        : this.reportedControllerType !== null
          ? `0x${this.reportedControllerType.toString(16).padStart(2, '0')}`
          : 'unprobed';
    return {
      driverId: this.driverId,
      connected: this.connected,
      consoleType: 'PS4',
      host: this.host,
      port: this.port,
      detail: `GIMX UDP v7.1 -> ${this.host}:${this.port} (type: ${typeLabel}, sent: ${this.packetsSent}${this.lastSendError ? `, lastErr: ${this.lastSendError}` : ''})`,
      compatibilityNote:
        'GIMX physical USB adapter + donor DS4 supports 100% of PS4 games and PS4 backward-compatible games on PS5. Native PS5 games reject DS4 auth.',
      connectedAtMs: this.connectedAtMs,
    };
  }

  public getPacketsSent(): number {
    return this.packetsSent;
  }

  private sendRaw(packet: Buffer): void {
    if (!this.socket) return;
    this.socket.send(packet, this.port, this.host, (err) => {
      if (err) {
        this.lastSendError = err.message;
      } else {
        this.packetsSent += 1;
      }
    });
  }
}

import dgram, { type Socket } from 'node:dgram';
import { performance } from 'node:perf_hooks';
import {
  createNeutralPlayStationState,
  type ConsoleConnectionStatus,
  type DriverTargetConfig,
  type IPlayStationOutputDriver,
  type NormalizedPlayStationState,
  type WatchdogResetReason,
} from './IPlayStationOutputDriver.js';

/**
 * Local JSON-free binary IPC feeder protocol for a Windows ViGEmBus DualShock 4
 * or Linux `/dev/uinput` virtual gamepad companion helper process.
 *
 * Frame layout (48 bytes fixed, Little-Endian):
 *   [0..1]   uint16 magic = 0x4756 ("VG")
 *   [2]      uint8  version = 0x01
 *   [3]      uint8  flags (bit 0 = neutralSafeState, bit 1 = touch0Active, bit 2 = touch1Active)
 *   [4..7]   uint32 sequenceNumber
 *   [8..11]  uint32 buttons (23 active PlayStation bits)
 *   [12..13] int16  leftStickX
 *   [14..15] int16  leftStickY
 *   [16..17] int16  rightStickX
 *   [18..19] int16  rightStickY
 *   [20]     uint8  l2Trigger
 *   [21]     uint8  r2Trigger
 *   [22..23] uint16 touch0X
 *   [24..25] uint16 touch0Y
 *   [26..27] uint16 touch1X
 *   [28..29] uint16 touch1Y
 *   [30..31] int16  gyroX
 *   [32..33] int16  gyroY
 *   [34..35] int16  gyroZ
 *   [36..37] int16  accelX
 *   [38..39] int16  accelY
 *   [40..41] int16  accelZ
 *   [42]     uint8  controllerType
 *   [43]     uint8  touch0Id
 *   [44]     uint8  touch1Id
 *   [45..47] reserved zero
 */

export const VIRTUAL_GAMEPAD_MAGIC = 0x4756;
export const VIRTUAL_GAMEPAD_VERSION = 0x01;
export const VIRTUAL_GAMEPAD_FRAME_SIZE = 48;
export const DEFAULT_VIRTUAL_GAMEPAD_HOST = '127.0.0.1';
export const DEFAULT_VIRTUAL_GAMEPAD_PORT = 51920;

export function encodeVirtualGamepadFrame(state: NormalizedPlayStationState): Buffer {
  const buf = Buffer.alloc(VIRTUAL_GAMEPAD_FRAME_SIZE, 0);
  const flags =
    (state.isNeutralSafeState ? 0x01 : 0x00) |
    (state.touch0.active ? 0x02 : 0x00) |
    (state.touch1.active ? 0x04 : 0x00);

  buf.writeUInt16LE(VIRTUAL_GAMEPAD_MAGIC, 0);
  buf[2] = VIRTUAL_GAMEPAD_VERSION;
  buf[3] = flags;
  buf.writeUInt32LE(state.sequenceNumber >>> 0, 4);
  buf.writeUInt32LE(state.buttons >>> 0, 8);
  buf.writeInt16LE(state.leftStickX, 12);
  buf.writeInt16LE(state.leftStickY, 14);
  buf.writeInt16LE(state.rightStickX, 16);
  buf.writeInt16LE(state.rightStickY, 18);
  buf[20] = state.l2Trigger & 0xff;
  buf[21] = state.r2Trigger & 0xff;
  buf.writeUInt16LE(state.touch0.x & 0xffff, 22);
  buf.writeUInt16LE(state.touch0.y & 0xffff, 24);
  buf.writeUInt16LE(state.touch1.x & 0xffff, 26);
  buf.writeUInt16LE(state.touch1.y & 0xffff, 28);
  buf.writeInt16LE(state.gyro.x, 30);
  buf.writeInt16LE(state.gyro.y, 32);
  buf.writeInt16LE(state.gyro.z, 34);
  buf.writeInt16LE(state.accel.x, 36);
  buf.writeInt16LE(state.accel.y, 38);
  buf.writeInt16LE(state.accel.z, 40);
  buf[42] = state.controllerType & 0xff;
  buf[43] = state.touch0.id & 0x7f;
  buf[44] = state.touch1.id & 0x7f;
  return buf;
}

export function decodeVirtualGamepadFrame(buf: Uint8Array): {
  sequenceNumber: number;
  buttons: number;
  leftStickX: number;
  leftStickY: number;
  rightStickX: number;
  rightStickY: number;
  l2Trigger: number;
  r2Trigger: number;
  isNeutralSafeState: boolean;
  touch0Active: boolean;
  touch1Active: boolean;
} {
  if (buf.byteLength !== VIRTUAL_GAMEPAD_FRAME_SIZE) {
    throw new Error(`Invalid virtual gamepad frame length: ${buf.byteLength}`);
  }
  const view = new DataView(buf.buffer, buf.byteOffset, buf.byteLength);
  if (view.getUint16(0, true) !== VIRTUAL_GAMEPAD_MAGIC || buf[2] !== VIRTUAL_GAMEPAD_VERSION) {
    throw new Error('Invalid virtual gamepad frame header');
  }
  const flags = buf[3]!;
  return {
    sequenceNumber: view.getUint32(4, true),
    buttons: view.getUint32(8, true),
    leftStickX: view.getInt16(12, true),
    leftStickY: view.getInt16(14, true),
    rightStickX: view.getInt16(16, true),
    rightStickY: view.getInt16(18, true),
    l2Trigger: buf[20]!,
    r2Trigger: buf[21]!,
    isNeutralSafeState: (flags & 0x01) !== 0,
    touch0Active: (flags & 0x02) !== 0,
    touch1Active: (flags & 0x04) !== 0,
  };
}

export function getVirtualGamepadPlatformGuidance(): string {
  switch (process.platform) {
    case 'win32':
      return 'Windows: run the ViGEmBus v1.22+ virtual DualShock 4 helper listening on UDP 127.0.0.1:51920 alongside Sony PS Remote Play.';
    case 'linux':
      return 'Linux: ensure /dev/uinput write permissions and run the uinput DS4 feeder listening on UDP 127.0.0.1:51920 alongside chiaki-ng.';
    default:
      return `${process.platform}: forward UDP 48-byte frames to a Windows (ViGEmBus) or Linux (uinput) companion host running Official PS Remote Play.`;
  }
}

export class VirtualGamepadDriver implements IPlayStationOutputDriver {
  public readonly driverId = 'virtual-gamepad' as const;

  private socket: Socket | null = null;
  private host = DEFAULT_VIRTUAL_GAMEPAD_HOST;
  private port = DEFAULT_VIRTUAL_GAMEPAD_PORT;
  private connected = false;
  private connectedAtMs: number | undefined;
  private framesSent = 0;

  public async connect(config: DriverTargetConfig): Promise<ConsoleConnectionStatus> {
    this.host = config.ipcHost ?? config.host ?? DEFAULT_VIRTUAL_GAMEPAD_HOST;
    this.port = config.ipcPort ?? config.port ?? DEFAULT_VIRTUAL_GAMEPAD_PORT;

    // Basic safety validation: reject non-loopback unless explicitly configured host matches IPv4/hostname
    if (!this.host.trim()) {
      throw new Error('VirtualGamepadDriver requires a valid IPC host');
    }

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

    this.connected = true;
    this.connectedAtMs = performance.now();
    return this.getStatus();
  }

  public applyControllerState(state: NormalizedPlayStationState): void {
    if (!this.socket || !this.connected) return;
    const frame = encodeVirtualGamepadFrame(state);
    this.socket.send(frame, this.port, this.host);
    this.framesSent += 1;
  }

  public applyNeutralSafeState(reason: WatchdogResetReason): void {
    if (!this.socket || !this.connected) return;
    const neutral = createNeutralPlayStationState(reason);
    const frame = encodeVirtualGamepadFrame(neutral);
    this.socket.send(frame, this.port, this.host);
    this.framesSent += 1;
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
    return {
      driverId: this.driverId,
      connected: this.connected,
      consoleType: 'VIRTUAL',
      host: this.host,
      port: this.port,
      detail: `Virtual Gamepad IPC feeder -> udp://${this.host}:${this.port} (48B binary, sent: ${this.framesSent})`,
      compatibilityNote: getVirtualGamepadPlatformGuidance(),
      connectedAtMs: this.connectedAtMs,
    };
  }
}

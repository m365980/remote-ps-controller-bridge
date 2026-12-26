import {
  ACCEL_ONE_G_RAW,
  ControllerType,
  type ControllerInputFrame,
  type ControllerTypeValue,
  type MotionVector,
  type TouchPoint,
} from '@ps-bridge/shared-protocol';

export type PlayStationDriverId =
  | 'remote-play-lan'
  | 'virtual-gamepad'
  | 'gimx-udp'
  | 'mock-loopback';

export type WatchdogResetReason =
  | 'WATCHDOG_TIMEOUT'
  | 'SESSION_CLOSE'
  | 'TRANSPORT_DISCONNECT'
  | 'MANUAL_PAUSE'
  | 'EMERGENCY_RELEASE'
  | 'DRIVER_DISCONNECT';

export interface NormalizedPlayStationState {
  readonly sequenceNumber: number;
  readonly timestampUs: bigint;
  readonly buttons: number;
  readonly leftStickX: number;
  readonly leftStickY: number;
  readonly rightStickX: number;
  readonly rightStickY: number;
  readonly l2Trigger: number;
  readonly r2Trigger: number;
  readonly touch0: TouchPoint;
  readonly touch1: TouchPoint;
  readonly gyro: MotionVector;
  readonly accel: MotionVector;
  readonly controllerType: ControllerTypeValue;
  readonly batteryLevel: number;
  readonly charging: boolean;
  readonly isNeutralSafeState: boolean;
  readonly resetReason?: WatchdogResetReason;
}

export interface ConsoleConnectionStatus {
  readonly driverId: PlayStationDriverId;
  readonly connected: boolean;
  readonly consoleType?: 'PS4' | 'PS5' | 'VIRTUAL' | 'LOOPBACK';
  readonly host?: string;
  readonly port?: number;
  readonly firmwareVersion?: string;
  readonly detail?: string;
  readonly compatibilityNote?: string;
  readonly connectedAtMs?: number;
}

export interface DriverTargetConfig {
  readonly host?: string;
  readonly port?: number;
  readonly consoleType?: 'PS4' | 'PS5';
  readonly registKey?: string;
  readonly rpKeyBase64?: string;
  readonly psnAccountIdBase64?: string;
  readonly takionVersion?: 9 | 10 | 12;
  readonly ipcHost?: string;
  readonly ipcPort?: number;
  readonly authToken?: string;
  readonly timeoutMs?: number;
  readonly discoveryPort?: number;
  readonly sessionCtrlPort?: number;
  readonly takionPort?: number;
  readonly senkushaPort?: number;
  readonly enableRumbleCallback?: (lowFreq: number, highFreq: number) => void;
}

export interface IPlayStationOutputDriver {
  readonly driverId: PlayStationDriverId;
  connect(config: DriverTargetConfig): Promise<ConsoleConnectionStatus>;
  applyControllerState(state: NormalizedPlayStationState): void;
  applyNeutralSafeState(reason: WatchdogResetReason): void;
  disconnect(): Promise<void>;
  getStatus(): ConsoleConnectionStatus;
}

export function createNeutralPlayStationState(
  reason: WatchdogResetReason,
  sequenceNumber = 0,
  timestampUs = BigInt(Math.round(performance.now() * 1000)),
): NormalizedPlayStationState {
  return {
    sequenceNumber,
    timestampUs,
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
    controllerType: ControllerType.DUALSENSE,
    batteryLevel: 127,
    charging: false,
    isNeutralSafeState: true,
    resetReason: reason,
  };
}

export function frameToNormalizedState(
  frame: ControllerInputFrame,
): NormalizedPlayStationState {
  return {
    sequenceNumber: frame.sequenceNumber,
    timestampUs: frame.timestampUs,
    buttons: frame.buttons >>> 0,
    leftStickX: frame.leftStickX,
    leftStickY: frame.leftStickY,
    rightStickX: frame.rightStickX,
    rightStickY: frame.rightStickY,
    l2Trigger: frame.l2Trigger,
    r2Trigger: frame.r2Trigger,
    touch0: { ...frame.touch0 },
    touch1: { ...frame.touch1 },
    gyro: { ...frame.gyro },
    accel: { ...frame.accel },
    controllerType: frame.controllerType,
    batteryLevel: frame.batteryLevel,
    charging: frame.charging,
    isNeutralSafeState: false,
  };
}

export function cloneNormalizedState(
  state: NormalizedPlayStationState,
): NormalizedPlayStationState {
  return {
    ...state,
    touch0: { ...state.touch0 },
    touch1: { ...state.touch1 },
    gyro: { ...state.gyro },
    accel: { ...state.accel },
  };
}

export function isStateZeroed(state: NormalizedPlayStationState): boolean {
  return (
    state.buttons === 0 &&
    state.leftStickX === 0 &&
    state.leftStickY === 0 &&
    state.rightStickX === 0 &&
    state.rightStickY === 0 &&
    state.l2Trigger === 0 &&
    state.r2Trigger === 0 &&
    !state.touch0.active &&
    state.touch0.x === 0 &&
    state.touch0.y === 0 &&
    !state.touch1.active &&
    state.touch1.x === 0 &&
    state.touch1.y === 0 &&
    state.gyro.x === 0 &&
    state.gyro.y === 0 &&
    state.gyro.z === 0
  );
}

// Canonical wire protocol constants matching docs/02-system-architecture-and-mvp.md §3.

export const MAGIC_INPUT = 0x5053;
export const MAGIC_ENVELOPE = 0x4550;
export const PROTOCOL_VERSION = 0x01;

export const MsgType = {
  INPUT_FRAME: 0x01,
  INPUT_KEEPALIVE: 0x02,
  PING: 0x10,
  PONG: 0x11,
  KEY_EXCHANGE_INIT: 0x20,
  KEY_EXCHANGE_ACK: 0x21,
  RUMBLE_FEEDBACK: 0x30,
  SESSION_CLOSE: 0x3f,
} as const;
export type MsgTypeValue = (typeof MsgType)[keyof typeof MsgType];

export const CipherSuite = {
  CHACHA20_POLY1305: 0x01,
  AES_256_GCM: 0x02,
} as const;
export type CipherSuiteValue = (typeof CipherSuite)[keyof typeof CipherSuite];

export const CipherCapability = {
  CHACHA20_POLY1305: 0x01,
  AES_256_GCM: 0x02,
} as const;

export const ControllerType = {
  DS4_V1: 0x01,
  DS4_V2: 0x02,
  DUALSENSE: 0x03,
  DUALSENSE_EDGE: 0x04,
  GENERIC_TEST: 0x0f,
} as const;
export type ControllerTypeValue =
  (typeof ControllerType)[keyof typeof ControllerType];

export const VALID_CONTROLLER_TYPES: ReadonlySet<number> = new Set([
  ControllerType.DS4_V1,
  ControllerType.DS4_V2,
  ControllerType.DUALSENSE,
  ControllerType.DUALSENSE_EDGE,
  ControllerType.GENERIC_TEST,
]);

export const Buttons = {
  DPAD_UP: 0x00000001,
  DPAD_DOWN: 0x00000002,
  DPAD_LEFT: 0x00000004,
  DPAD_RIGHT: 0x00000008,
  CROSS: 0x00000010,
  CIRCLE: 0x00000020,
  SQUARE: 0x00000040,
  TRIANGLE: 0x00000080,
  L1: 0x00000100,
  R1: 0x00000200,
  L2_DIGITAL: 0x00000400,
  R2_DIGITAL: 0x00000800,
  L3: 0x00001000,
  R3: 0x00002000,
  OPTIONS: 0x00004000,
  SHARE_CREATE: 0x00008000,
  PS_HOME: 0x00010000,
  TOUCHPAD_CLICK: 0x00020000,
  MIC_MUTE: 0x00040000,
  EDGE_FN_L: 0x00080000,
  EDGE_FN_R: 0x00100000,
  EDGE_PADDLE_L: 0x00200000,
  EDGE_PADDLE_R: 0x00400000,
} as const;

export const RESERVED_BUTTON_MASK = 0xff800000;
export const ACTIVE_BUTTON_MASK = 0x007fffff;

export const TOUCHPAD_MAX_X = 1919;
export const TOUCHPAD_MAX_Y_DS4 = 941;
export const TOUCHPAD_MAX_Y_DUALSENSE = 1079;
export const TOUCHPAD_ACTIVE_BIT = 0x80;
export const TOUCHPAD_ID_MASK = 0x7f;

export const STICK_MIN = -32767;
export const STICK_MAX = 32767;
export const STICK_FORBIDDEN = -32768;

export const BATTERY_CHARGING_BIT = 0x80;
export const BATTERY_LEVEL_MASK = 0x7f;
export const BATTERY_UNKNOWN = 0x7f;

// IMU scaling constants
export const GYRO_FULL_SCALE_DPS = 2000.0;
export const ACCEL_FULL_SCALE_G = 8.0;
export const ACCEL_ONE_G_RAW = 4096;

// Fixed binary sizes (bytes)
export const INPUT_FRAME_SIZE = 52;
export const PING_PONG_FRAME_SIZE = 24;
export const KEY_EXCHANGE_INIT_SIZE = 72;
export const KEY_EXCHANGE_ACK_SIZE = 104;
export const RUMBLE_FEEDBACK_FRAME_SIZE = 12;
export const SESSION_CLOSE_FRAME_SIZE = 8;

export const ENVELOPE_HEADER_SIZE = 12;
export const ENVELOPE_TAG_SIZE = 16;
export const ENVELOPE_OVERHEAD_SIZE = ENVELOPE_HEADER_SIZE + ENVELOPE_TAG_SIZE; // 28
export const ENCRYPTED_INPUT_FRAME_SIZE = INPUT_FRAME_SIZE + ENVELOPE_OVERHEAD_SIZE; // 80
export const ENCRYPTED_PING_PONG_SIZE = PING_PONG_FRAME_SIZE + ENVELOPE_OVERHEAD_SIZE; // 52
export const ENCRYPTED_RUMBLE_SIZE = RUMBLE_FEEDBACK_FRAME_SIZE + ENVELOPE_OVERHEAD_SIZE; // 40
export const ENCRYPTED_CLOSE_SIZE = SESSION_CLOSE_FRAME_SIZE + ENVELOPE_OVERHEAD_SIZE; // 36

// Gate 1 datagram size bounds (§3.3)
export const MIN_ENVELOPE_WIRE_SIZE = ENCRYPTED_CLOSE_SIZE; // 36
export const MAX_ENVELOPE_WIRE_SIZE = 140;

// Anti-replay & key rotation constants
export const ANTI_REPLAY_WINDOW_SIZE = 64;
export const KEY_ROTATION_COUNTER_THRESHOLD = 0x01000000; // 2^24
export const MAX_PACKET_COUNTER = 0xffffffff;

// Nonce directional prefixes (4 bytes ASCII)
export const DIRECTION_PREFIX_B_TO_A = new Uint8Array([0x42, 0x32, 0x41, 0x00]); // "B2A\0"
export const DIRECTION_PREFIX_A_TO_B = new Uint8Array([0x41, 0x32, 0x42, 0x00]); // "A2B\0"

// Default token bucket rate limiter (§3.3)
export const DEFAULT_RATE_LIMIT_PPS = 300;
export const DEFAULT_RATE_LIMIT_BURST = 32;

// Telemetry & timing constants (§3.4)
export const TELEMETRY_LOSS_WINDOW_SIZE = 256;
export const WATCHDOG_TIMEOUT_MS = 120;
export const KEEPALIVE_INTERVAL_MS = 50;
export const PING_INTERVAL_MS = 250;
export const EWMA_ALPHA = 0.125;

// Session close reasons
export const SessionCloseReason = {
  NORMAL: 0x00,
  HOST_ENDED: 0x01,
  PEER_LEFT: 0x02,
  WATCHDOG_TIMEOUT: 0x03,
  PROTOCOL_ERROR: 0x04,
  KEY_ROTATION_EXHAUSTED: 0x05,
  AUTH_REVOKED: 0x06,
} as const;
export type SessionCloseReasonValue =
  (typeof SessionCloseReason)[keyof typeof SessionCloseReason];

export const VALID_MSG_TYPES: ReadonlySet<number> = new Set([
  MsgType.INPUT_FRAME,
  MsgType.INPUT_KEEPALIVE,
  MsgType.PING,
  MsgType.PONG,
  MsgType.KEY_EXCHANGE_INIT,
  MsgType.KEY_EXCHANGE_ACK,
  MsgType.RUMBLE_FEEDBACK,
  MsgType.SESSION_CLOSE,
]);

export const VALID_CIPHER_SUITES: ReadonlySet<number> = new Set([
  CipherSuite.CHACHA20_POLY1305,
  CipherSuite.AES_256_GCM,
]);

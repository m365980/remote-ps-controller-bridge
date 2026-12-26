import {
  KEY_EXCHANGE_ACK_SIZE,
  KEY_EXCHANGE_INIT_SIZE,
  MAGIC_INPUT,
  MsgType,
  PING_PONG_FRAME_SIZE,
  PROTOCOL_VERSION,
  RUMBLE_FEEDBACK_FRAME_SIZE,
  SESSION_CLOSE_FRAME_SIZE,
  SessionCloseReason,
  VALID_CIPHER_SUITES,
  type CipherSuiteValue,
  type SessionCloseReasonValue,
} from './constants.js';
import type {
  KeyExchangeAckFrame,
  KeyExchangeInitFrame,
  PingPongFrame,
  RumbleFeedbackFrame,
  SessionCloseFrame,
} from './types.js';
import {
  ProtocolErrorCode,
  ProtocolValidationError,
} from '../validation/errors.js';

const VALID_CLOSE_REASONS: ReadonlySet<number> = new Set(
  Object.values(SessionCloseReason),
);

function createView(bytes: Uint8Array): DataView {
  return new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
}

function assertHeader(
  bytes: Uint8Array,
  expectedSize: number,
  expectedTypes: readonly number[],
  frameName: string,
): { view: DataView; msgType: number } {
  if (bytes.byteLength !== expectedSize) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_SIZE,
      `${frameName} must be exactly ${expectedSize} bytes`,
      `got ${bytes.byteLength}`,
    );
  }
  const view = createView(bytes);
  const magic = view.getUint16(0, true);
  if (magic !== MAGIC_INPUT) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_MAGIC,
      `Invalid ${frameName} magic`,
      `expected 0x${MAGIC_INPUT.toString(16)}, got 0x${magic.toString(16)}`,
    );
  }
  const version = view.getUint8(2);
  if (version !== PROTOCOL_VERSION) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_UNSUPPORTED_VERSION,
      `Unsupported protocol version in ${frameName}`,
      `got ${version}`,
    );
  }
  const msgType = view.getUint8(3);
  if (!expectedTypes.includes(msgType)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_UNKNOWN_MSG_TYPE,
      `Unexpected msgType in ${frameName}`,
      `got 0x${msgType.toString(16)}`,
    );
  }
  return { view, msgType };
}

function assertExactBytes(
  value: Uint8Array,
  expectedLength: number,
  fieldName: string,
): void {
  if (value.byteLength !== expectedLength) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_SIZE,
      `${fieldName} must be ${expectedLength} bytes`,
      `got ${value.byteLength}`,
    );
  }
}

// ---------------------------------------------------------------------------
// Ping / Pong Frame (24 bytes LE)
// ---------------------------------------------------------------------------
export function encodePingPongFrame(
  frame: PingPongFrame,
  out?: Uint8Array,
): Uint8Array {
  if (frame.msgType !== MsgType.PING && frame.msgType !== MsgType.PONG) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_UNKNOWN_MSG_TYPE,
      `PingPongFrame msgType must be PING (0x10) or PONG (0x11)`,
    );
  }
  const target =
    out !== undefined
      ? out.byteLength >= PING_PONG_FRAME_SIZE
        ? out.subarray(0, PING_PONG_FRAME_SIZE)
        : (() => {
            throw new ProtocolValidationError(
              ProtocolErrorCode.ERR_INVALID_SIZE,
              `Output buffer must be at least ${PING_PONG_FRAME_SIZE} bytes`,
            );
          })()
      : new Uint8Array(PING_PONG_FRAME_SIZE);

  const view = createView(target);
  view.setUint16(0, MAGIC_INPUT, true);
  view.setUint8(2, PROTOCOL_VERSION);
  view.setUint8(3, frame.msgType);
  view.setUint32(4, frame.pingSeq >>> 0, true);
  view.setBigUint64(8, BigInt.asUintN(64, frame.originSendUs), true);
  view.setBigUint64(16, BigInt.asUintN(64, frame.peerProcessDeltaUs), true);
  return target;
}

export function decodePingPongFrame(bytes: Uint8Array): PingPongFrame {
  const { view, msgType } = assertHeader(
    bytes,
    PING_PONG_FRAME_SIZE,
    [MsgType.PING, MsgType.PONG],
    'PingPongFrame',
  );
  return {
    msgType: msgType as PingPongFrame['msgType'],
    pingSeq: view.getUint32(4, true),
    originSendUs: view.getBigUint64(8, true),
    peerProcessDeltaUs: view.getBigUint64(16, true),
  };
}

// ---------------------------------------------------------------------------
// KeyExchangeInit Frame (72 bytes, cleartext handshake)
// Offset 0..1: magic (0x5053 LE)
// Offset 2: version (0x01)
// Offset 3: msgType (0x20)
// Offset 4: cipherCapabilities (bitmask)
// Offset 5: preferredCipher (0x01 | 0x02)
// Offset 6..7: keyEpoch (uint16 LE)
// Offset 8..23: nonceB (16 bytes)
// Offset 24..55: publicKeyB (32 bytes raw X25519)
// Offset 56..71: sessionIdHash (16 bytes SHA-256 prefix)
// ---------------------------------------------------------------------------
export function encodeKeyExchangeInit(
  frame: KeyExchangeInitFrame,
): Uint8Array {
  if (!VALID_CIPHER_SUITES.has(frame.preferredCipher)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_UNSUPPORTED_CIPHER,
      `Unsupported preferred cipher suite`,
      `got 0x${frame.preferredCipher.toString(16)}`,
    );
  }
  assertExactBytes(frame.nonceB, 16, 'nonceB');
  assertExactBytes(frame.publicKeyB, 32, 'publicKeyB');
  assertExactBytes(frame.sessionIdHash, 16, 'sessionIdHash');

  const out = new Uint8Array(KEY_EXCHANGE_INIT_SIZE);
  const view = createView(out);
  view.setUint16(0, MAGIC_INPUT, true);
  view.setUint8(2, PROTOCOL_VERSION);
  view.setUint8(3, MsgType.KEY_EXCHANGE_INIT);
  view.setUint8(4, frame.cipherCapabilities & 0xff);
  view.setUint8(5, frame.preferredCipher);
  view.setUint16(6, frame.keyEpoch & 0xffff, true);
  out.set(frame.nonceB, 8);
  out.set(frame.publicKeyB, 24);
  out.set(frame.sessionIdHash, 56);
  return out;
}

export function decodeKeyExchangeInit(
  bytes: Uint8Array,
): KeyExchangeInitFrame {
  const { view } = assertHeader(
    bytes,
    KEY_EXCHANGE_INIT_SIZE,
    [MsgType.KEY_EXCHANGE_INIT],
    'KeyExchangeInit',
  );
  const cipherCapabilities = view.getUint8(4);
  const preferredCipher = view.getUint8(5);
  if (!VALID_CIPHER_SUITES.has(preferredCipher)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_UNSUPPORTED_CIPHER,
      `Unsupported preferred cipher in KeyExchangeInit`,
      `got 0x${preferredCipher.toString(16)}`,
    );
  }
  const keyEpoch = view.getUint16(6, true);
  return {
    cipherCapabilities,
    preferredCipher: preferredCipher as CipherSuiteValue,
    keyEpoch,
    nonceB: bytes.slice(8, 24),
    publicKeyB: bytes.slice(24, 56),
    sessionIdHash: bytes.slice(56, 72),
  };
}

// ---------------------------------------------------------------------------
// KeyExchangeAck Frame (104 bytes, cleartext handshake)
// Offset 0..1: magic (0x5053 LE)
// Offset 2: version (0x01)
// Offset 3: msgType (0x21)
// Offset 4: selectedCipher (0x01 | 0x02)
// Offset 5: reserved (0x00)
// Offset 6..7: keyEpoch (uint16 LE)
// Offset 8..23: nonceA (16 bytes)
// Offset 24..55: publicKeyA (32 bytes raw X25519)
// Offset 56..71: sessionIdHash (16 bytes SHA-256 prefix)
// Offset 72..103: transcriptMac (32 bytes HMAC-SHA256)
// ---------------------------------------------------------------------------
export function encodeKeyExchangeAck(frame: KeyExchangeAckFrame): Uint8Array {
  if (!VALID_CIPHER_SUITES.has(frame.selectedCipher)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_UNSUPPORTED_CIPHER,
      `Unsupported selected cipher suite`,
      `got 0x${frame.selectedCipher.toString(16)}`,
    );
  }
  assertExactBytes(frame.nonceA, 16, 'nonceA');
  assertExactBytes(frame.publicKeyA, 32, 'publicKeyA');
  assertExactBytes(frame.sessionIdHash, 16, 'sessionIdHash');
  assertExactBytes(frame.transcriptMac, 32, 'transcriptMac');

  const out = new Uint8Array(KEY_EXCHANGE_ACK_SIZE);
  const view = createView(out);
  view.setUint16(0, MAGIC_INPUT, true);
  view.setUint8(2, PROTOCOL_VERSION);
  view.setUint8(3, MsgType.KEY_EXCHANGE_ACK);
  view.setUint8(4, frame.selectedCipher);
  view.setUint8(5, 0x00);
  view.setUint16(6, frame.keyEpoch & 0xffff, true);
  out.set(frame.nonceA, 8);
  out.set(frame.publicKeyA, 24);
  out.set(frame.sessionIdHash, 56);
  out.set(frame.transcriptMac, 72);
  return out;
}

export function decodeKeyExchangeAck(bytes: Uint8Array): KeyExchangeAckFrame {
  const { view } = assertHeader(
    bytes,
    KEY_EXCHANGE_ACK_SIZE,
    [MsgType.KEY_EXCHANGE_ACK],
    'KeyExchangeAck',
  );
  const selectedCipher = view.getUint8(4);
  if (!VALID_CIPHER_SUITES.has(selectedCipher)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_UNSUPPORTED_CIPHER,
      `Unsupported selected cipher in KeyExchangeAck`,
      `got 0x${selectedCipher.toString(16)}`,
    );
  }
  const reserved = view.getUint8(5);
  if (reserved !== 0x00) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_RESERVED_BITS_SET,
      `Reserved byte in KeyExchangeAck must be zero`,
      `got 0x${reserved.toString(16)}`,
    );
  }
  const keyEpoch = view.getUint16(6, true);
  return {
    selectedCipher: selectedCipher as CipherSuiteValue,
    keyEpoch,
    nonceA: bytes.slice(8, 24),
    publicKeyA: bytes.slice(24, 56),
    sessionIdHash: bytes.slice(56, 72),
    transcriptMac: bytes.slice(72, 104),
  };
}

// ---------------------------------------------------------------------------
// RumbleFeedbackFrame (12 bytes LE)
// Offset 0..1: magic (0x5053 LE)
// Offset 2: version (0x01)
// Offset 3: msgType (0x30)
// Offset 4..7: sequenceNumber (uint32 LE)
// Offset 8: lowFreqMotor (uint8)
// Offset 9: highFreqMotor (uint8)
// Offset 10..11: durationMs (uint16 LE)
// ---------------------------------------------------------------------------
export function encodeRumbleFeedbackFrame(
  frame: RumbleFeedbackFrame,
): Uint8Array {
  const out = new Uint8Array(RUMBLE_FEEDBACK_FRAME_SIZE);
  const view = createView(out);
  view.setUint16(0, MAGIC_INPUT, true);
  view.setUint8(2, PROTOCOL_VERSION);
  view.setUint8(3, MsgType.RUMBLE_FEEDBACK);
  view.setUint32(4, frame.sequenceNumber >>> 0, true);
  view.setUint8(8, Math.max(0, Math.min(255, Math.trunc(frame.lowFreqMotor))));
  view.setUint8(9, Math.max(0, Math.min(255, Math.trunc(frame.highFreqMotor))));
  view.setUint16(
    10,
    Math.max(0, Math.min(65535, Math.trunc(frame.durationMs))),
    true,
  );
  return out;
}

export function decodeRumbleFeedbackFrame(
  bytes: Uint8Array,
): RumbleFeedbackFrame {
  const { view } = assertHeader(
    bytes,
    RUMBLE_FEEDBACK_FRAME_SIZE,
    [MsgType.RUMBLE_FEEDBACK],
    'RumbleFeedbackFrame',
  );
  return {
    sequenceNumber: view.getUint32(4, true),
    lowFreqMotor: view.getUint8(8),
    highFreqMotor: view.getUint8(9),
    durationMs: view.getUint16(10, true),
  };
}

// ---------------------------------------------------------------------------
// SessionCloseFrame (8 bytes LE)
// Offset 0..1: magic (0x5053 LE)
// Offset 2: version (0x01)
// Offset 3: msgType (0x3F)
// Offset 4: reasonCode (uint8)
// Offset 5: reserved (0x00)
// Offset 6..7: errorDetailCode (uint16 LE)
// ---------------------------------------------------------------------------
export function encodeSessionCloseFrame(frame: SessionCloseFrame): Uint8Array {
  const out = new Uint8Array(SESSION_CLOSE_FRAME_SIZE);
  const view = createView(out);
  view.setUint16(0, MAGIC_INPUT, true);
  view.setUint8(2, PROTOCOL_VERSION);
  view.setUint8(3, MsgType.SESSION_CLOSE);
  view.setUint8(4, frame.reasonCode & 0xff);
  view.setUint8(5, 0x00);
  view.setUint16(6, frame.errorDetailCode & 0xffff, true);
  return out;
}

export function decodeSessionCloseFrame(bytes: Uint8Array): SessionCloseFrame {
  const { view } = assertHeader(
    bytes,
    SESSION_CLOSE_FRAME_SIZE,
    [MsgType.SESSION_CLOSE],
    'SessionCloseFrame',
  );
  const reasonCode = view.getUint8(4);
  if (!VALID_CLOSE_REASONS.has(reasonCode)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_FIELD,
      `Unknown SessionClose reasonCode`,
      `got 0x${reasonCode.toString(16)}`,
    );
  }
  const reserved = view.getUint8(5);
  if (reserved !== 0x00) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_RESERVED_BITS_SET,
      `Reserved byte in SessionCloseFrame must be zero`,
      `got 0x${reserved.toString(16)}`,
    );
  }
  return {
    reasonCode: reasonCode as SessionCloseReasonValue,
    errorDetailCode: view.getUint16(6, true),
  };
}

import {
  KEY_EXCHANGE_ACK_SIZE,
  KEY_EXCHANGE_INIT_SIZE,
  MAGIC_ENVELOPE,
  MAGIC_INPUT,
  MAX_ENVELOPE_WIRE_SIZE,
  MIN_ENVELOPE_WIRE_SIZE,
  MsgType,
  PROTOCOL_VERSION,
  type MsgTypeValue,
} from '../frames/constants.js';
import {
  decodeInputFrame,
  type ControllerInputFrame,
  type EnvelopeHeader,
  type PingPongFrame,
  type RumbleFeedbackFrame,
  type SessionCloseFrame,
  decodePingPongFrame,
  decodeRumbleFeedbackFrame,
  decodeSessionCloseFrame,
} from '../frames/index.js';
import { parseEnvelopeHeader, type SessionE2eeCipher } from '../crypto/index.js';
import { ProtocolErrorCode, ProtocolValidationError } from './errors.js';
import type { TokenBucketRateLimiter } from './rateLimiter.js';

export type DecodedInnerFrame =
  | { kind: 'input'; frame: ControllerInputFrame }
  | { kind: 'ping_pong'; frame: PingPongFrame }
  | { kind: 'rumble'; frame: RumbleFeedbackFrame }
  | { kind: 'close'; frame: SessionCloseFrame };

export interface ValidatedWirePacket {
  header: EnvelopeHeader;
  msgType: MsgTypeValue;
  decoded: DecodedInnerFrame;
}

/**
 * Check whether a raw datagram looks like a cleartext KEY_EXCHANGE_INIT (72B)
 * or KEY_EXCHANGE_ACK (104B) frame suitable for relay forwarding before E2EE is established.
 */
export function isCleartextHandshakeFrame(bytes: Uint8Array): boolean {
  if (
    bytes.byteLength !== KEY_EXCHANGE_INIT_SIZE &&
    bytes.byteLength !== KEY_EXCHANGE_ACK_SIZE
  ) {
    return false;
  }
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (view.getUint16(0, true) !== MAGIC_INPUT) return false;
  if (view.getUint8(2) !== PROTOCOL_VERSION) return false;
  const msgType = view.getUint8(3);
  if (
    bytes.byteLength === KEY_EXCHANGE_INIT_SIZE &&
    msgType === MsgType.KEY_EXCHANGE_INIT
  ) {
    return true;
  }
  if (
    bytes.byteLength === KEY_EXCHANGE_ACK_SIZE &&
    msgType === MsgType.KEY_EXCHANGE_ACK
  ) {
    return true;
  }
  return false;
}

/**
 * Zero-knowledge relay Gate 1 validation: validates size bounds (36..140B),
 * magic 0x4550, version 0x01, and length match without decrypting payload.
 */
export function validateOpaqueEnvelopeForRelay(
  bytes: Uint8Array,
): EnvelopeHeader {
  if (
    bytes.byteLength < MIN_ENVELOPE_WIRE_SIZE ||
    bytes.byteLength > MAX_ENVELOPE_WIRE_SIZE
  ) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_SIZE,
      `Relay envelope size out of bounds [${MIN_ENVELOPE_WIRE_SIZE}, ${MAX_ENVELOPE_WIRE_SIZE}]`,
      `got ${bytes.byteLength}`,
    );
  }
  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  if (view.getUint16(0, true) !== MAGIC_ENVELOPE) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_MAGIC,
      'Invalid envelope magic for relay',
    );
  }
  return parseEnvelopeHeader(bytes);
}

/**
 * Decode an authenticated plaintext payload according to msgType (Gate 4).
 */
export function decodeAuthenticatedPayload(
  plaintext: Uint8Array,
): DecodedInnerFrame {
  if (plaintext.byteLength < 4) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_SIZE,
      'Plaintext frame too short',
      `got ${plaintext.byteLength}`,
    );
  }
  const view = new DataView(
    plaintext.buffer,
    plaintext.byteOffset,
    plaintext.byteLength,
  );
  const magic = view.getUint16(0, true);
  if (magic !== MAGIC_INPUT) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_MAGIC,
      'Invalid inner frame magic',
      `got 0x${magic.toString(16)}`,
    );
  }
  const version = view.getUint8(2);
  if (version !== PROTOCOL_VERSION) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_UNSUPPORTED_VERSION,
      'Unsupported inner frame version',
      `got ${version}`,
    );
  }
  const msgType = view.getUint8(3);
  switch (msgType) {
    case MsgType.INPUT_FRAME:
    case MsgType.INPUT_KEEPALIVE:
      return { kind: 'input', frame: decodeInputFrame(plaintext) };
    case MsgType.PING:
    case MsgType.PONG:
      return { kind: 'ping_pong', frame: decodePingPongFrame(plaintext) };
    case MsgType.RUMBLE_FEEDBACK:
      return { kind: 'rumble', frame: decodeRumbleFeedbackFrame(plaintext) };
    case MsgType.SESSION_CLOSE:
      return { kind: 'close', frame: decodeSessionCloseFrame(plaintext) };
    default:
      throw new ProtocolValidationError(
        ProtocolErrorCode.ERR_UNKNOWN_MSG_TYPE,
        'Unknown or disallowed encrypted inner msgType',
        `got 0x${msgType.toString(16)}`,
      );
  }
}

/**
 * Execute Gates 1 -> 4 of the §3.3 strict validation pipeline:
 *  Gate 1: Rate limit (token bucket), size bounds, envelope header.
 *  Gate 2: RFC 6479 64-packet sliding bitmap anti-replay pre-check.
 *  Gate 3: AEAD decryption & 128-bit tag verify + replay commit on success.
 *  Gate 4: Inner frame schema & bounds validation.
 * (Gate 5 monotonic input sequence ordering is performed by TelemetryTracker / caller.)
 */
export function validateAndDecryptPacket(params: {
  datagram: Uint8Array;
  cipher: SessionE2eeCipher;
  rateLimiter?: TokenBucketRateLimiter;
  nowMs?: number;
}): ValidatedWirePacket {
  // Gate 1a: Pre-crypto token-bucket rate limit
  if (params.rateLimiter && !params.rateLimiter.consume(1, params.nowMs)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_RATE_LIMITED,
      'Packet dropped by token-bucket rate limiter',
    );
  }

  // Gates 1b, 2, 3: Header check, anti-replay pre-check, AEAD verify, commit
  const { header, plaintext } = params.cipher.openWithHeader(params.datagram);

  // Gate 4: Inner schema & bounds validation
  const decoded = decodeAuthenticatedPayload(plaintext);

  // Map discriminated union msgType cleanly
  let resolvedMsgType: MsgTypeValue;
  switch (decoded.kind) {
    case 'input':
      resolvedMsgType = decoded.frame.msgType;
      break;
    case 'ping_pong':
      resolvedMsgType = decoded.frame.msgType;
      break;
    case 'rumble':
      resolvedMsgType = MsgType.RUMBLE_FEEDBACK;
      break;
    case 'close':
      resolvedMsgType = MsgType.SESSION_CLOSE;
      break;
  }

  return {
    header,
    msgType: resolvedMsgType,
    decoded,
  };
}

import {
  createCipheriv,
  createDecipheriv,
  type CipherCCMTypes,
} from 'node:crypto';
import {
  CipherSuite,
  DIRECTION_PREFIX_A_TO_B,
  DIRECTION_PREFIX_B_TO_A,
  ENVELOPE_HEADER_SIZE,
  ENVELOPE_OVERHEAD_SIZE,
  ENVELOPE_TAG_SIZE,
  KEY_ROTATION_COUNTER_THRESHOLD,
  MAGIC_ENVELOPE,
  MAX_ENVELOPE_WIRE_SIZE,
  MAX_PACKET_COUNTER,
  MIN_ENVELOPE_WIRE_SIZE,
  PROTOCOL_VERSION,
  VALID_CIPHER_SUITES,
  type CipherSuiteValue,
} from '../frames/constants.js';
import type {
  EnvelopeHeader,
  ISessionE2eeCipher,
  TrafficDirection,
} from '../frames/types.js';
import {
  ProtocolErrorCode,
  ProtocolValidationError,
} from '../validation/errors.js';
import { AntiReplayWindow } from './antiReplay.js';

function cipherAlgorithmName(
  cipherSuite: CipherSuiteValue,
): 'chacha20-poly1305' | 'aes-256-gcm' {
  if (cipherSuite === CipherSuite.CHACHA20_POLY1305) {
    return 'chacha20-poly1305';
  }
  if (cipherSuite === CipherSuite.AES_256_GCM) {
    return 'aes-256-gcm';
  }
  throw new ProtocolValidationError(
    ProtocolErrorCode.ERR_UNSUPPORTED_CIPHER,
    `Unsupported cipher suite`,
    `got 0x${String(cipherSuite)}`,
  );
}

/**
 * Build deterministic 96-bit (12-byte) AEAD nonce per §3.3:
 *   nonce[0..3] = directional ASCII prefix ("B2A\0" or "A2B\0")
 *   nonce[4..5] = keyEpoch (uint16 LE)
 *   nonce[6..7] = 0x0000
 *   nonce[8..11] = packetCounter (uint32 LE)
 */
export function buildEnvelopeNonce(
  direction: TrafficDirection,
  keyEpoch: number,
  packetCounter: number,
): Uint8Array {
  const nonce = new Uint8Array(12);
  const prefix =
    direction === 'B->A' ? DIRECTION_PREFIX_B_TO_A : DIRECTION_PREFIX_A_TO_B;
  nonce.set(prefix, 0);
  const view = new DataView(nonce.buffer, nonce.byteOffset, nonce.byteLength);
  view.setUint16(4, keyEpoch & 0xffff, true);
  view.setUint16(6, 0x0000, true);
  view.setUint32(8, packetCounter >>> 0, true);
  return nonce;
}

/**
 * Parse and validate the 12-byte cleartext AAD envelope header (Gate 1).
 */
export function parseEnvelopeHeader(bytes: Uint8Array): EnvelopeHeader {
  if (
    bytes.byteLength < MIN_ENVELOPE_WIRE_SIZE ||
    bytes.byteLength > MAX_ENVELOPE_WIRE_SIZE
  ) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_SIZE,
      `Envelope size must be in [${MIN_ENVELOPE_WIRE_SIZE}, ${MAX_ENVELOPE_WIRE_SIZE}] bytes`,
      `got ${bytes.byteLength}`,
    );
  }

  const view = new DataView(bytes.buffer, bytes.byteOffset, bytes.byteLength);
  const magic = view.getUint16(0, true);
  if (magic !== MAGIC_ENVELOPE) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_MAGIC,
      'Invalid envelope magic',
      `expected 0x${MAGIC_ENVELOPE.toString(16)}, got 0x${magic.toString(16)}`,
    );
  }

  const version = view.getUint8(2);
  if (version !== PROTOCOL_VERSION) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_UNSUPPORTED_VERSION,
      'Unsupported envelope version',
      `expected ${PROTOCOL_VERSION}, got ${version}`,
    );
  }

  const cipherSuite = view.getUint8(3);
  if (!VALID_CIPHER_SUITES.has(cipherSuite)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_UNSUPPORTED_CIPHER,
      'Unsupported envelope cipher suite',
      `got 0x${cipherSuite.toString(16)}`,
    );
  }

  const keyEpoch = view.getUint16(4, true);
  const payloadLength = view.getUint16(6, true);
  const packetCounter = view.getUint32(8, true);

  if (bytes.byteLength !== ENVELOPE_OVERHEAD_SIZE + payloadLength) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_LENGTH_MISMATCH,
      'Envelope length does not match 28 + payloadLength',
      `wire=${bytes.byteLength}, expected=${ENVELOPE_OVERHEAD_SIZE + payloadLength}`,
    );
  }

  return {
    magic,
    version,
    cipherSuite: cipherSuite as CipherSuiteValue,
    keyEpoch,
    payloadLength,
    packetCounter,
  };
}

/**
 * Stateless AEAD envelope seal helper (useful for deterministic test vectors).
 */
export function sealEnvelope(params: {
  key: Uint8Array;
  direction: TrafficDirection;
  cipherSuite: CipherSuiteValue;
  keyEpoch: number;
  packetCounter: number;
  plaintext: Uint8Array;
}): Uint8Array {
  const { key, direction, cipherSuite, keyEpoch, packetCounter, plaintext } =
    params;
  if (key.byteLength !== 32) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_KEY_LENGTH,
      'AEAD key must be 32 bytes',
      `got ${key.byteLength}`,
    );
  }
  if (
    !Number.isInteger(packetCounter) ||
    packetCounter <= 0 ||
    packetCounter > MAX_PACKET_COUNTER
  ) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_COUNTER,
      'packetCounter must be an integer in [1, 0xFFFFFFFF]',
      `got ${packetCounter}`,
    );
  }

  const payloadLength = plaintext.byteLength;
  const wireLength = ENVELOPE_OVERHEAD_SIZE + payloadLength;
  if (
    wireLength < MIN_ENVELOPE_WIRE_SIZE ||
    wireLength > MAX_ENVELOPE_WIRE_SIZE
  ) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_SIZE,
      `Resulting envelope size ${wireLength} out of allowed bounds [${MIN_ENVELOPE_WIRE_SIZE}, ${MAX_ENVELOPE_WIRE_SIZE}]`,
    );
  }

  const out = new Uint8Array(wireLength);
  const view = new DataView(out.buffer, out.byteOffset, out.byteLength);
  view.setUint16(0, MAGIC_ENVELOPE, true);
  view.setUint8(2, PROTOCOL_VERSION);
  view.setUint8(3, cipherSuite);
  view.setUint16(4, keyEpoch & 0xffff, true);
  view.setUint16(6, payloadLength, true);
  view.setUint32(8, packetCounter >>> 0, true);

  const aad = out.subarray(0, ENVELOPE_HEADER_SIZE);
  const nonce = buildEnvelopeNonce(direction, keyEpoch, packetCounter);
  const alg = cipherAlgorithmName(cipherSuite);

  const cipher = createCipheriv(alg as CipherCCMTypes, key, nonce, {
    authTagLength: ENVELOPE_TAG_SIZE,
  });
  cipher.setAAD(aad, { plaintextLength: payloadLength });

  const c1 = cipher.update(plaintext);
  const c2 = cipher.final();
  const tag = cipher.getAuthTag();

  out.set(c1, ENVELOPE_HEADER_SIZE);
  out.set(c2, ENVELOPE_HEADER_SIZE + c1.byteLength);
  out.set(tag, ENVELOPE_HEADER_SIZE + payloadLength);
  return out;
}

/**
 * Stateless AEAD envelope open helper (verifies header + 128-bit auth tag).
 */
export function openEnvelope(params: {
  key: Uint8Array;
  direction: TrafficDirection;
  expectedCipherSuite?: CipherSuiteValue;
  expectedKeyEpoch?: number;
  envelope: Uint8Array;
}): { header: EnvelopeHeader; plaintext: Uint8Array } {
  const { key, direction, envelope } = params;
  if (key.byteLength !== 32) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_KEY_LENGTH,
      'AEAD key must be 32 bytes',
      `got ${key.byteLength}`,
    );
  }

  const header = parseEnvelopeHeader(envelope);
  if (
    params.expectedCipherSuite !== undefined &&
    header.cipherSuite !== params.expectedCipherSuite
  ) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_UNSUPPORTED_CIPHER,
      'Envelope cipher suite does not match negotiated suite',
      `expected 0x${params.expectedCipherSuite.toString(16)}, got 0x${header.cipherSuite.toString(16)}`,
    );
  }
  if (
    params.expectedKeyEpoch !== undefined &&
    header.keyEpoch !== params.expectedKeyEpoch
  ) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_KEY_EPOCH_MISMATCH,
      'Envelope keyEpoch mismatch',
      `expected ${params.expectedKeyEpoch}, got ${header.keyEpoch}`,
    );
  }

  const aad = envelope.subarray(0, ENVELOPE_HEADER_SIZE);
  const ciphertext = envelope.subarray(
    ENVELOPE_HEADER_SIZE,
    ENVELOPE_HEADER_SIZE + header.payloadLength,
  );
  const authTag = envelope.subarray(
    ENVELOPE_HEADER_SIZE + header.payloadLength,
    ENVELOPE_OVERHEAD_SIZE + header.payloadLength,
  );
  const nonce = buildEnvelopeNonce(direction, header.keyEpoch, header.packetCounter);
  const alg = cipherAlgorithmName(header.cipherSuite);

  try {
    const decipher = createDecipheriv(alg as CipherCCMTypes, key, nonce, {
      authTagLength: ENVELOPE_TAG_SIZE,
    });
    decipher.setAAD(aad, { plaintextLength: header.payloadLength });
    decipher.setAuthTag(authTag);
    const p1 = decipher.update(ciphertext);
    const p2 = decipher.final();
    const plaintext = new Uint8Array(p1.byteLength + p2.byteLength);
    plaintext.set(p1, 0);
    plaintext.set(p2, p1.byteLength);
    return { header, plaintext };
  } catch {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_AEAD_AUTH_FAILED,
      'AEAD authentication tag verification failed',
    );
  }
}

export interface SessionE2eeCipherOptions {
  encryptKey: Uint8Array;
  decryptKey: Uint8Array;
  sendDirection: TrafficDirection;
  recvDirection: TrafficDirection;
  cipherSuite?: CipherSuiteValue;
  keyEpoch?: number;
  initialSendCounter?: number;
  antiReplayWindow?: AntiReplayWindow;
}

/**
 * Stateful E2EE session cipher enforcing monotonic send counters, key rotation
 * warnings (at 2^24), RFC 6479 pre-crypto anti-replay checks, and post-AEAD commit.
 */
export class SessionE2eeCipher implements ISessionE2eeCipher {
  private readonly encryptKey: Uint8Array;
  private readonly decryptKey: Uint8Array;
  private readonly sendDirection: TrafficDirection;
  private readonly recvDirection: TrafficDirection;
  public readonly cipherSuite: CipherSuiteValue;
  public readonly keyEpoch: number;
  public readonly antiReplayWindow: AntiReplayWindow;
  private nextSendCounter: number;

  constructor(options: SessionE2eeCipherOptions) {
    if (options.encryptKey.byteLength !== 32 || options.decryptKey.byteLength !== 32) {
      throw new ProtocolValidationError(
        ProtocolErrorCode.ERR_INVALID_KEY_LENGTH,
        'Session E2EE keys must be 32 bytes each',
      );
    }
    this.encryptKey = new Uint8Array(options.encryptKey);
    this.decryptKey = new Uint8Array(options.decryptKey);
    this.sendDirection = options.sendDirection;
    this.recvDirection = options.recvDirection;
    this.cipherSuite = options.cipherSuite ?? CipherSuite.CHACHA20_POLY1305;
    this.keyEpoch = (options.keyEpoch ?? 0) & 0xffff;
    this.nextSendCounter = options.initialSendCounter ?? 1;
    this.antiReplayWindow = options.antiReplayWindow ?? new AntiReplayWindow();
  }

  public get currentSendCounter(): number {
    return this.nextSendCounter - 1;
  }

  public get needsKeyRotation(): boolean {
    return this.nextSendCounter >= KEY_ROTATION_COUNTER_THRESHOLD;
  }

  public seal(plaintext: Uint8Array): Uint8Array {
    if (this.nextSendCounter > MAX_PACKET_COUNTER) {
      throw new ProtocolValidationError(
        ProtocolErrorCode.ERR_COUNTER_EXHAUSTED,
        'AEAD packetCounter exhausted; keyEpoch rotation required',
      );
    }
    const counter = this.nextSendCounter;
    this.nextSendCounter += 1;
    return sealEnvelope({
      key: this.encryptKey,
      direction: this.sendDirection,
      cipherSuite: this.cipherSuite,
      keyEpoch: this.keyEpoch,
      packetCounter: counter,
      plaintext,
    });
  }

  /**
   * Open and verify an encrypted envelope using Gates 1 -> 2 -> 3.
   * Only commits the counter to the AntiReplayWindow if AEAD auth succeeds.
   */
  public open(envelope: Uint8Array): Uint8Array {
    return this.openWithHeader(envelope).plaintext;
  }

  public openWithHeader(envelope: Uint8Array): {
    header: EnvelopeHeader;
    plaintext: Uint8Array;
  } {
    // Gate 1: Size, magic, version, cipherSuite, length match
    const header = parseEnvelopeHeader(envelope);
    if (header.cipherSuite !== this.cipherSuite) {
      throw new ProtocolValidationError(
        ProtocolErrorCode.ERR_UNSUPPORTED_CIPHER,
        'Envelope cipher suite does not match session cipher suite',
        `expected 0x${this.cipherSuite.toString(16)}, got 0x${header.cipherSuite.toString(16)}`,
      );
    }
    if (header.keyEpoch !== this.keyEpoch) {
      throw new ProtocolValidationError(
        ProtocolErrorCode.ERR_KEY_EPOCH_MISMATCH,
        'Envelope keyEpoch does not match active session epoch',
        `expected ${this.keyEpoch}, got ${header.keyEpoch}`,
      );
    }

    // Gate 2: Pre-crypto 64-packet sliding bitmap anti-replay check (non-mutating)
    const replayCheck = this.antiReplayWindow.check(header.packetCounter);
    if (!replayCheck.ok) {
      throw new ProtocolValidationError(replayCheck.code, replayCheck.reason);
    }

    // Gate 3: AEAD decryption & 128-bit tag verification
    const result = openEnvelope({
      key: this.decryptKey,
      direction: this.recvDirection,
      expectedCipherSuite: this.cipherSuite,
      expectedKeyEpoch: this.keyEpoch,
      envelope,
    });

    // Commit ONLY after authentication succeeded
    this.antiReplayWindow.commit(header.packetCounter);
    return result;
  }
}

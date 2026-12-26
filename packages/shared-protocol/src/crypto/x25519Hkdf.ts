import {
  createHash,
  createHmac,
  createPrivateKey,
  createPublicKey,
  diffieHellman,
  generateKeyPairSync,
  randomBytes,
  timingSafeEqual,
  type KeyObject,
} from 'node:crypto';
import {
  CipherCapability,
  CipherSuite,
  type CipherSuiteValue,
} from '../frames/constants.js';
import {
  decodeKeyExchangeAck,
  decodeKeyExchangeInit,
  encodeKeyExchangeAck,
  encodeKeyExchangeInit,
} from '../frames/controlFrames.js';
import type {
  KeyExchangeAckFrame,
  KeyExchangeInitFrame,
} from '../frames/types.js';
import {
  ProtocolErrorCode,
  ProtocolValidationError,
} from '../validation/errors.js';

// ASN.1 DER prefixes for raw 32-byte X25519 keys (RFC 8410)
const X25519_SPKI_PREFIX = Buffer.from('302a300506032b656e032100', 'hex');
const X25519_PKCS8_PREFIX = Buffer.from(
  '302e020100300506032b656e04220420',
  'hex',
);
const ZERO_32 = new Uint8Array(32);
const SALT_DOMAIN = Buffer.from('PSBridge-E2EE-v1', 'utf8');
const INFO_B_TO_A = Buffer.from('B->A-key', 'utf8');
const INFO_A_TO_B = Buffer.from('A->B-key', 'utf8');
const INFO_TRANSCRIPT_MAC = Buffer.from('transcript-mac', 'utf8');
const INFO_SAS = Buffer.from('SAS-verify', 'utf8');

export interface X25519KeyPair {
  /** Raw 32-byte X25519 public key. */
  publicKey: Uint8Array;
  /** Raw 32-byte X25519 private key scalar. */
  privateKey: Uint8Array;
}

export interface DerivedSessionKeys {
  keyBToA: Uint8Array;
  keyAToB: Uint8Array;
  transcriptMacKey: Uint8Array;
  /** 6-digit zero-padded numeric SAS code (e.g. "042819"). */
  sasCode: string;
}

export interface KeyExchangeInitiatorState {
  sessionId: string;
  sessionIdHash: Uint8Array;
  keyEpoch: number;
  keyPair: X25519KeyPair;
  nonceB: Uint8Array;
  initFrameBytes: Uint8Array;
}

export interface CompletedHandshake {
  sessionId: string;
  cipherSuite: CipherSuiteValue;
  keyEpoch: number;
  keys: DerivedSessionKeys;
}

/**
 * Generate a fresh ephemeral X25519 keypair as raw 32-byte buffers.
 */
export function generateX25519KeyPair(): X25519KeyPair {
  const { publicKey, privateKey } = generateKeyPairSync('x25519');
  const spki = publicKey.export({ type: 'spki', format: 'der' });
  const pkcs8 = privateKey.export({ type: 'pkcs8', format: 'der' });
  return {
    publicKey: new Uint8Array(spki.subarray(X25519_SPKI_PREFIX.length)),
    privateKey: new Uint8Array(pkcs8.subarray(X25519_PKCS8_PREFIX.length)),
  };
}

function importX25519PublicKey(raw: Uint8Array): KeyObject {
  if (raw.byteLength !== 32) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_KEY_LENGTH,
      'X25519 public key must be 32 bytes',
      `got ${raw.byteLength}`,
    );
  }
  const der = Buffer.concat([X25519_SPKI_PREFIX, raw]);
  return createPublicKey({ key: der, format: 'der', type: 'spki' });
}

function importX25519PrivateKey(raw: Uint8Array): KeyObject {
  if (raw.byteLength !== 32) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_KEY_LENGTH,
      'X25519 private key must be 32 bytes',
      `got ${raw.byteLength}`,
    );
  }
  const der = Buffer.concat([X25519_PKCS8_PREFIX, raw]);
  return createPrivateKey({ key: der, format: 'der', type: 'pkcs8' });
}

/**
 * Compute X25519 Diffie-Hellman shared secret and reject all-zero
 * (low-order curve point) outputs in constant time.
 */
export function computeX25519SharedSecret(
  privateKey: Uint8Array,
  peerPublicKey: Uint8Array,
): Uint8Array {
  const privObj = importX25519PrivateKey(privateKey);
  const pubObj = importX25519PublicKey(peerPublicKey);
  let secret: Buffer;
  try {
    secret = diffieHellman({ privateKey: privObj, publicKey: pubObj });
  } catch (err) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_LOW_ORDER_PUBLIC_KEY,
      'X25519 key derivation failed (low-order or invalid peer public key)',
      err instanceof Error ? err.message : String(err),
    );
  }
  if (secret.byteLength !== 32 || timingSafeEqual(secret, ZERO_32)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_LOW_ORDER_PUBLIC_KEY,
      'X25519 shared secret is all-zero (low-order peer public key rejected)',
    );
  }
  return new Uint8Array(secret);
}

/**
 * Compute 16-byte sessionIdHash = SHA-256(utf8(sessionId))[0..15].
 */
export function hashSessionId(sessionId: string): Uint8Array {
  const digest = createHash('sha256').update(sessionId, 'utf8').digest();
  return new Uint8Array(digest.subarray(0, 16));
}

/**
 * RFC 5869 HKDF-Extract with HMAC-SHA256.
 */
export function hkdfExtractSha256(
  salt: Uint8Array,
  ikm: Uint8Array,
): Uint8Array {
  const effectiveSalt = salt.byteLength > 0 ? salt : ZERO_32;
  const prk = createHmac('sha256', effectiveSalt).update(ikm).digest();
  return new Uint8Array(prk);
}

/**
 * RFC 5869 HKDF-Expand with HMAC-SHA256.
 */
export function hkdfExpandSha256(
  prk: Uint8Array,
  info: Uint8Array,
  length: number,
): Uint8Array {
  if (length <= 0 || length > 255 * 32) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_SIZE,
      'HKDF-Expand output length out of range',
      `got ${length}`,
    );
  }
  const blocks = Math.ceil(length / 32);
  const output = new Uint8Array(length);
  let prev: Uint8Array = new Uint8Array(0);
  let offset = 0;

  for (let i = 1; i <= blocks; i++) {
    const hmac = createHmac('sha256', prk);
    hmac.update(prev);
    hmac.update(info);
    hmac.update(Uint8Array.of(i));
    prev = new Uint8Array(hmac.digest());
    const toCopy = Math.min(32, length - offset);
    output.set(prev.subarray(0, toCopy), offset);
    offset += toCopy;
  }
  return output;
}

/**
 * Derive directional AEAD keys, transcript MAC key, and 6-digit SAS code
 * matching docs/02-system-architecture-and-mvp.md §3.3:
 *   salt = SHA256("PSBridge-E2EE-v1" || utf8(sessionId) || nonceB || nonceA)
 *   key_B_to_A = HKDF-Expand(PRK, "B->A-key" || uint16LE(keyEpoch), 32)
 *   key_A_to_B = HKDF-Expand(PRK, "A->B-key" || uint16LE(keyEpoch), 32)
 *   transcriptMacKey = HKDF-Expand(PRK, "transcript-mac", 32)
 *   sasCode = uint32BE(HKDF-Expand(PRK, "SAS-verify", 4)) % 1000000 (6 digits)
 */
export function deriveSessionKeys(params: {
  sharedSecret: Uint8Array;
  sessionId: string;
  nonceB: Uint8Array;
  nonceA: Uint8Array;
  keyEpoch: number;
}): DerivedSessionKeys {
  const { sharedSecret, sessionId, nonceB, nonceA, keyEpoch } = params;
  if (sharedSecret.byteLength !== 32) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_KEY_LENGTH,
      'Shared secret must be 32 bytes',
    );
  }
  if (timingSafeEqual(sharedSecret, ZERO_32)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_LOW_ORDER_PUBLIC_KEY,
      'Shared secret cannot be all zeros',
    );
  }

  const salt = createHash('sha256')
    .update(SALT_DOMAIN)
    .update(sessionId, 'utf8')
    .update(nonceB)
    .update(nonceA)
    .digest();

  const prk = hkdfExtractSha256(salt, sharedSecret);

  const epochBytes = new Uint8Array(2);
  epochBytes[0] = keyEpoch & 0xff;
  epochBytes[1] = (keyEpoch >> 8) & 0xff;

  const infoBToA = new Uint8Array(INFO_B_TO_A.byteLength + 2);
  infoBToA.set(INFO_B_TO_A, 0);
  infoBToA.set(epochBytes, INFO_B_TO_A.byteLength);

  const infoAToB = new Uint8Array(INFO_A_TO_B.byteLength + 2);
  infoAToB.set(INFO_A_TO_B, 0);
  infoAToB.set(epochBytes, INFO_A_TO_B.byteLength);

  const keyBToA = hkdfExpandSha256(prk, infoBToA, 32);
  const keyAToB = hkdfExpandSha256(prk, infoAToB, 32);
  const transcriptMacKey = hkdfExpandSha256(prk, INFO_TRANSCRIPT_MAC, 32);
  const sasBytes = hkdfExpandSha256(prk, INFO_SAS, 4);
  const sasRaw = new DataView(
    sasBytes.buffer,
    sasBytes.byteOffset,
    4,
  ).getUint32(0, false);
  const sasCode = String(sasRaw % 1_000_000).padStart(6, '0');

  return {
    keyBToA,
    keyAToB,
    transcriptMacKey,
    sasCode,
  };
}

/**
 * Compute HMAC-SHA256 over (initFrameBytes[0..71] || ackFrameBytes[0..71]).
 */
export function computeTranscriptMac(
  transcriptMacKey: Uint8Array,
  initFrameBytes: Uint8Array,
  ackFrameWithoutMac: Uint8Array,
): Uint8Array {
  if (initFrameBytes.byteLength !== 72) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_SIZE,
      'initFrameBytes must be 72 bytes',
    );
  }
  if (ackFrameWithoutMac.byteLength !== 72) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_INVALID_SIZE,
      'ackFrameWithoutMac must be 72 bytes',
    );
  }
  const mac = createHmac('sha256', transcriptMacKey)
    .update(initFrameBytes)
    .update(ackFrameWithoutMac)
    .digest();
  return new Uint8Array(mac);
}

/**
 * Negotiate cipher suite between initiator capabilities and responder support.
 * Defaults to ChaCha20-Poly1305 (0x01) per §3.3.
 */
export function negotiateCipherSuite(
  preferredCipher: CipherSuiteValue,
  capabilities: number,
  responderSupported: number =
    CipherCapability.CHACHA20_POLY1305 | CipherCapability.AES_256_GCM,
): CipherSuiteValue {
  const mutual = capabilities & responderSupported;
  if (
    preferredCipher === CipherSuite.CHACHA20_POLY1305 &&
    (mutual & CipherCapability.CHACHA20_POLY1305) !== 0
  ) {
    return CipherSuite.CHACHA20_POLY1305;
  }
  if (
    preferredCipher === CipherSuite.AES_256_GCM &&
    (mutual & CipherCapability.AES_256_GCM) !== 0
  ) {
    return CipherSuite.AES_256_GCM;
  }
  if ((mutual & CipherCapability.CHACHA20_POLY1305) !== 0) {
    return CipherSuite.CHACHA20_POLY1305;
  }
  if ((mutual & CipherCapability.AES_256_GCM) !== 0) {
    return CipherSuite.AES_256_GCM;
  }
  throw new ProtocolValidationError(
    ProtocolErrorCode.ERR_UNSUPPORTED_CIPHER,
    'No mutually supported AEAD cipher suite',
    `capabilities=0x${capabilities.toString(16)}`,
  );
}

/**
 * Initiator (User B) Step 1: Create KEY_EXCHANGE_INIT (72 bytes).
 */
export function createKeyExchangeInit(options: {
  sessionId: string;
  keyEpoch?: number;
  preferredCipher?: CipherSuiteValue;
  cipherCapabilities?: number;
  keyPair?: X25519KeyPair;
  nonceB?: Uint8Array;
}): KeyExchangeInitiatorState {
  const keyPair = options.keyPair ?? generateX25519KeyPair();
  const nonceB = options.nonceB ?? new Uint8Array(randomBytes(16));
  const sessionIdHash = hashSessionId(options.sessionId);
  const keyEpoch = (options.keyEpoch ?? 0) & 0xffff;
  const preferredCipher =
    options.preferredCipher ?? CipherSuite.CHACHA20_POLY1305;
  const cipherCapabilities =
    options.cipherCapabilities ??
    CipherCapability.CHACHA20_POLY1305 | CipherCapability.AES_256_GCM;

  const initFrame: KeyExchangeInitFrame = {
    cipherCapabilities,
    preferredCipher,
    keyEpoch,
    nonceB,
    publicKeyB: keyPair.publicKey,
    sessionIdHash,
  };
  const initFrameBytes = encodeKeyExchangeInit(initFrame);

  return {
    sessionId: options.sessionId,
    sessionIdHash,
    keyEpoch,
    keyPair,
    nonceB,
    initFrameBytes,
  };
}

/**
 * Responder (User A Bridge) Step 2: Process KEY_EXCHANGE_INIT (72B) and emit KEY_EXCHANGE_ACK (104B) + derived keys.
 */
export function respondToKeyExchangeInit(options: {
  sessionId: string;
  initFrameBytes: Uint8Array;
  responderKeyPair?: X25519KeyPair;
  nonceA?: Uint8Array;
  supportedCapabilities?: number;
}): { ackFrameBytes: Uint8Array; handshake: CompletedHandshake } {
  const init = decodeKeyExchangeInit(options.initFrameBytes);
  const expectedHash = hashSessionId(options.sessionId);
  if (!timingSafeEqual(expectedHash, init.sessionIdHash)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_SESSION_HASH_MISMATCH,
      'KeyExchangeInit sessionIdHash does not match active session',
    );
  }

  const selectedCipher = negotiateCipherSuite(
    init.preferredCipher,
    init.cipherCapabilities,
    options.supportedCapabilities,
  );
  const responderKeyPair = options.responderKeyPair ?? generateX25519KeyPair();
  const nonceA = options.nonceA ?? new Uint8Array(randomBytes(16));

  const sharedSecret = computeX25519SharedSecret(
    responderKeyPair.privateKey,
    init.publicKeyB,
  );
  const keys = deriveSessionKeys({
    sharedSecret,
    sessionId: options.sessionId,
    nonceB: init.nonceB,
    nonceA,
    keyEpoch: init.keyEpoch,
  });

  const placeholderAck: KeyExchangeAckFrame = {
    selectedCipher,
    keyEpoch: init.keyEpoch,
    nonceA,
    publicKeyA: responderKeyPair.publicKey,
    sessionIdHash: expectedHash,
    transcriptMac: new Uint8Array(32),
  };
  const ackDraft = encodeKeyExchangeAck(placeholderAck);
  const transcriptMac = computeTranscriptMac(
    keys.transcriptMacKey,
    options.initFrameBytes,
    ackDraft.subarray(0, 72),
  );
  ackDraft.set(transcriptMac, 72);

  return {
    ackFrameBytes: ackDraft,
    handshake: {
      sessionId: options.sessionId,
      cipherSuite: selectedCipher,
      keyEpoch: init.keyEpoch,
      keys,
    },
  };
}

/**
 * Initiator (User B) Step 3: Verify KEY_EXCHANGE_ACK (104B) transcript MAC and complete key derivation.
 */
export function finalizeKeyExchange(
  state: KeyExchangeInitiatorState,
  ackFrameBytes: Uint8Array,
): CompletedHandshake {
  const ack = decodeKeyExchangeAck(ackFrameBytes);
  if (!timingSafeEqual(state.sessionIdHash, ack.sessionIdHash)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_SESSION_HASH_MISMATCH,
      'KeyExchangeAck sessionIdHash does not match active session',
    );
  }
  if (ack.keyEpoch !== state.keyEpoch) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_KEY_EPOCH_MISMATCH,
      'KeyExchangeAck keyEpoch mismatch',
      `expected ${state.keyEpoch}, got ${ack.keyEpoch}`,
    );
  }

  const sharedSecret = computeX25519SharedSecret(
    state.keyPair.privateKey,
    ack.publicKeyA,
  );
  const keys = deriveSessionKeys({
    sharedSecret,
    sessionId: state.sessionId,
    nonceB: state.nonceB,
    nonceA: ack.nonceA,
    keyEpoch: state.keyEpoch,
  });

  const expectedMac = computeTranscriptMac(
    keys.transcriptMacKey,
    state.initFrameBytes,
    ackFrameBytes.subarray(0, 72),
  );
  if (!timingSafeEqual(expectedMac, ack.transcriptMac)) {
    throw new ProtocolValidationError(
      ProtocolErrorCode.ERR_TRANSCRIPT_MAC_INVALID,
      'KeyExchangeAck transcript HMAC verification failed',
    );
  }

  return {
    sessionId: state.sessionId,
    cipherSuite: ack.selectedCipher,
    keyEpoch: state.keyEpoch,
    keys,
  };
}

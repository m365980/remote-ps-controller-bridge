import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import {
  AntiReplayWindow,
  CipherSuite,
  ControllerType,
  ENCRYPTED_INPUT_FRAME_SIZE,
  MsgType,
  ProtocolErrorCode,
  ProtocolValidationError,
  SessionE2eeCipher,
  buildEnvelopeNonce,
  computeX25519SharedSecret,
  createKeyExchangeInit,
  createNeutralInputFrame,
  encodeInputFrame,
  finalizeKeyExchange,
  generateX25519KeyPair,
  openEnvelope,
  respondToKeyExchangeInit,
  sealEnvelope,
} from '../src/index.js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = dirname(__filename);

function fromHex(hex: string): Uint8Array {
  return new Uint8Array(Buffer.from(hex, 'hex'));
}

function toHex(bytes: Uint8Array): string {
  return Buffer.from(bytes).toString('hex');
}

describe('X25519 + HKDF-SHA256 handshake', () => {
  it('completes bidirectional handshake with identical directional keys and 6-digit SAS', () => {
    const sessionId = 'session-abc-123';
    const initState = createKeyExchangeInit({
      sessionId,
      preferredCipher: CipherSuite.CHACHA20_POLY1305,
    });
    assert.equal(initState.initFrameBytes.byteLength, 72);

    const { ackFrameBytes, handshake: responder } = respondToKeyExchangeInit({
      sessionId,
      initFrameBytes: initState.initFrameBytes,
    });
    assert.equal(ackFrameBytes.byteLength, 104);

    const initiator = finalizeKeyExchange(initState, ackFrameBytes);

    assert.equal(initiator.cipherSuite, CipherSuite.CHACHA20_POLY1305);
    assert.equal(responder.cipherSuite, CipherSuite.CHACHA20_POLY1305);
    assert.deepEqual(initiator.keys.keyBToA, responder.keys.keyBToA);
    assert.deepEqual(initiator.keys.keyAToB, responder.keys.keyAToB);
    assert.notDeepEqual(initiator.keys.keyBToA, initiator.keys.keyAToB);
    assert.equal(initiator.keys.sasCode, responder.keys.sasCode);
    assert.match(initiator.keys.sasCode, /^\d{6}$/);
  });

  it('rejects all-zero low-order X25519 public key', () => {
    const kp = generateX25519KeyPair();
    const zeroPub = new Uint8Array(32);
    assert.throws(
      () => computeX25519SharedSecret(kp.privateKey, zeroPub),
      (err: unknown) =>
        err instanceof ProtocolValidationError &&
        err.code === ProtocolErrorCode.ERR_LOW_ORDER_PUBLIC_KEY,
    );
  });

  it('rejects tampered transcript MAC in KEY_EXCHANGE_ACK', () => {
    const sessionId = 'tamper-test';
    const initState = createKeyExchangeInit({ sessionId });
    const { ackFrameBytes } = respondToKeyExchangeInit({
      sessionId,
      initFrameBytes: initState.initFrameBytes,
    });
    const tampered = ackFrameBytes.slice();
    tampered[90] = (tampered[90] ?? 0) ^ 0x01;
    assert.throws(
      () => finalizeKeyExchange(initState, tampered),
      (err: unknown) =>
        err instanceof ProtocolValidationError &&
        err.code === ProtocolErrorCode.ERR_TRANSCRIPT_MAC_INVALID,
    );
  });
});

describe('SessionE2eeCipher (ChaCha20-Poly1305 & AES-256-GCM)', () => {
  for (const suite of [CipherSuite.CHACHA20_POLY1305, CipherSuite.AES_256_GCM]) {
    it(`seals/opens 80-byte input frame roundtrip for cipher 0x0${suite}`, () => {
      const sessionId = `cipher-suite-${suite}`;
      const initState = createKeyExchangeInit({
        sessionId,
        preferredCipher: suite,
      });
      const { ackFrameBytes, handshake: resp } = respondToKeyExchangeInit({
        sessionId,
        initFrameBytes: initState.initFrameBytes,
      });
      const init = finalizeKeyExchange(initState, ackFrameBytes);

      const userBCipher = new SessionE2eeCipher({
        encryptKey: init.keys.keyBToA,
        decryptKey: init.keys.keyAToB,
        sendDirection: 'B->A',
        recvDirection: 'A->B',
        cipherSuite: suite,
      });
      const bridgeCipher = new SessionE2eeCipher({
        encryptKey: resp.keys.keyAToB,
        decryptKey: resp.keys.keyBToA,
        sendDirection: 'A->B',
        recvDirection: 'B->A',
        cipherSuite: suite,
      });

      const plaintext = encodeInputFrame(
        createNeutralInputFrame({
          msgType: MsgType.INPUT_FRAME,
          sequenceNumber: 1,
          controllerType: ControllerType.DUALSENSE,
        }),
      );
      const wire = userBCipher.seal(plaintext);
      assert.equal(wire.byteLength, ENCRYPTED_INPUT_FRAME_SIZE);
      assert.deepEqual(bridgeCipher.open(wire), plaintext);

      // Reverse direction
      const reply = bridgeCipher.seal(plaintext);
      assert.deepEqual(userBCipher.open(reply), plaintext);
    });
  }

  it('rejects tampered AAD, ciphertext, and authTag WITHOUT advancing anti-replay window', () => {
    const key = new Uint8Array(32).fill(0xab);
    const sender = new SessionE2eeCipher({
      encryptKey: key,
      decryptKey: key,
      sendDirection: 'B->A',
      recvDirection: 'A->B',
      cipherSuite: CipherSuite.CHACHA20_POLY1305,
    });
    const receiver = new SessionE2eeCipher({
      encryptKey: key,
      decryptKey: key,
      sendDirection: 'A->B',
      recvDirection: 'B->A',
      cipherSuite: CipherSuite.CHACHA20_POLY1305,
    });

    const p1 = encodeInputFrame(createNeutralInputFrame({ sequenceNumber: 1 }));
    const w1 = sender.seal(p1);
    const w2 = sender.seal(p1);

    // Accept counter 1
    receiver.open(w1);
    assert.equal(receiver.antiReplayWindow.maxCounter, 1);

    // Tamper AAD (keyEpoch byte), ciphertext byte, and tag byte of counter 2
    for (const byteIndex of [4, 15, 79]) {
      const tampered = w2.slice();
      tampered[byteIndex] = (tampered[byteIndex] ?? 0) ^ 0xff;
      assert.throws(() => receiver.open(tampered));
      // Replay window MUST remain at 1!
      assert.equal(receiver.antiReplayWindow.maxCounter, 1);
    }

    // Legitimate counter 2 MUST still succeed!
    assert.deepEqual(receiver.open(w2), p1);
    assert.equal(receiver.antiReplayWindow.maxCounter, 2);
  });

  it('matches canonical EncryptedEnvelope vector byte-for-byte', () => {
    const vectorsPath = join(__dirname, '..', '..', 'test', 'vectors.json');
    const vectors = JSON.parse(readFileSync(vectorsPath, 'utf8'));

    for (const envVec of vectors.encryptedEnvelopes) {
      const key = fromHex(envVec.keyHex);
      const plaintext = fromHex(envVec.plaintextHex);
      const nonce = buildEnvelopeNonce(
        envVec.direction,
        envVec.keyEpoch,
        envVec.packetCounter,
      );
      assert.equal(toHex(nonce), envVec.nonceHex, `${envVec.name} nonce mismatch`);

      const sealed = sealEnvelope({
        key,
        direction: envVec.direction,
        cipherSuite: envVec.cipherSuite,
        keyEpoch: envVec.keyEpoch,
        packetCounter: envVec.packetCounter,
        plaintext,
      });
      assert.equal(toHex(sealed), envVec.envelopeHex, `${envVec.name} envelope mismatch`);

      const opened = openEnvelope({
        key,
        direction: envVec.direction,
        expectedCipherSuite: envVec.cipherSuite,
        expectedKeyEpoch: envVec.keyEpoch,
        envelope: sealed,
      });
      assert.equal(toHex(opened.plaintext), envVec.plaintextHex);
    }
  });
});

describe('AntiReplayWindow (RFC 6479 64-packet sliding bitmap)', () => {
  it('allows in-window out-of-order once, rejects duplicates and expired counters', () => {
    const win = new AntiReplayWindow();
    assert.equal(win.check(0).ok, false);

    assert.equal(win.check(10).ok, true);
    win.commit(10);
    assert.equal(win.check(10).ok, false);

    // Out-of-order inside window
    assert.equal(win.check(5).ok, true);
    win.commit(5);
    const dup = win.check(5);
    assert.equal(dup.ok, false);
    if (!dup.ok) assert.equal(dup.code, ProtocolErrorCode.ERR_REPLAY_DUPLICATE);

    // Advance to 65: counter 1 is expired (1 + 64 <= 65), counter 2 is valid boundary
    win.commit(65);
    const expired = win.check(1);
    assert.equal(expired.ok, false);
    if (!expired.ok) assert.equal(expired.code, ProtocolErrorCode.ERR_REPLAY_EXPIRED);
    assert.equal(win.check(2).ok, true);
    win.commit(2);
    assert.equal(win.check(2).ok, false);

    // Huge forward jump resets window cleanly
    win.commit(500);
    assert.equal(win.check(436).ok, false);
    assert.equal(win.check(437).ok, true);
  });
});

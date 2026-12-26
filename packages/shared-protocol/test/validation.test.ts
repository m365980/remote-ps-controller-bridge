import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import {
  CipherSuite,
  ControllerType,
  MsgType,
  ProtocolErrorCode,
  ProtocolValidationError,
  SessionE2eeCipher,
  TokenBucketRateLimiter,
  assertValidSessionCode,
  createKeyExchangeInit,
  createNeutralInputFrame,
  encodeInputFrame,
  finalizeKeyExchange,
  generateSessionCode,
  isCleartextHandshakeFrame,
  isValidSessionCode,
  normalizeSessionCode,
  respondToKeyExchangeInit,
  validateAndDecryptPacket,
  validateOpaqueEnvelopeForRelay,
} from '../src/index.js';

describe('Crockford Base32 session codes', () => {
  it('generates 6-char codes never containing I, L, O, U', () => {
    for (let i = 0; i < 500; i++) {
      const code = generateSessionCode();
      assert.equal(code.length, 6);
      assert.equal(isValidSessionCode(code), true);
      assert.equal(/[ILOU]/.test(code), false);
    }
  });

  it('normalizes separators/case and rejects invalid chars', () => {
    assert.equal(normalizeSessionCode('ab-12 3o'), 'AB1230');
    assert.equal(normalizeSessionCode('iL-99-0o'), '119900');
    assert.equal(isValidSessionCode('AB123O'), false);
    assert.equal(isValidSessionCode('AB123I'), false);
    assert.equal(isValidSessionCode('AB123L'), false);
    assert.equal(isValidSessionCode('AB123U'), false);
    assert.equal(assertValidSessionCode(' k9-m2-t4 '), 'K9M2T4');
    assert.throws(
      () => assertValidSessionCode('BADUUU'),
      (err: unknown) =>
        err instanceof ProtocolValidationError &&
        err.code === ProtocolErrorCode.ERR_INVALID_SESSION_CODE,
    );
  });
});

describe('TokenBucketRateLimiter', () => {
  it('allows burst of 32 then enforces 300 pkt/s refill', () => {
    let fakeNow = 1000;
    const limiter = new TokenBucketRateLimiter(
      { ratePerSecond: 300, burstCapacity: 32 },
      () => fakeNow,
    );
    for (let i = 0; i < 32; i++) {
      assert.equal(limiter.consume(1, fakeNow), true);
    }
    assert.equal(limiter.consume(1, fakeNow), false);

    // Advance 10 ms -> 3 tokens refilled
    fakeNow += 10;
    assert.equal(limiter.consume(1, fakeNow), true);
    assert.equal(limiter.consume(1, fakeNow), true);
    assert.equal(limiter.consume(1, fakeNow), true);
    assert.equal(limiter.consume(1, fakeNow), false);
  });
});

describe('5-gate validation helpers', () => {
  it('identifies cleartext handshake frames and validates opaque relay envelopes', () => {
    const sessionId = 'relay-test';
    const initState = createKeyExchangeInit({ sessionId });
    assert.equal(isCleartextHandshakeFrame(initState.initFrameBytes), true);

    const { ackFrameBytes, handshake: resp } = respondToKeyExchangeInit({
      sessionId,
      initFrameBytes: initState.initFrameBytes,
    });
    assert.equal(isCleartextHandshakeFrame(ackFrameBytes), true);
    const init = finalizeKeyExchange(initState, ackFrameBytes);

    const sender = new SessionE2eeCipher({
      encryptKey: init.keys.keyBToA,
      decryptKey: init.keys.keyAToB,
      sendDirection: 'B->A',
      recvDirection: 'A->B',
      cipherSuite: CipherSuite.CHACHA20_POLY1305,
    });
    const receiver = new SessionE2eeCipher({
      encryptKey: resp.keys.keyAToB,
      decryptKey: resp.keys.keyBToA,
      sendDirection: 'A->B',
      recvDirection: 'B->A',
      cipherSuite: CipherSuite.CHACHA20_POLY1305,
    });

    const inputBytes = encodeInputFrame(
      createNeutralInputFrame({
        msgType: MsgType.INPUT_FRAME,
        sequenceNumber: 1,
        controllerType: ControllerType.DUALSENSE,
      }),
    );
    const wire = sender.seal(inputBytes);
    assert.equal(isCleartextHandshakeFrame(wire), false);

    const header = validateOpaqueEnvelopeForRelay(wire);
    assert.equal(header.payloadLength, 52);

    const validated = validateAndDecryptPacket({
      datagram: wire,
      cipher: receiver,
      rateLimiter: new TokenBucketRateLimiter({}, () => 100),
      nowMs: 100,
    });
    assert.equal(validated.decoded.kind, 'input');
    assert.equal(validated.msgType, MsgType.INPUT_FRAME);

    // Rate limit exhaustion throws ERR_RATE_LIMITED
    const zeroLimiter = new TokenBucketRateLimiter(
      { ratePerSecond: 1, burstCapacity: 0 },
      () => 100,
    );
    assert.throws(
      () =>
        validateAndDecryptPacket({
          datagram: wire,
          cipher: receiver,
          rateLimiter: zeroLimiter,
          nowMs: 100,
        }),
      (err: unknown) =>
        err instanceof ProtocolValidationError &&
        err.code === ProtocolErrorCode.ERR_RATE_LIMITED,
    );
  });
});

import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import {
  CipherSuite,
  ControllerType,
  ProtocolValidationError,
  SessionE2eeCipher,
  createNeutralInputFrame,
  decodeInputFrame,
  decodeKeyExchangeAck,
  decodeKeyExchangeInit,
  decodePingPongFrame,
  decodeRumbleFeedbackFrame,
  decodeSessionCloseFrame,
  encodeInputFrame,
  parseEnvelopeHeader,
} from '../src/index.js';

// Deterministic PRNG (xorshift32) for reproducible fuzz runs
function makeRng(seed: number): () => number {
  let x = seed >>> 0;
  return () => {
    x ^= x << 13;
    x ^= x >>> 17;
    x ^= x << 5;
    return x >>> 0;
  };
}

describe('Fuzz & mutation robustness (10,000 mutated buffers)', () => {
  it('never throws unhandled non-ProtocolValidationError exceptions across 10,000 mutated inputs', () => {
    const rng = makeRng(0xdeadbeef);
    const seedFrame = encodeInputFrame(
      createNeutralInputFrame({
        sequenceNumber: 1,
        controllerType: ControllerType.DUALSENSE,
      }),
    );
    const key = new Uint8Array(32).fill(0x5a);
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
    const seedEnvelope = sender.seal(seedFrame);

    const decoders = [
      decodeInputFrame,
      decodePingPongFrame,
      decodeKeyExchangeInit,
      decodeKeyExchangeAck,
      decodeRumbleFeedbackFrame,
      decodeSessionCloseFrame,
      parseEnvelopeHeader,
      (b: Uint8Array) => receiver.open(b),
    ];

    for (let i = 0; i < 10_000; i++) {
      const mode = rng() % 4;
      let buf: Uint8Array;

      if (mode === 0) {
        // Mutate valid input frame
        buf = seedFrame.slice();
        const flips = 1 + (rng() % 6);
        for (let f = 0; f < flips; f++) {
          buf[rng() % buf.length] = rng() & 0xff;
        }
      } else if (mode === 1) {
        // Mutate valid encrypted envelope
        buf = seedEnvelope.slice();
        const flips = 1 + (rng() % 8);
        for (let f = 0; f < flips; f++) {
          buf[rng() % buf.length] = rng() & 0xff;
        }
      } else if (mode === 2) {
        // Random length (0..180 bytes) garbage
        const len = rng() % 181;
        buf = new Uint8Array(len);
        for (let k = 0; k < len; k++) {
          buf[k] = rng() & 0xff;
        }
      } else {
        // Truncated/extended copy of valid frame
        const len = rng() % 100;
        buf = new Uint8Array(len);
        buf.set(seedFrame.subarray(0, Math.min(len, seedFrame.length)));
      }

      const decodeFn = decoders[i % decoders.length]!;
      try {
        decodeFn(buf);
      } catch (err) {
        assert.ok(
          err instanceof ProtocolValidationError,
          `Unexpected non-ProtocolValidationError at iteration ${i}: ${String(err)}`,
        );
      }
    }
  });
});

import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { performance } from 'node:perf_hooks';
import {
  Buttons,
  ControllerType,
  createKeyExchangeInit,
  decodePingPongFrame,
  encodeInputFrame,
  encodePingPongFrame,
  finalizeKeyExchange,
  MsgType,
  ProtocolErrorCode,
  SessionE2eeCipher,
  type ControllerInputFrame,
} from '@ps-bridge/shared-protocol';
import {
  BridgeInjectionPipeline,
  MockConsoleLoopbackDriver,
} from '../src/index.js';

function createSession(options?: { rateLimitPps?: number; rateLimitBurst?: number }) {
  const sessionId = 'sess-sec-01';
  const driver = new MockConsoleLoopbackDriver();
  let lastOutbound: Uint8Array | null = null;
  let emittedSas: string | null = null;
  const pipeline = new BridgeInjectionPipeline({
    driver,
    sessionId,
    watchdogTimeoutMs: 500,
    rateLimitPps: options?.rateLimitPps ?? 300,
    rateLimitBurst: options?.rateLimitBurst ?? 32,
    onOutboundBinary: (buf) => {
      lastOutbound = buf;
    },
    onSasCode: (sas) => {
      emittedSas = sas;
    },
  });
  pipeline.start();

  const init = createKeyExchangeInit({ sessionId });
  const initRes = pipeline.handleIncomingDatagram(init.initFrameBytes);
  assert.equal(initRes.action, 'HANDSHAKE_ACK');
  assert.ok(lastOutbound);
  assert.ok(emittedSas && /^\d{6}$/.test(emittedSas));

  const handshake = finalizeKeyExchange(init, lastOutbound);
  assert.equal(handshake.keys.sasCode, emittedSas);

  const clientCipher = new SessionE2eeCipher({
    encryptKey: handshake.keys.keyBToA,
    decryptKey: handshake.keys.keyAToB,
    sendDirection: 'B->A',
    recvDirection: 'A->B',
    cipherSuite: handshake.cipherSuite,
    keyEpoch: handshake.keyEpoch,
  });

  return {
    driver,
    pipeline,
    clientCipher,
    getLastOutbound: () => lastOutbound,
  };
}

function makeFrame(seq: number, buttons: number = Buttons.CROSS, lx = 0): ControllerInputFrame {
  return {
    msgType: MsgType.INPUT_FRAME,
    sequenceNumber: seq,
    timestampUs: BigInt(Math.round(performance.now() * 1000)),
    buttons,
    leftStickX: lx,
    leftStickY: 0,
    rightStickX: 0,
    rightStickY: 0,
    l2Trigger: 0,
    r2Trigger: 0,
    touch0: { active: false, id: 0, x: 0, y: 0 },
    touch1: { active: false, id: 0, x: 0, y: 0 },
    gyro: { x: 0, y: 0, z: 0 },
    accel: { x: 0, y: 4096, z: 0 },
    controllerType: ControllerType.DUALSENSE,
    batteryLevel: 90,
    charging: true,
  };
}

describe('BridgeInjectionPipeline 5-Gate Security & Ordering', () => {
  it('enforces Gate 5 out-of-order guard: #105 applied, delayed #104 logged in telemetry only', async () => {
    const { driver, pipeline, clientCipher } = createSession();
    await driver.connect({ consoleType: 'PS5' });

    const r105 = pipeline.handleIncomingDatagram(
      clientCipher.seal(encodeInputFrame(makeFrame(105, Buttons.SQUARE, 15000))),
    );
    assert.equal(r105.accepted, true);
    assert.equal(r105.action, 'INPUT_APPLIED');
    assert.equal(driver.getCurrentState().sequenceNumber, 105);
    assert.equal(driver.getCurrentState().buttons, Buttons.SQUARE);
    assert.equal(driver.getCurrentState().leftStickX, 15000);

    // Delayed #104 arrives after #105
    const r104 = pipeline.handleIncomingDatagram(
      clientCipher.seal(encodeInputFrame(makeFrame(104, Buttons.CIRCLE, -9000))),
    );
    assert.equal(r104.accepted, true);
    assert.equal(r104.action, 'INPUT_OUT_OF_ORDER');

    // Driver state MUST remain at #105
    assert.equal(driver.getCurrentState().sequenceNumber, 105);
    assert.equal(driver.getCurrentState().buttons, Buttons.SQUARE);
    assert.equal(driver.getCurrentState().leftStickX, 15000);
    assert.equal(driver.getStateEvents().length, 1);

    // Telemetry records #104 as out-of-order
    const diag = pipeline.getDiagnostics();
    assert.equal(diag.telemetry.receivedCount, 2);
    assert.equal(diag.outOfOrderDropped, 1);
    assert.equal(diag.lastAppliedSequence, 105);

    pipeline.stop();
  });

  it('rejects tampered auth tag without advancing anti-replay window', async () => {
    const { driver, pipeline, clientCipher } = createSession();
    await driver.connect({ consoleType: 'PS5' });

    const validEnvelope = clientCipher.seal(encodeInputFrame(makeFrame(1, Buttons.TRIANGLE)));
    const tampered = new Uint8Array(validEnvelope);
    tampered[tampered.byteLength - 1] = tampered[tampered.byteLength - 1]! ^ 0xff; // Flip last tag bit

    const badRes = pipeline.handleIncomingDatagram(tampered);
    assert.equal(badRes.accepted, false);
    assert.equal(badRes.errorCode, ProtocolErrorCode.ERR_AEAD_AUTH_FAILED);
    assert.equal(driver.getStateEvents().length, 0);

    // Original untampered packet with the SAME counter MUST still succeed!
    const okRes = pipeline.handleIncomingDatagram(validEnvelope);
    assert.equal(okRes.accepted, true);
    assert.equal(okRes.action, 'INPUT_APPLIED');
    assert.equal(driver.getCurrentState().buttons, Buttons.TRIANGLE);

    pipeline.stop();
  });

  it('rejects replayed packet counters safely', async () => {
    const { driver, pipeline, clientCipher } = createSession();
    await driver.connect({ consoleType: 'PS5' });

    const env = clientCipher.seal(encodeInputFrame(makeFrame(10, Buttons.CROSS)));
    assert.equal(pipeline.handleIncomingDatagram(env).accepted, true);

    const replay = pipeline.handleIncomingDatagram(env);
    assert.equal(replay.accepted, false);
    assert.equal(replay.errorCode, ProtocolErrorCode.ERR_REPLAY_DUPLICATE);
    assert.equal(pipeline.getDiagnostics().rejections.replayDuplicate, 1);

    pipeline.stop();
  });

  it('drops rate-limit bursts and malformed bytes without crashing', async () => {
    // Burst of 6: 1 token consumed by KEY_EXCHANGE_INIT handshake + 5 immediate input frames allowed.
    const { driver, pipeline, clientCipher } = createSession({
      rateLimitPps: 300,
      rateLimitBurst: 6,
    });
    await driver.connect({ consoleType: 'PS5' });

    const baseNow = performance.now();
    let accepted = 0;
    let rateLimited = 0;
    for (let i = 1; i <= 20; i += 1) {
      const env = clientCipher.seal(encodeInputFrame(makeFrame(i, Buttons.CROSS)));
      const res = pipeline.handleIncomingDatagram(env, baseNow);
      if (res.accepted) accepted += 1;
      else if (res.errorCode === ProtocolErrorCode.ERR_RATE_LIMITED) rateLimited += 1;
    }
    assert.equal(accepted, 5);
    assert.equal(rateLimited, 15);

    // After time advances, malformed buffers must be rejected cleanly
    const malformedCases = [
      new Uint8Array(0),
      new Uint8Array(12),
      new Uint8Array(200).fill(0xab),
      new Uint8Array(80).fill(0x55),
    ];
    for (const buf of malformedCases) {
      const res = pipeline.handleIncomingDatagram(buf, baseNow + 1000);
      assert.equal(res.accepted, false);
    }

    pipeline.stop();
  });

  it('echoes encrypted PING with PONG carrying peerProcessDeltaUs', async () => {
    const { pipeline, clientCipher, getLastOutbound } = createSession();
    const originUs = BigInt(Math.round(performance.now() * 1000));
    const pingPlain = encodePingPongFrame({
      msgType: MsgType.PING,
      pingSeq: 42,
      originSendUs: originUs,
      peerProcessDeltaUs: 0n,
    });
    const res = pipeline.handleIncomingDatagram(clientCipher.seal(pingPlain));
    assert.equal(res.accepted, true);
    assert.equal(res.action, 'PONG_SENT');

    const pongWire = getLastOutbound()!;
    const pongPlain = clientCipher.open(pongWire);
    const pong = decodePingPongFrame(pongPlain);
    assert.equal(pong.msgType, MsgType.PONG);
    assert.equal(pong.pingSeq, 42);
    assert.equal(pong.originSendUs, originUs);
    assert.ok(pong.peerProcessDeltaUs >= 0n);

    pipeline.stop();
  });
});

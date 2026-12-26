import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { performance } from 'node:perf_hooks';
import {
  Buttons,
  ControllerType,
  createKeyExchangeInit,
  encodeInputFrame,
  encodeSessionCloseFrame,
  finalizeKeyExchange,
  MsgType,
  SessionCloseReason,
  SessionE2eeCipher,
  type ControllerInputFrame,
} from '@ps-bridge/shared-protocol';
import {
  BridgeInjectionPipeline,
  MockConsoleLoopbackDriver,
} from '../src/index.js';

function setupPair(sessionId = 'sess-watchdog-01', watchdogTimeoutMs = 120) {
  const driver = new MockConsoleLoopbackDriver();
  let ackBytes: Uint8Array | null = null;
  const pipeline = new BridgeInjectionPipeline({
    driver,
    sessionId,
    watchdogTimeoutMs,
    watchdogTickMs: 10,
    onOutboundBinary: (out) => {
      ackBytes = out;
    },
  });
  pipeline.start();

  const init = createKeyExchangeInit({ sessionId });
  const initRes = pipeline.handleIncomingDatagram(init.initFrameBytes);
  assert.equal(initRes.accepted, true);
  assert.equal(initRes.action, 'HANDSHAKE_ACK');
  assert.ok(ackBytes);

  const clientHandshake = finalizeKeyExchange(init, ackBytes);
  const clientCipher = new SessionE2eeCipher({
    encryptKey: clientHandshake.keys.keyBToA,
    decryptKey: clientHandshake.keys.keyAToB,
    sendDirection: 'B->A',
    recvDirection: 'A->B',
    cipherSuite: clientHandshake.cipherSuite,
    keyEpoch: clientHandshake.keyEpoch,
  });

  return { driver, pipeline, clientCipher, sasCode: clientHandshake.keys.sasCode };
}

function makeHeldFrame(sequenceNumber: number): ControllerInputFrame {
  return {
    msgType: MsgType.INPUT_FRAME,
    sequenceNumber,
    timestampUs: BigInt(Math.round(performance.now() * 1000)),
    buttons: Buttons.CROSS | Buttons.R2_DIGITAL,
    leftStickX: 24000,
    leftStickY: -12000,
    rightStickX: 0,
    rightStickY: 0,
    l2Trigger: 0,
    r2Trigger: 255,
    touch0: { active: true, id: 1, x: 960, y: 540 },
    touch1: { active: false, id: 0, x: 0, y: 0 },
    gyro: { x: 120, y: -50, z: 10 },
    accel: { x: 0, y: 4096, z: 0 },
    controllerType: ControllerType.DUALSENSE,
    batteryLevel: 85,
    charging: false,
  };
}

describe('WatchdogSupervisor & Dead-Man Safety', () => {
  it('fires 3 consecutive zeroed neutral pulses within 120..160ms when input stops while buttons are held', async () => {
    const { driver, pipeline, clientCipher } = setupPair('sess-wd-critical', 120);
    await driver.connect({ consoleType: 'PS5' });

    const heldAtMs = performance.now();
    const res = pipeline.handleIncomingDatagram(
      clientCipher.seal(encodeInputFrame(makeHeldFrame(1))),
    );
    assert.equal(res.accepted, true);
    assert.equal(res.action, 'INPUT_APPLIED');

    // Confirm held state actually reached the PlayStation output driver
    const applied = driver.getCurrentState();
    assert.equal(applied.buttons, Buttons.CROSS | Buttons.R2_DIGITAL);
    assert.equal(applied.r2Trigger, 255);
    assert.equal(applied.leftStickX, 24000);

    // Stop sending frames and wait long enough for 120ms timeout + 3x 8ms neutral pulses
    await new Promise<void>((resolve) => setTimeout(resolve, 210));

    const neutrals = driver.getNeutralEvents();
    assert.equal(neutrals.length, 3, `Expected 3 neutral pulses, got ${neutrals.length}`);
    assert.equal(pipeline.getWatchdog().getState(), 'WATCHDOG_NEUTRAL_TRIPPED');
    assert.equal(pipeline.getWatchdog().getTripCount(), 1);
    assert.equal(pipeline.getWatchdog().getLastTripReason(), 'WATCHDOG_TIMEOUT');

    const firstNeutralElapsedMs = neutrals[0]!.receivedAtMs - heldAtMs;
    assert.ok(
      firstNeutralElapsedMs >= 115 && firstNeutralElapsedMs <= 165,
      `Expected first neutral pulse within ~120..160ms, got ${firstNeutralElapsedMs.toFixed(1)}ms`,
    );

    // Verify every single neutral pulse is zeroed
    for (const ev of neutrals) {
      assert.equal(ev.state.buttons, 0);
      assert.equal(ev.state.r2Trigger, 0);
      assert.equal(ev.state.l2Trigger, 0);
      assert.equal(ev.state.leftStickX, 0);
      assert.equal(ev.state.leftStickY, 0);
      assert.equal(ev.state.rightStickX, 0);
      assert.equal(ev.state.rightStickY, 0);
      assert.equal(ev.state.touch0.active, false);
      assert.equal(ev.state.touch1.active, false);
    }
    driver.assertCurrentNeutral('post-watchdog state');

    // Stale frame (seq <= lastAppliedSeq) must NOT unlock neutral
    const stale = pipeline.handleIncomingDatagram(
      clientCipher.seal(encodeInputFrame(makeHeldFrame(1))),
    );
    assert.equal(stale.action, 'INPUT_OUT_OF_ORDER');
    assert.equal(pipeline.getWatchdog().isTripped(), true);
    driver.assertCurrentNeutral('after stale seq');

    // Fresh authenticated frame (seq > lastAppliedSeq) DOES unlock neutral
    const fresh = pipeline.handleIncomingDatagram(
      clientCipher.seal(encodeInputFrame(makeHeldFrame(2))),
    );
    assert.equal(fresh.action, 'INPUT_APPLIED');
    assert.equal(pipeline.getWatchdog().getState(), 'ACTIVE');
    assert.equal(driver.getCurrentState().buttons, Buttons.CROSS | Buttons.R2_DIGITAL);

    pipeline.stop();
  });

  it('neutralizes immediately on SESSION_CLOSE, manual pause, and emergency release', async () => {
    const { driver, pipeline, clientCipher } = setupPair('sess-wd-manual', 120);
    await driver.connect({ consoleType: 'PS5' });

    pipeline.handleIncomingDatagram(clientCipher.seal(encodeInputFrame(makeHeldFrame(1))));
    assert.equal(driver.getCurrentState().r2Trigger, 255);

    // Manual pause
    pipeline.setPaused(true);
    driver.assertCurrentNeutral('after manual pause');
    const pausedRes = pipeline.handleIncomingDatagram(
      clientCipher.seal(encodeInputFrame(makeHeldFrame(2))),
    );
    assert.equal(pausedRes.action, 'PAUSED_DROPPED');
    driver.assertCurrentNeutral('while paused');

    // Resume and apply held frame
    pipeline.setPaused(false);
    pipeline.handleIncomingDatagram(clientCipher.seal(encodeInputFrame(makeHeldFrame(3))));
    assert.equal(driver.getCurrentState().buttons, Buttons.CROSS | Buttons.R2_DIGITAL);

    // SESSION_CLOSE triggers immediate neutral safety state
    const closeRes = pipeline.handleIncomingDatagram(
      clientCipher.seal(
        encodeSessionCloseFrame({
          reasonCode: SessionCloseReason.PEER_LEFT,
          errorDetailCode: 0,
        }),
      ),
    );
    assert.equal(closeRes.action, 'SESSION_CLOSED');
    driver.assertCurrentNeutral('after SESSION_CLOSE');
    assert.equal(pipeline.getWatchdog().getLastTripReason(), 'SESSION_CLOSE');

    await new Promise<void>((resolve) => setTimeout(resolve, 40));
    pipeline.stop();
  });
});

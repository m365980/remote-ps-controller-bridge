import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { performance } from 'node:perf_hooks';
import { WebSocketServer } from 'ws';
import {
  Buttons,
  ControllerType,
  createKeyExchangeInit,
  encodeInputFrame,
  finalizeKeyExchange,
  MsgType,
  SessionE2eeCipher,
} from '@ps-bridge/shared-protocol';
import {
  BridgeInjectionPipeline,
  MockConsoleLoopbackDriver,
  RelayPeerClient,
} from '../src/index.js';

describe('RelayPeerClient signaling & disconnect integration', () => {
  it('sends join_room with optional ticket and neutralizes watchdog on peer_left', async () => {
    const wss = new WebSocketServer({ host: '127.0.0.1', port: 0, perMessageDeflate: false });
    await new Promise<void>((resolve) => wss.once('listening', () => resolve()));
    const addr = wss.address() as { port: number };

    const receivedJson: Array<Record<string, unknown>> = [];
    const ackBox: { data: Uint8Array | null } = { data: null };
    const sessionId = 'sess-relay-test-01';

    let serverWsResolve: ((ws: import('ws').WebSocket) => void) | null = null;
    const serverWsReady = new Promise<import('ws').WebSocket>((resolve) => {
      serverWsResolve = resolve;
    });

    wss.on('connection', (ws) => {
      serverWsResolve?.(ws);
      ws.on('message', (data, isBinary) => {
        if (isBinary) {
          ackBox.data = new Uint8Array(data as Buffer);
        } else {
          receivedJson.push(JSON.parse(data.toString('utf8')) as Record<string, unknown>);
        }
      });
    });

    const driver = new MockConsoleLoopbackDriver();
    await driver.connect({ consoleType: 'PS5' });

    const pipeline = new BridgeInjectionPipeline({
      driver,
      sessionId,
      watchdogTimeoutMs: 500,
    });
    pipeline.start();

    const client = new RelayPeerClient({
      wsUrl: `ws://127.0.0.1:${addr.port}/ws`,
      sessionCode: 'ABCD23',
      sessionId,
      ticket: 'host-ticket-xyz',
      pipeline,
      autoReconnect: false,
    });

    try {
      client.start();
      const serverWs = await serverWsReady;

      // Wait for join_room JSON
      const deadline = Date.now() + 1000;
      while (receivedJson.length === 0 && Date.now() < deadline) {
        await new Promise<void>((r) => setTimeout(r, 10));
      }
      assert.equal(receivedJson.length, 1);
      assert.equal(receivedJson[0]!.type, 'join_room');
      assert.equal(receivedJson[0]!.sessionId, sessionId);
      assert.equal(receivedJson[0]!.ticket, 'host-ticket-xyz');

      // Perform X25519 handshake over binary WS relay
      const init = createKeyExchangeInit({ sessionId });
      serverWs.send(init.initFrameBytes, { binary: true });
      const ackDeadline = Date.now() + 1000;
      while (!ackBox.data && Date.now() < ackDeadline) {
        await new Promise<void>((r) => setTimeout(r, 10));
      }
      assert.ok(ackBox.data);
      const handshake = finalizeKeyExchange(init, ackBox.data);
      const peerCipher = new SessionE2eeCipher({
        encryptKey: handshake.keys.keyBToA,
        decryptKey: handshake.keys.keyAToB,
        sendDirection: 'B->A',
        recvDirection: 'A->B',
        cipherSuite: handshake.cipherSuite,
        keyEpoch: handshake.keyEpoch,
      });

      // Inject held button frame
      const heldEnv = peerCipher.seal(
        encodeInputFrame({
          msgType: MsgType.INPUT_FRAME,
          sequenceNumber: 1,
          timestampUs: BigInt(Math.round(performance.now() * 1000)),
          buttons: Buttons.CROSS | Buttons.R2_DIGITAL,
          leftStickX: 20000,
          leftStickY: 0,
          rightStickX: 0,
          rightStickY: 0,
          l2Trigger: 0,
          r2Trigger: 255,
          touch0: { active: false, id: 0, x: 0, y: 0 },
          touch1: { active: false, id: 0, x: 0, y: 0 },
          gyro: { x: 0, y: 0, z: 0 },
          accel: { x: 0, y: 4096, z: 0 },
          controllerType: ControllerType.DUALSENSE,
          batteryLevel: 80,
          charging: false,
        }),
      );
      serverWs.send(heldEnv, { binary: true });
      await new Promise<void>((r) => setTimeout(r, 30));
      assert.equal(driver.getCurrentState().buttons, Buttons.CROSS | Buttons.R2_DIGITAL);

      // Emit SignalingRelayHub `peer_left` event -> MUST neutralize immediately
      serverWs.send(JSON.stringify({ type: 'peer_left', sessionId, role: 'peer', reason: 'disconnected' }));
      await new Promise<void>((r) => setTimeout(r, 40));

      assert.equal(pipeline.getWatchdog().isTripped(), true);
      assert.equal(pipeline.getWatchdog().getLastTripReason(), 'TRANSPORT_DISCONNECT');
      driver.assertCurrentNeutral('after peer_left');
      assert.ok(driver.getNeutralPulseCount() >= 3);
    } finally {
      client.stop();
      pipeline.stop();
      await new Promise<void>((resolve) => wss.close(() => resolve()));
    }
  });
});

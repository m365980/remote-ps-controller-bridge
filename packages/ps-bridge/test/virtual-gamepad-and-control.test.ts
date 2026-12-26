import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import dgram from 'node:dgram';
import WebSocket from 'ws';
import { Buttons, ControllerType } from '@ps-bridge/shared-protocol';
import {
  BridgeControlServer,
  BridgeInjectionPipeline,
  decodeVirtualGamepadFrame,
  MockConsoleLoopbackDriver,
  VIRTUAL_GAMEPAD_FRAME_SIZE,
  VirtualGamepadDriver,
  type NormalizedPlayStationState,
} from '../src/index.js';

describe('VirtualGamepadDriver & BridgeControlServer', () => {
  it('sends fixed 48-byte binary IPC frames over UDP loopback', async () => {
    const packets: Buffer[] = [];
    const listener = dgram.createSocket('udp4');
    await new Promise<void>((resolve) => {
      listener.on('message', (msg) => packets.push(Buffer.from(msg)));
      listener.bind(0, '127.0.0.1', () => resolve());
    });
    const port = (listener.address() as { port: number }).port;

    const driver = new VirtualGamepadDriver();
    try {
      await driver.connect({ ipcHost: '127.0.0.1', ipcPort: port });
      const state: NormalizedPlayStationState = {
        sequenceNumber: 77,
        timestampUs: 9999n,
        buttons: Buttons.CROSS | Buttons.TRIANGLE,
        leftStickX: -12000,
        leftStickY: 6000,
        rightStickX: 1000,
        rightStickY: -2000,
        l2Trigger: 128,
        r2Trigger: 255,
        touch0: { active: true, id: 2, x: 500, y: 300 },
        touch1: { active: false, id: 0, x: 0, y: 0 },
        gyro: { x: 0, y: 0, z: 0 },
        accel: { x: 0, y: 4096, z: 0 },
        controllerType: ControllerType.DUALSENSE,
        batteryLevel: 100,
        charging: true,
        isNeutralSafeState: false,
      };
      driver.applyControllerState(state);
      await new Promise<void>((resolve) => setTimeout(resolve, 40));

      assert.equal(packets.length, 1);
      assert.equal(packets[0]!.byteLength, VIRTUAL_GAMEPAD_FRAME_SIZE);
      const decoded = decodeVirtualGamepadFrame(packets[0]!);
      assert.equal(decoded.sequenceNumber, 77);
      assert.equal(decoded.buttons, Buttons.CROSS | Buttons.TRIANGLE);
      assert.equal(decoded.leftStickX, -12000);
      assert.equal(decoded.r2Trigger, 255);
      assert.equal(decoded.touch0Active, true);
      assert.equal(decoded.isNeutralSafeState, false);
    } finally {
      await driver.disconnect();
      await new Promise<void>((resolve) => listener.close(() => resolve()));
    }
  });

  it('serves live status, pause, and emergency release commands over BridgeControlServer WS', async () => {
    const driver = new MockConsoleLoopbackDriver();
    await driver.connect({ consoleType: 'PS5' });
    const pipeline = new BridgeInjectionPipeline({ driver, sessionId: 'sess-ctrl-01' });
    pipeline.start();

    const server = new BridgeControlServer({
      host: '127.0.0.1',
      port: 0,
      handlers: {
        getStatus: () => ({
          driver: driver.getStatus(),
          pipeline: pipeline.getDiagnostics(),
        }),
        discoverConsoles: async () => [],
        registerConsole: async () => {
          throw new Error('not needed');
        },
        selectDriver: async () => driver.getStatus(),
        setPaused: (p) => pipeline.setPaused(p),
        emergencyRelease: () => pipeline.emergencyNeutralRelease(),
        setSession: ({ sessionId }) => pipeline.setSessionId(sessionId),
      },
    });

    const { port } = await server.start();
    const ws = new WebSocket(`ws://127.0.0.1:${port}`);
    const messages: Array<Record<string, unknown>> = [];

    try {
      await new Promise<void>((resolve, reject) => {
        ws.once('open', () => resolve());
        ws.once('error', reject);
      });
      ws.on('message', (data) => {
        messages.push(JSON.parse(data.toString('utf8')) as Record<string, unknown>);
      });

      const sendCmd = async (command: string, id: number): Promise<Record<string, unknown>> => {
        const before = messages.length;
        ws.send(JSON.stringify({ id, command }));
        const deadline = Date.now() + 1000;
        while (Date.now() < deadline) {
          const found = messages.slice(before).find((m) => m.id === id);
          if (found) return found;
          await new Promise<void>((r) => setTimeout(r, 10));
        }
        throw new Error(`Timed out waiting for response to ${command}`);
      };

      const statusRes = await sendCmd('get_status', 1);
      assert.equal(statusRes.ok, true);

      const pauseRes = await sendCmd('pause', 2);
      assert.equal(pauseRes.ok, true);
      assert.equal(pipeline.isPaused(), true);

      const emergencyRes = await sendCmd('emergency_release', 3);
      assert.equal(emergencyRes.ok, true);
      assert.ok(driver.getNeutralPulseCount() >= 2);
    } finally {
      ws.close();
      await server.stop();
      pipeline.stop();
    }
  });
});

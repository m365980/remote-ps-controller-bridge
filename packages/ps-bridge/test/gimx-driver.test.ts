import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import dgram from 'node:dgram';
import { Buttons, ControllerType } from '@ps-bridge/shared-protocol';
import {
  decodeGimxReportPacket,
  GIMX_CONTROLLER_TYPE_DS4,
  GIMX_PKT_GET_TYPE,
  GIMX_PKT_SEND_REPORT,
  GimxDs4Control,
  GimxUdpDriver,
  type NormalizedPlayStationState,
} from '../src/index.js';

describe('GimxUdpDriver (GIMX Network API v7.1)', () => {
  it('completes 0x00 0x00 probe and emits byte-accurate 0x01 BE int32 DS4 reports over real UDP loopback', async () => {
    const receivedPackets: Buffer[] = [];
    const server = dgram.createSocket('udp4');

    await new Promise<void>((resolve) => {
      server.on('message', (msg, rinfo) => {
        receivedPackets.push(Buffer.from(msg));
        if (msg.byteLength === 2 && msg[0] === GIMX_PKT_GET_TYPE && msg[1] === 0x00) {
          server.send(Buffer.from([0x00, 0x01, GIMX_CONTROLLER_TYPE_DS4]), rinfo.port, rinfo.address);
        }
      });
      server.bind(0, '127.0.0.1', () => resolve());
    });

    const port = (server.address() as { port: number }).port;
    const driver = new GimxUdpDriver();

    try {
      const status = await driver.connect({ host: '127.0.0.1', port, timeoutMs: 1000 });
      assert.equal(status.connected, true);
      assert.match(status.detail ?? '', /DS4 \(0x05\)/);

      const state: NormalizedPlayStationState = {
        sequenceNumber: 1,
        timestampUs: 1000n,
        buttons: Buttons.CROSS | Buttons.OPTIONS | Buttons.SHARE_CREATE | Buttons.R2_DIGITAL,
        leftStickX: 32767,
        leftStickY: -32767,
        rightStickX: 0,
        rightStickY: 16384,
        l2Trigger: 64,
        r2Trigger: 255,
        touch0: { active: true, id: 7, x: 1024, y: 540 },
        touch1: { active: false, id: 0, x: 0, y: 0 },
        gyro: { x: 0, y: 0, z: 0 },
        accel: { x: 0, y: 4096, z: 0 },
        controllerType: ControllerType.DS4_V2,
        batteryLevel: 80,
        charging: false,
        isNeutralSafeState: false,
      };

      driver.applyControllerState(state);
      await new Promise<void>((resolve) => setTimeout(resolve, 40));

      assert.ok(receivedPackets.length >= 2, `Expected probe + report, got ${receivedPackets.length}`);
      assert.deepEqual([...receivedPackets[0]!], [0x00, 0x00]);

      const report = receivedPackets[1]!;
      assert.equal(report[0], GIMX_PKT_SEND_REPORT);
      const entries = decodeGimxReportPacket(report);
      const byId = new Map(entries.map((e) => [e.index, e.value]));

      // Verify zero collision between LEFT_STICK_X (0) and SHARE (128)
      assert.equal(byId.get(GimxDs4Control.LEFT_STICK_X), 127);
      assert.equal(byId.get(GimxDs4Control.LEFT_STICK_Y), -127);
      assert.equal(byId.get(GimxDs4Control.SHARE), 255);
      assert.equal(byId.get(GimxDs4Control.OPTIONS), 255);
      assert.equal(byId.get(GimxDs4Control.CROSS), 255);
      assert.equal(byId.get(GimxDs4Control.SQUARE), 0);
      assert.equal(byId.get(GimxDs4Control.L2), 64);
      assert.equal(byId.get(GimxDs4Control.R2), 255);
      assert.equal(byId.get(GimxDs4Control.FINGER1), 255);
      assert.equal(byId.get(GimxDs4Control.FINGER1_X), 1024);
      assert.equal(byId.get(GimxDs4Control.FINGER2), 0);

      // Verify neutral reset zeros everything
      driver.applyNeutralSafeState('WATCHDOG_TIMEOUT');
      await new Promise<void>((resolve) => setTimeout(resolve, 40));
      const neutralEntries = decodeGimxReportPacket(receivedPackets[2]!);
      for (const entry of neutralEntries) {
        assert.equal(entry.value, 0, `Expected axis ${entry.index} zeroed on neutral`);
      }
    } finally {
      await driver.disconnect();
      await new Promise<void>((resolve) => server.close(() => resolve()));
    }
  });
});

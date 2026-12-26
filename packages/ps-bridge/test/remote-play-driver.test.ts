import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import dgram from 'node:dgram';
import http from 'node:http';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import { Buttons, ControllerType } from '@ps-bridge/shared-protocol';
import {
  decryptRegistPayloadAes128Cbc,
  deriveRegistAesKeyMaterial,
  encryptRegistPayloadAes128Cbc,
  loadEncryptedCredentials,
  parseTakionHeader,
  RemotePlayLanDriver,
  saveEncryptedCredentials,
  TAKION_FEEDBACK_STATE_SIZE_V12,
  TAKION_HEADER_SIZE,
  TAKION_PKT_AUDIO_STREAM,
  TAKION_PKT_FEEDBACK_EVENT,
  TAKION_PKT_FEEDBACK_STATE,
  TAKION_PKT_RUMBLE_EVENT,
  TAKION_PKT_VIDEO_STREAM,
  type NormalizedPlayStationState,
} from '../src/index.js';

describe('RemotePlayLanDriver (PS4/PS5 LAN Protocol)', () => {
  it('discovers simulated PS5 via UDP SRCH and sends WAKEUP with regist-key', async () => {
    const udpResponder = dgram.createSocket('udp4');
    const seenMessages: string[] = [];

    await new Promise<void>((resolve) => {
      udpResponder.on('message', (msg, rinfo) => {
        const text = msg.toString('utf8');
        seenMessages.push(text);
        if (text.startsWith('SRCH * HTTP/1.1')) {
          const resp = [
            'HTTP/1.1 200 Ok',
            'host-id:AABBCCDDEEFF',
            'host-type:PS5',
            'host-name:LivingRoom-PS5',
            'system-version:10000001',
            'device-discovery-protocol-version:00030010',
            'host-request-port:997',
            '',
            '',
          ].join('\r\n');
          udpResponder.send(Buffer.from(resp, 'utf8'), rinfo.port, rinfo.address);
        }
      });
      udpResponder.bind(0, '127.0.0.1', () => resolve());
    });

    const port = (udpResponder.address() as { port: number }).port;
    const driver = new RemotePlayLanDriver();

    try {
      const discovered = await driver.discoverConsoles({
        targetHost: '127.0.0.1',
        ps4Port: port + 1, // non-responding port
        ps5Port: port,
        timeoutMs: 200,
      });

      assert.equal(discovered.length, 1);
      assert.equal(discovered[0]!.consoleType, 'PS5');
      assert.equal(discovered[0]!.hostId, 'AABBCCDDEEFF');
      assert.equal(discovered[0]!.hostName, 'LivingRoom-PS5');
      assert.equal(discovered[0]!.isStandby, false);

      await driver.sendWakeup({
        host: '127.0.0.1',
        consoleType: 'PS5',
        registKey: 'deadbeef1234',
        port,
      });
      await new Promise<void>((resolve) => setTimeout(resolve, 40));

      const wakeup = seenMessages.find((m) => m.startsWith('WAKEUP * HTTP/1.1'));
      assert.ok(wakeup, 'Expected WAKEUP packet');
      assert.match(wakeup, /user-credential:deadbeef1234/);
    } finally {
      await new Promise<void>((resolve) => udpResponder.close(() => resolve()));
    }
  });

  it('performs RP-Regist AES-128-CBC handshake and encrypted credential persistence', async () => {
    const pin = '12345678';
    const psnAccountIdBase64 = Buffer.from([1, 2, 3, 4, 5, 6, 7, 8]).toString('base64');
    const rpKeyBase64 = Buffer.alloc(16, 0x42).toString('base64');

    const server = http.createServer((req, res) => {
      assert.equal(req.method, 'POST');
      assert.equal(req.url, '/sce/rp/regist');
      const nonceB64 = String(req.headers['rp-regist-nonce'] ?? '');
      const nonce = Buffer.from(nonceB64, 'base64');

      const chunks: Buffer[] = [];
      req.on('data', (c: Buffer) => chunks.push(c));
      req.on('end', () => {
        const km = deriveRegistAesKeyMaterial({ pin, psnAccountIdBase64, nonce });
        const innerReq = decryptRegistPayloadAes128Cbc(Buffer.concat(chunks), km).toString('utf8');
        assert.match(innerReq, new RegExp(`Np-AccountId: ${psnAccountIdBase64.replace('+', '\\+')}`));

        const innerResp = Buffer.from(
          [
            'RP-RegistKey: 0123456789abcdef',
            `RP-Key: ${rpKeyBase64}`,
            'Host-Id: 112233445566',
            'Host-Name: Test-PS5',
            '',
          ].join('\r\n'),
          'utf8',
        );
        const encResp = encryptRegistPayloadAes128Cbc(innerResp, km);
        res.writeHead(200, { 'Content-Type': 'application/octet-stream' });
        res.end(encResp);
      });
    });

    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()));
    const port = (server.address() as { port: number }).port;
    const driver = new RemotePlayLanDriver();

    const tmpFile = path.join(os.tmpdir(), `ps-bridge-creds-${Date.now()}.json`);
    try {
      const creds = await driver.registerConsole({
        host: '127.0.0.1',
        consoleType: 'PS5',
        pin,
        psnAccountIdBase64,
        port,
      });
      assert.equal(creds.registKey, '0123456789abcdef');
      assert.equal(creds.rpKeyBase64, rpKeyBase64);
      assert.equal(creds.consoleId, '112233445566');

      await saveEncryptedCredentials(tmpFile, [creds], 'strong-passphrase-123');
      const loaded = await loadEncryptedCredentials(tmpFile, 'strong-passphrase-123');
      assert.deepEqual(loaded, [creds]);
    } finally {
      await fs.rm(tmpFile, { force: true });
      await new Promise<void>((resolve) => server.close(() => resolve()));
    }
  });

  it('sends Takion FEEDBACK_EVENT & FEEDBACK_STATE packets and drops incoming A/V UDP packets zero-decode', async () => {
    const receivedTakion: Buffer[] = [];
    const rumbleBox: { pair: [number, number] | null } = { pair: null };
    const consoleUdp = dgram.createSocket('udp4');
    const endpointBox: { peer: { address: string; port: number } | null } = { peer: null };

    await new Promise<void>((resolve) => {
      consoleUdp.on('message', (msg, rinfo) => {
        endpointBox.peer = { address: rinfo.address, port: rinfo.port };
        receivedTakion.push(Buffer.from(msg));
      });
      consoleUdp.bind(0, '127.0.0.1', () => resolve());
    });

    const port = (consoleUdp.address() as { port: number }).port;
    const driver = new RemotePlayLanDriver();
    try {
      await driver.connect({
        host: '127.0.0.1',
        takionPort: port,
        consoleType: 'PS5',
        takionVersion: 12,
        rpKeyBase64: Buffer.alloc(16, 0xaa).toString('base64'),
        enableRumbleCallback: (low, high) => {
          rumbleBox.pair = [low, high];
        },
      });

      const state: NormalizedPlayStationState = {
        sequenceNumber: 1,
        timestampUs: 5000n,
        buttons: Buttons.CROSS | Buttons.L1,
        leftStickX: 12345,
        leftStickY: -6789,
        rightStickX: 0,
        rightStickY: 0,
        l2Trigger: 100,
        r2Trigger: 200,
        touch0: { active: true, id: 3, x: 1000, y: 500 },
        touch1: { active: false, id: 0, x: 0, y: 0 },
        gyro: { x: 100, y: 0, z: 0 },
        accel: { x: 0, y: 4096, z: 0 },
        controllerType: ControllerType.DUALSENSE,
        batteryLevel: 75,
        charging: false,
        isNeutralSafeState: false,
      };

      driver.applyControllerState(state);
      await new Promise<void>((resolve) => setTimeout(resolve, 40));

      assert.ok(receivedTakion.length >= 2);
      const evtHdr = parseTakionHeader(receivedTakion[0]!);
      const stateHdr = parseTakionHeader(receivedTakion[1]!);
      assert.equal(evtHdr?.packetType, TAKION_PKT_FEEDBACK_EVENT);
      assert.equal(stateHdr?.packetType, TAKION_PKT_FEEDBACK_STATE);
      assert.equal(
        receivedTakion[1]!.byteLength,
        TAKION_HEADER_SIZE + TAKION_FEEDBACK_STATE_SIZE_V12,
      );

      // Verify stick values encoded inside FEEDBACK_STATE payload
      const payload = receivedTakion[1]!.subarray(TAKION_HEADER_SIZE);
      assert.equal(payload.readInt16LE(12), 12345);
      assert.equal(payload.readInt16LE(14), -6789);
      assert.equal(payload[20], 100);
      assert.equal(payload[21], 200);

      // Simulate incoming A/V UDP packets + rumble packet from PS5
      assert.ok(endpointBox.peer);
      const videoPkt = Buffer.alloc(1200, 0x11);
      videoPkt[0] = TAKION_PKT_VIDEO_STREAM;
      const audioPkt = Buffer.alloc(160, 0x22);
      audioPkt[0] = TAKION_PKT_AUDIO_STREAM;
      const rumblePkt = Buffer.alloc(14, 0);
      rumblePkt[0] = TAKION_PKT_RUMBLE_EVENT;
      rumblePkt[12] = 180;
      rumblePkt[13] = 90;

      consoleUdp.send(videoPkt, endpointBox.peer.port, endpointBox.peer.address);
      consoleUdp.send(audioPkt, endpointBox.peer.port, endpointBox.peer.address);
      consoleUdp.send(rumblePkt, endpointBox.peer.port, endpointBox.peer.address);

      await new Promise<void>((resolve) => setTimeout(resolve, 40));
      const metrics = driver.getMetrics();
      assert.equal(metrics.videoPacketsDiscarded, 1);
      assert.equal(metrics.audioPacketsDiscarded, 1);
      assert.equal(metrics.rumbleEventsReceived, 1);
      assert.deepEqual(rumbleBox.pair, [180, 90]);
    } finally {
      await driver.disconnect();
      await new Promise<void>((resolve) => consoleUdp.close(() => resolve()));
    }
  });
});

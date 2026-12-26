import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import dgram from 'node:dgram';
import fs from 'node:fs/promises';
import os from 'node:os';
import path from 'node:path';
import http from 'node:http';
import crypto from 'node:crypto';
import {
  buildSessionCtrlHeaders,
  computeRpAuthHeader,
  createSessionCtrlKeyShare,
  decodeSenkushaPacket,
  encodeSenkushaPacket,
  loadBridgeConfig,
  negotiateRpVersion,
  RemotePlayLanDriver,
  resolveBridgeConfig,
  RP_SESSION_CTRL_PATH,
  runSenkushaProbe,
  SENKUSHA_HEADER_SIZE,
  SenkushaPacketType,
} from '../src/index.js';

describe('Senkusha UDP 9297 probe', () => {
  it('completes HELLO -> PING/PONG RTT -> MTU_PROBE -> DISCONNECT over localhost UDP loopback', async () => {
    const responder = dgram.createSocket('udp4');
    const seenTypes: number[] = [];

    await new Promise<void>((resolve) => {
      responder.on('message', (msg, rinfo) => {
        const hdr = decodeSenkushaPacket(msg);
        if (!hdr) return;
        seenTypes.push(hdr.packetType);

        if (hdr.packetType === SenkushaPacketType.HELLO) {
          responder.send(
            encodeSenkushaPacket(SenkushaPacketType.HELLO, hdr.sequence, Buffer.from([0, 0, 0, 1])),
            rinfo.port,
            rinfo.address,
          );
        } else if (hdr.packetType === SenkushaPacketType.PING) {
          responder.send(
            encodeSenkushaPacket(
              SenkushaPacketType.PONG,
              hdr.sequence,
              msg.subarray(SENKUSHA_HEADER_SIZE),
            ),
            rinfo.port,
            rinfo.address,
          );
        } else if (hdr.packetType === SenkushaPacketType.MTU_PROBE) {
          // Accept <= 1200B payload to test MTU fallback from 1400 -> 1200
          if (hdr.payloadLength <= 1200) {
            responder.send(
              encodeSenkushaPacket(SenkushaPacketType.MTU_ACK, hdr.sequence),
              rinfo.port,
              rinfo.address,
            );
          }
        }
      });
      responder.bind(0, '127.0.0.1', () => resolve());
    });

    const port = (responder.address() as { port: number }).port;
    try {
      const result = await runSenkushaProbe({
        host: '127.0.0.1',
        port,
        pingCount: 3,
        mtuCandidates: [1400, 1200, 1024],
        timeoutMs: 250,
      });
      await new Promise<void>((resolve) => setTimeout(resolve, 25));

      assert.equal(result.reachable, true);
      assert.equal(result.pingResponses, 3);
      assert.equal(result.pingAttempts, 3);
      assert.ok(result.rttMs !== null && result.rttMs >= 0);
      assert.equal(result.probedMtuBytes, 1200 + SENKUSHA_HEADER_SIZE);
      assert.ok(seenTypes.includes(SenkushaPacketType.HELLO));
      assert.ok(seenTypes.includes(SenkushaPacketType.PING));
      assert.ok(seenTypes.includes(SenkushaPacketType.MTU_PROBE));
      assert.ok(seenTypes.includes(SenkushaPacketType.DISCONNECT));

      // Verify integration through RemotePlayLanDriver
      const driver = new RemotePlayLanDriver();
      await driver.connect({ host: '127.0.0.1', consoleType: 'PS5', senkushaPort: port });
      const driverProbe = await driver.probeSenkusha({ pingCount: 1, timeoutMs: 250 });
      assert.equal(driverProbe.reachable, true);
      assert.match(driver.getStatus().detail ?? '', /mtu:1208/);
      await driver.disconnect();
    } finally {
      await new Promise<void>((resolve) => responder.close(() => resolve()));
    }
  });
});

describe('sessionCtrl headers, RP-Version negotiation & ECDH P-256 key share', () => {
  it('negotiates PS4 vs PS5 RP-Version & Takion versions cleanly', () => {
    const ps5 = negotiateRpVersion('PS5');
    assert.equal(ps5.rpVersion, '12.0');
    assert.equal(ps5.takionVersion, 12);
    assert.equal(ps5.supportsAdaptiveTriggers, true);

    const ps4v10 = negotiateRpVersion('PS4');
    assert.equal(ps4v10.rpVersion, '10.0');
    assert.equal(ps4v10.takionVersion, 10);
    assert.equal(ps4v10.supportsAdaptiveTriggers, false);

    const ps4v9 = negotiateRpVersion('PS4', '9.0');
    assert.equal(ps4v9.takionVersion, 9);
  });

  it('derives matching ECDH P-256 shared secrets and valid RP-Auth headers over HTTP loopback', async () => {
    const rpKeyBase64 = Buffer.alloc(16, 0x77).toString('base64');
    const registKey = 'abc123def456';
    const serverKeyShare = createSessionCtrlKeyShare();

    const server = http.createServer((req, res) => {
      assert.equal(req.method, 'GET');
      assert.equal(req.url, RP_SESSION_CTRL_PATH);
      const clientNonce = String(req.headers['rp-nonce'] ?? '');
      const rpVersion = String(req.headers['rp-version'] ?? '');
      const expectedAuth = computeRpAuthHeader({
        rpKeyBase64,
        registKey,
        nonceBase64: clientNonce,
        rpVersion,
      });
      assert.equal(req.headers['rp-auth'], expectedAuth);

      const clientPub = String(req.headers['rp-ecdh-pub'] ?? '');
      const sharedServer = serverKeyShare.computeSharedSecret(clientPub);
      assert.ok(sharedServer.byteLength === 32);

      res.writeHead(200, {
        'RP-Version': rpVersion,
        'RP-Session-Id': 'mock-rp-sess-01',
        'RP-Nonce': serverKeyShare.clientNonceBase64,
        'RP-Ecdh-Pub': serverKeyShare.ecdhPublicKeyBase64,
        'X-Shared-Hash': crypto.createHash('sha256').update(sharedServer).digest('hex'),
      });
      res.end();
    });

    await new Promise<void>((resolve) => server.listen(0, '127.0.0.1', () => resolve()));
    const port = (server.address() as { port: number }).port;

    try {
      const clientKeyShare = createSessionCtrlKeyShare();
      const headers = buildSessionCtrlHeaders({
        host: '127.0.0.1',
        port,
        consoleType: 'PS5',
        registKey,
        rpKeyBase64,
        keyShare: clientKeyShare,
      });
      assert.equal(headers['RP-Version'], '12.0');
      assert.equal(headers['RP-RegistKey'], registKey);
      assert.ok(headers['RP-Ecdh-Pub']);

      const driver = new RemotePlayLanDriver();
      await driver.connect({ host: '127.0.0.1', consoleType: 'PS5', sessionCtrlPort: port });
      const resp = await driver.requestSessionControl({ registKey, rpKeyBase64 });
      assert.equal(resp.statusCode, 200);
      assert.equal(resp.sessionId, 'mock-rp-sess-01');
      assert.ok(resp.serverEcdhPubBase64);
      await driver.disconnect();
    } finally {
      await new Promise<void>((resolve) => server.close(() => resolve()));
    }
  });
});

describe('Bridge config loader (--config, env vars, CLI precedence)', () => {
  it('enforces CLI flags > env vars > JSON config file > defaults', async () => {
    const tmpFile = path.join(os.tmpdir(), `ps-bridge-cfg-${Date.now()}.json`);
    await fs.writeFile(
      tmpFile,
      JSON.stringify({
        driver: 'gimx-udp',
        backend: 'ws://from-file:3000/ws',
        controlPort: 9500,
        watchdogTimeoutMs: 200,
        consoleType: 'PS4',
      }),
    );

    try {
      const loaded = await loadBridgeConfig(
        ['--config', tmpFile, '--control-port', '9600', '--ticket=cli-ticket'],
        {
          PS_BRIDGE_BACKEND: 'ws://from-env:3000/ws',
          PS_BRIDGE_SESSION_ID: 'env-session',
        },
      );

      assert.equal(loaded.driver, 'gimx-udp'); // from file
      assert.equal(loaded.consoleType, 'PS4'); // from file
      assert.equal(loaded.watchdogTimeoutMs, 200); // from file
      assert.equal(loaded.backendWsUrl, 'ws://from-env:3000/ws'); // env overrides file
      assert.equal(loaded.sessionId, 'env-session'); // env
      assert.equal(loaded.controlPort, 9600); // CLI overrides file
      assert.equal(loaded.ticket, 'cli-ticket'); // CLI

      assert.throws(() => resolveBridgeConfig(['--driver', 'not-a-driver']));
      assert.throws(() => resolveBridgeConfig(['--control-port', 'abc']));
    } finally {
      await fs.rm(tmpFile, { force: true });
    }
  });
});

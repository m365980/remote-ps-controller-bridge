import assert from 'node:assert/strict';
import { describe, it } from 'node:test';
import {
  Buttons,
  CipherSuite,
  ControllerType,
  KEY_EXCHANGE_ACK_SIZE,
  KEY_EXCHANGE_INIT_SIZE,
  MAGIC_ENVELOPE,
  MAGIC_INPUT,
  MsgType,
  PROTOCOL_VERSION,
  SessionE2eeCipher,
  createKeyExchangeInit,
  createNeutralInputFrame,
  decodeInputFrame,
  encodeInputFrame,
  finalizeKeyExchange,
  respondToKeyExchangeInit,
} from '@ps-bridge/shared-protocol';
import { WebSocket } from 'ws';
import { TestWsClient, httpJson, registerUser, startTestServer } from './helpers.js';

describe('WebRTC Signaling & Zero-Knowledge Binary WebSocket Relay', () => {
  it('rejects unauthenticated WS upgrades with 401', async () => {
    const ctx = await startTestServer();
    try {
      const status = await new Promise<number>((resolve, reject) => {
        let settled = false;
        const ws = new WebSocket(`${ctx.wsUrl}?token=invalid.jwt.token`);
        ws.on('unexpected-response', (_req, res) => {
          settled = true;
          res.resume();
          resolve(res.statusCode ?? 0);
        });
        ws.on('open', () => {
          settled = true;
          ws.close();
          reject(new Error('Expected 401 rejection, but WS opened'));
        });
        ws.on('error', (err) => {
          if (!settled) {
            settled = true;
            reject(err);
          }
        });
      });
      assert.equal(status, 401);
    } finally {
      await ctx.cleanup();
    }
  });

  it('blocks unauthorized room joins and cross-session signaling spoofing', async () => {
    const ctx = await startTestServer();
    try {
      const host = await registerUser(ctx.httpUrl, 'SigHost', 'sighost@ps.local');
      const peer = await registerUser(ctx.httpUrl, 'SigPeer', 'sigpeer@ps.local');
      const evil = await registerUser(ctx.httpUrl, 'EvilUser', 'evil@ps.local');

      const s1 = await httpJson(ctx.httpUrl, '/api/v1/sessions', {
        method: 'POST',
        token: host.accessToken,
      });
      const sessionId: string = s1.body.sessionId;
      const join = await httpJson(ctx.httpUrl, '/api/v1/sessions/join', {
        method: 'POST',
        token: peer.accessToken,
        body: { code: s1.body.joinCode },
      });

      const wsEvil = await TestWsClient.connect(ctx.wsUrl, evil.accessToken);
      await wsEvil.waitForJson((m) => m['type'] === 'welcome');
      wsEvil.sendJson({ type: 'join_room', sessionId });
      const joinErr = await wsEvil.waitForJson((m) => m['type'] === 'error');
      assert.equal(joinErr['code'], 'FORBIDDEN_ROOM_JOIN');

      const wsPeer = await TestWsClient.connect(ctx.wsUrl, peer.accessToken);
      await wsPeer.waitForJson((m) => m['type'] === 'welcome');
      wsPeer.sendJson({ type: 'join_room', sessionId, ticket: join.body.peerTicket });
      await wsPeer.waitForJson((m) => m['type'] === 'room_joined');

      // Attempt spoofing offer for a different sessionId
      wsPeer.sendJson({
        type: 'webrtc_offer',
        sessionId: 'different-session-id',
        sdp: { type: 'offer', sdp: 'fake' },
      });
      const spoofErr = await wsPeer.waitForJson((m) => m['type'] === 'error');
      assert.equal(spoofErr['code'], 'SESSION_MISMATCH');

      // Wrong ticket rejected even for host
      const wsHost = await TestWsClient.connect(ctx.wsUrl, host.accessToken);
      await wsHost.waitForJson((m) => m['type'] === 'welcome');
      wsHost.sendJson({ type: 'join_room', sessionId, ticket: 'wrong-ticket-value' });
      const ticketErr = await wsHost.waitForJson((m) => m['type'] === 'error');
      assert.equal(ticketErr['code'], 'INVALID_TICKET');

      await Promise.all([wsEvil.close(), wsPeer.close(), wsHost.close()]);
    } finally {
      await ctx.cleanup();
    }
  });

  it('relays WebRTC SDP/ICE, cleartext X25519 handshake frames, and 80B E2EE binary frames bidirectionally', async () => {
    const ctx = await startTestServer();
    try {
      const host = await registerUser(ctx.httpUrl, 'RelayHost', 'rhost@ps.local');
      const peer = await registerUser(ctx.httpUrl, 'RelayPeer', 'rpeer@ps.local');

      const created = await httpJson(ctx.httpUrl, '/api/v1/sessions', {
        method: 'POST',
        token: host.accessToken,
      });
      const sessionId: string = created.body.sessionId;
      const joined = await httpJson(ctx.httpUrl, '/api/v1/sessions/join', {
        method: 'POST',
        token: peer.accessToken,
        body: { code: created.body.joinCode },
      });

      const wsHost = await TestWsClient.connect(ctx.wsUrl, host.accessToken);
      const wsPeer = await TestWsClient.connect(ctx.wsUrl, peer.accessToken);
      await wsHost.waitForJson((m) => m['type'] === 'welcome');
      await wsPeer.waitForJson((m) => m['type'] === 'welcome');

      wsHost.sendJson({ type: 'join_room', sessionId, ticket: created.body.hostTicket });
      await wsHost.waitForJson((m) => m['type'] === 'room_joined');

      wsPeer.sendJson({ type: 'join_room', sessionId, ticket: joined.body.peerTicket });
      const peerJoinedHost = await wsHost.waitForJson((m) => m['type'] === 'peer_joined');
      assert.equal(peerJoinedHost['role'], 'peer');
      await wsPeer.waitForJson((m) => m['type'] === 'room_joined' && m['peerConnected'] === true);

      // WebRTC offer / answer / ICE relay
      wsPeer.sendJson({
        type: 'webrtc_offer',
        sessionId,
        sdp: { type: 'offer', sdp: 'v=0\r\no=- 123 2 IN IP4 127.0.0.1\r\n' },
      });
      const offer = await wsHost.waitForJson((m) => m['type'] === 'webrtc_offer');
      assert.equal(offer['fromRole'], 'peer');

      wsHost.sendJson({
        type: 'webrtc_answer',
        sessionId,
        sdp: { type: 'answer', sdp: 'v=0\r\no=- 456 2 IN IP4 127.0.0.1\r\n' },
      });
      const answer = await wsPeer.waitForJson((m) => m['type'] === 'webrtc_answer');
      assert.equal(answer['fromRole'], 'host');

      wsPeer.sendJson({
        type: 'ice_candidate',
        sessionId,
        candidate: { candidate: 'candidate:1 1 UDP 2122252543 127.0.0.1 54321 typ host' },
      });
      const ice = await wsHost.waitForJson((m) => m['type'] === 'ice_candidate');
      assert.equal(ice['fromRole'], 'peer');

      // Transport mode relay
      wsPeer.sendJson({ type: 'transport_mode', sessionId, mode: 'ws-binary-relay' });
      const modeMsg = await wsHost.waitForJson((m) => m['type'] === 'transport_mode');
      assert.equal(modeMsg['mode'], 'ws-binary-relay');

      // Real X25519 cleartext handshake relayed over binary WS (72B init + 104B ack)
      const init = createKeyExchangeInit({ sessionId });
      assert.equal(init.initFrameBytes.byteLength, KEY_EXCHANGE_INIT_SIZE);
      wsPeer.sendBinary(init.initFrameBytes);
      const relayedInit = await wsHost.waitForBinary();
      assert.equal(relayedInit.byteLength, KEY_EXCHANGE_INIT_SIZE);
      assert.ok(relayedInit.equals(Buffer.from(init.initFrameBytes)));

      const resp = respondToKeyExchangeInit({
        sessionId,
        initFrameBytes: relayedInit,
        supportedCapabilities: CipherSuite.CHACHA20_POLY1305 | CipherSuite.AES_256_GCM,
      });
      assert.equal(resp.ackFrameBytes.byteLength, KEY_EXCHANGE_ACK_SIZE);
      wsHost.sendBinary(resp.ackFrameBytes);
      const relayedAck = await wsPeer.waitForBinary();
      assert.equal(relayedAck.byteLength, KEY_EXCHANGE_ACK_SIZE);
      assert.ok(relayedAck.equals(Buffer.from(resp.ackFrameBytes)));

      const peerHandshake = finalizeKeyExchange(init, relayedAck);
      assert.equal(peerHandshake.keys.sasCode, resp.handshake.keys.sasCode);

      const peerCipher = new SessionE2eeCipher({
        cipherSuite: peerHandshake.cipherSuite,
        encryptKey: peerHandshake.keys.keyBToA,
        decryptKey: peerHandshake.keys.keyAToB,
        sendDirection: 'B->A',
        recvDirection: 'A->B',
      });
      const hostCipher = new SessionE2eeCipher({
        cipherSuite: resp.handshake.cipherSuite,
        encryptKey: resp.handshake.keys.keyAToB,
        decryptKey: resp.handshake.keys.keyBToA,
        sendDirection: 'A->B',
        recvDirection: 'B->A',
      });

      // Peer -> Host 80-byte encrypted DualSense input frame (zero-knowledge relay)
      const frame = createNeutralInputFrame({
        sequenceNumber: 42,
        timestampUs: 12345678n,
        controllerType: ControllerType.DUALSENSE,
      });
      frame.buttons = Buttons.CROSS | Buttons.R2_DIGITAL | Buttons.OPTIONS;
      frame.leftStickX = 24000;
      frame.r2Trigger = 255;
      frame.batteryLevel = 88;
      frame.charging = true;

      const sealed = peerCipher.seal(encodeInputFrame(frame));
      assert.equal(sealed.byteLength, 80);
      wsPeer.sendBinary(sealed);

      const relayedSealed = await wsHost.waitForBinary();
      assert.equal(relayedSealed.byteLength, 80);
      assert.ok(relayedSealed.equals(Buffer.from(sealed)));

      const opened = decodeInputFrame(hostCipher.open(relayedSealed));
      assert.equal(opened.sequenceNumber, 42);
      assert.equal(opened.buttons, frame.buttons);
      assert.equal(opened.leftStickX, 24000);
      assert.equal(opened.r2Trigger, 255);
      assert.equal(opened.batteryLevel, 88);
      assert.equal(opened.charging, true);

      // Host -> Peer 40-byte encrypted rumble/control frame
      const replyPlain = new Uint8Array(12);
      const replyView = new DataView(replyPlain.buffer);
      replyView.setUint16(0, MAGIC_INPUT, true);
      replyView.setUint8(2, PROTOCOL_VERSION);
      replyView.setUint8(3, MsgType.RUMBLE_FEEDBACK);
      replyView.setUint32(4, 1, true);
      replyView.setUint8(8, 200);
      replyView.setUint8(9, 100);
      const sealedReply = hostCipher.seal(replyPlain);
      assert.equal(sealedReply.byteLength, 40);
      wsHost.sendBinary(sealedReply);

      const relayedReply = await wsPeer.waitForBinary();
      assert.ok(relayedReply.equals(Buffer.from(sealedReply)));
      const openedReply = peerCipher.open(relayedReply);
      assert.equal(openedReply[8], 200);
      assert.equal(openedReply[9], 100);

      // Drop oversized / invalid-magic / bad-version frames
      const oversized = Buffer.alloc(200);
      oversized.writeUInt16LE(MAGIC_ENVELOPE, 0);
      oversized.writeUInt8(PROTOCOL_VERSION, 2);
      wsPeer.sendBinary(oversized);

      const badMagic = Buffer.alloc(80);
      badMagic.writeUInt16LE(0xdead, 0);
      badMagic.writeUInt8(PROTOCOL_VERSION, 2);
      badMagic.writeUInt16LE(52, 6);
      wsPeer.sendBinary(badMagic);

      const badVersion = Buffer.alloc(80);
      badVersion.writeUInt16LE(MAGIC_ENVELOPE, 0);
      badVersion.writeUInt8(0x99, 2);
      badVersion.writeUInt16LE(52, 6);
      wsPeer.sendBinary(badVersion);

      await wsPeer.waitForJson((m) => m['type'] === 'error' && m['code'] === 'INVALID_BINARY_FRAME');
      // Give event loop a brief tick to process all 3 bad frames
      await new Promise((r) => setTimeout(r, 40));
      const statsAfterInvalid = ctx.instance.relayHub.getStats();
      assert.equal(statsAfterInvalid.binaryDroppedInvalid, 3);

      await Promise.all([wsHost.close(), wsPeer.close()]);
    } finally {
      await ctx.cleanup();
    }
  });

  it('enforces per-session TokenBucketRateLimiter on binary relay floods', async () => {
    const ctx = await startTestServer({
      relayMaxPacketsPerSec: 300,
      relayBurstPackets: 32,
    });
    try {
      const host = await registerUser(ctx.httpUrl, 'FloodHost', 'fhost@ps.local');
      const peer = await registerUser(ctx.httpUrl, 'FloodPeer', 'fpeer@ps.local');

      const created = await httpJson(ctx.httpUrl, '/api/v1/sessions', {
        method: 'POST',
        token: host.accessToken,
      });
      const sessionId: string = created.body.sessionId;
      const joined = await httpJson(ctx.httpUrl, '/api/v1/sessions/join', {
        method: 'POST',
        token: peer.accessToken,
        body: { code: created.body.joinCode },
      });

      const wsHost = await TestWsClient.connect(ctx.wsUrl, host.accessToken);
      const wsPeer = await TestWsClient.connect(ctx.wsUrl, peer.accessToken);
      await wsHost.waitForJson((m) => m['type'] === 'welcome');
      await wsPeer.waitForJson((m) => m['type'] === 'welcome');

      wsHost.sendJson({ type: 'join_room', sessionId, ticket: created.body.hostTicket });
      await wsHost.waitForJson((m) => m['type'] === 'room_joined');
      wsPeer.sendJson({ type: 'join_room', sessionId, ticket: joined.body.peerTicket });
      await wsPeer.waitForJson((m) => m['type'] === 'room_joined');

      // Construct valid-header 80B opaque envelope (magic 0x4550, version 1, payloadLength 52)
      const validOpaque = Buffer.alloc(80);
      validOpaque.writeUInt16LE(MAGIC_ENVELOPE, 0);
      validOpaque.writeUInt8(PROTOCOL_VERSION, 2);
      validOpaque.writeUInt8(CipherSuite.CHACHA20_POLY1305, 3);
      validOpaque.writeUInt16LE(52, 6);

      // Flood 80 frames instantaneously — burst capacity is 32, so excess must be dropped!
      for (let i = 1; i <= 80; i++) {
        validOpaque.writeUInt32LE(i, 8);
        wsPeer.sendBinary(Buffer.from(validOpaque));
      }

      await new Promise((r) => setTimeout(r, 80));
      const stats = ctx.instance.relayHub.getStats();
      assert.ok(stats.binaryDroppedRateLimit > 0, `expected rate-limit drops, got ${JSON.stringify(stats)}`);
      assert.ok(stats.binaryRelayed < 80, `expected fewer than 80 relayed frames, got ${stats.binaryRelayed}`);

      await Promise.all([wsHost.close(), wsPeer.close()]);
    } finally {
      await ctx.cleanup();
    }
  });
});

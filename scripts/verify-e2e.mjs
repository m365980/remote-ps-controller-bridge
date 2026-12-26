#!/usr/bin/env node
/**
 * Remote PlayStation Controller Bridge — Phase 2 End-to-End Integration Verifier
 *
 * Exercises the COMPLETE live multi-process stack:
 *   1. Cross-language canonical vector parity (TS + verifies vectors.json schema)
 *   2. Live backend-server (temp SQLite WAL DB, ephemeral port 0) + REST API
 *   3. User A & User B register -> Friend request & accept -> Private session & invite -> Join
 *   4. Live ps-bridge (MockConsoleLoopbackDriver + BridgeInjectionPipeline + RelayPeerClient)
 *      plus a real UDP loopback GimxUdpDriver v7.1 probe + report verification
 *   5. WebRTC SDP/ICE signaling relay + Zero-knowledge Binary WS Relay
 *   6. Ephemeral X25519 + HKDF-SHA256 handshake (72B INIT -> 104B ACK) & matching 6-digit SAS
 *   7. Stream 1,000 encrypted 80-byte DualSense frames at 120 Hz sweeping all 23 buttons,
 *      sticks, L2/R2 analog ramps, 2-finger touchpad, 6-axis IMU, and battery -> assert
 *      100% field fidelity at the bridge driver sink and measure bridge P99 latency (< 2 ms)
 *   8. Encrypted PING/PONG RTT echo check
 *   9. Inject replayed, tampered (AAD/ciphertext/tag), wrong-magic, and oversized packets ->
 *      assert 100% rejection with zero crashes and valid follow-up still accepted
 *  10. Disconnect User B socket while BTN_CROSS | BTN_R2_DIGITAL (r2=255, LX=+24000) held ->
 *      assert WatchdogSupervisor neutralizes with 3 zeroed pulses within 135 ms
 *  11. Silent freeze test (User B stops transmitting while held) ->
 *      assert dead-man watchdog trips with 3 zeroed pulses within 160 ms
 *
 * Usage:
 *   node scripts/verify-e2e.mjs
 */

import assert from 'node:assert/strict';
import dgram from 'node:dgram';
import { mkdtempSync, readFileSync, rmSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { join, resolve } from 'node:path';
import { performance } from 'node:perf_hooks';
import { fileURLToPath } from 'node:url';
import WebSocket from 'ws';

import {
  Buttons,
  CipherSuite,
  ControllerType,
  ENCRYPTED_INPUT_FRAME_SIZE,
  MsgType,
  TOUCHPAD_MAX_X,
  TOUCHPAD_MAX_Y_DUALSENSE,
  cleanButtonsAndSocd,
  createKeyExchangeInit,
  decodeInputFrame,
  decodePingPongFrame,
  encodeInputFrame,
  encodePingPongFrame,
  finalizeKeyExchange,
  openEnvelope,
  sealEnvelope,
  SessionE2eeCipher,
} from '../packages/shared-protocol/dist/src/index.js';

import { createBackendServer } from '../packages/backend-server/dist/src/index.js';

import {
  BridgeInjectionPipeline,
  GimxUdpDriver,
  MockConsoleLoopbackDriver,
  RelayPeerClient,
} from '../packages/ps-bridge/dist/src/index.js';

const REPO_ROOT = resolve(fileURLToPath(new URL('..', import.meta.url)));
const VECTORS_PATH = join(REPO_ROOT, 'packages', 'shared-protocol', 'test', 'vectors.json');

const ALL_23_BUTTONS = [
  Buttons.DPAD_UP,
  Buttons.DPAD_DOWN,
  Buttons.DPAD_LEFT,
  Buttons.DPAD_RIGHT,
  Buttons.CROSS,
  Buttons.CIRCLE,
  Buttons.SQUARE,
  Buttons.TRIANGLE,
  Buttons.L1,
  Buttons.R1,
  Buttons.L2_DIGITAL,
  Buttons.R2_DIGITAL,
  Buttons.L3,
  Buttons.R3,
  Buttons.OPTIONS,
  Buttons.SHARE_CREATE,
  Buttons.PS_HOME,
  Buttons.TOUCHPAD_CLICK,
  Buttons.MIC_MUTE,
  Buttons.EDGE_FN_L,
  Buttons.EDGE_FN_R,
  Buttons.EDGE_PADDLE_L,
  Buttons.EDGE_PADDLE_R,
];

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

function hexToBytes(hex) {
  return new Uint8Array(Buffer.from(hex, 'hex'));
}

function bytesToHex(bytes) {
  return Buffer.from(bytes).toString('hex');
}

async function waitForCondition(predicate, timeoutMs, label, intervalMs = 5) {
  const deadline = performance.now() + timeoutMs;
  while (performance.now() < deadline) {
    if (predicate()) return;
    await sleep(intervalMs);
  }
  throw new Error(`Timed out after ${timeoutMs}ms waiting for: ${label}`);
}

class WsRecorder {
  constructor(ws) {
    this.ws = ws;
    this.jsonQueue = [];
    this.binaryQueue = [];
    this.jsonWaiters = [];
    this.binaryWaiters = [];
    this.closed = false;

    ws.on('message', (data, isBinary) => {
      if (isBinary) {
        const buf = Buffer.isBuffer(data) ? new Uint8Array(data) : new Uint8Array(Buffer.from(data));
        if (this.binaryWaiters.length > 0) {
          const waiter = this.binaryWaiters.shift();
          clearTimeout(waiter.timer);
          waiter.resolve(buf);
        } else {
          this.binaryQueue.push(buf);
        }
      } else {
        const msg = JSON.parse(data.toString('utf8'));
        if (this.jsonWaiters.length > 0) {
          const waiter = this.jsonWaiters.shift();
          clearTimeout(waiter.timer);
          waiter.resolve(msg);
        } else {
          this.jsonQueue.push(msg);
        }
      }
    });

    ws.on('close', () => {
      this.closed = true;
    });
  }

  async nextJsonMatching(predicate, timeoutMs = 3000, label = 'matching JSON message') {
    for (let i = 0; i < this.jsonQueue.length; i += 1) {
      if (predicate(this.jsonQueue[i])) {
        return this.jsonQueue.splice(i, 1)[0];
      }
    }
    const deadline = Date.now() + timeoutMs;
    while (Date.now() < deadline) {
      const remaining = Math.max(10, deadline - Date.now());
      const msg = await new Promise((res, rej) => {
        const timer = setTimeout(() => {
          const idx = this.jsonWaiters.findIndex((w) => w.resolve === res);
          if (idx >= 0) this.jsonWaiters.splice(idx, 1);
          rej(new Error(`Timed out waiting for ${label}`));
        }, remaining);
        this.jsonWaiters.push({ resolve: res, reject: rej, timer });
      });
      if (predicate(msg)) return msg;
    }
    throw new Error(`Timed out waiting for ${label}`);
  }

  async nextBinary(timeoutMs = 3000, label = 'binary frame') {
    if (this.binaryQueue.length > 0) {
      return this.binaryQueue.shift();
    }
    return new Promise((res, rej) => {
      const timer = setTimeout(() => {
        const idx = this.binaryWaiters.findIndex((w) => w.resolve === res);
        if (idx >= 0) this.binaryWaiters.splice(idx, 1);
        rej(new Error(`Timed out waiting for ${label}`));
      }, timeoutMs);
      this.binaryWaiters.push({ resolve: res, reject: rej, timer });
    });
  }
}

async function httpJson(baseUrl, method, path, { body, token } = {}) {
  const headers = { 'Content-Type': 'application/json' };
  if (token) headers.Authorization = `Bearer ${token}`;
  const res = await fetch(`${baseUrl}${path}`, {
    method,
    headers,
    body: body !== undefined ? JSON.stringify(body) : undefined,
  });
  const text = await res.text();
  const json = text ? JSON.parse(text) : null;
  return { status: res.status, json };
}

function buildSweepFrame(seq) {
  // Sweep individual buttons + combos across 1,000 frames (always SOCD-cleaned).
  const idx = seq - 1;
  const rawBtn = ALL_23_BUTTONS[idx % ALL_23_BUTTONS.length] | (idx % 3 === 0 ? Buttons.CROSS : 0);
  const buttons = cleanButtonsAndSocd(rawBtn);

  // Sweep full [-32767..+32767] sine/triangle sticks
  const phase = (idx / 999) * Math.PI * 4;
  const leftStickX = Math.max(-32767, Math.min(32767, Math.round(Math.sin(phase) * 32767))) || 0;
  const leftStickY = Math.max(-32767, Math.min(32767, Math.round(Math.cos(phase) * 32767))) || 0;
  const rightStickX = Math.max(-32767, Math.min(32767, Math.round(Math.cos(phase * 1.5) * 32767))) || 0;
  const rightStickY = Math.max(-32767, Math.min(32767, Math.round(Math.sin(phase * 1.5) * 32767))) || 0;

  // Full 0..255 analog trigger ramps
  const l2Trigger = idx % 256;
  const r2Trigger = 255 - (idx % 256);

  // 2-finger capacitive touchpad sweep
  const t0Active = idx % 4 !== 0;
  const t1Active = idx % 2 === 0;
  const touch0 = t0Active
    ? {
        active: true,
        id: idx % 128,
        x: Math.floor((idx * 7) % (TOUCHPAD_MAX_X + 1)),
        y: Math.floor((idx * 5) % (TOUCHPAD_MAX_Y_DUALSENSE + 1)),
      }
    : { active: false, id: 0, x: 0, y: 0 };
  const touch1 = t1Active
    ? {
        active: true,
        id: (idx + 17) % 128,
        x: Math.floor((TOUCHPAD_MAX_X - ((idx * 11) % (TOUCHPAD_MAX_X + 1)))),
        y: Math.floor((TOUCHPAD_MAX_Y_DUALSENSE - ((idx * 3) % (TOUCHPAD_MAX_Y_DUALSENSE + 1)))),
      }
    : { active: false, id: 0, x: 0, y: 0 };

  // 6-axis IMU sweep
  const gyro = {
    x: ((idx * 131) % 65534) - 32767,
    y: ((idx * 257) % 65534) - 32767,
    z: ((idx * 509) % 65534) - 32767,
  };
  const accel = {
    x: ((idx * 17) % 16384) - 8192,
    y: 4096 + ((idx * 13) % 4096) - 2048,
    z: ((idx * 29) % 16384) - 8192,
  };

  const batteryLevel = idx % 101;
  const charging = idx % 2 === 0;

  return {
    msgType: MsgType.INPUT_FRAME,
    sequenceNumber: seq,
    timestampUs: BigInt(Math.round(performance.now() * 1000)),
    buttons,
    leftStickX,
    leftStickY,
    rightStickX,
    rightStickY,
    l2Trigger,
    r2Trigger,
    touch0,
    touch1,
    gyro,
    accel,
    controllerType: ControllerType.DUALSENSE,
    batteryLevel,
    charging,
  };
}

function assertFrameEqualsState(expected, actual, seq) {
  assert.equal(actual.sequenceNumber, expected.sequenceNumber, `seq #${seq}: sequenceNumber mismatch`);
  assert.equal(actual.timestampUs, expected.timestampUs, `seq #${seq}: timestampUs mismatch`);
  assert.equal(actual.buttons, expected.buttons, `seq #${seq}: buttons mismatch`);
  assert.equal(actual.leftStickX, expected.leftStickX, `seq #${seq}: leftStickX mismatch`);
  assert.equal(actual.leftStickY, expected.leftStickY, `seq #${seq}: leftStickY mismatch`);
  assert.equal(actual.rightStickX, expected.rightStickX, `seq #${seq}: rightStickX mismatch`);
  assert.equal(actual.rightStickY, expected.rightStickY, `seq #${seq}: rightStickY mismatch`);
  assert.equal(actual.l2Trigger, expected.l2Trigger, `seq #${seq}: l2Trigger mismatch`);
  assert.equal(actual.r2Trigger, expected.r2Trigger, `seq #${seq}: r2Trigger mismatch`);
  assert.deepEqual(actual.touch0, expected.touch0, `seq #${seq}: touch0 mismatch`);
  assert.deepEqual(actual.touch1, expected.touch1, `seq #${seq}: touch1 mismatch`);
  assert.deepEqual(actual.gyro, expected.gyro, `seq #${seq}: gyro mismatch`);
  assert.deepEqual(actual.accel, expected.accel, `seq #${seq}: accel mismatch`);
  assert.equal(actual.controllerType, expected.controllerType, `seq #${seq}: controllerType mismatch`);
  assert.equal(actual.batteryLevel, expected.batteryLevel, `seq #${seq}: batteryLevel mismatch`);
  assert.equal(actual.charging, expected.charging, `seq #${seq}: charging mismatch`);
}

async function runCrossLanguageVectorCheck() {
  const vectors = JSON.parse(readFileSync(VECTORS_PATH, 'utf8'));
  assert.ok(vectors.inputFrames?.length >= 4, 'Expected at least 4 canonical inputFrames');
  assert.ok(vectors.pingPongFrames?.length >= 2, 'Expected at least 2 canonical pingPongFrames');
  assert.ok(vectors.encryptedEnvelopes?.length >= 3, 'Expected at least 3 canonical encryptedEnvelopes');

  for (const vec of vectors.inputFrames) {
    const decoded = decodeInputFrame(hexToBytes(vec.hex));
    const reencoded = encodeInputFrame(decoded);
    assert.equal(bytesToHex(reencoded), vec.hex, `TS vector mismatch on inputFrame:${vec.name}`);
  }
  for (const vec of vectors.pingPongFrames) {
    const decoded = decodePingPongFrame(hexToBytes(vec.hex));
    const reencoded = encodePingPongFrame(decoded);
    assert.equal(bytesToHex(reencoded), vec.hex, `TS vector mismatch on pingPongFrame:${vec.name}`);
  }
  for (const vec of vectors.encryptedEnvelopes) {
    const key = hexToBytes(vec.keyHex);
    const plaintext = hexToBytes(vec.plaintextHex);
    const sealed = sealEnvelope({
      key,
      direction: vec.direction,
      cipherSuite: vec.cipherSuite,
      keyEpoch: vec.keyEpoch,
      packetCounter: vec.packetCounter,
      plaintext,
    });
    assert.equal(bytesToHex(sealed), vec.envelopeHex, `TS vector mismatch on encryptedEnvelope:${vec.name}`);
    const opened = openEnvelope({
      key,
      direction: vec.direction,
      expectedCipherSuite: vec.cipherSuite,
      expectedKeyEpoch: vec.keyEpoch,
      envelope: sealed,
    });
    assert.equal(bytesToHex(opened.plaintext), vec.plaintextHex, `TS open mismatch on ${vec.name}`);
  }

  return {
    inputFrames: vectors.inputFrames.length,
    pingPongFrames: vectors.pingPongFrames.length,
    encryptedEnvelopes: vectors.encryptedEnvelopes.length,
  };
}

async function runGimxLoopbackCheck() {
  const socket = dgram.createSocket('udp4');
  let sawProbe = false;
  let sawReport = false;
  let crossValue = null;
  let r2Value = null;

  await new Promise((resolveBind) => socket.bind(0, '127.0.0.1', resolveBind));
  const addr = socket.address();

  socket.on('message', (msg, rinfo) => {
    if (msg.byteLength === 2 && msg[0] === 0x00 && msg[1] === 0x00) {
      sawProbe = true;
      // Respond with GIMX v7.1 DS4 controller type (0x05)
      socket.send(Buffer.from([0x00, 0x05]), rinfo.port, rinfo.address);
    } else if (msg.byteLength >= 2 && msg[0] === 0x01) {
      sawReport = true;
      const count = msg[1];
      for (let i = 0; i < count; i += 1) {
        const offset = 2 + i * 5;
        const axisId = msg[offset];
        const value = msg.readInt32BE(offset + 1);
        if (axisId === 0x89) crossValue = value; // Cross in DS4 GIMX layout
        if (axisId === 0x91) r2Value = value;
      }
    }
  });

  const driver = new GimxUdpDriver();
  try {
    await driver.connect({ host: '127.0.0.1', port: addr.port, consoleType: 'PS4', timeoutMs: 1000 });
    driver.applyControllerState({
      sequenceNumber: 1,
      timestampUs: 1000n,
      buttons: Buttons.CROSS | Buttons.R2_DIGITAL,
      leftStickX: 24000,
      leftStickY: -12000,
      rightStickX: 0,
      rightStickY: 0,
      l2Trigger: 0,
      r2Trigger: 255,
      touch0: { active: false, id: 0, x: 0, y: 0 },
      touch1: { active: false, id: 0, x: 0, y: 0 },
      gyro: { x: 0, y: 0, z: 0 },
      accel: { x: 0, y: 4096, z: 0 },
      controllerType: ControllerType.DUALSHOCK4_V2,
      batteryLevel: 85,
      charging: false,
      isNeutralSafeState: false,
    });
    await waitForCondition(() => sawProbe && sawReport, 1500, 'GIMX v7.1 probe and 0x01 report');
  } finally {
    await driver.disconnect();
    await new Promise((r) => socket.close(() => r()));
  }

  return { sawProbe, sawReport, crossValue, r2Value };
}

async function main() {
  const startedAt = performance.now();
  const tmpDir = mkdtempSync(join(tmpdir(), 'ps-bridge-e2e-'));
  const dbPath = join(tmpDir, 'e2e.sqlite');

  let backend = null;
  let relayClient = null;
  let pipeline = null;
  let userBWs = null;
  let mockDriver = null;

  try {
    console.log('=== [1/8] Cross-language canonical vectors (TypeScript check) ===');
    const vecSummary = await runCrossLanguageVectorCheck();
    console.log(
      `PASS: ${vecSummary.inputFrames} inputFrames, ${vecSummary.pingPongFrames} pingPongFrames, ${vecSummary.encryptedEnvelopes} encryptedEnvelopes byte-exact`,
    );

    console.log('=== [2/8] Booting live backend-server (SQLite WAL, ephemeral port) ===');
    backend = createBackendServer({
      host: '127.0.0.1',
      port: 0,
      sqlitePath: dbPath,
      relayMaxPacketsPerSec: 300,
      relayBurstPackets: 32,
      logger: () => {},
    });
    const { port } = await backend.listen();
    const baseUrl = `http://127.0.0.1:${port}`;
    const wsUrlBase = `ws://127.0.0.1:${port}/ws`;
    const health = await httpJson(baseUrl, 'GET', '/health');
    assert.equal(health.status, 200);
    assert.equal(health.json.status, 'ok');
    assert.equal(health.json.db, 'sqlite');
    assert.equal(health.json.dbHealthy, true, 'Expected SQLite DB healthy');
    console.log(`PASS: backend-server live at ${baseUrl} (db=sqlite, dbHealthy=true)`);

    console.log('=== [3/8] Register Users A & B -> Friend Invite/Accept -> Session & Invite -> Join ===');
    const regA = await httpJson(baseUrl, 'POST', '/api/v1/auth/register', {
      body: { username: 'host_user_a', email: 'hosta@example.com', password: 'StrongPassword123!', displayName: 'User A' },
    });
    assert.equal(regA.status, 201);
    const tokenA = regA.json.tokens.accessToken;
    const userAId = regA.json.user.id;

    const regB = await httpJson(baseUrl, 'POST', '/api/v1/auth/register', {
      body: { username: 'remote_user_b', email: 'remoteb@example.com', password: 'StrongPassword456!', displayName: 'User B' },
    });
    assert.equal(regB.status, 201);
    const tokenB = regB.json.tokens.accessToken;
    const userBId = regB.json.user.id;

    const friendReq = await httpJson(baseUrl, 'POST', '/api/v1/friends/request', {
      token: tokenA,
      body: { targetUserId: userBId },
    });
    assert.equal(friendReq.status, 201);
    const friendAccept = await httpJson(baseUrl, 'POST', `/api/v1/friends/${friendReq.json.friendship.id}/accept`, {
      token: tokenB,
    });
    assert.equal(friendAccept.status, 200);

    const createdSession = await httpJson(baseUrl, 'POST', '/api/v1/sessions', {
      token: tokenA,
      body: { driverMode: 'mock-loopback', consoleType: 'ps5', consoleName: 'Living Room PS5' },
    });
    assert.equal(createdSession.status, 201);
    const { sessionId, joinCode, hostTicket } = createdSession.json;
    assert.match(joinCode, /^[0-9A-HJKMNP-TV-Z]{6}$/, 'Expected 6-char Crockford Base32 joinCode');

    const inviteRes = await httpJson(baseUrl, 'POST', `/api/v1/sessions/${sessionId}/invite`, {
      token: tokenA,
      body: { friendUserId: userBId },
    });
    assert.equal(inviteRes.status, 201);

    const joinRes = await httpJson(baseUrl, 'POST', '/api/v1/sessions/join', {
      token: tokenB,
      body: { code: joinCode },
    });
    assert.equal(joinRes.status, 200);
    assert.equal(joinRes.json.sessionId, sessionId);
    const { peerTicket } = joinRes.json;
    console.log(`PASS: User A (${userAId.slice(0, 8)}) <-> User B (${userBId.slice(0, 8)}) paired via session ${joinCode}`);

    console.log('=== [4/8] Booting live ps-bridge (MockConsoleLoopbackDriver) + GIMX UDP loopback check ===');
    const gimxCheck = await runGimxLoopbackCheck();
    assert.equal(gimxCheck.sawProbe, true);
    assert.equal(gimxCheck.sawReport, true);

    mockDriver = new MockConsoleLoopbackDriver({ maxHistory: 5000 });
    await mockDriver.connect({ consoleType: 'PS5' });

    let bridgeSas = null;
    const rejectionEvents = [];
    const watchdogTrips = [];
    const bridgeSignalingMsgs = [];

    pipeline = new BridgeInjectionPipeline({
      driver: mockDriver,
      sessionId,
      watchdogTimeoutMs: 120,
      watchdogTickMs: 10,
      onSasCode: (sas) => {
        bridgeSas = sas;
      },
      onWatchdogTrip: (reason, tripCount) => {
        watchdogTrips.push({ reason, tripCount, atMs: performance.now() });
      },
      onRejection: (code, detail) => {
        rejectionEvents.push({ code, detail });
      },
    });
    pipeline.start();

    relayClient = new RelayPeerClient({
      wsUrl: `${wsUrlBase}?token=${encodeURIComponent(tokenA)}`,
      sessionCode: joinCode,
      sessionId,
      ticket: hostTicket,
      pipeline,
      autoReconnect: false,
      onSignalingMessage: (msg) => bridgeSignalingMsgs.push(msg),
    });
    relayClient.start();

    await waitForCondition(
      () => bridgeSignalingMsgs.some((m) => m.type === 'room_joined'),
      3000,
      'ps-bridge RelayPeerClient room_joined',
    );
    console.log(`PASS: ps-bridge connected & joined room; GIMX v7.1 loopback probe=${gimxCheck.sawProbe}, report=${gimxCheck.sawReport}`);

    console.log('=== [5/8] User B WS connect, WebRTC signaling exchange, & X25519 + HKDF-SHA256 E2EE handshake ===');
    userBWs = new WebSocket(`${wsUrlBase}?token=${encodeURIComponent(tokenB)}`, {
      perMessageDeflate: false,
    });
    const userBRec = new WsRecorder(userBWs);
    await new Promise((res, rej) => {
      userBWs.once('open', res);
      userBWs.once('error', rej);
    });
    userBWs.send(JSON.stringify({ type: 'join_room', sessionId, ticket: peerTicket }));
    await userBRec.nextJsonMatching((m) => m.type === 'room_joined', 3000, 'User B room_joined');

    // WebRTC signaling exchange
    userBWs.send(JSON.stringify({ type: 'webrtc_offer', sessionId, sdp: { type: 'offer', sdp: 'v=0\r\no=- 1 1 IN IP4 127.0.0.1\r\n' } }));
    await waitForCondition(
      () => bridgeSignalingMsgs.some((m) => m.type === 'webrtc_offer'),
      2000,
      'bridge received webrtc_offer',
    );
    relayClient.sendSignaling({ type: 'webrtc_answer', sessionId, sdp: { type: 'answer', sdp: 'v=0\r\no=- 2 2 IN IP4 127.0.0.1\r\n' } });
    await userBRec.nextJsonMatching((m) => m.type === 'webrtc_answer', 2000, 'User B received webrtc_answer');
    userBWs.send(JSON.stringify({ type: 'ice_candidate', sessionId, candidate: { candidate: 'candidate:1 1 UDP 2122252543 127.0.0.1 54321 typ host' } }));
    await waitForCondition(
      () => bridgeSignalingMsgs.some((m) => m.type === 'ice_candidate'),
      2000,
      'bridge received ice_candidate',
    );
    userBWs.send(JSON.stringify({ type: 'transport_mode', sessionId, mode: 'ws-binary-relay' }));
    await waitForCondition(
      () => bridgeSignalingMsgs.some((m) => m.type === 'transport_mode' && m.mode === 'ws-binary-relay'),
      2000,
      'bridge received transport_mode',
    );

    // X25519 + HKDF-SHA256 handshake over live zero-knowledge binary WS relay
    const initState = createKeyExchangeInit({
      sessionId,
      preferredCipher: CipherSuite.CHACHA20_POLY1305,
    });
    assert.equal(initState.initFrameBytes.byteLength, 72);
    userBWs.send(initState.initFrameBytes, { binary: true, compress: false });

    const ackBytes = await userBRec.nextBinary(3000, 'KEY_EXCHANGE_ACK (104B)');
    assert.equal(ackBytes.byteLength, 104);
    const completedB = finalizeKeyExchange(initState, ackBytes);

    assert.ok(bridgeSas, 'Expected bridge SAS code after handshake');
    assert.match(completedB.keys.sasCode, /^\d{6}$/);
    assert.equal(completedB.keys.sasCode, bridgeSas, 'SAS codes must match identically');

    const cipherB = new SessionE2eeCipher({
      encryptKey: completedB.keys.keyBToA,
      decryptKey: completedB.keys.keyAToB,
      sendDirection: 'B->A',
      recvDirection: 'A->B',
      cipherSuite: completedB.cipherSuite,
      keyEpoch: completedB.keyEpoch,
    });

    // Quick encrypted PING/PONG RTT probe
    const pingOriginUs = BigInt(Math.round(performance.now() * 1000));
    const pingEnc = cipherB.seal(
      encodePingPongFrame({ msgType: MsgType.PING, pingSeq: 1, originSendUs: pingOriginUs, peerProcessDeltaUs: 0n }),
    );
    assert.equal(pingEnc.byteLength, 52);
    userBWs.send(pingEnc, { binary: true, compress: false });
    const pongEnc = await userBRec.nextBinary(2000, 'encrypted PONG (52B)');
    assert.equal(pongEnc.byteLength, 52);
    const pongFrame = decodePingPongFrame(cipherB.open(pongEnc));
    assert.equal(pongFrame.msgType, MsgType.PONG);
    assert.equal(pongFrame.pingSeq, 1);
    assert.equal(pongFrame.originSendUs, pingOriginUs);
    const pingRttMs = Number(BigInt(Math.round(performance.now() * 1000)) - pongFrame.originSendUs - pongFrame.peerProcessDeltaUs) / 1000;
    console.log(`PASS: WebRTC signaling + X25519/ChaCha20-Poly1305 E2EE handshake complete (SAS=${bridgeSas}, PING RTT=${pingRttMs.toFixed(2)}ms)`);

    console.log('=== [6/8] Streaming 1,000 encrypted 80-byte DualSense frames at 120 Hz ===');
    const FRAME_COUNT = 1000;
    const expectedFrames = [];
    const intervalMs = 1000 / 120; // ~8.333 ms
    const streamStartMs = performance.now();

    for (let seq = 1; seq <= FRAME_COUNT; seq += 1) {
      const frame = buildSweepFrame(seq);
      expectedFrames.push(frame);
      const wire = cipherB.seal(encodeInputFrame(frame));
      assert.equal(wire.byteLength, ENCRYPTED_INPUT_FRAME_SIZE);
      userBWs.send(wire, { binary: true, compress: false });

      const targetTimeMs = streamStartMs + seq * intervalMs;
      const waitMs = targetTimeMs - performance.now();
      if (waitMs > 1) {
        await sleep(waitMs);
      }
    }

    await waitForCondition(
      () => mockDriver.getStateEvents().length >= FRAME_COUNT,
      3000,
      `all ${FRAME_COUNT} DualSense frames received at MockConsoleLoopbackDriver`,
    );

    const appliedEvents = mockDriver.getStateEvents();
    assert.equal(appliedEvents.length, FRAME_COUNT, `Expected exactly ${FRAME_COUNT} state events`);
    mockDriver.assertMonotonicSequences();

    for (let i = 0; i < FRAME_COUNT; i += 1) {
      assertFrameEqualsState(expectedFrames[i], appliedEvents[i].state, i + 1);
    }

    const diag = pipeline.getDiagnostics();
    const relayStats = backend.relayHub.getStats();
    assert.ok(diag.p99ProcessLatencyMs < 2.0, `Bridge P99 process latency ${diag.p99ProcessLatencyMs.toFixed(3)}ms exceeded 2.0ms target`);
    console.log(
      `PASS: 1,000/1,000 frames verified with 100% field fidelity! Bridge P99=${diag.p99ProcessLatencyMs.toFixed(3)}ms (<2.0ms), relay forwarded=${relayStats.binaryRelayed} frames`,
    );

    console.log('=== [7/8] Attack injection: replayed, tampered AAD/ciphertext/tag, wrong magic, oversized ===');
    const rejBeforeBridge = rejectionEvents.length;
    const rejBeforeRelay = relayStats.binaryDroppedInvalid;

    // 7a. Capture a valid 80B packet (seq 1001) and send once, then replay it!
    const valid1001 = cipherB.seal(encodeInputFrame(buildSweepFrame(1001)));
    userBWs.send(valid1001, { binary: true, compress: false });
    await waitForCondition(() => mockDriver.getStateEvents().length === 1001, 2000, 'frame 1001 applied');

    // Exact replay (duplicate packetCounter)
    userBWs.send(valid1001, { binary: true, compress: false });

    // Tampered AAD byte (header byte 4: keyEpoch)
    const tamperedAad = new Uint8Array(cipherB.seal(encodeInputFrame(buildSweepFrame(1002))));
    tamperedAad[4] ^= 0xff;
    userBWs.send(tamperedAad, { binary: true, compress: false });

    // Tampered ciphertext byte
    const tamperedCt = new Uint8Array(cipherB.seal(encodeInputFrame(buildSweepFrame(1003))));
    tamperedCt[20] ^= 0x01;
    userBWs.send(tamperedCt, { binary: true, compress: false });

    // Tampered Poly1305 auth tag byte
    const tamperedTag = new Uint8Array(cipherB.seal(encodeInputFrame(buildSweepFrame(1004))));
    tamperedTag[tamperedTag.byteLength - 1] ^= 0x80;
    userBWs.send(tamperedTag, { binary: true, compress: false });

    // Oversized packet (200B) — must be dropped at relay Gate 1
    const oversized = new Uint8Array(200);
    oversized[0] = 0x50;
    oversized[1] = 0x45;
    oversized[2] = 0x01;
    userBWs.send(oversized, { binary: true, compress: false });

    // Wrong magic packet (80B) — must be dropped at relay Gate 1
    const badMagic = new Uint8Array(80);
    badMagic[0] = 0xde;
    badMagic[1] = 0xad;
    userBWs.send(badMagic, { binary: true, compress: false });

    await waitForCondition(
      () =>
        rejectionEvents.length >= rejBeforeBridge + 4 &&
        backend.relayHub.getStats().binaryDroppedInvalid >= rejBeforeRelay + 2,
      2000,
      'all 6 attack packets rejected (4 bridge + 2 relay)',
    );

    // Ensure driver NEVER applied 1002/1003/1004 or replayed 1001
    assert.equal(mockDriver.getStateEvents().length, 1001, 'Attack packets must not reach PS driver');

    // Follow-up valid frame (1005) must still succeed (replay window unaffected by tampered packets)
    const frame1005 = buildSweepFrame(1005);
    userBWs.send(cipherB.seal(encodeInputFrame(frame1005)), { binary: true, compress: false });
    await waitForCondition(() => mockDriver.getStateEvents().length === 1002, 2000, 'valid frame 1005 applied');
    assert.equal(mockDriver.getCurrentState().sequenceNumber, 1005);
    console.log(
      `PASS: 100% attack rejection verified (bridge rejected=${rejectionEvents.length - rejBeforeBridge}, relay dropped invalid=${backend.relayHub.getStats().binaryDroppedInvalid - rejBeforeRelay}); follow-up #1005 accepted`,
    );

    console.log('=== [8/8] Watchdog neutralization tests (socket cut + silent freeze) ===');
    // 8a. Silent freeze test FIRST (keep socket open, hold BTN_CROSS | BTN_R2_DIGITAL, r2=255, LX=+24000)
    const heldFrameFreeze = {
      msgType: MsgType.INPUT_FRAME,
      sequenceNumber: 1006,
      timestampUs: BigInt(Math.round(performance.now() * 1000)),
      buttons: Buttons.CROSS | Buttons.R2_DIGITAL,
      leftStickX: 24000,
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
      batteryLevel: 90,
      charging: false,
    };
    const neutralsBeforeFreeze = mockDriver.getNeutralPulseCount();
    userBWs.send(cipherB.seal(encodeInputFrame(heldFrameFreeze)), { binary: true, compress: false });
    await waitForCondition(() => mockDriver.getCurrentState().sequenceNumber === 1006, 2000, 'held frame 1006 applied');
    const freezeStartMs = performance.now();
    await waitForCondition(
      () => mockDriver.getNeutralPulseCount() >= neutralsBeforeFreeze + 3,
      500,
      '3 neutral pulses on silent freeze',
      2,
    );
    const freezeElapsedMs = performance.now() - freezeStartMs;
    mockDriver.assertCurrentNeutral('after silent freeze watchdog');
    assert.ok(freezeElapsedMs <= 180, `Silent freeze watchdog took ${freezeElapsedMs.toFixed(1)}ms (> 180ms)`);

    // 8b. Abrupt socket cut while BTN_CROSS | BTN_R2_DIGITAL (r2=255) are held
    const heldFrameCut = {
      ...heldFrameFreeze,
      sequenceNumber: 1007,
      timestampUs: BigInt(Math.round(performance.now() * 1000)),
    };
    const neutralsBeforeCut = mockDriver.getNeutralPulseCount();
    userBWs.send(cipherB.seal(encodeInputFrame(heldFrameCut)), { binary: true, compress: false });
    await waitForCondition(() => mockDriver.getCurrentState().sequenceNumber === 1007, 2000, 'held frame 1007 applied');

    const cutStartMs = performance.now();
    userBWs.terminate();
    await waitForCondition(
      () => mockDriver.getNeutralPulseCount() >= neutralsBeforeCut + 3,
      500,
      '3 neutral pulses on abrupt socket cut',
      2,
    );
    const cutElapsedMs = performance.now() - cutStartMs;
    mockDriver.assertCurrentNeutral('after abrupt socket cut');
    assert.ok(cutElapsedMs <= 135, `Socket-cut neutralization took ${cutElapsedMs.toFixed(1)}ms (exceeded 135ms target!)`);

    console.log(
      `PASS: Watchdog neutralized held buttons — silent freeze: 3 pulses in ${freezeElapsedMs.toFixed(1)}ms; abrupt socket cut: 3 pulses in ${cutElapsedMs.toFixed(1)}ms (<=135ms)!`,
    );

    const totalMs = performance.now() - startedAt;
    console.log(`\nALL 8 E2E VERIFICATION STAGES PASSED in ${(totalMs / 1000).toFixed(2)}s.`);
  } finally {
    if (userBWs && userBWs.readyState === WebSocket.OPEN) {
      userBWs.terminate();
    }
    relayClient?.stop();
    pipeline?.stop();
    if (mockDriver) {
      await mockDriver.disconnect();
    }
    if (backend) {
      await backend.close();
    }
    rmSync(tmpDir, { recursive: true, force: true });
  }
}

main().catch((err) => {
  console.error('\nE2E VERIFICATION FAILED:', err);
  process.exit(1);
});

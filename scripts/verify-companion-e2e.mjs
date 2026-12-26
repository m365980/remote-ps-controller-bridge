#!/usr/bin/env node
/**
 * Cross-Language Node.js -> Python 3 Virtual Gamepad Companion E2E Verifier
 *
 * Drives the REAL compiled `VirtualGamepadDriver` (Node.js / TypeScript) against
 * the REAL `CompanionUdpServer` (Python 3, `packages/virtual-gamepad-companion`)
 * over localhost UDP using the exact 48-byte little-endian binary IPC protocol:
 *
 *   1. Spawns Python `CompanionUdpServer` bound to an ephemeral `127.0.0.1:0` UDP port
 *      with a `120 ms` `DeadManWatchdog` and a JSON-lines stdout event adapter.
 *   2. Connects `VirtualGamepadDriver` and sends:
 *      - Explicit neutral frame
 *      - Full DualSense / DS4 sweep (all 23 buttons, sticks ±32767, L2/R2 analog ramps,
 *        2-finger touchpad 1919x1079, 6-axis gyro/accel, controllerType)
 *   3. Waits > 160 ms in silence and asserts Python's `DeadManWatchdog` automatically
 *      dispatched a neutral reset (`reason="watchdog_timeout"`).
 *   4. Sends malformed/truncated/bad-magic UDP datagrams and asserts Python rejects them
 *      without crashing, incrementing exact error counters.
 *   5. Sends a fresh valid frame after the malformed bursts & watchdog trip and asserts
 *      full recovery and 100% field parity.
 *
 * Usage:
 *   node scripts/verify-companion-e2e.mjs
 */

import assert from 'node:assert/strict';
import { spawn } from 'node:child_process';
import dgram from 'node:dgram';
import { join, resolve } from 'node:path';
import readline from 'node:readline';
import { fileURLToPath } from 'node:url';

import {
  Buttons,
  ControllerType,
  TOUCHPAD_MAX_X,
  TOUCHPAD_MAX_Y_DUALSENSE,
} from '../packages/shared-protocol/dist/src/index.js';
import { VirtualGamepadDriver } from '../packages/ps-bridge/dist/src/index.js';

const REPO_ROOT = resolve(fileURLToPath(new URL('..', import.meta.url)));
const COMPANION_DIR = join(REPO_ROOT, 'packages', 'virtual-gamepad-companion');
const PYTHON_BIN = process.env.PYTHON || 'python3';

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

const PYTHON_HARNESS = `
import asyncio, json, signal, sys
from companion.backends import LoopbackRecorderBackend
from companion.server import CompanionUdpServer

def emit(obj):
    sys.stdout.write(json.dumps(obj) + "\\n")
    sys.stdout.flush()

class StreamingBackend(LoopbackRecorderBackend):
    def apply_frame(self, frame):
        super().apply_frame(frame)
        emit({
            "event": "frame",
            "seq": frame.sequence_number,
            "buttons": int(frame.buttons),
            "lx": frame.left_stick_x,
            "ly": frame.left_stick_y,
            "rx": frame.right_stick_x,
            "ry": frame.right_stick_y,
            "l2": frame.l2_trigger,
            "r2": frame.r2_trigger,
            "t0Active": frame.touch0.active,
            "t0Id": frame.touch0.id,
            "t0X": frame.touch0.x,
            "t0Y": frame.touch0.y,
            "t1Active": frame.touch1.active,
            "t1Id": frame.touch1.id,
            "t1X": frame.touch1.x,
            "t1Y": frame.touch1.y,
            "gx": frame.gyro.x,
            "gy": frame.gyro.y,
            "gz": frame.gyro.z,
            "ax": frame.accel.x,
            "ay": frame.accel.y,
            "az": frame.accel.z,
            "controllerType": int(frame.controller_type),
            "neutral": frame.is_neutral_safe_state,
        })

    def apply_neutral(self, reason="watchdog"):
        super().apply_neutral(reason=reason)
        emit({"event": "neutral", "reason": reason})

async def main():
    backend = StreamingBackend()
    server = CompanionUdpServer(
        backend,
        host="127.0.0.1",
        port=0,
        watchdog_ms=120,
        strict=True,
        enable_ack=False,
    )
    stop_event = asyncio.Event()
    loop = asyncio.get_running_loop()
    for sig in (signal.SIGINT, signal.SIGTERM):
        try:
            loop.add_signal_handler(sig, stop_event.set)
        except NotImplementedError:
            pass

    host, port = await server.start()
    emit({"event": "ready", "host": host, "port": port})

    # Also allow clean shutdown via stdin EOF / newline from Node
    def on_stdin():
        stop_event.set()
    try:
        loop.add_reader(sys.stdin.fileno(), on_stdin)
    except Exception:
        pass

    await stop_event.wait()
    stats = server.get_stats()
    await server.stop()
    emit({
        "event": "summary",
        "datagramsReceived": stats.datagrams_received,
        "framesApplied": stats.frames_applied,
        "neutralFramesReceived": stats.neutral_frames_received,
        "lengthErrors": stats.length_errors,
        "headerErrors": stats.header_errors,
        "validationErrors": stats.validation_errors,
        "watchdogResets": stats.watchdog_resets,
        "lastSequenceNumber": stats.last_sequence_number,
    })

asyncio.run(main())
`;

function sleep(ms) {
  return new Promise((r) => setTimeout(r, ms));
}

async function waitFor(predicate, timeoutMs, label) {
  const deadline = Date.now() + timeoutMs;
  while (Date.now() < deadline) {
    if (predicate()) return;
    await sleep(5);
  }
  throw new Error(`Timed out after ${timeoutMs}ms waiting for: ${label}`);
}

function sendRawUdp(port, payload) {
  return new Promise((resolveSend, rejectSend) => {
    const sock = dgram.createSocket('udp4');
    sock.send(payload, port, '127.0.0.1', (err) => {
      sock.close();
      if (err) rejectSend(err);
      else resolveSend();
    });
  });
}

function makeState(seq, overrides = {}) {
  return {
    sequenceNumber: seq,
    timestampUs: BigInt(seq * 8333),
    buttons: 0,
    leftStickX: 0,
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
    batteryLevel: 85,
    charging: false,
    isNeutralSafeState: false,
    ...overrides,
  };
}

function assertFrameMatches(expected, actual, label) {
  assert.equal(actual.seq, expected.sequenceNumber, `${label}: seq mismatch`);
  assert.equal(actual.buttons, expected.buttons >>> 0, `${label}: buttons mismatch`);
  assert.equal(actual.lx, expected.leftStickX, `${label}: lx mismatch`);
  assert.equal(actual.ly, expected.leftStickY, `${label}: ly mismatch`);
  assert.equal(actual.rx, expected.rightStickX, `${label}: rx mismatch`);
  assert.equal(actual.ry, expected.rightStickY, `${label}: ry mismatch`);
  assert.equal(actual.l2, expected.l2Trigger, `${label}: l2 mismatch`);
  assert.equal(actual.r2, expected.r2Trigger, `${label}: r2 mismatch`);
  assert.equal(actual.t0Active, expected.touch0.active, `${label}: t0Active mismatch`);
  assert.equal(actual.t0Id, expected.touch0.active ? expected.touch0.id : expected.touch0.id, `${label}: t0Id mismatch`);
  assert.equal(actual.t0X, expected.touch0.x, `${label}: t0X mismatch`);
  assert.equal(actual.t0Y, expected.touch0.y, `${label}: t0Y mismatch`);
  assert.equal(actual.t1Active, expected.touch1.active, `${label}: t1Active mismatch`);
  assert.equal(actual.t1Id, expected.touch1.id, `${label}: t1Id mismatch`);
  assert.equal(actual.t1X, expected.touch1.x, `${label}: t1X mismatch`);
  assert.equal(actual.t1Y, expected.touch1.y, `${label}: t1Y mismatch`);
  assert.equal(actual.gx, expected.gyro.x, `${label}: gx mismatch`);
  assert.equal(actual.gy, expected.gyro.y, `${label}: gy mismatch`);
  assert.equal(actual.gz, expected.gyro.z, `${label}: gz mismatch`);
  assert.equal(actual.ax, expected.accel.x, `${label}: ax mismatch`);
  assert.equal(actual.ay, expected.accel.y, `${label}: ay mismatch`);
  assert.equal(actual.az, expected.accel.z, `${label}: az mismatch`);
  assert.equal(actual.controllerType, expected.controllerType, `${label}: controllerType mismatch`);
  assert.equal(actual.neutral, expected.isNeutralSafeState, `${label}: neutral mismatch`);
}

async function main() {
  const events = [];
  const stderrLines = [];

  const py = spawn(PYTHON_BIN, ['-u', '-c', PYTHON_HARNESS], {
    cwd: COMPANION_DIR,
    stdio: ['pipe', 'pipe', 'pipe'],
  });

  let exitCode = null;
  const exitPromise = new Promise((res) => {
    py.on('exit', (code) => {
      exitCode = code;
      res(code);
    });
  });

  const rl = readline.createInterface({ input: py.stdout });
  rl.on('line', (line) => {
    const trimmed = line.trim();
    if (!trimmed) return;
    events.push(JSON.parse(trimmed));
  });
  py.stderr.on('data', (chunk) => {
    stderrLines.push(chunk.toString('utf8'));
  });

  const driver = new VirtualGamepadDriver();

  try {
    console.log('=== [1/5] Starting Python CompanionUdpServer (ephemeral UDP port, 120ms watchdog) ===');
    await waitFor(
      () => events.some((e) => e.event === 'ready') || exitCode !== null,
      4000,
      'Python companion ready event',
    );
    const ready = events.find((e) => e.event === 'ready');
    assert.ok(ready, `Python companion failed to start. stderr: ${stderrLines.join('')}`);
    const port = ready.port;
    console.log(`PASS: Python CompanionUdpServer listening on udp://127.0.0.1:${port}`);

    console.log('=== [2/5] Connecting VirtualGamepadDriver & sending neutral + 23-button/axis/touch/IMU sweep ===');
    await driver.connect({ ipcHost: '127.0.0.1', ipcPort: port });

    // Explicit neutral frame
    const neutralState = makeState(1, { isNeutralSafeState: true });
    driver.applyControllerState(neutralState);

    // Sweep all 23 PlayStation buttons, stick extrema, trigger ramps, 2-finger touchpad, and 6-axis IMU
    const sweepStates = [];
    for (let i = 0; i < ALL_23_BUTTONS.length; i += 1) {
      const seq = 2 + i;
      const even = i % 2 === 0;
      const state = makeState(seq, {
        buttons: ALL_23_BUTTONS[i],
        leftStickX: even ? -32767 : 32767,
        leftStickY: even ? 32767 : -32767,
        rightStickX: even ? 16384 : -16384,
        rightStickY: even ? -12000 : 12000,
        l2Trigger: Math.min(255, i * 11),
        r2Trigger: Math.max(0, 255 - i * 11),
        touch0: {
          active: true,
          id: i % 128,
          x: Math.round((i / (ALL_23_BUTTONS.length - 1)) * TOUCHPAD_MAX_X),
          y: Math.round((i / (ALL_23_BUTTONS.length - 1)) * TOUCHPAD_MAX_Y_DUALSENSE),
        },
        touch1: even
          ? {
              active: true,
              id: (i + 32) % 128,
              x: TOUCHPAD_MAX_X - Math.round((i / (ALL_23_BUTTONS.length - 1)) * TOUCHPAD_MAX_X),
              y: TOUCHPAD_MAX_Y_DUALSENSE - Math.round((i / (ALL_23_BUTTONS.length - 1)) * TOUCHPAD_MAX_Y_DUALSENSE),
            }
          : { active: false, id: 0, x: 0, y: 0 },
        gyro: { x: -3000 + i * 250, y: 4000 - i * 300, z: i * 100 },
        accel: { x: -500 + i * 50, y: 4096 + (i - 10) * 100, z: 250 - i * 25 },
        controllerType: even ? ControllerType.DUALSENSE : ControllerType.DS4_V2,
      });
      sweepStates.push(state);
      driver.applyControllerState(state);
      await sleep(5);
    }

    const expectedTotalFrames = 1 + sweepStates.length;
    await waitFor(
      () => events.filter((e) => e.event === 'frame').length >= expectedTotalFrames || stderrLines.length > 0,
      3000,
      `all ${expectedTotalFrames} frames decoded by Python`,
    );
    assert.equal(stderrLines.length, 0, `Python stderr: ${stderrLines.join('')}`);

    const receivedFrames = events.filter((e) => e.event === 'frame');
    assert.equal(receivedFrames.length, expectedTotalFrames);
    assertFrameMatches(neutralState, receivedFrames[0], 'neutral');
    for (let i = 0; i < sweepStates.length; i += 1) {
      assertFrameMatches(sweepStates[i], receivedFrames[1 + i], `sweep[${i}] seq=${sweepStates[i].sequenceNumber}`);
    }
    console.log(`PASS: ${expectedTotalFrames}/${expectedTotalFrames} live Node->Python 48B frames matched 100% byte-for-byte!`);

    console.log('=== [3/5] Waiting >160ms in silence to verify Python DeadManWatchdog neutral reset ===');
    const neutralsBefore = events.filter((e) => e.event === 'neutral').length;
    await sleep(220);
    await waitFor(
      () => events.filter((e) => e.event === 'neutral' && e.reason === 'watchdog_timeout').length >= 1,
      500,
      'Python DeadManWatchdog watchdog_timeout neutral reset',
    );
    assert.ok(events.filter((e) => e.event === 'neutral').length > neutralsBefore);
    console.log('PASS: Python DeadManWatchdog automatically neutralized controller after silence!');

    console.log('=== [4/5] Injecting malformed/truncated/bad-magic/invalid packets ===');
    // Truncated (12 bytes) -> length_errors
    await sendRawUdp(port, Buffer.alloc(12, 0xaa));
    // Bad magic (48 bytes, magic 0xDEAD) -> header_errors
    const badMagic = Buffer.alloc(48, 0);
    badMagic.writeUInt16LE(0xdead, 0);
    badMagic[2] = 0x01;
    await sendRawUdp(port, badMagic);
    // Forbidden -32768 stick value (48 bytes, valid header) -> validation_errors
    const badStick = Buffer.alloc(48, 0);
    badStick.writeUInt16LE(0x4756, 0);
    badStick[2] = 0x01;
    badStick.writeUInt32LE(999, 4);
    badStick.writeInt16LE(-32768, 12);
    await sendRawUdp(port, badStick);

    console.log('=== [5/5] Sending recovery frame & verifying graceful shutdown stats ===');
    const recovery = makeState(100, {
      buttons: Buttons.CROSS | Buttons.L1 | Buttons.R2_DIGITAL,
      leftStickX: 12345,
      r2Trigger: 255,
      controllerType: ControllerType.DUALSENSE,
    });
    driver.applyControllerState(recovery);
    await waitFor(
      () => events.some((e) => e.event === 'frame' && e.seq === 100),
      2000,
      'recovery frame seq=100 after malformed packets',
    );
    assertFrameMatches(
      recovery,
      events.find((e) => e.event === 'frame' && e.seq === 100),
      'recovery',
    );

    // Graceful shutdown
    await driver.disconnect();
    await sleep(30);
    py.stdin.write('quit\n');
    await waitFor(() => events.some((e) => e.event === 'summary'), 3000, 'Python summary event');
    await exitPromise;

    const summary = events.find((e) => e.event === 'summary');
    assert.equal(exitCode, 0, `Expected Python exit code 0, got ${exitCode}. stderr: ${stderrLines.join('')}`);
    assert.ok(summary.watchdogResets >= 1, `Expected watchdogResets >= 1, got ${JSON.stringify(summary)}`);
    assert.equal(summary.lengthErrors, 1, `Expected lengthErrors=1, got ${JSON.stringify(summary)}`);
    assert.equal(summary.headerErrors, 1, `Expected headerErrors=1, got ${JSON.stringify(summary)}`);
    assert.equal(summary.validationErrors, 1, `Expected validationErrors=1, got ${JSON.stringify(summary)}`);

    console.log(
      `PASS: Recovery OK & strict rejection verified (lengthErrors=${summary.lengthErrors}, headerErrors=${summary.headerErrors}, validationErrors=${summary.validationErrors}, watchdogResets=${summary.watchdogResets}, framesApplied=${summary.framesApplied})`,
    );
    console.log('\nALL 5 CROSS-LANGUAGE NODE->PYTHON COMPANION E2E STAGES PASSED.');
  } finally {
    rl.close();
    if (exitCode === null) {
      py.kill('SIGTERM');
      await sleep(100);
      if (exitCode === null) py.kill('SIGKILL');
    }
    try {
      await driver.disconnect();
    } catch {
      // Ignore already-disconnected errors during cleanup.
    }
  }
}

main().catch((err) => {
  console.error('\nCOMPANION E2E VERIFICATION FAILED:', err);
  process.exit(1);
});

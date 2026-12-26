import { describe, it } from 'node:test';
import assert from 'node:assert/strict';
import { readFileSync } from 'node:fs';
import { fileURLToPath } from 'node:url';
import { dirname, join } from 'node:path';
import {
  ACCEL_ONE_G_RAW,
  ACTIVE_BUTTON_MASK,
  BATTERY_UNKNOWN,
  Buttons,
  ControllerType,
  INPUT_FRAME_SIZE,
  KEY_EXCHANGE_ACK_SIZE,
  KEY_EXCHANGE_INIT_SIZE,
  MAGIC_INPUT,
  MsgType,
  PING_PONG_FRAME_SIZE,
  PROTOCOL_VERSION,
  RUMBLE_FEEDBACK_FRAME_SIZE,
  SESSION_CLOSE_FRAME_SIZE,
  SessionCloseReason,
  TOUCHPAD_MAX_X,
  TOUCHPAD_MAX_Y_DS4,
  TOUCHPAD_MAX_Y_DUALSENSE,
  cleanButtonsAndSocd,
  createNeutralInputFrame,
  decodeInputFrame,
  decodeKeyExchangeAck,
  decodeKeyExchangeInit,
  decodePingPongFrame,
  decodeRumbleFeedbackFrame,
  decodeSessionCloseFrame,
  encodeInputFrame,
  encodeKeyExchangeAck,
  encodeKeyExchangeInit,
  encodePingPongFrame,
  encodeRumbleFeedbackFrame,
  encodeSessionCloseFrame,
  normalizeAndSocdClean,
  packTouchpadXY,
  unpackTouchpadXY,
  ProtocolValidationError,
  ProtocolErrorCode,
} from '../src/index.js';

const __filename = fileURLToPath(import.meta.url);
const __dirname = dirname(__filename);

function fromHex(hex: string): Uint8Array {
  return new Uint8Array(Buffer.from(hex, 'hex'));
}

function toHex(bytes: Uint8Array): string {
  return Buffer.from(bytes).toString('hex');
}

describe('ControllerInputFrame (52-byte LE codec)', () => {
  it('encodes and decodes neutral safe frame with exact header and +1G accelY', () => {
    const neutral = createNeutralInputFrame({
      sequenceNumber: 1,
      timestampUs: 123456789n,
      controllerType: ControllerType.DUALSENSE,
    });
    const encoded = encodeInputFrame(neutral);
    assert.equal(encoded.byteLength, INPUT_FRAME_SIZE);

    const view = new DataView(encoded.buffer, encoded.byteOffset, encoded.byteLength);
    assert.equal(view.getUint16(0, true), MAGIC_INPUT);
    assert.equal(encoded[0], 0x53);
    assert.equal(encoded[1], 0x50);
    assert.equal(view.getUint8(2), PROTOCOL_VERSION);
    assert.equal(view.getUint8(3), MsgType.INPUT_FRAME);
    assert.equal(view.getUint32(4, true), 1);
    assert.equal(view.getBigUint64(8, true), 123456789n);
    assert.equal(view.getInt16(46, true), ACCEL_ONE_G_RAW);
    assert.equal(view.getUint8(50), ControllerType.DUALSENSE);
    assert.equal(view.getUint8(51), BATTERY_UNKNOWN);

    const decoded = decodeInputFrame(encoded);
    assert.deepEqual(decoded, neutral);
  });

  it('roundtrips all 23 buttons, stick extrema, triggers, 2-finger touchpad, IMU, and battery', () => {
    const frame = {
      msgType: MsgType.INPUT_FRAME,
      sequenceNumber: 4294967290,
      timestampUs: 987654321012345n,
      buttons:
        (ACTIVE_BUTTON_MASK & ~(Buttons.DPAD_DOWN | Buttons.DPAD_RIGHT)),
      leftStickX: -32767,
      leftStickY: 32767,
      rightStickX: 12345,
      rightStickY: -23456,
      l2Trigger: 255,
      r2Trigger: 128,
      touch0: { active: true, id: 17, x: TOUCHPAD_MAX_X, y: TOUCHPAD_MAX_Y_DUALSENSE },
      touch1: { active: true, id: 127, x: 960, y: 540 },
      gyro: { x: -20000, y: 15000, z: -32767 },
      accel: { x: 4096, y: -4096, z: 32767 },
      controllerType: ControllerType.DUALSENSE_EDGE,
      batteryLevel: 87,
      charging: true,
    };

    const bytes = encodeInputFrame(frame);
    assert.equal(bytes.byteLength, 52);
    const decoded = decodeInputFrame(bytes);
    assert.deepEqual(decoded, frame);
  });

  it('supports pre-allocated output buffer without extra allocation', () => {
    const out = new Uint8Array(64);
    const frame = createNeutralInputFrame({ sequenceNumber: 9 });
    const slice = encodeInputFrame(frame, out);
    assert.equal(slice.buffer, out.buffer);
    assert.equal(slice.byteLength, INPUT_FRAME_SIZE);
    assert.deepEqual(decodeInputFrame(slice), frame);
  });

  it('packs and unpacks 12-bit Sony HID touchpad coordinates across all boundary values', () => {
    const buf = new Uint8Array(3);
    const cases = [
      { x: 0, y: 0 },
      { x: 1, y: 1 },
      { x: 0x0ff, y: 0x00f },
      { x: 0x100, y: 0x010 },
      { x: TOUCHPAD_MAX_X, y: TOUCHPAD_MAX_Y_DS4 },
      { x: TOUCHPAD_MAX_X, y: TOUCHPAD_MAX_Y_DUALSENSE },
      { x: 1337, y: 777 },
    ];
    for (const c of cases) {
      packTouchpadXY(c.x, c.y, buf, 0);
      assert.deepEqual(unpackTouchpadXY(buf, 0), c);
    }
  });

  it('SOCD-cleans opposite D-pad inputs, strips reserved bits, and clamps -32768', () => {
    const rawButtons =
      Buttons.DPAD_UP |
      Buttons.DPAD_DOWN |
      Buttons.DPAD_LEFT |
      Buttons.DPAD_RIGHT |
      Buttons.CROSS |
      0xff800000;
    assert.equal(cleanButtonsAndSocd(rawButtons), Buttons.CROSS);

    const dirty = createNeutralInputFrame({ sequenceNumber: 7, controllerType: ControllerType.DS4_V2 });
    dirty.buttons = rawButtons;
    dirty.leftStickX = -32768;
    dirty.leftStickY = 99999;
    dirty.rightStickX = -99999;
    dirty.rightStickY = Number.NaN;
    dirty.l2Trigger = 300;
    dirty.r2Trigger = -5;
    dirty.touch0 = { active: false, id: 5, x: 500, y: 500 };
    dirty.touch1 = { active: true, id: 200, x: 3000, y: 1000 };
    dirty.batteryLevel = 150;

    const clean = normalizeAndSocdClean(dirty);
    assert.equal(clean.buttons, Buttons.CROSS);
    assert.equal(clean.leftStickX, -32767);
    assert.equal(clean.leftStickY, 32767);
    assert.equal(clean.rightStickX, -32767);
    assert.equal(clean.rightStickY, 0);
    assert.equal(clean.l2Trigger, 255);
    assert.equal(clean.r2Trigger, 0);
    assert.deepEqual(clean.touch0, { active: false, id: 5, x: 0, y: 0 });
    assert.deepEqual(clean.touch1, {
      active: true,
      id: 200 & 0x7f,
      x: TOUCHPAD_MAX_X,
      y: TOUCHPAD_MAX_Y_DS4,
    });
    assert.equal(clean.batteryLevel, 100);
  });

  it('rejects -32768 stick values, reserved button bits, and invalid inactive touchpad coords on decode', () => {
    const base = encodeInputFrame(createNeutralInputFrame({ sequenceNumber: 1 }));

    const badStick = base.slice();
    new DataView(badStick.buffer).setInt16(20, -32768, true);
    assert.throws(
      () => decodeInputFrame(badStick),
      (err: unknown) =>
        err instanceof ProtocolValidationError &&
        err.code === ProtocolErrorCode.ERR_AXIS_OUT_OF_RANGE,
    );

    const badReserved = base.slice();
    new DataView(badReserved.buffer).setUint32(16, 0x00800000, true);
    assert.throws(
      () => decodeInputFrame(badReserved),
      (err: unknown) =>
        err instanceof ProtocolValidationError &&
        err.code === ProtocolErrorCode.ERR_RESERVED_BITS_SET,
    );

    const badInactiveTouch = base.slice();
    badInactiveTouch[31] = 1; // X=1 while active bit=0
    assert.throws(
      () => decodeInputFrame(badInactiveTouch),
      (err: unknown) =>
        err instanceof ProtocolValidationError &&
        err.code === ProtocolErrorCode.ERR_TOUCHPAD_OUT_OF_RANGE,
    );

    const badActiveTouch = base.slice();
    badActiveTouch[30] = 0x80;
    packTouchpadXY(1920, 0, badActiveTouch, 31);
    assert.throws(
      () => decodeInputFrame(badActiveTouch),
      (err: unknown) =>
        err instanceof ProtocolValidationError &&
        err.code === ProtocolErrorCode.ERR_TOUCHPAD_OUT_OF_RANGE,
    );

    const badBattery = base.slice();
    badBattery[51] = 101;
    assert.throws(
      () => decodeInputFrame(badBattery),
      (err: unknown) =>
        err instanceof ProtocolValidationError &&
        err.code === ProtocolErrorCode.ERR_INVALID_BATTERY_STATUS,
    );

    const badType = base.slice();
    badType[50] = 0x09;
    assert.throws(
      () => decodeInputFrame(badType),
      (err: unknown) =>
        err instanceof ProtocolValidationError &&
        err.code === ProtocolErrorCode.ERR_INVALID_CONTROLLER_TYPE,
    );
  });
});

describe('Control frames (PingPong, KeyExchange, Rumble, SessionClose)', () => {
  it('roundtrips 24-byte PingPongFrame', () => {
    const ping = {
      msgType: MsgType.PING,
      pingSeq: 42,
      originSendUs: 1700000000123456n,
      peerProcessDeltaUs: 321n,
    };
    const bytes = encodePingPongFrame(ping);
    assert.equal(bytes.byteLength, PING_PONG_FRAME_SIZE);
    assert.deepEqual(decodePingPongFrame(bytes), ping);
  });

  it('roundtrips 72-byte KeyExchangeInit and 104-byte KeyExchangeAck', () => {
    const init = {
      cipherCapabilities: 0x03,
      preferredCipher: 0x01 as const,
      keyEpoch: 7,
      nonceB: new Uint8Array(16).fill(0x11),
      publicKeyB: new Uint8Array(32).fill(0x22),
      sessionIdHash: new Uint8Array(16).fill(0x33),
    };
    const initBytes = encodeKeyExchangeInit(init);
    assert.equal(initBytes.byteLength, KEY_EXCHANGE_INIT_SIZE);
    assert.deepEqual(decodeKeyExchangeInit(initBytes), init);

    const ack = {
      selectedCipher: 0x02 as const,
      keyEpoch: 7,
      nonceA: new Uint8Array(16).fill(0x44),
      publicKeyA: new Uint8Array(32).fill(0x55),
      sessionIdHash: new Uint8Array(16).fill(0x33),
      transcriptMac: new Uint8Array(32).fill(0x66),
    };
    const ackBytes = encodeKeyExchangeAck(ack);
    assert.equal(ackBytes.byteLength, KEY_EXCHANGE_ACK_SIZE);
    assert.deepEqual(decodeKeyExchangeAck(ackBytes), ack);
  });

  it('roundtrips 12-byte RumbleFeedbackFrame and 8-byte SessionCloseFrame', () => {
    const rumble = {
      sequenceNumber: 12,
      lowFreqMotor: 200,
      highFreqMotor: 150,
      durationMs: 450,
    };
    const rumbleBytes = encodeRumbleFeedbackFrame(rumble);
    assert.equal(rumbleBytes.byteLength, RUMBLE_FEEDBACK_FRAME_SIZE);
    assert.deepEqual(decodeRumbleFeedbackFrame(rumbleBytes), rumble);

    const close = {
      reasonCode: SessionCloseReason.WATCHDOG_TIMEOUT,
      errorDetailCode: 0x0042,
    };
    const closeBytes = encodeSessionCloseFrame(close);
    assert.equal(closeBytes.byteLength, SESSION_CLOSE_FRAME_SIZE);
    assert.deepEqual(decodeSessionCloseFrame(closeBytes), close);
  });

  it('matches canonical test/vectors.json byte-for-byte', () => {
    const vectorsPath = join(__dirname, '..', '..', 'test', 'vectors.json');
    const vectors = JSON.parse(readFileSync(vectorsPath, 'utf8'));

    for (const vec of vectors.inputFrames) {
      const frame = {
        msgType: vec.input.msgType,
        sequenceNumber: vec.input.sequenceNumber,
        timestampUs: BigInt(vec.input.timestampUs),
        buttons: vec.input.buttons,
        leftStickX: vec.input.leftStickX,
        leftStickY: vec.input.leftStickY,
        rightStickX: vec.input.rightStickX,
        rightStickY: vec.input.rightStickY,
        l2Trigger: vec.input.l2Trigger,
        r2Trigger: vec.input.r2Trigger,
        touch0: vec.input.touch0,
        touch1: vec.input.touch1,
        gyro: vec.input.gyro,
        accel: vec.input.accel,
        controllerType: vec.input.controllerType,
        batteryLevel: vec.input.batteryLevel,
        charging: vec.input.charging,
      };
      const encoded = encodeInputFrame(frame);
      assert.equal(toHex(encoded), vec.hex, `vector ${vec.name} encode mismatch`);
      assert.deepEqual(decodeInputFrame(fromHex(vec.hex)), frame, `vector ${vec.name} decode mismatch`);
    }

    const pingVec = vectors.pingPongFrames[0];
    const pingEncoded = encodePingPongFrame({
      msgType: pingVec.input.msgType,
      pingSeq: pingVec.input.pingSeq,
      originSendUs: BigInt(pingVec.input.originSendUs),
      peerProcessDeltaUs: BigInt(pingVec.input.peerProcessDeltaUs),
    });
    assert.equal(toHex(pingEncoded), pingVec.hex);
  });
});

import 'dart:typed_data';

import 'constants.dart';
import 'models.dart';

abstract interface class IInputFrameCodec {
  Uint8List encodeInputFrame(ControllerInputFrame frame, [Uint8List? out]);
  ControllerInputFrame decodeInputFrame(Uint8List bytes);
}

int clampAxisInt16(num value) {
  if (!value.isFinite) return 0;
  final truncated = value.truncate();
  if (truncated <= kStickForbidden || truncated < kStickMin) return kStickMin;
  if (truncated > kStickMax) return kStickMax;
  return truncated;
}

int clampUint8(num value) {
  if (!value.isFinite) return 0;
  final truncated = value.truncate();
  if (truncated < 0) return 0;
  if (truncated > 255) return 255;
  return truncated;
}

int getTouchpadMaxY(int controllerType) {
  if (controllerType == ControllerType.ds4V1 ||
      controllerType == ControllerType.ds4V2) {
    return kTouchpadMaxYDs4;
  }
  return kTouchpadMaxYDualSense;
}

/// Clean opposite D-pad combinations (SOCD neutral cancellation)
/// and strip reserved button bits (23..31).
int cleanButtonsAndSocd(int rawButtons) {
  var buttons = (rawButtons & 0xffffffff) & ~kReservedButtonMask;

  final up = (buttons & PsButtons.dpadUp) != 0;
  final down = (buttons & PsButtons.dpadDown) != 0;
  if (up && down) {
    buttons &= ~(PsButtons.dpadUp | PsButtons.dpadDown);
  }

  final left = (buttons & PsButtons.dpadLeft) != 0;
  final right = (buttons & PsButtons.dpadRight) != 0;
  if (left && right) {
    buttons &= ~(PsButtons.dpadLeft | PsButtons.dpadRight);
  }

  return buttons & 0xffffffff;
}

TouchPoint _normalizeTouchPoint(TouchPoint point, int maxY) {
  final id = point.id & kTouchpadIdMask;
  if (!point.active) {
    return TouchPoint(active: false, id: id, x: 0, y: 0);
  }
  final x = point.x.clamp(0, kTouchpadMaxX);
  final y = point.y.clamp(0, maxY);
  return TouchPoint(active: true, id: id, x: x, y: y);
}

ControllerInputFrame normalizeAndSocdClean(ControllerInputFrame frame) {
  final controllerType = ControllerType.valid.contains(frame.controllerType)
      ? frame.controllerType
      : ControllerType.genericTest;
  final maxY = getTouchpadMaxY(controllerType);

  var batteryLevel = frame.batteryLevel;
  if (batteryLevel < 0) {
    batteryLevel = kBatteryUnknown;
  } else if (batteryLevel != kBatteryUnknown && batteryLevel > 100) {
    batteryLevel = 100;
  }

  return ControllerInputFrame(
    msgType: frame.msgType == MsgType.inputKeepalive
        ? MsgType.inputKeepalive
        : MsgType.inputFrame,
    sequenceNumber: frame.sequenceNumber & 0xffffffff,
    timestampUs: frame.timestampUs.toUnsigned(64),
    buttons: cleanButtonsAndSocd(frame.buttons),
    leftStickX: clampAxisInt16(frame.leftStickX),
    leftStickY: clampAxisInt16(frame.leftStickY),
    rightStickX: clampAxisInt16(frame.rightStickX),
    rightStickY: clampAxisInt16(frame.rightStickY),
    l2Trigger: clampUint8(frame.l2Trigger),
    r2Trigger: clampUint8(frame.r2Trigger),
    touch0: _normalizeTouchPoint(frame.touch0, maxY),
    touch1: _normalizeTouchPoint(frame.touch1, maxY),
    gyro: Vector3Int16(
      x: clampAxisInt16(frame.gyro.x),
      y: clampAxisInt16(frame.gyro.y),
      z: clampAxisInt16(frame.gyro.z),
    ),
    accel: Vector3Int16(
      x: clampAxisInt16(frame.accel.x),
      y: clampAxisInt16(frame.accel.y),
      z: clampAxisInt16(frame.accel.z),
    ),
    controllerType: controllerType,
    batteryLevel: batteryLevel,
    charging: frame.charging,
  );
}

/// Pack Sony HID 12-bit X / 12-bit Y touchpad coordinates into 3 bytes.
void packTouchpadXY(int x, int y, Uint8List out, int offset) {
  out[offset] = x & 0xff;
  out[offset + 1] = ((x >> 8) & 0x0f) | ((y & 0x0f) << 4);
  out[offset + 2] = (y >> 4) & 0xff;
}

({int x, int y}) unpackTouchpadXY(Uint8List bytes, int offset) {
  final b0 = bytes[offset];
  final b1 = bytes[offset + 1];
  final b2 = bytes[offset + 2];
  return (
    x: b0 | ((b1 & 0x0f) << 8),
    y: ((b1 >> 4) & 0x0f) | (b2 << 4),
  );
}

void writeUint64Le(ByteData view, int offset, BigInt value) {
  final unsigned = value.toUnsigned(64);
  final lo = (unsigned & BigInt.from(0xffffffff)).toInt();
  final hi = ((unsigned >> 32) & BigInt.from(0xffffffff)).toInt();
  view.setUint32(offset, lo, Endian.little);
  view.setUint32(offset + 4, hi, Endian.little);
}

BigInt readUint64Le(ByteData view, int offset) {
  final lo = BigInt.from(view.getUint32(offset, Endian.little));
  final hi = BigInt.from(view.getUint32(offset + 4, Endian.little));
  return (hi << 32) | lo;
}

void _assertAxisInRange(int value, String label) {
  if (value == kStickForbidden || value < kStickMin || value > kStickMax) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errAxisOutOfRange,
      'Axis $label out of range [$kStickMin, $kStickMax]',
      'got $value',
    );
  }
}

TouchPoint _validateTouchPoint(int statusId, int x, int y, String label) {
  final active = (statusId & kTouchpadActiveBit) != 0;
  final id = statusId & kTouchpadIdMask;
  if (!active) {
    if (x != 0 || y != 0) {
      throw ProtocolValidationError(
        ProtocolErrorCode.errTouchpadOutOfRange,
        'Inactive $label coordinates must be zero',
        'x=$x, y=$y',
      );
    }
    return TouchPoint(active: false, id: id, x: 0, y: 0);
  }
  if (x > kTouchpadMaxX || y > kTouchpadMaxYDualSense) {
    throw ProtocolValidationError(
      ProtocolErrorCode.errTouchpadOutOfRange,
      'Active $label coordinates out of range',
      'x=$x, y=$y',
    );
  }
  return TouchPoint(active: true, id: id, x: x, y: y);
}

/// Exact 52-byte little-endian ControllerInputFrame codec matching @ps-bridge/shared-protocol.
class InputFrameCodec implements IInputFrameCodec {
  const InputFrameCodec();

  @override
  Uint8List encodeInputFrame(ControllerInputFrame frame, [Uint8List? out]) {
    final clean = normalizeAndSocdClean(frame);
    late final Uint8List target;
    if (out != null) {
      if (out.lengthInBytes < kInputFrameSize) {
        throw ProtocolValidationError(
          ProtocolErrorCode.errInvalidSize,
          'Output buffer must be at least $kInputFrameSize bytes',
          'got ${out.lengthInBytes}',
        );
      }
      target = Uint8List.sublistView(out, 0, kInputFrameSize);
    } else {
      target = Uint8List(kInputFrameSize);
    }

    final view = ByteData.sublistView(target);
    view.setUint16(0, kMagicInput, Endian.little);
    view.setUint8(2, kProtocolVersion);
    view.setUint8(3, clean.msgType);
    view.setUint32(4, clean.sequenceNumber, Endian.little);
    writeUint64Le(view, 8, clean.timestampUs);
    view.setUint32(16, clean.buttons, Endian.little);
    view.setInt16(20, clean.leftStickX, Endian.little);
    view.setInt16(22, clean.leftStickY, Endian.little);
    view.setInt16(24, clean.rightStickX, Endian.little);
    view.setInt16(26, clean.rightStickY, Endian.little);
    view.setUint8(28, clean.l2Trigger);
    view.setUint8(29, clean.r2Trigger);

    final t0Status = (clean.touch0.active ? kTouchpadActiveBit : 0) |
        (clean.touch0.id & kTouchpadIdMask);
    view.setUint8(30, t0Status);
    packTouchpadXY(clean.touch0.x, clean.touch0.y, target, 31);

    final t1Status = (clean.touch1.active ? kTouchpadActiveBit : 0) |
        (clean.touch1.id & kTouchpadIdMask);
    view.setUint8(34, t1Status);
    packTouchpadXY(clean.touch1.x, clean.touch1.y, target, 35);

    view.setInt16(38, clean.gyro.x, Endian.little);
    view.setInt16(40, clean.gyro.y, Endian.little);
    view.setInt16(42, clean.gyro.z, Endian.little);
    view.setInt16(44, clean.accel.x, Endian.little);
    view.setInt16(46, clean.accel.y, Endian.little);
    view.setInt16(48, clean.accel.z, Endian.little);
    view.setUint8(50, clean.controllerType);

    final batteryByte = (clean.charging ? kBatteryChargingBit : 0) |
        (clean.batteryLevel & kBatteryLevelMask);
    view.setUint8(51, batteryByte);

    return target;
  }

  @override
  ControllerInputFrame decodeInputFrame(Uint8List bytes) {
    if (bytes.lengthInBytes != kInputFrameSize) {
      throw ProtocolValidationError(
        ProtocolErrorCode.errInvalidSize,
        'ControllerInputFrame must be exactly $kInputFrameSize bytes',
        'got ${bytes.lengthInBytes}',
      );
    }

    final view = ByteData.sublistView(bytes);
    final magic = view.getUint16(0, Endian.little);
    if (magic != kMagicInput) {
      throw ProtocolValidationError(
        ProtocolErrorCode.errInvalidMagic,
        'Invalid input frame magic',
        'expected 0x${kMagicInput.toRadixString(16)}, got 0x${magic.toRadixString(16)}',
      );
    }

    final version = view.getUint8(2);
    if (version != kProtocolVersion) {
      throw ProtocolValidationError(
        ProtocolErrorCode.errUnsupportedVersion,
        'Unsupported protocol version',
        'expected $kProtocolVersion, got $version',
      );
    }

    final msgType = view.getUint8(3);
    if (msgType != MsgType.inputFrame && msgType != MsgType.inputKeepalive) {
      throw ProtocolValidationError(
        ProtocolErrorCode.errUnknownMsgType,
        'Expected INPUT_FRAME (0x01) or INPUT_KEEPALIVE (0x02)',
        'got 0x${msgType.toRadixString(16)}',
      );
    }

    final sequenceNumber = view.getUint32(4, Endian.little);
    final timestampUs = readUint64Le(view, 8);
    final buttons = view.getUint32(16, Endian.little);
    if ((buttons & kReservedButtonMask) != 0) {
      throw ProtocolValidationError(
        ProtocolErrorCode.errReservedBitsSet,
        'Reserved button bits (23..31) must be zero',
        'buttons=0x${buttons.toRadixString(16)}',
      );
    }

    final leftStickX = view.getInt16(20, Endian.little);
    final leftStickY = view.getInt16(22, Endian.little);
    final rightStickX = view.getInt16(24, Endian.little);
    final rightStickY = view.getInt16(26, Endian.little);

    _assertAxisInRange(leftStickX, 'leftStickX');
    _assertAxisInRange(leftStickY, 'leftStickY');
    _assertAxisInRange(rightStickX, 'rightStickX');
    _assertAxisInRange(rightStickY, 'rightStickY');

    final l2Trigger = view.getUint8(28);
    final r2Trigger = view.getUint8(29);

    final touch0Status = view.getUint8(30);
    final t0 = unpackTouchpadXY(bytes, 31);
    final touch0 = _validateTouchPoint(touch0Status, t0.x, t0.y, 'touch0');

    final touch1Status = view.getUint8(34);
    final t1 = unpackTouchpadXY(bytes, 35);
    final touch1 = _validateTouchPoint(touch1Status, t1.x, t1.y, 'touch1');

    final gyro = Vector3Int16(
      x: view.getInt16(38, Endian.little),
      y: view.getInt16(40, Endian.little),
      z: view.getInt16(42, Endian.little),
    );
    final accel = Vector3Int16(
      x: view.getInt16(44, Endian.little),
      y: view.getInt16(46, Endian.little),
      z: view.getInt16(48, Endian.little),
    );

    final controllerType = view.getUint8(50);
    if (!ControllerType.valid.contains(controllerType)) {
      throw ProtocolValidationError(
        ProtocolErrorCode.errInvalidControllerType,
        'Unknown controller type',
        'got 0x${controllerType.toRadixString(16)}',
      );
    }

    final batteryByte = view.getUint8(51);
    final charging = (batteryByte & kBatteryChargingBit) != 0;
    final batteryLevel = batteryByte & kBatteryLevelMask;
    if (batteryLevel > 100 && batteryLevel != kBatteryUnknown) {
      throw ProtocolValidationError(
        ProtocolErrorCode.errInvalidBatteryStatus,
        'Battery level must be 0..100 or 0x7F (unknown)',
        'got $batteryLevel',
      );
    }

    return ControllerInputFrame(
      msgType: msgType,
      sequenceNumber: sequenceNumber,
      timestampUs: timestampUs,
      buttons: buttons,
      leftStickX: leftStickX,
      leftStickY: leftStickY,
      rightStickX: rightStickX,
      rightStickY: rightStickY,
      l2Trigger: l2Trigger,
      r2Trigger: r2Trigger,
      touch0: touch0,
      touch1: touch1,
      gyro: gyro,
      accel: accel,
      controllerType: controllerType,
      batteryLevel: batteryLevel,
      charging: charging,
    );
  }
}

const InputFrameCodec defaultInputFrameCodec = InputFrameCodec();

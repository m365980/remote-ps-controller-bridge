import 'dart:typed_data';

import 'constants.dart';

enum TrafficDirection {
  bToA,
  aToB,
}

enum ProtocolErrorCode {
  errInvalidSize,
  errInvalidMagic,
  errUnsupportedVersion,
  errUnknownMsgType,
  errUnsupportedCipher,
  errReservedBitsSet,
  errAxisOutOfRange,
  errTouchpadOutOfRange,
  errInvalidControllerType,
  errInvalidBatteryStatus,
  errInvalidField,
  errLengthMismatch,
  errInvalidKeyLength,
  errInvalidCounter,
  errKeyEpochMismatch,
  errCounterExhausted,
  errReplayExpired,
  errReplayDuplicate,
  errAeadAuthFailed,
  errLowOrderPublicKey,
  errSessionHashMismatch,
  errTranscriptMacInvalid,
  errRateLimited,
}

class ProtocolValidationError implements Exception {
  const ProtocolValidationError(this.code, this.message, [this.detail]);

  final ProtocolErrorCode code;
  final String message;
  final String? detail;

  @override
  String toString() => detail == null
      ? 'ProtocolValidationError(${code.name}): $message'
      : 'ProtocolValidationError(${code.name}): $message ($detail)';
}

class TouchPoint {
  const TouchPoint({
    required this.active,
    required this.id,
    required this.x,
    required this.y,
  });

  static const TouchPoint inactive = TouchPoint(active: false, id: 0, x: 0, y: 0);

  final bool active;
  final int id;
  final int x;
  final int y;

  TouchPoint copyWith({bool? active, int? id, int? x, int? y}) => TouchPoint(
    active: active ?? this.active,
    id: id ?? this.id,
    x: x ?? this.x,
    y: y ?? this.y,
  );

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is TouchPoint &&
          active == other.active &&
          id == other.id &&
          x == other.x &&
          y == other.y;

  @override
  int get hashCode => Object.hash(active, id, x, y);
}

class Vector3Int16 {
  const Vector3Int16({required this.x, required this.y, required this.z});

  static const Vector3Int16 zero = Vector3Int16(x: 0, y: 0, z: 0);
  static const Vector3Int16 flatAccel = Vector3Int16(x: 0, y: kAccelOneGRaw, z: 0);

  final int x;
  final int y;
  final int z;

  @override
  bool operator ==(Object other) =>
      identical(this, other) ||
      other is Vector3Int16 && x == other.x && y == other.y && z == other.z;

  @override
  int get hashCode => Object.hash(x, y, z);
}

class ControllerInputFrame {
  const ControllerInputFrame({
    this.msgType = MsgType.inputFrame,
    required this.sequenceNumber,
    required this.timestampUs,
    this.buttons = 0,
    this.leftStickX = 0,
    this.leftStickY = 0,
    this.rightStickX = 0,
    this.rightStickY = 0,
    this.l2Trigger = 0,
    this.r2Trigger = 0,
    this.touch0 = TouchPoint.inactive,
    this.touch1 = TouchPoint.inactive,
    this.gyro = Vector3Int16.zero,
    this.accel = Vector3Int16.flatAccel,
    this.controllerType = ControllerType.dualSense,
    this.batteryLevel = kBatteryUnknown,
    this.charging = false,
  });

  factory ControllerInputFrame.neutral({
    int msgType = MsgType.inputFrame,
    int sequenceNumber = 0,
    BigInt? timestampUs,
    int controllerType = ControllerType.dualSense,
    int batteryLevel = kBatteryUnknown,
    bool charging = false,
  }) => ControllerInputFrame(
    msgType: msgType,
    sequenceNumber: sequenceNumber,
    timestampUs: timestampUs ?? BigInt.zero,
    controllerType: controllerType,
    batteryLevel: batteryLevel,
    charging: charging,
  );

  final int msgType;
  final int sequenceNumber;
  final BigInt timestampUs;
  final int buttons;
  final int leftStickX;
  final int leftStickY;
  final int rightStickX;
  final int rightStickY;
  final int l2Trigger;
  final int r2Trigger;
  final TouchPoint touch0;
  final TouchPoint touch1;
  final Vector3Int16 gyro;
  final Vector3Int16 accel;
  final int controllerType;
  final int batteryLevel;
  final bool charging;

  bool isPressed(int mask) => (buttons & mask) != 0;

  ControllerInputFrame copyWith({
    int? msgType,
    int? sequenceNumber,
    BigInt? timestampUs,
    int? buttons,
    int? leftStickX,
    int? leftStickY,
    int? rightStickX,
    int? rightStickY,
    int? l2Trigger,
    int? r2Trigger,
    TouchPoint? touch0,
    TouchPoint? touch1,
    Vector3Int16? gyro,
    Vector3Int16? accel,
    int? controllerType,
    int? batteryLevel,
    bool? charging,
  }) => ControllerInputFrame(
    msgType: msgType ?? this.msgType,
    sequenceNumber: sequenceNumber ?? this.sequenceNumber,
    timestampUs: timestampUs ?? this.timestampUs,
    buttons: buttons ?? this.buttons,
    leftStickX: leftStickX ?? this.leftStickX,
    leftStickY: leftStickY ?? this.leftStickY,
    rightStickX: rightStickX ?? this.rightStickX,
    rightStickY: rightStickY ?? this.rightStickY,
    l2Trigger: l2Trigger ?? this.l2Trigger,
    r2Trigger: r2Trigger ?? this.r2Trigger,
    touch0: touch0 ?? this.touch0,
    touch1: touch1 ?? this.touch1,
    gyro: gyro ?? this.gyro,
    accel: accel ?? this.accel,
    controllerType: controllerType ?? this.controllerType,
    batteryLevel: batteryLevel ?? this.batteryLevel,
    charging: charging ?? this.charging,
  );
}

class PingPongFrame {
  const PingPongFrame({
    required this.msgType,
    required this.pingSeq,
    required this.originSendUs,
    required this.peerProcessDeltaUs,
  });

  final int msgType;
  final int pingSeq;
  final BigInt originSendUs;
  final BigInt peerProcessDeltaUs;
}

class KeyExchangeInitFrame {
  const KeyExchangeInitFrame({
    required this.cipherCapabilities,
    required this.preferredCipher,
    required this.keyEpoch,
    required this.nonceB,
    required this.publicKeyB,
    required this.sessionIdHash,
  });

  final int cipherCapabilities;
  final int preferredCipher;
  final int keyEpoch;
  final Uint8List nonceB;
  final Uint8List publicKeyB;
  final Uint8List sessionIdHash;
}

class KeyExchangeAckFrame {
  const KeyExchangeAckFrame({
    required this.selectedCipher,
    required this.keyEpoch,
    required this.nonceA,
    required this.publicKeyA,
    required this.sessionIdHash,
    required this.transcriptMac,
  });

  final int selectedCipher;
  final int keyEpoch;
  final Uint8List nonceA;
  final Uint8List publicKeyA;
  final Uint8List sessionIdHash;
  final Uint8List transcriptMac;
}

class RumbleFeedbackFrame {
  const RumbleFeedbackFrame({
    required this.sequenceNumber,
    required this.lowFreqMotor,
    required this.highFreqMotor,
    required this.durationMs,
  });

  final int sequenceNumber;
  final int lowFreqMotor;
  final int highFreqMotor;
  final int durationMs;
}

class SessionCloseFrame {
  const SessionCloseFrame({
    required this.reasonCode,
    this.errorDetailCode = 0,
  });

  final int reasonCode;
  final int errorDetailCode;
}

class EnvelopeHeader {
  const EnvelopeHeader({
    required this.magic,
    required this.version,
    required this.cipherSuite,
    required this.keyEpoch,
    required this.payloadLength,
    required this.packetCounter,
  });

  final int magic;
  final int version;
  final int cipherSuite;
  final int keyEpoch;
  final int payloadLength;
  final int packetCounter;
}

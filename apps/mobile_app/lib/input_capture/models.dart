import '../serialization/constants.dart';
import '../serialization/models.dart';

enum TriggerCurve {
  linear('Linear'),
  soft('Soft (Precision)'),
  aggressive('Aggressive (FPS)');

  const TriggerCurve(this.label);
  final String label;
}

class CaptureCalibrationConfig {
  const CaptureCalibrationConfig({
    this.leftStickInnerDeadzone = 0.05,
    this.leftStickOuterDeadzone = 0.02,
    this.rightStickInnerDeadzone = 0.05,
    this.rightStickOuterDeadzone = 0.02,
    this.triggerDeadzone = 0.04,
    this.triggerCurve = TriggerCurve.linear,
    this.gyroEnabled = true,
    this.gyroSensitivity = 1.0,
    this.targetRateHz = 120,
    this.triggerDigitalThreshold = 64,
  });

  final double leftStickInnerDeadzone; // 0..0.25
  final double leftStickOuterDeadzone; // 0..0.20
  final double rightStickInnerDeadzone; // 0..0.25
  final double rightStickOuterDeadzone; // 0..0.20
  final double triggerDeadzone; // 0..0.25
  final TriggerCurve triggerCurve;
  final bool gyroEnabled;
  final double gyroSensitivity; // 0.1..2.5
  final int targetRateHz; // 60 | 120 | 250
  final int triggerDigitalThreshold; // 1..255

  Duration get frameInterval => Duration(microseconds: (1000000 / targetRateHz).round());

  CaptureCalibrationConfig copyWith({
    double? leftStickInnerDeadzone,
    double? leftStickOuterDeadzone,
    double? rightStickInnerDeadzone,
    double? rightStickOuterDeadzone,
    double? triggerDeadzone,
    TriggerCurve? triggerCurve,
    bool? gyroEnabled,
    double? gyroSensitivity,
    int? targetRateHz,
    int? triggerDigitalThreshold,
  }) => CaptureCalibrationConfig(
    leftStickInnerDeadzone: leftStickInnerDeadzone ?? this.leftStickInnerDeadzone,
    leftStickOuterDeadzone: leftStickOuterDeadzone ?? this.leftStickOuterDeadzone,
    rightStickInnerDeadzone: rightStickInnerDeadzone ?? this.rightStickInnerDeadzone,
    rightStickOuterDeadzone: rightStickOuterDeadzone ?? this.rightStickOuterDeadzone,
    triggerDeadzone: triggerDeadzone ?? this.triggerDeadzone,
    triggerCurve: triggerCurve ?? this.triggerCurve,
    gyroEnabled: gyroEnabled ?? this.gyroEnabled,
    gyroSensitivity: gyroSensitivity ?? this.gyroSensitivity,
    targetRateHz: targetRateHz ?? this.targetRateHz,
    triggerDigitalThreshold: triggerDigitalThreshold ?? this.triggerDigitalThreshold,
  );
}

class RawControllerSnapshot {
  const RawControllerSnapshot({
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
    required this.timestampUs,
    this.isVirtual = false,
  });

  factory RawControllerSnapshot.neutral({
    int controllerType = ControllerType.dualSense,
    int batteryLevel = kBatteryUnknown,
    bool charging = false,
    bool isVirtual = false,
  }) => RawControllerSnapshot(
    controllerType: controllerType,
    batteryLevel: batteryLevel,
    charging: charging,
    isVirtual: isVirtual,
    timestampUs: BigInt.from(DateTime.now().microsecondsSinceEpoch),
  );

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
  final BigInt timestampUs;
  final bool isVirtual;

  ControllerInputFrame toInputFrame({
    required int sequenceNumber,
    int msgType = MsgType.inputFrame,
  }) => ControllerInputFrame(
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

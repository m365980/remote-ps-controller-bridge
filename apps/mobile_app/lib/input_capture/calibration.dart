import 'dart:math' as math;

import '../serialization/constants.dart';
import '../serialization/input_frame_codec.dart';
import '../serialization/models.dart';
import 'models.dart';

/// Apply radial inner and outer deadzone to a stick pair in [-32767, +32767].
({int x, int y}) applyRadialDeadzone(
  int rawX,
  int rawY,
  double innerDeadzone,
  double outerDeadzone,
) {
  final nx = rawX / kStickMax;
  final ny = rawY / kStickMax;
  final mag = math.sqrt(nx * nx + ny * ny);
  final inner = innerDeadzone.clamp(0.0, 0.45);
  final outerLimit = (1.0 - outerDeadzone.clamp(0.0, 0.30)).clamp(inner + 0.1, 1.0);

  if (mag <= inner) {
    return (x: 0, y: 0);
  }
  final scaled = ((mag - inner) / (outerLimit - inner)).clamp(0.0, 1.0);
  final factor = scaled / mag;
  return (
    x: clampAxisInt16((nx * factor * kStickMax).round()),
    y: clampAxisInt16((ny * factor * kStickMax).round()),
  );
}

/// Apply trigger deadzone and response curve mapping [0..255] -> [0..255].
int applyTriggerCalibration(
  int rawValue,
  double deadzone,
  TriggerCurve curve,
) {
  final norm = rawValue.clamp(0, 255) / 255.0;
  final dz = deadzone.clamp(0.0, 0.4);
  if (norm <= dz) return 0;
  var t = ((norm - dz) / (1.0 - dz)).clamp(0.0, 1.0);
  t = switch (curve) {
    TriggerCurve.linear => t,
    TriggerCurve.soft => t * t,
    TriggerCurve.aggressive => math.sqrt(t),
  };
  return clampUint8((t * 255.0).round());
}

/// Apply full calibration config, gyro enable/sensitivity, digital trigger bits,
/// and SOCD cleaning to a raw hardware snapshot.
RawControllerSnapshot calibrateSnapshot(
  RawControllerSnapshot raw,
  CaptureCalibrationConfig config,
) {
  final left = applyRadialDeadzone(
    raw.leftStickX,
    raw.leftStickY,
    config.leftStickInnerDeadzone,
    config.leftStickOuterDeadzone,
  );
  final right = applyRadialDeadzone(
    raw.rightStickX,
    raw.rightStickY,
    config.rightStickInnerDeadzone,
    config.rightStickOuterDeadzone,
  );

  final l2 = applyTriggerCalibration(
    raw.l2Trigger,
    config.triggerDeadzone,
    config.triggerCurve,
  );
  final r2 = applyTriggerCalibration(
    raw.r2Trigger,
    config.triggerDeadzone,
    config.triggerCurve,
  );

  var buttons = cleanButtonsAndSocd(raw.buttons);
  if (l2 >= config.triggerDigitalThreshold) {
    buttons |= PsButtons.l2Digital;
  } else {
    buttons &= ~PsButtons.l2Digital;
  }
  if (r2 >= config.triggerDigitalThreshold) {
    buttons |= PsButtons.r2Digital;
  } else {
    buttons &= ~PsButtons.r2Digital;
  }

  final gyro = config.gyroEnabled
      ? Vector3Int16(
          x: clampAxisInt16((raw.gyro.x * config.gyroSensitivity).round()),
          y: clampAxisInt16((raw.gyro.y * config.gyroSensitivity).round()),
          z: clampAxisInt16((raw.gyro.z * config.gyroSensitivity).round()),
        )
      : Vector3Int16.zero;

  final accel = config.gyroEnabled ? raw.accel : Vector3Int16.flatAccel;

  return RawControllerSnapshot(
    buttons: buttons,
    leftStickX: left.x,
    leftStickY: left.y,
    rightStickX: right.x,
    rightStickY: right.y,
    l2Trigger: l2,
    r2Trigger: r2,
    touch0: raw.touch0,
    touch1: raw.touch1,
    gyro: gyro,
    accel: accel,
    controllerType: raw.controllerType,
    batteryLevel: raw.batteryLevel,
    charging: raw.charging,
    timestampUs: raw.timestampUs,
    isVirtual: raw.isVirtual,
  );
}

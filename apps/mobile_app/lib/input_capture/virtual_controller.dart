import 'dart:async';
import 'dart:math' as math;

import '../serialization/constants.dart';
import '../serialization/models.dart';
import 'models.dart';

/// Interactive virtual DualSense test controller injector.
/// Enables full end-to-end exercising of all 10 screens, binary codecs,
/// telemetry charts, and E2EE streaming when no physical Bluetooth pad is paired.
class VirtualTestControllerSource {
  VirtualTestControllerSource();

  final _streamController = StreamController<RawControllerSnapshot>.broadcast();
  bool _enabled = false;
  bool _autoSweep = false;
  Timer? _sweepTimer;
  double _phase = 0.0;

  int _buttons = 0;
  int _lx = 0;
  int _ly = 0;
  int _rx = 0;
  int _ry = 0;
  int _l2 = 0;
  int _r2 = 0;
  TouchPoint _touch0 = TouchPoint.inactive;
  TouchPoint _touch1 = TouchPoint.inactive;
  Vector3Int16 _gyro = Vector3Int16.zero;
  Vector3Int16 _accel = Vector3Int16.flatAccel;
  int _batteryLevel = 84;
  bool _charging = false;

  bool get enabled => _enabled;
  bool get autoSweep => _autoSweep;
  Stream<RawControllerSnapshot> get stream => _streamController.stream;

  RawControllerSnapshot get currentSnapshot => RawControllerSnapshot(
    buttons: _buttons,
    leftStickX: _lx,
    leftStickY: _ly,
    rightStickX: _rx,
    rightStickY: _ry,
    l2Trigger: _l2,
    r2Trigger: _r2,
    touch0: _touch0,
    touch1: _touch1,
    gyro: _gyro,
    accel: _accel,
    controllerType: ControllerType.dualSense,
    batteryLevel: _batteryLevel,
    charging: _charging,
    timestampUs: BigInt.from(DateTime.now().microsecondsSinceEpoch),
    isVirtual: true,
  );

  void setEnabled(bool value) {
    _enabled = value;
    if (!value) {
      setAutoSweep(false);
      resetNeutral();
    } else {
      _emit();
    }
  }

  void setAutoSweep(bool value) {
    _autoSweep = value;
    _sweepTimer?.cancel();
    _sweepTimer = null;
    if (value && _enabled) {
      _sweepTimer = Timer.periodic(const Duration(milliseconds: 16), (_) {
        _phase += 0.08;
        _lx = (math.sin(_phase) * kStickMax * 0.85).round();
        _ly = (math.cos(_phase) * kStickMax * 0.85).round();
        _rx = (math.cos(_phase * 1.3) * kStickMax * 0.65).round();
        _ry = (math.sin(_phase * 1.3) * kStickMax * 0.65).round();
        _l2 = (((math.sin(_phase * 0.7) + 1) * 0.5) * 255).round();
        _r2 = (((math.cos(_phase * 0.7) + 1) * 0.5) * 255).round();
        _touch0 = TouchPoint(
          active: true,
          id: 1,
          x: (((math.sin(_phase) + 1) * 0.5) * kTouchpadMaxX).round(),
          y: (((math.cos(_phase * 1.2) + 1) * 0.5) * kTouchpadMaxYDualSense).round(),
        );
        _touch1 = TouchPoint(
          active: true,
          id: 2,
          x: (((math.cos(_phase) + 1) * 0.5) * kTouchpadMaxX).round(),
          y: (((math.sin(_phase * 1.2) + 1) * 0.5) * kTouchpadMaxYDualSense).round(),
        );
        _gyro = Vector3Int16(
          x: (math.sin(_phase * 1.5) * 4200).round(),
          y: (math.cos(_phase * 1.1) * 3100).round(),
          z: (math.sin(_phase * 0.9) * 1800).round(),
        );
        _accel = Vector3Int16(
          x: (math.sin(_phase) * 900).round(),
          y: kAccelOneGRaw + (math.cos(_phase * 2.0) * 350).round(),
          z: (math.cos(_phase * 0.6) * 600).round(),
        );
        final faceIndex = (_phase.abs() * 2).floor() % 4;
        _buttons = switch (faceIndex) {
          0 => PsButtons.cross,
          1 => PsButtons.circle,
          2 => PsButtons.square,
          _ => PsButtons.triangle,
        };
        _emit();
      });
    }
  }

  void setButton(int mask, bool pressed) {
    if (pressed) {
      _buttons |= mask;
    } else {
      _buttons &= ~mask;
    }
    _emit();
  }

  void toggleButton(int mask) {
    _buttons ^= mask;
    _emit();
  }

  void setLeftStick(int x, int y) {
    _lx = x.clamp(kStickMin, kStickMax);
    _ly = y.clamp(kStickMin, kStickMax);
    _emit();
  }

  void setRightStick(int x, int y) {
    _rx = x.clamp(kStickMin, kStickMax);
    _ry = y.clamp(kStickMin, kStickMax);
    _emit();
  }

  void setTriggers({int? l2, int? r2}) {
    if (l2 != null) _l2 = l2.clamp(0, 255);
    if (r2 != null) _r2 = r2.clamp(0, 255);
    _emit();
  }

  void setTouch0(TouchPoint point) {
    _touch0 = point;
    _emit();
  }

  void setTouch1(TouchPoint point) {
    _touch1 = point;
    _emit();
  }

  void setMotion({Vector3Int16? gyro, Vector3Int16? accel}) {
    if (gyro != null) _gyro = gyro;
    if (accel != null) _accel = accel;
    _emit();
  }

  void setBattery({required int level, required bool charging}) {
    _batteryLevel = level.clamp(0, 100);
    _charging = charging;
    _emit();
  }

  void resetNeutral() {
    _buttons = 0;
    _lx = 0;
    _ly = 0;
    _rx = 0;
    _ry = 0;
    _l2 = 0;
    _r2 = 0;
    _touch0 = TouchPoint.inactive;
    _touch1 = TouchPoint.inactive;
    _gyro = Vector3Int16.zero;
    _accel = Vector3Int16.flatAccel;
    _emit();
  }

  void _emit() {
    if (!_streamController.isClosed) {
      _streamController.add(currentSnapshot);
    }
  }

  void dispose() {
    _sweepTimer?.cancel();
    _streamController.close();
  }
}

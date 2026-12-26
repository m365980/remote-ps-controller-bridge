import 'dart:async';
import 'dart:collection';
import 'dart:typed_data';

import '../bluetooth_controller/controller_device_manager.dart';
import '../serialization/constants.dart';
import '../serialization/input_frame_codec.dart';
import '../serialization/models.dart';
import 'calibration.dart';
import 'models.dart';
import 'virtual_controller.dart';

abstract interface class IControllerInputCapture {
  Stream<ControllerInputFrame> captureStream({
    required CaptureCalibrationConfig config,
  });
  double get measuredPollingHz;
  RawControllerSnapshot get latestSnapshot;
  void injectOverlayButtons(int buttonMask, bool pressed);
  void triggerFallbackTouchpadSwipe({required int x, required int y});
  void dispose();
}

/// Captures native 52-byte binary EventChannel snapshots (or VirtualTestControllerSource),
/// applies deadzone/curve calibration, enforces 60/120/250 Hz pacing, and emits
/// 50 ms idle INPUT_KEEPALIVE heartbeats preventing 120 ms watchdog trips.
class ControllerInputCaptureService implements IControllerInputCapture {
  ControllerInputCaptureService({
    required this.deviceManager,
    required this.virtualSource,
    this.codec = defaultInputFrameCodec,
  }) {
    _nativeSub = deviceManager.watchRawBinaryFrames().listen(_onNativeBytes);
    _virtualSub = virtualSource.stream.listen(_onVirtualSnapshot);
  }

  final IControllerDeviceManager deviceManager;
  final VirtualTestControllerSource virtualSource;
  final IInputFrameCodec codec;

  StreamSubscription<Uint8List>? _nativeSub;
  StreamSubscription<RawControllerSnapshot>? _virtualSub;
  final _rawTimesUs = Queue<int>();

  RawControllerSnapshot _latestRaw = RawControllerSnapshot.neutral();
  int _overlayButtons = 0;
  int _sequenceNumber = 0;
  double _measuredHz = 0.0;
  bool _dirty = false;

  @override
  double get measuredPollingHz => _measuredHz;

  @override
  RawControllerSnapshot get latestSnapshot => _latestRaw;

  void _recordArrival() {
    final now = DateTime.now().microsecondsSinceEpoch;
    _rawTimesUs.addLast(now);
    while (_rawTimesUs.isNotEmpty && now - _rawTimesUs.first > 1000000) {
      _rawTimesUs.removeFirst();
    }
    _measuredHz = _rawTimesUs.length <= 1
        ? _rawTimesUs.length.toDouble()
        : (_rawTimesUs.length - 1) * 1000000.0 / (now - _rawTimesUs.first);
  }

  void _onNativeBytes(Uint8List bytes) {
    if (virtualSource.enabled) return;
    try {
      final frame = codec.decodeInputFrame(bytes);
      _latestRaw = RawControllerSnapshot(
        buttons: frame.buttons,
        leftStickX: frame.leftStickX,
        leftStickY: frame.leftStickY,
        rightStickX: frame.rightStickX,
        rightStickY: frame.rightStickY,
        l2Trigger: frame.l2Trigger,
        r2Trigger: frame.r2Trigger,
        touch0: frame.touch0,
        touch1: frame.touch1,
        gyro: frame.gyro,
        accel: frame.accel,
        controllerType: frame.controllerType,
        batteryLevel: frame.batteryLevel,
        charging: frame.charging,
        timestampUs: frame.timestampUs,
        isVirtual: false,
      );
      _dirty = true;
      _recordArrival();
    } on ProtocolValidationError {
      // Malformed native event safely dropped.
    }
  }

  void _onVirtualSnapshot(RawControllerSnapshot snapshot) {
    if (!virtualSource.enabled) return;
    _latestRaw = snapshot;
    _dirty = true;
    _recordArrival();
  }

  @override
  void injectOverlayButtons(int buttonMask, bool pressed) {
    if (pressed) {
      _overlayButtons |= buttonMask;
    } else {
      _overlayButtons &= ~buttonMask;
    }
    _dirty = true;
  }

  @override
  void triggerFallbackTouchpadSwipe({required int x, required int y}) {
    _latestRaw = RawControllerSnapshot(
      buttons: _latestRaw.buttons,
      leftStickX: _latestRaw.leftStickX,
      leftStickY: _latestRaw.leftStickY,
      rightStickX: _latestRaw.rightStickX,
      rightStickY: _latestRaw.rightStickY,
      l2Trigger: _latestRaw.l2Trigger,
      r2Trigger: _latestRaw.r2Trigger,
      touch0: TouchPoint(
        active: true,
        id: 1,
        x: x.clamp(0, kTouchpadMaxX),
        y: y.clamp(0, kTouchpadMaxYDualSense),
      ),
      touch1: _latestRaw.touch1,
      gyro: _latestRaw.gyro,
      accel: _latestRaw.accel,
      controllerType: _latestRaw.controllerType,
      batteryLevel: _latestRaw.batteryLevel,
      charging: _latestRaw.charging,
      timestampUs: BigInt.from(DateTime.now().microsecondsSinceEpoch),
      isVirtual: _latestRaw.isVirtual,
    );
    _dirty = true;
  }

  @override
  Stream<ControllerInputFrame> captureStream({
    required CaptureCalibrationConfig config,
  }) {
    late final StreamController<ControllerInputFrame> controller;
    Timer? pacingTimer;
    var lastSentMs = 0;

    void emitFrame({required bool keepalive}) {
      _sequenceNumber += 1;
      final base = virtualSource.enabled ? virtualSource.currentSnapshot : _latestRaw;
      final merged = RawControllerSnapshot(
        buttons: base.buttons | _overlayButtons,
        leftStickX: base.leftStickX,
        leftStickY: base.leftStickY,
        rightStickX: base.rightStickX,
        rightStickY: base.rightStickY,
        l2Trigger: base.l2Trigger,
        r2Trigger: base.r2Trigger,
        touch0: base.touch0,
        touch1: base.touch1,
        gyro: base.gyro,
        accel: base.accel,
        controllerType: base.controllerType,
        batteryLevel: base.batteryLevel,
        charging: base.charging,
        timestampUs: BigInt.from(DateTime.now().microsecondsSinceEpoch),
        isVirtual: base.isVirtual,
      );
      final calibrated = calibrateSnapshot(merged, config);
      controller.add(
        calibrated.toInputFrame(
          sequenceNumber: _sequenceNumber,
          msgType: keepalive ? MsgType.inputKeepalive : MsgType.inputFrame,
        ),
      );
      lastSentMs = DateTime.now().millisecondsSinceEpoch;
      _dirty = false;
    }

    controller = StreamController<ControllerInputFrame>.broadcast(
      onListen: () {
        pacingTimer = Timer.periodic(config.frameInterval, (_) {
          final nowMs = DateTime.now().millisecondsSinceEpoch;
          if (_dirty) {
            emitFrame(keepalive: false);
          } else if (nowMs - lastSentMs >= kKeepaliveIntervalMs) {
            emitFrame(keepalive: true);
          }
        });
      },
      onCancel: () {
        pacingTimer?.cancel();
        pacingTimer = null;
      },
    );

    return controller.stream;
  }

  @override
  void dispose() {
    _nativeSub?.cancel();
    _virtualSub?.cancel();
  }
}

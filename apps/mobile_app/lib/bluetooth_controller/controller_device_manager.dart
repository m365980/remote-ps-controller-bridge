import 'dart:async';

import 'package:flutter/services.dart';

import 'models.dart';

abstract interface class IControllerDeviceManager {
  Stream<List<ConnectedControllerInfo>> watchControllers();
  Stream<Uint8List> watchRawBinaryFrames();
  Future<List<ConnectedControllerInfo>> listControllers();
  Future<void> selectActiveController(String deviceId);
  Future<bool> triggerRumble({
    required int lowFreqMotor,
    required int highFreqMotor,
    required int durationMs,
  });
  Future<bool> openBluetoothSettings();
  String? get selectedDeviceId;
  void dispose();
}

/// Real native bridge wired to:
/// - `EventChannel("com.psbridge/controller/events")`
/// - `MethodChannel("com.psbridge/controller/methods")`
class NativeControllerDeviceManager implements IControllerDeviceManager {
  NativeControllerDeviceManager({
    EventChannel? eventChannel,
    MethodChannel? methodChannel,
  })  : _eventChannel =
            eventChannel ?? const EventChannel('com.psbridge/controller/events'),
        _methodChannel =
            methodChannel ?? const MethodChannel('com.psbridge/controller/methods');

  final EventChannel _eventChannel;
  final MethodChannel _methodChannel;

  final _controllersStream =
      StreamController<List<ConnectedControllerInfo>>.broadcast();
  final _binaryFramesStream = StreamController<Uint8List>.broadcast();
  StreamSubscription<dynamic>? _nativeSub;
  List<ConnectedControllerInfo> _lastControllers = const [];
  String? _selectedDeviceId;

  @override
  String? get selectedDeviceId => _selectedDeviceId;

  void _ensureListening() {
    if (_nativeSub != null) return;
    try {
      _nativeSub = _eventChannel.receiveBroadcastStream().listen(
        _handleNativeEvent,
        onError: (_) {
          // Headless/unsupported platform test runs do not crash the UI.
        },
        cancelOnError: false,
      );
    } on MissingPluginException {
      // No native plugin bound in unit/widget test runner.
    }
  }

  void _handleNativeEvent(dynamic event) {
    if (event is Uint8List) {
      _binaryFramesStream.add(event);
      return;
    }
    if (event is Map) {
      final type = event['type'] as String?;
      if (type == 'controllers' && event['devices'] is List) {
        final devices = (event['devices'] as List)
            .whereType<Map<Object?, Object?>>()
            .map(ConnectedControllerInfo.fromMap)
            .toList(growable: false);
        _updateControllers(devices);
      } else if (type == 'disconnected') {
        final id = event['deviceId'] as String?;
        if (id != null) {
          final remaining =
              _lastControllers.where((c) => c.deviceId != id).toList();
          if (_selectedDeviceId == id) {
            _selectedDeviceId = remaining.isNotEmpty ? remaining.first.deviceId : null;
          }
          _updateControllers(remaining);
        }
      }
    }
  }

  void _updateControllers(List<ConnectedControllerInfo> devices) {
    if (_selectedDeviceId == null && devices.isNotEmpty) {
      _selectedDeviceId = devices.first.deviceId;
    } else if (_selectedDeviceId != null &&
        devices.every((d) => d.deviceId != _selectedDeviceId)) {
      _selectedDeviceId = devices.isNotEmpty ? devices.first.deviceId : null;
    }
    _lastControllers = devices
        .map((d) => d.copyWith(isSelected: d.deviceId == _selectedDeviceId))
        .toList(growable: false);
    _controllersStream.add(_lastControllers);
  }

  @override
  Stream<List<ConnectedControllerInfo>> watchControllers() {
    _ensureListening();
    return _controllersStream.stream;
  }

  @override
  Stream<Uint8List> watchRawBinaryFrames() {
    _ensureListening();
    return _binaryFramesStream.stream;
  }

  @override
  Future<List<ConnectedControllerInfo>> listControllers() async {
    _ensureListening();
    try {
      final result = await _methodChannel.invokeListMethod<dynamic>('listControllers');
      final devices = (result ?? const [])
          .whereType<Map<Object?, Object?>>()
          .map(ConnectedControllerInfo.fromMap)
          .toList(growable: false);
      _updateControllers(devices);
      return _lastControllers;
    } on MissingPluginException {
      return _lastControllers;
    } on PlatformException {
      return _lastControllers;
    }
  }

  @override
  Future<void> selectActiveController(String deviceId) async {
    _selectedDeviceId = deviceId;
    _updateControllers(_lastControllers);
    try {
      await _methodChannel.invokeMethod<void>(
        'selectController',
        {'deviceId': deviceId},
      );
    } on MissingPluginException {
      // Ignored on headless test hosts.
    } on PlatformException {
      // Ignored if device just detached.
    }
  }

  @override
  Future<bool> triggerRumble({
    required int lowFreqMotor,
    required int highFreqMotor,
    required int durationMs,
  }) async {
    try {
      final ok = await _methodChannel.invokeMethod<bool>('triggerRumble', {
        'deviceId': _selectedDeviceId,
        'lowFreqMotor': lowFreqMotor.clamp(0, 255),
        'highFreqMotor': highFreqMotor.clamp(0, 255),
        'durationMs': durationMs.clamp(10, 5000),
      });
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  Future<bool> openBluetoothSettings() async {
    try {
      final ok = await _methodChannel.invokeMethod<bool>('openBluetoothSettings');
      return ok ?? false;
    } on MissingPluginException {
      return false;
    } on PlatformException {
      return false;
    }
  }

  @override
  void dispose() {
    _nativeSub?.cancel();
    _controllersStream.close();
    _binaryFramesStream.close();
  }
}

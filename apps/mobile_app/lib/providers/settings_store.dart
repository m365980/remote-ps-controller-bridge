import 'dart:convert';
import 'dart:io';

import '../input_capture/models.dart';
import '../realtime_comm/models.dart';
import '../session_management/models.dart';

class AppSettings {
  const AppSettings({
    this.backendUrl = 'http://127.0.0.1:3000',
    this.bridgeUrl = 'ws://127.0.0.1:9455',
    this.savedBridgeUrls = const ['ws://127.0.0.1:9455'],
    this.calibration = const CaptureCalibrationConfig(),
    this.transportPreference = TransportPreference.autoP2pThenRelay,
    this.preferredDriver = DriverMode.remotePlayLan,
  });

  final String backendUrl;
  final String bridgeUrl;
  final List<String> savedBridgeUrls;
  final CaptureCalibrationConfig calibration;
  final TransportPreference transportPreference;
  final DriverMode preferredDriver;

  AppSettings copyWith({
    String? backendUrl,
    String? bridgeUrl,
    List<String>? savedBridgeUrls,
    CaptureCalibrationConfig? calibration,
    TransportPreference? transportPreference,
    DriverMode? preferredDriver,
  }) => AppSettings(
    backendUrl: backendUrl ?? this.backendUrl,
    bridgeUrl: bridgeUrl ?? this.bridgeUrl,
    savedBridgeUrls: savedBridgeUrls ?? this.savedBridgeUrls,
    calibration: calibration ?? this.calibration,
    transportPreference: transportPreference ?? this.transportPreference,
    preferredDriver: preferredDriver ?? this.preferredDriver,
  );

  Map<String, dynamic> toJson() => {
    'backendUrl': backendUrl,
    'bridgeUrl': bridgeUrl,
    'savedBridgeUrls': savedBridgeUrls,
    'transportPreference': transportPreference.name,
    'preferredDriver': preferredDriver.wireName,
    'calibration': {
      'leftStickInnerDeadzone': calibration.leftStickInnerDeadzone,
      'leftStickOuterDeadzone': calibration.leftStickOuterDeadzone,
      'rightStickInnerDeadzone': calibration.rightStickInnerDeadzone,
      'rightStickOuterDeadzone': calibration.rightStickOuterDeadzone,
      'triggerDeadzone': calibration.triggerDeadzone,
      'triggerCurve': calibration.triggerCurve.name,
      'gyroEnabled': calibration.gyroEnabled,
      'gyroSensitivity': calibration.gyroSensitivity,
      'targetRateHz': calibration.targetRateHz,
      'triggerDigitalThreshold': calibration.triggerDigitalThreshold,
    },
  };

  factory AppSettings.fromJson(Map<String, dynamic> json) {
    final calJson = json['calibration'] is Map<String, dynamic>
        ? json['calibration'] as Map<String, dynamic>
        : const <String, dynamic>{};

    final curveName = calJson['triggerCurve'] as String?;
    final curve = TriggerCurve.values.firstWhere(
      (c) => c.name == curveName,
      orElse: () => TriggerCurve.linear,
    );

    final prefName = json['transportPreference'] as String?;
    final transportPreference = TransportPreference.values.firstWhere(
      (p) => p.name == prefName,
      orElse: () => TransportPreference.autoP2pThenRelay,
    );

    final rawSaved = json['savedBridgeUrls'];
    final saved = rawSaved is List
        ? rawSaved.whereType<String>().where((s) => s.trim().isNotEmpty).toList()
        : const <String>['ws://127.0.0.1:9455'];

    final rate = (calJson['targetRateHz'] as num?)?.toInt() ?? 120;
    final validRate = (rate == 60 || rate == 120 || rate == 250) ? rate : 120;

    return AppSettings(
      backendUrl: (json['backendUrl'] as String?) ?? 'http://127.0.0.1:3000',
      bridgeUrl: (json['bridgeUrl'] as String?) ?? 'ws://127.0.0.1:9455',
      savedBridgeUrls: saved.isEmpty ? const ['ws://127.0.0.1:9455'] : saved,
      transportPreference: transportPreference,
      preferredDriver: DriverMode.fromWire(json['preferredDriver'] as String?),
      calibration: CaptureCalibrationConfig(
        leftStickInnerDeadzone:
            ((calJson['leftStickInnerDeadzone'] as num?)?.toDouble() ?? 0.05)
                .clamp(0.0, 0.25),
        leftStickOuterDeadzone:
            ((calJson['leftStickOuterDeadzone'] as num?)?.toDouble() ?? 0.02)
                .clamp(0.0, 0.20),
        rightStickInnerDeadzone:
            ((calJson['rightStickInnerDeadzone'] as num?)?.toDouble() ?? 0.05)
                .clamp(0.0, 0.25),
        rightStickOuterDeadzone:
            ((calJson['rightStickOuterDeadzone'] as num?)?.toDouble() ?? 0.02)
                .clamp(0.0, 0.20),
        triggerDeadzone:
            ((calJson['triggerDeadzone'] as num?)?.toDouble() ?? 0.04)
                .clamp(0.0, 0.25),
        triggerCurve: curve,
        gyroEnabled: (calJson['gyroEnabled'] as bool?) ?? true,
        gyroSensitivity:
            ((calJson['gyroSensitivity'] as num?)?.toDouble() ?? 1.0)
                .clamp(0.1, 2.5),
        targetRateHz: validRate,
        triggerDigitalThreshold:
            ((calJson['triggerDigitalThreshold'] as num?)?.toInt() ?? 64)
                .clamp(1, 255),
      ),
    );
  }
}

abstract interface class ISettingsStore {
  Future<AppSettings?> load();
  Future<void> save(AppSettings settings);
}

class InMemorySettingsStore implements ISettingsStore {
  AppSettings? _cached;

  @override
  Future<AppSettings?> load() async => _cached;

  @override
  Future<void> save(AppSettings settings) async {
    _cached = settings;
  }
}

/// Pure `dart:io` JSON file settings store (zero CocoaPods plugin dependency).
class JsonFileSettingsStore implements ISettingsStore {
  JsonFileSettingsStore(this.file);

  final File file;

  static File defaultSettingsFile() {
    final envHome = Platform.environment['HOME'];
    final baseDir = (envHome != null && envHome.isNotEmpty)
        ? Directory('$envHome/.ps_bridge')
        : Directory('${Directory.systemTemp.path}/ps_bridge');
    return File('${baseDir.path}/settings.json');
  }

  @override
  Future<AppSettings?> load() async {
    try {
      if (!await file.exists()) return null;
      final raw = await file.readAsString();
      if (raw.trim().isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return null;
      return AppSettings.fromJson(decoded);
    } catch (_) {
      return null;
    }
  }

  @override
  Future<void> save(AppSettings settings) async {
    try {
      if (!await file.parent.exists()) {
        await file.parent.create(recursive: true);
      }
      final encoded = const JsonEncoder.withIndent('  ').convert(settings.toJson());
      await file.writeAsString(encoded, flush: true);
    } catch (_) {
      // Ignore read-only sandbox directories safely.
    }
  }
}

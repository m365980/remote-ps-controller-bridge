import 'dart:io';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ps_bridge_app/input_capture/models.dart';
import 'package:ps_bridge_app/providers/app_providers.dart';
import 'package:ps_bridge_app/realtime_comm/models.dart';
import 'package:ps_bridge_app/session_management/models.dart';

void main() {
  group('Settings persistence (JsonFileSettingsStore)', () {
    late Directory tempDir;
    late File settingsFile;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('ps_bridge_settings_');
      settingsFile = File('${tempDir.path}/settings.json');
    });

    tearDown(() async {
      if (await tempDir.exists()) {
        await tempDir.delete(recursive: true);
      }
    });

    test('saves and restores calibration, endpoints, and saved bridge profiles', () async {
      final store = JsonFileSettingsStore(settingsFile);
      final container1 = ProviderContainer(
        overrides: [settingsStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container1.dispose);

      final notifier1 = container1.read(appSettingsProvider.notifier);
      await notifier1.setBackendUrl('https://relay.example.com');
      await notifier1.setBridgeUrl('ws://192.168.1.50:9455');
      await notifier1.setTransportPreference(TransportPreference.forceRelay);
      await notifier1.setPreferredDriver(DriverMode.gimxUdp);
      await notifier1.updateCalibration(
        const CaptureCalibrationConfig(
          leftStickInnerDeadzone: 0.12,
          rightStickInnerDeadzone: 0.08,
          triggerDeadzone: 0.07,
          triggerCurve: TriggerCurve.aggressive,
          gyroEnabled: false,
          gyroSensitivity: 1.75,
          targetRateHz: 250,
        ),
      );

      expect(await settingsFile.exists(), isTrue);

      // Fresh container loads persisted settings back from disk
      final container2 = ProviderContainer(
        overrides: [settingsStoreProvider.overrideWithValue(store)],
      );
      addTearDown(container2.dispose);
      await container2.read(appSettingsProvider.notifier).loadPersisted();

      final restored = container2.read(appSettingsProvider);
      expect(restored.backendUrl, 'https://relay.example.com');
      expect(restored.bridgeUrl, 'ws://192.168.1.50:9455');
      expect(restored.savedBridgeUrls, contains('ws://192.168.1.50:9455'));
      expect(restored.savedBridgeUrls, contains('ws://127.0.0.1:9455'));
      expect(restored.transportPreference, TransportPreference.forceRelay);
      expect(restored.preferredDriver, DriverMode.gimxUdp);
      expect(restored.calibration.leftStickInnerDeadzone, closeTo(0.12, 0.001));
      expect(restored.calibration.rightStickInnerDeadzone, closeTo(0.08, 0.001));
      expect(restored.calibration.triggerDeadzone, closeTo(0.07, 0.001));
      expect(restored.calibration.triggerCurve, TriggerCurve.aggressive);
      expect(restored.calibration.gyroEnabled, isFalse);
      expect(restored.calibration.gyroSensitivity, closeTo(1.75, 0.001));
      expect(restored.calibration.targetRateHz, 250);
    });

    test('gracefully returns null on missing or corrupted settings JSON', () async {
      final store = JsonFileSettingsStore(settingsFile);
      expect(await store.load(), isNull);

      await settingsFile.writeAsString('{ not valid json !!!');
      expect(await store.load(), isNull);
    });
  });
}

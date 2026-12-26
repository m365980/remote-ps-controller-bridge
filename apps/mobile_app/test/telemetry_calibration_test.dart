import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:ps_bridge_app/diagnostics/diagnostics.dart';
import 'package:ps_bridge_app/input_capture/input_capture.dart';
import 'package:ps_bridge_app/serialization/constants.dart';
import 'package:ps_bridge_app/serialization/models.dart';

void main() {
  group('TelemetryCalculator & Collector', () {
    test('computes EWMA latency and RFC 3550 jitter', () {
      final calc = TelemetryCalculator();
      calc.recordRttMs(20.0);
      expect(calc.lastPingMs, 20.0);
      expect(calc.avgLatencyMs, 20.0);
      expect(calc.jitterMs, 0.0);

      calc.recordRttMs(28.0);
      expect(calc.avgLatencyMs, closeTo(21.0, 0.001));
      expect(calc.jitterMs, closeTo(0.5, 0.001));
    });

    test('computes 256-sequence rolling packet loss percentage', () {
      final calc = TelemetryCalculator();
      calc.recordSequence(1);
      calc.recordSequence(2);
      calc.recordSequence(4); // seq 3 dropped
      expect(calc.packetLossPct, closeTo(25.0, 0.01));

      calc.recordSequence(3); // late arrival fills gap
      expect(calc.packetLossPct, closeTo(0.0, 0.01));
    });

    test('exports valid JSON diagnostic report', () {
      final collector = TelemetryCollector(maxHistorySamples: 10);
      addTearDown(collector.dispose);

      collector.setTransportInfo(
        transportLabel: 'Encrypted WS Relay',
        icePairKind: IcePairKind.relay,
        cipherSuite: 'ChaCha20-Poly1305',
      );
      collector.recordTx(bytes: 80);
      collector.recordRx(bytes: 80, sequenceNumber: 1);
      collector.recordRttMs(18.5);
      collector.recordOutOfOrderDrop();
      collector.recordAntiReplayDrop();
      collector.recordWatchdogTrip();
      collector.sampleNow();

      final raw = collector.exportReportJson(sessionId: 'sess-1');
      final decoded = jsonDecode(raw) as Map<String, dynamic>;
      expect(decoded['sessionId'], 'sess-1');
      expect(decoded['iceCandidatePair'], 'relay');
      final summary = decoded['summary'] as Map<String, dynamic>;
      expect(summary['outOfOrderDrops'], 1);
      expect(summary['antiReplayDrops'], 1);
      expect(summary['watchdogTrips'], 1);
    });
  });

  group('Calibration', () {
    test('radial deadzone zeroes stick inside threshold', () {
      final zeroed = applyRadialDeadzone(1000, 1000, 0.08, 0.02);
      expect(zeroed.x, 0);
      expect(zeroed.y, 0);

      final deflected = applyRadialDeadzone(kStickMax, 0, 0.05, 0.0);
      expect(deflected.x, kStickMax);
    });

    test('trigger curves and gyro enable toggle work properly', () {
      expect(applyTriggerCalibration(5, 0.05, TriggerCurve.linear), 0);
      final linear = applyTriggerCalibration(128, 0.0, TriggerCurve.linear);
      final soft = applyTriggerCalibration(128, 0.0, TriggerCurve.soft);
      final aggressive = applyTriggerCalibration(128, 0.0, TriggerCurve.aggressive);
      expect(soft, lessThan(linear));
      expect(aggressive, greaterThan(linear));

      final raw = RawControllerSnapshot(
        gyro: const Vector3Int16(x: 1000, y: -500, z: 250),
        accel: const Vector3Int16(x: 10, y: 4096, z: -10),
        r2Trigger: 200,
        timestampUs: BigInt.from(1),
      );
      final disabled = calibrateSnapshot(
        raw,
        const CaptureCalibrationConfig(gyroEnabled: false),
      );
      expect(disabled.gyro, Vector3Int16.zero);
      expect(disabled.buttons & PsButtons.r2Digital, isNonZero);
    });
  });
}

import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'models.dart';
import 'telemetry_calculator.dart';

abstract interface class ITelemetryCollector {
  TelemetrySnapshot get current;
  Stream<TelemetrySnapshot> get stream;
  void recordTx({int bytes = 80});
  void recordRx({int bytes = 80, int? sequenceNumber});
  void recordRttMs(double rttMs);
  void recordOutOfOrderDrop();
  void recordAntiReplayDrop();
  void recordWatchdogTrip();
  void setTransportInfo({
    required String transportLabel,
    required IcePairKind icePairKind,
    String? cipherSuite,
  });
  void sampleNow();
  String exportReportJson({String? sessionId});
  void reset();
  void dispose();
}

/// Ring-buffer telemetry collector storing 60 seconds of history samples.
class TelemetryCollector implements ITelemetryCollector {
  TelemetryCollector({this.maxHistorySamples = 60}) {
    _ticker = Timer.periodic(const Duration(seconds: 1), (_) => sampleNow());
  }

  final int maxHistorySamples;
  final _calculator = TelemetryCalculator();
  final _history = Queue<TelemetrySample>();
  final _streamController = StreamController<TelemetrySnapshot>.broadcast();
  Timer? _ticker;

  int _txPackets = 0;
  int _rxPackets = 0;
  int _intervalTxPackets = 0;
  int _intervalRxPackets = 0;
  int _intervalBytes = 0;
  int _lastSampleMs = DateTime.now().millisecondsSinceEpoch;
  int _outOfOrderDrops = 0;
  int _antiReplayDrops = 0;
  int _watchdogTrips = 0;
  String _activeTransport = 'Disconnected';
  IcePairKind _icePairKind = IcePairKind.none;
  String _cipherSuite = 'ChaCha20-Poly1305';

  double _lastTxPps = 0.0;
  double _lastRxPps = 0.0;
  double _lastWireKbps = 0.0;

  @override
  Stream<TelemetrySnapshot> get stream => _streamController.stream;

  @override
  TelemetrySnapshot get current => TelemetrySnapshot(
    pingMs: _calculator.lastPingMs,
    avgLatencyMs: _calculator.avgLatencyMs,
    jitterMs: _calculator.jitterMs,
    packetLossPct: _calculator.packetLossPct,
    txPackets: _txPackets,
    rxPackets: _rxPackets,
    txPps: _lastTxPps,
    rxPps: _lastRxPps,
    wireKbps: _lastWireKbps,
    outOfOrderDrops: _outOfOrderDrops,
    antiReplayDrops: _antiReplayDrops,
    watchdogTrips: _watchdogTrips,
    activeTransport: _activeTransport,
    icePairKind: _icePairKind,
    cipherSuite: _cipherSuite,
    history: _history.toList(growable: false),
  );

  void _emit() {
    if (!_streamController.isClosed) {
      _streamController.add(current);
    }
  }

  @override
  void recordTx({int bytes = 80}) {
    _txPackets += 1;
    _intervalTxPackets += 1;
    _intervalBytes += bytes;
  }

  @override
  void recordRx({int bytes = 80, int? sequenceNumber}) {
    _rxPackets += 1;
    _intervalRxPackets += 1;
    _intervalBytes += bytes;
    if (sequenceNumber != null) {
      _calculator.recordSequence(sequenceNumber);
    }
  }

  @override
  void recordRttMs(double rttMs) {
    _calculator.recordRttMs(rttMs);
    _emit();
  }

  @override
  void recordOutOfOrderDrop() {
    _outOfOrderDrops += 1;
    _emit();
  }

  @override
  void recordAntiReplayDrop() {
    _antiReplayDrops += 1;
    _emit();
  }

  @override
  void recordWatchdogTrip() {
    _watchdogTrips += 1;
    _emit();
  }

  @override
  void setTransportInfo({
    required String transportLabel,
    required IcePairKind icePairKind,
    String? cipherSuite,
  }) {
    _activeTransport = transportLabel;
    _icePairKind = icePairKind;
    if (cipherSuite != null) _cipherSuite = cipherSuite;
    _emit();
  }

  @override
  void sampleNow() {
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    final elapsedSec = ((nowMs - _lastSampleMs) / 1000.0).clamp(0.1, 60.0);
    _lastSampleMs = nowMs;

    _lastTxPps = _intervalTxPackets / elapsedSec;
    _lastRxPps = _intervalRxPackets / elapsedSec;
    _lastWireKbps = (_intervalBytes * 8.0) / 1000.0 / elapsedSec;

    _intervalTxPackets = 0;
    _intervalRxPackets = 0;
    _intervalBytes = 0;

    final sample = TelemetrySample(
      timestampMs: nowMs,
      pingMs: _calculator.lastPingMs,
      avgLatencyMs: _calculator.avgLatencyMs,
      jitterMs: _calculator.jitterMs,
      packetLossPct: _calculator.packetLossPct,
      txPps: _lastTxPps,
      rxPps: _lastRxPps,
      wireKbps: _lastWireKbps,
    );
    _history.addLast(sample);
    while (_history.length > maxHistorySamples) {
      _history.removeFirst();
    }
    _emit();
  }

  @override
  String exportReportJson({String? sessionId}) =>
      const JsonEncoder.withIndent('  ')
          .convert(current.toReportJson(sessionId: sessionId));

  @override
  void reset() {
    _calculator.reset();
    _history.clear();
    _txPackets = 0;
    _rxPackets = 0;
    _intervalTxPackets = 0;
    _intervalRxPackets = 0;
    _intervalBytes = 0;
    _lastSampleMs = DateTime.now().millisecondsSinceEpoch;
    _outOfOrderDrops = 0;
    _antiReplayDrops = 0;
    _watchdogTrips = 0;
    _lastTxPps = 0.0;
    _lastRxPps = 0.0;
    _lastWireKbps = 0.0;
    _emit();
  }

  @override
  void dispose() {
    _ticker?.cancel();
    _streamController.close();
  }
}

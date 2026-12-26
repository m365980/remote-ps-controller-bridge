enum IcePairKind {
  host('host'),
  srflx('srflx'),
  relay('relay'),
  none('none');

  const IcePairKind(this.label);
  final String label;
}

class TelemetrySample {
  const TelemetrySample({
    required this.timestampMs,
    required this.pingMs,
    required this.avgLatencyMs,
    required this.jitterMs,
    required this.packetLossPct,
    required this.txPps,
    required this.rxPps,
    required this.wireKbps,
  });

  final int timestampMs;
  final double pingMs;
  final double avgLatencyMs;
  final double jitterMs;
  final double packetLossPct;
  final double txPps;
  final double rxPps;
  final double wireKbps;

  Map<String, dynamic> toJson() => {
    'timestampMs': timestampMs,
    'pingMs': double.parse(pingMs.toStringAsFixed(2)),
    'avgLatencyMs': double.parse(avgLatencyMs.toStringAsFixed(2)),
    'jitterMs': double.parse(jitterMs.toStringAsFixed(2)),
    'packetLossPct': double.parse(packetLossPct.toStringAsFixed(2)),
    'txPps': double.parse(txPps.toStringAsFixed(1)),
    'rxPps': double.parse(rxPps.toStringAsFixed(1)),
    'wireKbps': double.parse(wireKbps.toStringAsFixed(1)),
  };
}

class TelemetrySnapshot {
  const TelemetrySnapshot({
    this.pingMs = 0.0,
    this.avgLatencyMs = 0.0,
    this.jitterMs = 0.0,
    this.packetLossPct = 0.0,
    this.txPackets = 0,
    this.rxPackets = 0,
    this.txPps = 0.0,
    this.rxPps = 0.0,
    this.wireKbps = 0.0,
    this.outOfOrderDrops = 0,
    this.antiReplayDrops = 0,
    this.watchdogTrips = 0,
    this.activeTransport = 'Disconnected',
    this.icePairKind = IcePairKind.none,
    this.cipherSuite = 'ChaCha20-Poly1305',
    this.history = const [],
  });

  final double pingMs;
  final double avgLatencyMs;
  final double jitterMs;
  final double packetLossPct;
  final int txPackets;
  final int rxPackets;
  final double txPps;
  final double rxPps;
  final double wireKbps;
  final int outOfOrderDrops;
  final int antiReplayDrops;
  final int watchdogTrips;
  final String activeTransport;
  final IcePairKind icePairKind;
  final String cipherSuite;
  final List<TelemetrySample> history;

  Map<String, dynamic> toReportJson({String? sessionId}) => {
    'exportedAt': DateTime.now().toUtc().toIso8601String(),
    'sessionId': sessionId,
    'activeTransport': activeTransport,
    'iceCandidatePair': icePairKind.label,
    'cipherSuite': cipherSuite,
    'summary': {
      'pingMs': double.parse(pingMs.toStringAsFixed(2)),
      'avgLatencyMs': double.parse(avgLatencyMs.toStringAsFixed(2)),
      'jitterMs': double.parse(jitterMs.toStringAsFixed(2)),
      'packetLossPct': double.parse(packetLossPct.toStringAsFixed(2)),
      'txPackets': txPackets,
      'rxPackets': rxPackets,
      'txPps': double.parse(txPps.toStringAsFixed(1)),
      'rxPps': double.parse(rxPps.toStringAsFixed(1)),
      'wireKbps': double.parse(wireKbps.toStringAsFixed(1)),
      'outOfOrderDrops': outOfOrderDrops,
      'antiReplayDrops': antiReplayDrops,
      'watchdogTrips': watchdogTrips,
    },
    'samplesCount': history.length,
    'samples': history.map((s) => s.toJson()).toList(growable: false),
  };
}

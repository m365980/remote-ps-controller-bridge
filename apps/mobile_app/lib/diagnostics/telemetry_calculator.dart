import '../serialization/constants.dart';

/// EWMA latency, RFC 3550 jitter, and 256-sequence sliding packet loss calculator.
class TelemetryCalculator {
  TelemetryCalculator({this.alpha = kEwmaAlpha});

  final double alpha;

  bool _hasRtt = false;
  double _lastPingMs = 0.0;
  double _avgLatencyMs = 0.0;
  double _jitterMs = 0.0;
  double? _prevRttMs;

  // 256-sequence sliding bitmap
  bool _seqInitialized = false;
  int _maxSeq = 0;
  int _minSeqInWindow = 0;
  final List<bool> _seen = List<bool>.filled(kTelemetryLossWindowSize, false);

  double get lastPingMs => _lastPingMs;
  double get avgLatencyMs => _avgLatencyMs;
  double get jitterMs => _jitterMs;

  void reset() {
    _hasRtt = false;
    _lastPingMs = 0.0;
    _avgLatencyMs = 0.0;
    _jitterMs = 0.0;
    _prevRttMs = null;
    _seqInitialized = false;
    _maxSeq = 0;
    _minSeqInWindow = 0;
    _seen.fillRange(0, _seen.length, false);
  }

  /// Record an instantaneous RTT sample in milliseconds.
  void recordRttMs(double rttMs) {
    if (!rttMs.isFinite || rttMs < 0) return;
    _lastPingMs = rttMs;
    if (!_hasRtt) {
      _hasRtt = true;
      _avgLatencyMs = rttMs;
      _prevRttMs = rttMs;
      return;
    }
    _avgLatencyMs = alpha * rttMs + (1.0 - alpha) * _avgLatencyMs;
    final prev = _prevRttMs!;
    final d = (rttMs - prev).abs();
    // RFC 3550 Section 6.4.1
    _jitterMs += (d - _jitterMs) / 16.0;
    _prevRttMs = rttMs;
  }

  /// Record a received packet sequence number into the 256-seq sliding loss window.
  void recordSequence(int sequenceNumber) {
    if (sequenceNumber <= 0) return;
    if (!_seqInitialized) {
      _seqInitialized = true;
      _maxSeq = sequenceNumber;
      _minSeqInWindow = sequenceNumber;
      _seen[sequenceNumber % kTelemetryLossWindowSize] = true;
      return;
    }

    if (sequenceNumber > _maxSeq) {
      final step = sequenceNumber - _maxSeq;
      if (step >= kTelemetryLossWindowSize) {
        _seen.fillRange(0, _seen.length, false);
        _minSeqInWindow = sequenceNumber;
      } else {
        for (var s = _maxSeq + 1; s <= sequenceNumber; s++) {
          _seen[s % kTelemetryLossWindowSize] = false;
        }
        final candidateMin = sequenceNumber - kTelemetryLossWindowSize + 1;
        if (candidateMin > _minSeqInWindow) {
          _minSeqInWindow = candidateMin;
        }
      }
      _maxSeq = sequenceNumber;
      _seen[sequenceNumber % kTelemetryLossWindowSize] = true;
      return;
    }

    if (sequenceNumber >= _minSeqInWindow) {
      _seen[sequenceNumber % kTelemetryLossWindowSize] = true;
    }
  }

  double get packetLossPct {
    if (!_seqInitialized) return 0.0;
    final expected = (_maxSeq - _minSeqInWindow + 1).clamp(1, kTelemetryLossWindowSize);
    var received = 0;
    for (var s = _minSeqInWindow; s <= _maxSeq; s++) {
      if (_seen[s % kTelemetryLossWindowSize]) received++;
    }
    return ((expected - received) / expected * 100.0).clamp(0.0, 100.0);
  }
}

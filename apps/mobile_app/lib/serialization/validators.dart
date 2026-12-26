import 'constants.dart';

/// Normalize user-entered Crockford Base32 room code (uppercase, strips spaces/hyphens,
/// maps O->0 and I/L->1).
String normalizeRoomCode(String input) {
  final stripped = input.toUpperCase().replaceAll(RegExp(r'[\s\-_]'), '');
  final buf = StringBuffer();
  for (final codeUnit in stripped.codeUnits) {
    final ch = String.fromCharCode(codeUnit);
    if (ch == 'O') {
      buf.write('0');
    } else if (ch == 'I' || ch == 'L') {
      buf.write('1');
    } else {
      buf.write(ch);
    }
  }
  return buf.toString();
}

/// Strictly validate a 6-character Crockford Base32 room code.
bool isValidRoomCode(String code) {
  final normalized = normalizeRoomCode(code);
  if (normalized.length != kRoomCodeLength) return false;
  for (var i = 0; i < normalized.length; i++) {
    if (!kCrockfordAlphabet.contains(normalized[i])) return false;
  }
  return true;
}

/// Gate 5 monotonic ordering guard preventing delayed UDP packets from reverting state.
class OutOfOrderGuard {
  int _lastAppliedSequence = 0;
  bool _initialized = false;

  int get lastAppliedSequence => _lastAppliedSequence;

  void reset() {
    _initialized = false;
    _lastAppliedSequence = 0;
  }

  /// Returns true if [sequenceNumber] is strictly newer and should be applied.
  bool accept(int sequenceNumber) {
    if (!_initialized || sequenceNumber > _lastAppliedSequence) {
      _initialized = true;
      _lastAppliedSequence = sequenceNumber;
      return true;
    }
    return false;
  }
}

/// Token-bucket rate limiter matching §3.3 (300 pps sustained, 32 burst).
class TokenBucketRateLimiter {
  TokenBucketRateLimiter({
    this.tokensPerSecond = kDefaultRateLimitPps,
    this.burstCapacity = kDefaultRateLimitBurst,
  }) : _tokens = burstCapacity.toDouble();

  final int tokensPerSecond;
  final int burstCapacity;
  double _tokens;
  DateTime? _lastRefill;

  bool tryConsume({DateTime? now}) {
    final current = now ?? DateTime.now();
    if (_lastRefill != null) {
      final elapsedMs = current.difference(_lastRefill!).inMicroseconds / 1000.0;
      if (elapsedMs > 0) {
        _tokens = (_tokens + (elapsedMs / 1000.0) * tokensPerSecond)
            .clamp(0.0, burstCapacity.toDouble());
      }
    }
    _lastRefill = current;
    if (_tokens >= 1.0) {
      _tokens -= 1.0;
      return true;
    }
    return false;
  }
}

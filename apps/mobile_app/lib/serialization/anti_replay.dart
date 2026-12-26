import 'constants.dart';
import 'models.dart';

class AntiReplayCheckResult {
  const AntiReplayCheckResult.ok()
      : ok = true,
        code = null,
        reason = null;

  const AntiReplayCheckResult.rejected(this.code, this.reason) : ok = false;

  final bool ok;
  final ProtocolErrorCode? code;
  final String? reason;
}

final BigInt _windowMask64 = (BigInt.one << kAntiReplayWindowSize) - BigInt.one;

/// RFC 6479 64-packet sliding bitmap anti-replay window.
/// Strictly separates pre-crypto check (`check`) from post-AEAD commit (`commit`)
/// so unauthenticated/tampered packets can never advance the window.
class AntiReplayWindow {
  bool _initialized = false;
  int _maxAuthenticatedCounter = 0;
  BigInt _bitmap = BigInt.zero;

  int get maxCounter => _maxAuthenticatedCounter;
  bool get isInitialized => _initialized;
  BigInt get bitmapSnapshot => _bitmap;

  void reset() {
    _initialized = false;
    _maxAuthenticatedCounter = 0;
    _bitmap = BigInt.zero;
  }

  /// Non-mutating check executed BEFORE AEAD decryption (Gate 2).
  AntiReplayCheckResult check(int packetCounter) {
    if (packetCounter <= 0 || packetCounter > kMaxPacketCounter) {
      return AntiReplayCheckResult.rejected(
        ProtocolErrorCode.errReplayExpired,
        'Invalid packet counter: $packetCounter',
      );
    }
    if (!_initialized) return const AntiReplayCheckResult.ok();
    if (packetCounter > _maxAuthenticatedCounter) {
      return const AntiReplayCheckResult.ok();
    }

    final diff = _maxAuthenticatedCounter - packetCounter;
    if (diff >= kAntiReplayWindowSize) {
      return AntiReplayCheckResult.rejected(
        ProtocolErrorCode.errReplayExpired,
        'Counter $packetCounter expired behind max $_maxAuthenticatedCounter',
      );
    }
    final mask = BigInt.one << diff;
    if ((_bitmap & mask) != BigInt.zero) {
      return AntiReplayCheckResult.rejected(
        ProtocolErrorCode.errReplayDuplicate,
        'Counter $packetCounter already authenticated',
      );
    }
    return const AntiReplayCheckResult.ok();
  }

  /// Mutate the sliding bitmap ONLY AFTER AEAD authentication succeeds (Gate 3).
  void commit(int packetCounter) {
    if (packetCounter <= 0 || packetCounter > kMaxPacketCounter) return;

    if (!_initialized) {
      _initialized = true;
      _maxAuthenticatedCounter = packetCounter;
      _bitmap = BigInt.one;
      return;
    }

    if (packetCounter > _maxAuthenticatedCounter) {
      final diff = packetCounter - _maxAuthenticatedCounter;
      if (diff >= kAntiReplayWindowSize) {
        _bitmap = BigInt.one;
      } else {
        _bitmap = ((_bitmap << diff) | BigInt.one) & _windowMask64;
      }
      _maxAuthenticatedCounter = packetCounter;
      return;
    }

    final diff = _maxAuthenticatedCounter - packetCounter;
    if (diff < kAntiReplayWindowSize) {
      _bitmap |= BigInt.one << diff;
    }
  }
}

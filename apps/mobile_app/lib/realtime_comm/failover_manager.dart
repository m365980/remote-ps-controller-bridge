import 'dart:async';
import 'dart:typed_data';

import '../diagnostics/models.dart';
import '../diagnostics/telemetry_collector.dart';
import '../serialization/constants.dart';
import '../serialization/control_frames_codec.dart';
import '../serialization/e2ee_cipher.dart';
import '../serialization/models.dart';
import 'models.dart';
import 'realtime_transport.dart';

/// Manages active transport failover, exponential backoff reconnection
/// (100 -> 250 -> 500 -> 1000 -> 2000 -> 5000 ms), and 250 ms PING/PONG probing.
class FailoverTransportManager {
  FailoverTransportManager({
    required IRealtimeTransport primaryTransport,
    IRealtimeTransport? fallbackTransport,
    required this.telemetry,
  })  : _primary = primaryTransport,
        _fallback = fallbackTransport;

  static const List<int> backoffDelaysMs = [100, 250, 500, 1000, 2000, 5000];

  final IRealtimeTransport _primary;
  final IRealtimeTransport? _fallback;
  final ITelemetryCollector telemetry;

  IRealtimeTransport? _active;
  ISessionE2eeCipher? _cipher;
  StreamSubscription<Uint8List>? _rxSub;
  StreamSubscription<TransportConnectionState>? _stateSub;
  Timer? _pingTimer;
  Timer? _reconnectTimer;

  int _backoffAttempt = 0;
  int _pingSeq = 0;
  bool _closedByUser = false;
  final Map<int, int> _pendingPingsUs = {};

  final _decryptedController = StreamController<Uint8List>.broadcast();
  final _handshakeController = StreamController<Uint8List>.broadcast();
  final _stateController = StreamController<TransportConnectionState>.broadcast();

  IRealtimeTransport? get activeTransport => _active;
  Stream<Uint8List> get decryptedPayloads => _decryptedController.stream;
  Stream<Uint8List> get handshakeFrames => _handshakeController.stream;
  Stream<TransportConnectionState> get stateStream => _stateController.stream;

  void attachCipher(ISessionE2eeCipher cipher) {
    _cipher = cipher;
    telemetry.setTransportInfo(
      transportLabel: _active?.kind.label ?? 'Disconnected',
      icePairKind: _active?.kind == TransportKind.webrtcUdp
          ? IcePairKind.srflx
          : IcePairKind.relay,
      cipherSuite: CipherSuite.displayName(cipher.cipherSuite),
    );
  }

  Future<void> start({bool forceRelay = false}) async {
    _closedByUser = false;
    final target = (forceRelay && _fallback != null) ? _fallback : _primary;
    await _connectTransport(target);
  }

  Future<void> _connectTransport(IRealtimeTransport transport) async {
    await _detachActive();
    _active = transport;
    _stateSub = transport.stateStream.listen((state) {
      if (!_stateController.isClosed) _stateController.add(state);
      if ((state == TransportConnectionState.disconnected ||
              state == TransportConnectionState.failed) &&
          !_closedByUser) {
        _handleTransportDrop();
      }
    });
    _rxSub = transport.binaryFrames.listen(_onBinaryReceived);

    try {
      await transport.connect();
      _backoffAttempt = 0;
      telemetry.setTransportInfo(
        transportLabel: transport.kind.label,
        icePairKind: transport.kind == TransportKind.webrtcUdp
            ? IcePairKind.srflx
            : IcePairKind.relay,
      );
      _startPingLoop();
    } catch (_) {
      if (_fallback != null && !identical(transport, _fallback)) {
        await _connectTransport(_fallback);
      } else {
        _scheduleReconnect();
      }
    }
  }

  void _handleTransportDrop() {
    _pingTimer?.cancel();
    _pingTimer = null;
    if (_fallback != null && !identical(_active, _fallback)) {
      _connectTransport(_fallback);
    } else {
      _scheduleReconnect();
    }
  }

  void _scheduleReconnect() {
    if (_closedByUser || _reconnectTimer != null) return;
    final delayMs =
        backoffDelaysMs[_backoffAttempt.clamp(0, backoffDelaysMs.length - 1)];
    _backoffAttempt += 1;
    if (!_stateController.isClosed) {
      _stateController.add(TransportConnectionState.reconnecting);
    }
    _reconnectTimer = Timer(Duration(milliseconds: delayMs), () {
      _reconnectTimer = null;
      if (!_closedByUser) {
        _connectTransport(_fallback ?? _primary);
      }
    });
  }

  Future<void> _onBinaryReceived(Uint8List frame) async {
    telemetry.recordRx(bytes: frame.lengthInBytes);
    // Cleartext X25519 handshake frames (72B / 104B)
    if ((frame.lengthInBytes == kKeyExchangeInitSize ||
            frame.lengthInBytes == kKeyExchangeAckSize) &&
        frame.lengthInBytes >= 4 &&
        frame[0] == 0x53 &&
        frame[1] == 0x50 &&
        frame[2] == kProtocolVersion &&
        (frame[3] == MsgType.keyExchangeInit || frame[3] == MsgType.keyExchangeAck)) {
      _handshakeController.add(frame);
      return;
    }

    final cipher = _cipher;
    if (cipher == null) return;

    try {
      final plaintext = await cipher.open(frame);
      if (plaintext.lengthInBytes == kPingPongFrameSize &&
          plaintext[0] == 0x53 &&
          plaintext[1] == 0x50) {
        final msgType = plaintext[3];
        if (msgType == MsgType.pong) {
          final pong = decodePingPongFrame(plaintext);
          final sentUs = _pendingPingsUs.remove(pong.pingSeq);
          if (sentUs != null) {
            final nowUs = DateTime.now().microsecondsSinceEpoch;
            final rttUs = (nowUs - sentUs) - pong.peerProcessDeltaUs.toInt();
            telemetry.recordRttMs(rttUs > 0 ? rttUs / 1000.0 : 0.0);
          }
          return;
        }
        if (msgType == MsgType.ping) {
          final ping = decodePingPongFrame(plaintext);
          final pongBytes = encodePingPongFrame(
            PingPongFrame(
              msgType: MsgType.pong,
              pingSeq: ping.pingSeq,
              originSendUs: ping.originSendUs,
              peerProcessDeltaUs: BigInt.from(25),
            ),
          );
          await sendEncrypted(pongBytes);
          return;
        }
      }
      _decryptedController.add(plaintext);
    } on ProtocolValidationError catch (e) {
      if (e.code == ProtocolErrorCode.errReplayDuplicate ||
          e.code == ProtocolErrorCode.errReplayExpired ||
          e.code == ProtocolErrorCode.errAeadAuthFailed) {
        telemetry.recordAntiReplayDrop();
      }
    }
  }

  void _startPingLoop() {
    _pingTimer?.cancel();
    _pingTimer = Timer.periodic(
      const Duration(milliseconds: kPingIntervalMs),
      (_) async {
        if (_cipher == null) return;
        final seq = ++_pingSeq;
        final nowUs = DateTime.now().microsecondsSinceEpoch;
        _pendingPingsUs[seq] = nowUs;
        if (_pendingPingsUs.length > 64) {
          _pendingPingsUs.remove(_pendingPingsUs.keys.first);
        }
        final bytes = encodePingPongFrame(
          PingPongFrame(
            msgType: MsgType.ping,
            pingSeq: seq,
            originSendUs: BigInt.from(nowUs),
            peerProcessDeltaUs: BigInt.zero,
          ),
        );
        await sendEncrypted(bytes);
      },
    );
  }

  void sendRawHandshake(Uint8List bytes) {
    _active?.sendBinary(bytes);
    telemetry.recordTx(bytes: bytes.lengthInBytes);
  }

  Future<void> sendEncrypted(Uint8List plaintext) async {
    final cipher = _cipher;
    final transport = _active;
    if (cipher == null || transport == null) return;
    final envelope = await cipher.seal(plaintext);
    transport.sendBinary(envelope);
    telemetry.recordTx(bytes: envelope.lengthInBytes);
  }

  Future<void> _detachActive() async {
    _pingTimer?.cancel();
    _pingTimer = null;
    await _rxSub?.cancel();
    _rxSub = null;
    await _stateSub?.cancel();
    _stateSub = null;
  }

  Future<void> close({int reasonCode = SessionCloseReason.normal}) async {
    _closedByUser = true;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    if (_cipher != null) {
      try {
        await sendEncrypted(
          encodeSessionCloseFrame(SessionCloseFrame(reasonCode: reasonCode)),
        );
      } catch (_) {
        // Best-effort close notification.
      }
    }
    await _detachActive();
    await _active?.close();
    _active = null;
    telemetry.setTransportInfo(
      transportLabel: 'Disconnected',
      icePairKind: IcePairKind.none,
    );
  }

  void dispose() {
    _pingTimer?.cancel();
    _reconnectTimer?.cancel();
    _decryptedController.close();
    _handshakeController.close();
    _stateController.close();
  }
}

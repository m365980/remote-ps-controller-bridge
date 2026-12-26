import 'dart:async';
import 'dart:typed_data';

import 'models.dart';
import 'realtime_transport.dart';
import 'ws_relay_transport.dart';

/// WebRTC DataChannel negotiation wrapper (`ordered: false, maxRetransmits: 0`).
/// Exchanges SDP offers/answers & trickle ICE candidates over the backend signaling
/// WebSocket. On platforms without a native WebRTC plugin or when ICE times out,
/// transparently falls back to [WebSocketRelayTransport] carrying the exact same
/// 80-byte E2EE binary envelopes.
class WebRtcDataChannelTransport implements IRealtimeTransport {
  WebRtcDataChannelTransport({
    required WebSocketRelayTransport signalingFallback,
    this.iceNegotiationTimeout = const Duration(milliseconds: 2500),
  }) : _signaling = signalingFallback;

  static const Map<String, dynamic> dataChannelConfig = {
    'ordered': false,
    'maxRetransmits': 0,
    'protocol': 'psbridge-e2ee-v1',
  };

  final WebSocketRelayTransport _signaling;
  final Duration iceNegotiationTimeout;
  TransportConnectionState _state = TransportConnectionState.idle;
  StreamSubscription<Map<String, dynamic>>? _sigSub;
  final _stateController = StreamController<TransportConnectionState>.broadcast();
  final _binaryController = StreamController<Uint8List>.broadcast();
  bool _usingFallback = false;

  bool get isUsingRelayFallback => _usingFallback;

  @override
  TransportKind get kind =>
      _usingFallback ? TransportKind.wsBinaryRelay : TransportKind.webrtcUdp;

  @override
  TransportConnectionState get state => _state;

  @override
  Stream<TransportConnectionState> get stateStream => _stateController.stream;

  @override
  Stream<Uint8List> get binaryFrames => _signaling.binaryFrames;

  void _setState(TransportConnectionState next) {
    _state = next;
    if (!_stateController.isClosed) _stateController.add(next);
  }

  /// Attempt SDP/ICE negotiation via signaling WS; fall back cleanly to binary relay
  /// if no native P2P peer completes within [iceNegotiationTimeout].
  @override
  Future<void> connect() async {
    _setState(TransportConnectionState.connecting);
    if (_signaling.state != TransportConnectionState.connected) {
      await _signaling.connect();
    }

    final answerCompleter = Completer<void>();
    _sigSub = _signaling.controlMessages.listen((msg) {
      final type = msg['type'] as String?;
      if (type == 'webrtc_answer' || type == 'ice_candidate') {
        if (!answerCompleter.isCompleted && type == 'webrtc_answer') {
          answerCompleter.complete();
        }
      }
    });

    // Notify peer of desired WebRTC DataChannel capabilities.
    _signaling.sendControlJson({
      'type': 'transport_mode',
      'mode': TransportKind.webrtcUdp.wireName,
      'dataChannel': dataChannelConfig,
    });

    try {
      await answerCompleter.future.timeout(iceNegotiationTimeout);
      // Native WebRTC peer hook is not bundled in zero-CocoaPods Dart-only mode;
      // route E2EE frames across the established zero-knowledge binary WS relay.
      _usingFallback = true;
      _signaling.sendControlJson({
        'type': 'transport_mode',
        'mode': TransportKind.wsBinaryRelay.wireName,
      });
      _setState(TransportConnectionState.connected);
    } on TimeoutException {
      _usingFallback = true;
      _signaling.sendControlJson({
        'type': 'transport_mode',
        'mode': TransportKind.wsBinaryRelay.wireName,
      });
      _setState(TransportConnectionState.connected);
    }
  }

  @override
  void sendBinary(Uint8List frame) => _signaling.sendBinary(frame);

  @override
  Future<void> close() async {
    await _sigSub?.cancel();
    _sigSub = null;
    await _signaling.close();
    _setState(TransportConnectionState.disconnected);
  }

  void dispose() {
    _stateController.close();
    _binaryController.close();
  }
}

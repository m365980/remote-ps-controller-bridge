import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'models.dart';
import 'realtime_transport.dart';

/// Zero-knowledge binary WebSocket relay transport using `dart:io` `WebSocket`
/// with `CompressionOptions.compressionOff` matching docs/02 §1.4 & §3.
class WebSocketRelayTransport implements IRealtimeTransport {
  WebSocketRelayTransport({
    required this.backendBaseUrl,
    required this.accessToken,
    required this.sessionId,
    this.sessionTicket,
  });

  final String backendBaseUrl;
  final String accessToken;
  final String sessionId;
  final String? sessionTicket;

  WebSocket? _socket;
  StreamSubscription<dynamic>? _sub;
  TransportConnectionState _state = TransportConnectionState.idle;

  final _stateController = StreamController<TransportConnectionState>.broadcast();
  final _binaryController = StreamController<Uint8List>.broadcast();
  final _controlController = StreamController<Map<String, dynamic>>.broadcast();

  @override
  TransportKind get kind => TransportKind.wsBinaryRelay;

  @override
  TransportConnectionState get state => _state;

  @override
  Stream<TransportConnectionState> get stateStream => _stateController.stream;

  @override
  Stream<Uint8List> get binaryFrames => _binaryController.stream;

  Stream<Map<String, dynamic>> get controlMessages => _controlController.stream;

  Uri _buildWsUri() {
    final httpUri = Uri.parse(backendBaseUrl);
    final wsScheme = httpUri.scheme == 'https' ? 'wss' : 'ws';
    return httpUri.replace(
      scheme: wsScheme,
      path: '/ws',
      queryParameters: {'token': accessToken},
    );
  }

  void _setState(TransportConnectionState next) {
    _state = next;
    if (!_stateController.isClosed) _stateController.add(next);
  }

  @override
  Future<void> connect() async {
    _setState(TransportConnectionState.connecting);
    try {
      final wsUri = _buildWsUri();
      final socket = await WebSocket.connect(
        wsUri.toString(),
        headers: {'Authorization': 'Bearer $accessToken'},
        compression: CompressionOptions.compressionOff,
      );
      socket.pingInterval = const Duration(seconds: 20);
      _socket = socket;

      _sub = socket.listen(
        (dynamic data) {
          if (data is List<int>) {
            _binaryController.add(
              data is Uint8List ? data : Uint8List.fromList(data),
            );
          } else if (data is String) {
            try {
              final decoded = jsonDecode(data);
              if (decoded is Map<String, dynamic>) {
                _controlController.add(decoded);
              }
            } catch (_) {
              // Ignore malformed control JSON.
            }
          }
        },
        onError: (_) => _setState(TransportConnectionState.failed),
        onDone: () => _setState(TransportConnectionState.disconnected),
        cancelOnError: false,
      );

      sendControlJson({
        'type': 'join_room',
        'sessionId': sessionId,
        if (sessionTicket != null && sessionTicket!.isNotEmpty)
          'ticket': sessionTicket,
      });

      _setState(TransportConnectionState.connected);
    } catch (_) {
      _setState(TransportConnectionState.failed);
      rethrow;
    }
  }

  void sendControlJson(Map<String, dynamic> message) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) return;
    socket.add(jsonEncode(message));
  }

  @override
  void sendBinary(Uint8List frame) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) return;
    socket.add(frame);
  }

  @override
  Future<void> close() async {
    sendControlJson({'type': 'leave_room', 'sessionId': sessionId});
    await _sub?.cancel();
    _sub = null;
    await _socket?.close(WebSocketStatus.normalClosure, 'Client closed');
    _socket = null;
    _setState(TransportConnectionState.disconnected);
  }

  void dispose() {
    _stateController.close();
    _binaryController.close();
    _controlController.close();
  }
}

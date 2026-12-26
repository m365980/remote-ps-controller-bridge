import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'models.dart';

abstract interface class IBridgeControlClient {
  BridgeStatus get status;
  Stream<BridgeStatus> get statusStream;
  Future<void> connect(String url);
  Future<void> disconnect();
  Future<void> selectDriver(DriverMode mode);
  Future<List<DiscoveredConsole>> discoverConsoles();
  Future<bool> registerConsolePin({
    required String host,
    required String psnAccountId,
    required String pin,
  });
  Future<void> bindSession({
    required String sessionId,
    required String backendUrl,
    required String hostTicket,
    required String accessToken,
  });
  Future<void> triggerNeutralize();
  void dispose();
}

/// LAN PlayStation Input Bridge Control WebSocket client (`ws://127.0.0.1:9455`).
class BridgeControlClient implements IBridgeControlClient {
  BridgeControlClient();

  WebSocket? _socket;
  StreamSubscription<dynamic>? _sub;
  BridgeStatus _status = const BridgeStatus();
  final _statusController = StreamController<BridgeStatus>.broadcast();
  final _pendingDiscover = <Completer<List<DiscoveredConsole>>>[];
  final _pendingPin = <Completer<bool>>[];

  @override
  BridgeStatus get status => _status;

  @override
  Stream<BridgeStatus> get statusStream => _statusController.stream;

  void _emit(BridgeStatus next) {
    _status = next;
    if (!_statusController.isClosed) _statusController.add(next);
  }

  @override
  Future<void> connect(String url) async {
    await disconnect();
    final trimmed = url.trim();
    try {
      final socket = await WebSocket.connect(
        trimmed,
        compression: CompressionOptions.compressionOff,
      ).timeout(const Duration(seconds: 5));
      _socket = socket;
      _sub = socket.listen(
        _onMessage,
        onError: (Object err) {
          _emit(_status.copyWith(
            connected: false,
            lastMessage: 'Bridge error: $err',
          ));
        },
        onDone: () {
          _emit(_status.copyWith(
            connected: false,
            lastMessage: 'Bridge disconnected',
          ));
        },
        cancelOnError: false,
      );
      _emit(_status.copyWith(
        connected: true,
        bridgeUrl: trimmed,
        lastMessage: 'Connected to PS Bridge control WS',
      ));
      _send({'type': 'get_status'});
    } catch (e) {
      _emit(_status.copyWith(
        connected: false,
        bridgeUrl: trimmed,
        lastMessage: 'Could not reach bridge: $e',
      ));
      rethrow;
    }
  }

  void _onMessage(dynamic raw) {
    if (raw is! String) return;
    Map<String, dynamic> msg;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map<String, dynamic>) return;
      msg = decoded;
    } catch (_) {
      return;
    }

    final type = msg['type'] as String?;
    switch (type) {
      case 'status':
        _emit(_status.copyWith(
          connected: true,
          driverMode: DriverMode.fromWire(msg['driverMode'] as String?),
          consoleConnected: (msg['consoleConnected'] as bool?) ?? false,
          consoleName: msg['consoleName'] as String?,
          watchdogTripped: (msg['watchdogTripped'] as bool?) ?? false,
          watchdogTrips: (msg['watchdogTrips'] as num?)?.toInt() ?? 0,
        ));
      case 'consoles_discovered':
        final list = (msg['consoles'] as List?)
                ?.whereType<Map<String, dynamic>>()
                .map(DiscoveredConsole.fromJson)
                .toList(growable: false) ??
            const [];
        _emit(_status.copyWith(
          discoveredConsoles: list,
          lastMessage: 'Found ${list.length} console(s) on LAN',
        ));
        for (final c in _pendingDiscover) {
          if (!c.isCompleted) c.complete(list);
        }
        _pendingDiscover.clear();
      case 'pin_registered':
        final ok = (msg['ok'] as bool?) ?? false;
        _emit(_status.copyWith(
          lastMessage: ok
              ? 'Console Remote Play PIN paired'
              : (msg['error'] as String? ?? 'PIN pairing failed'),
        ));
        for (final c in _pendingPin) {
          if (!c.isCompleted) c.complete(ok);
        }
        _pendingPin.clear();
      case 'watchdog_tripped':
        _emit(_status.copyWith(
          watchdogTripped: true,
          watchdogTrips: _status.watchdogTrips + 1,
          lastMessage: 'Watchdog neutralized stuck inputs',
        ));
      default:
        break;
    }
  }

  void _send(Map<String, dynamic> payload) {
    final socket = _socket;
    if (socket == null || socket.readyState != WebSocket.open) return;
    socket.add(jsonEncode(payload));
  }

  @override
  Future<void> selectDriver(DriverMode mode) async {
    _emit(_status.copyWith(driverMode: mode));
    _send({'type': 'select_driver', 'driverMode': mode.wireName});
  }

  @override
  Future<List<DiscoveredConsole>> discoverConsoles() async {
    if (!_status.connected) return const [];
    final completer = Completer<List<DiscoveredConsole>>();
    _pendingDiscover.add(completer);
    _send({'type': 'discover_consoles'});
    try {
      return await completer.future.timeout(const Duration(seconds: 4));
    } on TimeoutException {
      _pendingDiscover.remove(completer);
      return _status.discoveredConsoles;
    }
  }

  @override
  Future<bool> registerConsolePin({
    required String host,
    required String psnAccountId,
    required String pin,
  }) async {
    if (!_status.connected) return false;
    final completer = Completer<bool>();
    _pendingPin.add(completer);
    _send({
      'type': 'register_console_pin',
      'host': host.trim(),
      'psnAccountId': psnAccountId.trim(),
      'pin': pin.trim(),
    });
    try {
      return await completer.future.timeout(const Duration(seconds: 6));
    } on TimeoutException {
      _pendingPin.remove(completer);
      return false;
    }
  }

  @override
  Future<void> bindSession({
    required String sessionId,
    required String backendUrl,
    required String hostTicket,
    required String accessToken,
  }) async {
    _send({
      'type': 'bind_session',
      'sessionId': sessionId,
      'backendUrl': backendUrl,
      'hostTicket': hostTicket,
      'accessToken': accessToken,
    });
  }

  @override
  Future<void> triggerNeutralize() async {
    _send({'type': 'neutralize_input', 'reason': 'user_pause'});
  }

  @override
  Future<void> disconnect() async {
    await _sub?.cancel();
    _sub = null;
    await _socket?.close(WebSocketStatus.normalClosure, 'Closing');
    _socket = null;
    _emit(_status.copyWith(connected: false));
  }

  @override
  void dispose() {
    _sub?.cancel();
    _socket?.close();
    _statusController.close();
  }
}

import '../auth_friends/models.dart';
import '../realtime_comm/models.dart';

enum DriverMode {
  remotePlayLan('remote-play-lan', 'Direct Remote Play LAN', 'Zero extra hardware (PS4/PS5)'),
  virtualGamepad('virtual-gamepad', 'Virtual DS4 Companion', 'ViGEmBus / uinput + Sony RP'),
  gimxUdp('gimx-udp', 'GIMX Hardware UDP', 'USB adapter + donor DS4'),
  mockLoopback('mock-loopback', 'Mock Loopback Console', 'Automated E2E testing sink');

  const DriverMode(this.wireName, this.label, this.subtitle);
  final String wireName;
  final String label;
  final String subtitle;

  static DriverMode fromWire(String? raw) => values.firstWhere(
    (v) => v.wireName == raw,
    orElse: () => DriverMode.remotePlayLan,
  );
}

enum ConsoleTargetType {
  ps5('ps5', 'PlayStation 5'),
  ps4('ps4', 'PlayStation 4');

  const ConsoleTargetType(this.wireName, this.label);
  final String wireName;
  final String label;
}

enum HandshakeStep {
  idle('Idle'),
  authorizing('Authorizing session'),
  connectingSignaling('Connecting signaling relay'),
  negotiatingIce('Negotiating WebRTC / Relay'),
  exchangingKeys('X25519 + HKDF-SHA256 E2EE'),
  ready('Streaming Ready'),
  error('Error');

  const HandshakeStep(this.label);
  final String label;
}

class DiscoveredConsole {
  const DiscoveredConsole({
    required this.host,
    required this.name,
    required this.consoleType,
    this.isRegistered = false,
    this.isAwake = false,
  });

  final String host;
  final String name;
  final ConsoleTargetType consoleType;
  final bool isRegistered;
  final bool isAwake;

  factory DiscoveredConsole.fromJson(Map<String, dynamic> json) =>
      DiscoveredConsole(
        host: (json['host'] as String?) ?? (json['ip'] as String?) ?? '127.0.0.1',
        name: (json['name'] as String?) ?? 'PlayStation Console',
        consoleType: (json['consoleType'] as String?)?.toLowerCase() == 'ps4'
            ? ConsoleTargetType.ps4
            : ConsoleTargetType.ps5,
        isRegistered: (json['registered'] as bool?) ??
            (json['isRegistered'] as bool?) ??
            false,
        isAwake: (json['awake'] as bool?) ?? (json['isAwake'] as bool?) ?? false,
      );
}

class BridgeStatus {
  const BridgeStatus({
    this.connected = false,
    this.bridgeUrl = 'ws://127.0.0.1:9455',
    this.driverMode = DriverMode.remotePlayLan,
    this.consoleConnected = false,
    this.consoleName,
    this.watchdogTripped = false,
    this.watchdogTrips = 0,
    this.discoveredConsoles = const [],
    this.lastMessage,
  });

  final bool connected;
  final String bridgeUrl;
  final DriverMode driverMode;
  final bool consoleConnected;
  final String? consoleName;
  final bool watchdogTripped;
  final int watchdogTrips;
  final List<DiscoveredConsole> discoveredConsoles;
  final String? lastMessage;

  BridgeStatus copyWith({
    bool? connected,
    String? bridgeUrl,
    DriverMode? driverMode,
    bool? consoleConnected,
    String? consoleName,
    bool? watchdogTripped,
    int? watchdogTrips,
    List<DiscoveredConsole>? discoveredConsoles,
    String? lastMessage,
  }) => BridgeStatus(
    connected: connected ?? this.connected,
    bridgeUrl: bridgeUrl ?? this.bridgeUrl,
    driverMode: driverMode ?? this.driverMode,
    consoleConnected: consoleConnected ?? this.consoleConnected,
    consoleName: consoleName ?? this.consoleName,
    watchdogTripped: watchdogTripped ?? this.watchdogTripped,
    watchdogTrips: watchdogTrips ?? this.watchdogTrips,
    discoveredConsoles: discoveredConsoles ?? this.discoveredConsoles,
    lastMessage: lastMessage ?? this.lastMessage,
  );
}

class SessionView {
  const SessionView({
    required this.id,
    required this.joinCode,
    required this.hostUserId,
    this.peerUserId,
    required this.status,
    required this.driverMode,
    required this.consoleType,
    this.consoleName,
    this.host,
    this.peer,
    this.ticket,
  });

  final String id;
  final String joinCode;
  final String hostUserId;
  final String? peerUserId;
  final String status;
  final DriverMode driverMode;
  final ConsoleTargetType consoleType;
  final String? consoleName;
  final PublicUserProfile? host;
  final PublicUserProfile? peer;
  final String? ticket;

  factory SessionView.fromJson(
    Map<String, dynamic> json, {
    String? ticket,
  }) => SessionView(
    id: (json['id'] as String?) ?? '',
    joinCode: (json['joinCode'] as String?) ?? '',
    hostUserId: (json['hostUserId'] as String?) ?? '',
    peerUserId: json['peerUserId'] as String?,
    status: (json['status'] as String?) ?? 'waiting',
    driverMode: DriverMode.fromWire(json['driverMode'] as String?),
    consoleType: (json['consoleType'] as String?)?.toLowerCase() == 'ps4'
        ? ConsoleTargetType.ps4
        : ConsoleTargetType.ps5,
    consoleName: json['consoleName'] as String?,
    host: json['host'] is Map<String, dynamic>
        ? PublicUserProfile.fromJson(json['host'] as Map<String, dynamic>)
        : null,
    peer: json['peer'] is Map<String, dynamic>
        ? PublicUserProfile.fromJson(json['peer'] as Map<String, dynamic>)
        : null,
    ticket: ticket ?? json['ticket'] as String?,
  );
}

class ActiveSessionState {
  const ActiveSessionState({
    this.session,
    this.isHost = false,
    this.isStreaming = false,
    this.inputPaused = false,
    this.handshakeStep = HandshakeStep.idle,
    this.sasCode,
    this.cipherSuiteName = 'ChaCha20-Poly1305',
    this.transportKind = TransportKind.wsBinaryRelay,
    this.errorMessage,
  });

  final SessionView? session;
  final bool isHost;
  final bool isStreaming;
  final bool inputPaused;
  final HandshakeStep handshakeStep;
  final String? sasCode;
  final String cipherSuiteName;
  final TransportKind transportKind;
  final String? errorMessage;

  ActiveSessionState copyWith({
    SessionView? session,
    bool clearSession = false,
    bool? isHost,
    bool? isStreaming,
    bool? inputPaused,
    HandshakeStep? handshakeStep,
    String? sasCode,
    String? cipherSuiteName,
    TransportKind? transportKind,
    String? errorMessage,
    bool clearError = false,
  }) => ActiveSessionState(
    session: clearSession ? null : (session ?? this.session),
    isHost: clearSession ? false : (isHost ?? this.isHost),
    isStreaming: clearSession ? false : (isStreaming ?? this.isStreaming),
    inputPaused: clearSession ? false : (inputPaused ?? this.inputPaused),
    handshakeStep: handshakeStep ?? this.handshakeStep,
    sasCode: clearSession ? null : (sasCode ?? this.sasCode),
    cipherSuiteName: cipherSuiteName ?? this.cipherSuiteName,
    transportKind: transportKind ?? this.transportKind,
    errorMessage: clearError ? null : (errorMessage ?? this.errorMessage),
  );
}

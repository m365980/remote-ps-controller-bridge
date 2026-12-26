import 'dart:async';
import 'dart:typed_data';

import '../auth_friends/api_client.dart';
import '../auth_friends/auth_service.dart';
import '../bluetooth_controller/controller_device_manager.dart';
import '../diagnostics/telemetry_collector.dart';
import '../input_capture/controller_input_capture.dart';
import '../input_capture/models.dart';
import '../realtime_comm/failover_manager.dart';
import '../realtime_comm/models.dart';
import '../realtime_comm/webrtc_transport.dart';
import '../realtime_comm/ws_relay_transport.dart';
import '../serialization/constants.dart';
import '../serialization/control_frames_codec.dart';
import '../serialization/e2ee_cipher.dart';
import '../serialization/input_frame_codec.dart';
import '../serialization/models.dart';
import '../serialization/validators.dart';
import 'bridge_control_client.dart';
import 'models.dart';

abstract interface class ISessionCoordinator {
  ActiveSessionState get state;
  Stream<ActiveSessionState> get stateStream;
  Future<SessionView> createHostSession({
    required DriverMode driverMode,
    required ConsoleTargetType consoleType,
    String? consoleName,
  });
  Future<void> inviteFriend(String friendUserId);
  Future<SessionView> joinByCode({
    required String rawCode,
    required CaptureCalibrationConfig calibration,
    required TransportPreference transportPreference,
  });
  Future<void> startActiveStreaming({
    required CaptureCalibrationConfig calibration,
    required TransportPreference transportPreference,
  });
  void setInputPaused(bool paused);
  void injectFallbackButton(int mask, bool pressed);
  void injectFallbackTouchpadSwipe({required int x, required int y});
  Future<void> disconnect();
  void dispose();
}

/// Coordinates User A hosting, User B joining, Crockford Base32 room codes,
/// X25519 E2EE handshake, 6-digit SAS verification, and real-time binary streaming.
class SessionCoordinator implements ISessionCoordinator {
  SessionCoordinator({
    required this.httpClient,
    required this.authService,
    required this.bridgeClient,
    required this.inputCapture,
    required this.deviceManager,
    required this.telemetry,
    this.codec = defaultInputFrameCodec,
  });

  final BackendHttpClient httpClient;
  final IAuthService authService;
  final IBridgeControlClient bridgeClient;
  final IControllerInputCapture inputCapture;
  final IControllerDeviceManager deviceManager;
  final ITelemetryCollector telemetry;
  final IInputFrameCodec codec;

  ActiveSessionState _state = const ActiveSessionState();
  final _stateController = StreamController<ActiveSessionState>.broadcast();

  FailoverTransportManager? _transportManager;
  StreamSubscription<ControllerInputFrame>? _inputSub;
  StreamSubscription<Uint8List>? _handshakeSub;
  StreamSubscription<Uint8List>? _rxPayloadSub;
  KeyExchangeInitiatorState? _initiatorState;

  @override
  ActiveSessionState get state => _state;

  @override
  Stream<ActiveSessionState> get stateStream => _stateController.stream;

  void _emit(ActiveSessionState next) {
    _state = next;
    if (!_stateController.isClosed) _stateController.add(next);
  }

  @override
  Future<SessionView> createHostSession({
    required DriverMode driverMode,
    required ConsoleTargetType consoleType,
    String? consoleName,
  }) async {
    _emit(_state.copyWith(
      handshakeStep: HandshakeStep.authorizing,
      clearError: true,
    ));
    final json = await httpClient.postJson(
      '/api/v1/sessions',
      body: {
        'driverMode': driverMode.wireName,
        'consoleType': consoleType.wireName,
        if (consoleName != null && consoleName.trim().isNotEmpty)
          'consoleName': consoleName.trim(),
      },
    );
    final sessionMap = (json['session'] as Map<String, dynamic>?) ?? json;
    final hostTicket =
        (json['hostTicket'] as String?) ?? (json['ticket'] as String?);
    final session = SessionView.fromJson(sessionMap, ticket: hostTicket);

    final accessToken = authService.currentTokens?.accessToken;
    if (bridgeClient.status.connected &&
        hostTicket != null &&
        accessToken != null) {
      await bridgeClient.bindSession(
        sessionId: session.id,
        backendUrl: httpClient.baseUrl,
        hostTicket: hostTicket,
        accessToken: accessToken,
      );
    }

    _emit(_state.copyWith(
      session: session,
      isHost: true,
      handshakeStep: HandshakeStep.ready,
      clearError: true,
    ));
    return session;
  }

  @override
  Future<void> inviteFriend(String friendUserId) async {
    final session = _state.session;
    if (session == null) {
      throw const ApiException(400, 'Create a session before inviting friends');
    }
    await httpClient.postJson(
      '/api/v1/sessions/${session.id}/invite',
      body: {'friendUserId': friendUserId},
    );
  }

  @override
  Future<SessionView> joinByCode({
    required String rawCode,
    required CaptureCalibrationConfig calibration,
    required TransportPreference transportPreference,
  }) async {
    final normalized = normalizeRoomCode(rawCode);
    if (!isValidRoomCode(normalized)) {
      const msg = 'Enter a valid 6-character Crockford Base32 session code';
      _emit(_state.copyWith(
        handshakeStep: HandshakeStep.error,
        errorMessage: msg,
      ));
      throw const ApiException(400, msg, 'INVALID_CODE');
    }

    _emit(_state.copyWith(
      handshakeStep: HandshakeStep.authorizing,
      clearError: true,
    ));
    final json = await httpClient.postJson(
      '/api/v1/sessions/join',
      body: {'code': normalized},
    );
    final sessionMap = (json['session'] as Map<String, dynamic>?) ?? json;
    final peerTicket =
        (json['peerTicket'] as String?) ?? (json['ticket'] as String?);
    final session = SessionView.fromJson(sessionMap, ticket: peerTicket);

    _emit(_state.copyWith(
      session: session,
      isHost: false,
      handshakeStep: HandshakeStep.connectingSignaling,
    ));

    await startActiveStreaming(
      calibration: calibration,
      transportPreference: transportPreference,
    );
    return session;
  }

  @override
  Future<void> startActiveStreaming({
    required CaptureCalibrationConfig calibration,
    required TransportPreference transportPreference,
  }) async {
    final session = _state.session;
    final tokens = authService.currentTokens;
    if (session == null || tokens == null) {
      _emit(_state.copyWith(
        handshakeStep: HandshakeStep.error,
        errorMessage: 'Sign in and create/join a session first',
      ));
      return;
    }

    await _teardownTransportOnly();
    final relay = WebSocketRelayTransport(
      backendBaseUrl: httpClient.baseUrl,
      accessToken: tokens.accessToken,
      sessionId: session.id,
      sessionTicket: session.ticket,
    );
    final webrtc = WebRtcDataChannelTransport(signalingFallback: relay);
    final manager = FailoverTransportManager(
      primaryTransport: webrtc,
      fallbackTransport: relay,
      telemetry: telemetry,
    );
    _transportManager = manager;

    _handshakeSub = manager.handshakeFrames.listen((bytes) async {
      if (!_state.isHost &&
          bytes.lengthInBytes == kKeyExchangeAckSize &&
          _initiatorState != null) {
        try {
          final completed = await E2eeHandshake.finalizeInit(
            _initiatorState!,
            bytes,
          );
          final cipher = SessionE2eeCipher(
            encryptKey: completed.keys.keyBToA,
            decryptKey: completed.keys.keyAToB,
            sendDirection: TrafficDirection.bToA,
            recvDirection: TrafficDirection.aToB,
            cipherSuite: completed.cipherSuite,
            keyEpoch: completed.keyEpoch,
          );
          manager.attachCipher(cipher);
          _emit(_state.copyWith(
            handshakeStep: HandshakeStep.ready,
            isStreaming: true,
            sasCode: completed.keys.sasCode,
            cipherSuiteName: CipherSuite.displayName(completed.cipherSuite),
            transportKind: manager.activeTransport?.kind ?? TransportKind.wsBinaryRelay,
          ));
        } catch (e) {
          _emit(_state.copyWith(
            handshakeStep: HandshakeStep.error,
            errorMessage: 'E2EE verification failed: $e',
          ));
        }
      }
    });

    _rxPayloadSub = manager.decryptedPayloads.listen((plaintext) async {
      if (plaintext.lengthInBytes == kRumbleFeedbackFrameSize &&
          plaintext[3] == MsgType.rumbleFeedback) {
        final rumble = decodeRumbleFeedbackFrame(plaintext);
        await deviceManager.triggerRumble(
          lowFreqMotor: rumble.lowFreqMotor,
          highFreqMotor: rumble.highFreqMotor,
          durationMs: rumble.durationMs,
        );
      } else if (plaintext.lengthInBytes == kSessionCloseFrameSize &&
          plaintext[3] == MsgType.sessionClose) {
        await disconnect();
      }
    });

    _emit(_state.copyWith(handshakeStep: HandshakeStep.negotiatingIce));
    await manager.start(
      forceRelay: transportPreference == TransportPreference.forceRelay,
    );

    if (!_state.isHost) {
      _emit(_state.copyWith(handshakeStep: HandshakeStep.exchangingKeys));
      final init = await E2eeHandshake.createInit(sessionId: session.id);
      _initiatorState = init;
      manager.sendRawHandshake(init.initFrameBytes);

      _inputSub = inputCapture
          .captureStream(config: calibration)
          .listen((frame) async {
        final effective = _state.inputPaused
            ? ControllerInputFrame.neutral(
                msgType: MsgType.inputKeepalive,
                sequenceNumber: frame.sequenceNumber,
                timestampUs: frame.timestampUs,
                controllerType: frame.controllerType,
                batteryLevel: frame.batteryLevel,
                charging: frame.charging,
              )
            : frame;
        final raw52 = codec.encodeInputFrame(effective);
        await manager.sendEncrypted(raw52);
      });
    } else {
      _emit(_state.copyWith(
        handshakeStep: HandshakeStep.ready,
        isStreaming: true,
        transportKind: manager.activeTransport?.kind ?? TransportKind.wsBinaryRelay,
      ));
    }
  }

  @override
  void setInputPaused(bool paused) {
    _emit(_state.copyWith(inputPaused: paused));
    if (paused && _state.isHost && bridgeClient.status.connected) {
      bridgeClient.triggerNeutralize();
    }
  }

  @override
  void injectFallbackButton(int mask, bool pressed) {
    inputCapture.injectOverlayButtons(mask, pressed);
  }

  @override
  void injectFallbackTouchpadSwipe({required int x, required int y}) {
    inputCapture.triggerFallbackTouchpadSwipe(x: x, y: y);
  }

  Future<void> _teardownTransportOnly() async {
    await _inputSub?.cancel();
    _inputSub = null;
    await _handshakeSub?.cancel();
    _handshakeSub = null;
    await _rxPayloadSub?.cancel();
    _rxPayloadSub = null;
    await _transportManager?.close();
    _transportManager?.dispose();
    _transportManager = null;
    _initiatorState = null;
  }

  @override
  Future<void> disconnect() async {
    final sessionId = _state.session?.id;
    final wasHost = _state.isHost;
    await _teardownTransportOnly();
    if (sessionId != null) {
      try {
        if (wasHost) {
          await httpClient.deleteJson('/api/v1/sessions/$sessionId');
        } else {
          await httpClient.postJson('/api/v1/sessions/$sessionId/leave');
        }
      } catch (_) {
        // Ignore offline errors during disconnect.
      }
    }
    _emit(const ActiveSessionState());
  }

  @override
  void dispose() {
    _teardownTransportOnly();
    _stateController.close();
  }
}

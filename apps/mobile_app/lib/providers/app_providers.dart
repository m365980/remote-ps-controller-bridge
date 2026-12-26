import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../auth_friends/auth_friends.dart';
import '../bluetooth_controller/bluetooth_controller.dart';
import '../diagnostics/diagnostics.dart';
import '../input_capture/input_capture.dart';
import '../realtime_comm/models.dart';
import '../session_management/session_management.dart';

// ---------------------------------------------------------------------------
// App Settings
// ---------------------------------------------------------------------------
class AppSettings {
  const AppSettings({
    this.backendUrl = 'http://127.0.0.1:3000',
    this.bridgeUrl = 'ws://127.0.0.1:9455',
    this.calibration = const CaptureCalibrationConfig(),
    this.transportPreference = TransportPreference.autoP2pThenRelay,
    this.preferredDriver = DriverMode.remotePlayLan,
  });

  final String backendUrl;
  final String bridgeUrl;
  final CaptureCalibrationConfig calibration;
  final TransportPreference transportPreference;
  final DriverMode preferredDriver;

  AppSettings copyWith({
    String? backendUrl,
    String? bridgeUrl,
    CaptureCalibrationConfig? calibration,
    TransportPreference? transportPreference,
    DriverMode? preferredDriver,
  }) => AppSettings(
    backendUrl: backendUrl ?? this.backendUrl,
    bridgeUrl: bridgeUrl ?? this.bridgeUrl,
    calibration: calibration ?? this.calibration,
    transportPreference: transportPreference ?? this.transportPreference,
    preferredDriver: preferredDriver ?? this.preferredDriver,
  );
}

class AppSettingsNotifier extends StateNotifier<AppSettings> {
  AppSettingsNotifier(this._httpClient) : super(const AppSettings());

  final BackendHttpClient _httpClient;

  void setBackendUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    _httpClient.baseUrl = trimmed;
    state = state.copyWith(backendUrl: trimmed);
  }

  void setBridgeUrl(String url) {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    state = state.copyWith(bridgeUrl: trimmed);
  }

  void updateCalibration(CaptureCalibrationConfig calibration) {
    state = state.copyWith(calibration: calibration);
  }

  void setTransportPreference(TransportPreference preference) {
    state = state.copyWith(transportPreference: preference);
  }

  void setPreferredDriver(DriverMode mode) {
    state = state.copyWith(preferredDriver: mode);
  }
}

// ---------------------------------------------------------------------------
// Core Service Providers (DIP composition root)
// ---------------------------------------------------------------------------
final backendHttpClientProvider = Provider<BackendHttpClient>((ref) {
  return BackendHttpClient(baseUrl: 'http://127.0.0.1:3000');
});

final tokenStorageProvider = Provider<ITokenStorage>((ref) {
  return InMemoryTokenStorage();
});

final authServiceProvider = Provider<IAuthService>((ref) {
  return AuthService(
    client: ref.watch(backendHttpClientProvider),
    tokenStorage: ref.watch(tokenStorageProvider),
  );
});

final friendServiceProvider = Provider<IFriendService>((ref) {
  return FriendService(client: ref.watch(backendHttpClientProvider));
});

final controllerDeviceManagerProvider = Provider<IControllerDeviceManager>((ref) {
  final manager = NativeControllerDeviceManager();
  ref.onDispose(manager.dispose);
  return manager;
});

final virtualControllerSourceProvider = Provider<VirtualTestControllerSource>((ref) {
  final source = VirtualTestControllerSource();
  ref.onDispose(source.dispose);
  return source;
});

final controllerInputCaptureProvider = Provider<IControllerInputCapture>((ref) {
  final capture = ControllerInputCaptureService(
    deviceManager: ref.watch(controllerDeviceManagerProvider),
    virtualSource: ref.watch(virtualControllerSourceProvider),
  );
  ref.onDispose(capture.dispose);
  return capture;
});

final telemetryCollectorProvider = Provider<ITelemetryCollector>((ref) {
  final collector = TelemetryCollector();
  ref.onDispose(collector.dispose);
  return collector;
});

final bridgeControlClientProvider = Provider<IBridgeControlClient>((ref) {
  final client = BridgeControlClient();
  ref.onDispose(client.dispose);
  return client;
});

final sessionCoordinatorProvider = Provider<ISessionCoordinator>((ref) {
  final coordinator = SessionCoordinator(
    httpClient: ref.watch(backendHttpClientProvider),
    authService: ref.watch(authServiceProvider),
    bridgeClient: ref.watch(bridgeControlClientProvider),
    inputCapture: ref.watch(controllerInputCaptureProvider),
    deviceManager: ref.watch(controllerDeviceManagerProvider),
    telemetry: ref.watch(telemetryCollectorProvider),
  );
  ref.onDispose(coordinator.dispose);
  return coordinator;
});

// ---------------------------------------------------------------------------
// Reactive State Providers
// ---------------------------------------------------------------------------
final appSettingsProvider =
    StateNotifierProvider<AppSettingsNotifier, AppSettings>((ref) {
  return AppSettingsNotifier(ref.watch(backendHttpClientProvider));
});

class AuthController extends StateNotifier<AuthState> {
  AuthController(this._authService) : super(const AuthState());

  final IAuthService _authService;

  Future<bool> login(String identifier, String password) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final result = await _authService.login(
        identifier: identifier,
        password: password,
      );
      state = AuthState(user: result.user, tokens: result.tokens);
      return true;
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
      return false;
    }
  }

  Future<bool> register({
    required String username,
    required String email,
    required String password,
    String? displayName,
  }) async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final result = await _authService.register(
        username: username,
        email: email,
        password: password,
        displayName: displayName,
      );
      state = AuthState(user: result.user, tokens: result.tokens);
      return true;
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
      return false;
    }
  }

  Future<bool> updateProfile({String? displayName, String? bio}) async {
    try {
      final updated = await _authService.updateMyProfile(
        displayName: displayName,
        bio: bio,
      );
      state = state.copyWith(user: updated, clearError: true);
      return true;
    } catch (e) {
      state = state.copyWith(errorMessage: e.toString());
      return false;
    }
  }

  Future<void> logout() async {
    await _authService.logout();
    state = const AuthState();
  }
}

final authControllerProvider =
    StateNotifierProvider<AuthController, AuthState>((ref) {
  return AuthController(ref.watch(authServiceProvider));
});

class FriendsController extends StateNotifier<FriendsState> {
  FriendsController(this._friendService) : super(const FriendsState());

  final IFriendService _friendService;

  Future<void> refresh() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final lists = await _friendService.listFriends();
      final invites = await _friendService.listPendingInvites();
      state = state.copyWith(
        accepted: lists.accepted,
        incoming: lists.incoming,
        outgoing: lists.outgoing,
        pendingInvites: invites,
        isLoading: false,
      );
    } catch (e) {
      state = state.copyWith(isLoading: false, errorMessage: e.toString());
    }
  }

  Future<void> search(String query) async {
    if (query.trim().isEmpty) {
      state = state.copyWith(searchResults: const []);
      return;
    }
    try {
      final users = await _friendService.searchUsers(query);
      state = state.copyWith(searchResults: users, clearError: true);
    } catch (e) {
      state = state.copyWith(errorMessage: e.toString());
    }
  }

  Future<void> sendRequest({String? targetUserId, String? username}) async {
    try {
      await _friendService.sendFriendRequest(
        targetUserId: targetUserId,
        username: username,
      );
      await refresh();
    } catch (e) {
      state = state.copyWith(errorMessage: e.toString());
    }
  }

  Future<void> accept(String friendshipId) async {
    try {
      await _friendService.acceptRequest(friendshipId);
      await refresh();
    } catch (e) {
      state = state.copyWith(errorMessage: e.toString());
    }
  }

  Future<void> decline(String friendshipId) async {
    try {
      await _friendService.declineRequest(friendshipId);
      await refresh();
    } catch (e) {
      state = state.copyWith(errorMessage: e.toString());
    }
  }

  Future<void> remove(String friendshipId) async {
    try {
      await _friendService.removeFriend(friendshipId);
      await refresh();
    } catch (e) {
      state = state.copyWith(errorMessage: e.toString());
    }
  }
}

final friendsControllerProvider =
    StateNotifierProvider<FriendsController, FriendsState>((ref) {
  return FriendsController(ref.watch(friendServiceProvider));
});

final virtualEnabledProvider = StateProvider<bool>((ref) => false);

final connectedControllersProvider =
    StreamProvider<List<ConnectedControllerInfo>>((ref) {
  final manager = ref.watch(controllerDeviceManagerProvider);
  manager.listControllers();
  return manager.watchControllers();
});

final virtualSnapshotProvider = StreamProvider<RawControllerSnapshot>((ref) {
  return ref.watch(virtualControllerSourceProvider).stream;
});

final telemetrySnapshotProvider = StreamProvider<TelemetrySnapshot>((ref) {
  final collector = ref.watch(telemetryCollectorProvider);
  return collector.stream;
});

final bridgeStatusProvider = StreamProvider<BridgeStatus>((ref) {
  return ref.watch(bridgeControlClientProvider).statusStream;
});

final activeSessionStateProvider = StreamProvider<ActiveSessionState>((ref) {
  return ref.watch(sessionCoordinatorProvider).stateStream;
});

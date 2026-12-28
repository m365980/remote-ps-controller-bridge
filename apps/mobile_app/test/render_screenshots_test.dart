import 'dart:io';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ps_bridge_app/auth_friends/auth_friends.dart';
import 'package:ps_bridge_app/bluetooth_controller/bluetooth_controller.dart';
import 'package:ps_bridge_app/diagnostics/models.dart';
import 'package:ps_bridge_app/input_capture/input_capture.dart';
import 'package:ps_bridge_app/main.dart';
import 'package:ps_bridge_app/providers/app_providers.dart';
import 'package:ps_bridge_app/realtime_comm/models.dart';
import 'package:ps_bridge_app/serialization/constants.dart';
import 'package:ps_bridge_app/serialization/models.dart';
import 'package:ps_bridge_app/session_management/models.dart';

class _ShowcaseAuthController extends AuthController {
  _ShowcaseAuthController(super.service, AuthState initial) {
    state = initial;
  }
}

class _ShowcaseFriendsController extends FriendsController {
  _ShowcaseFriendsController(super.service, FriendsState initial) {
    state = initial;
  }

  @override
  Future<void> refresh() async {
    // Keep pre-populated showcase data untouched during offline rendering.
  }
}

class _ShowcaseDeviceManager implements IControllerDeviceManager {
  _ShowcaseDeviceManager(this._devices);

  final List<ConnectedControllerInfo> _devices;

  @override
  Stream<List<ConnectedControllerInfo>> watchControllers() =>
      Stream<List<ConnectedControllerInfo>>.value(_devices);

  @override
  Stream<Uint8List> watchRawBinaryFrames() => const Stream.empty();

  @override
  Future<List<ConnectedControllerInfo>> listControllers() async => _devices;

  @override
  Future<void> selectActiveController(String deviceId) async {}

  @override
  Future<bool> triggerRumble({
    required int lowFreqMotor,
    required int highFreqMotor,
    required int durationMs,
  }) async => true;

  @override
  Future<bool> openBluetoothSettings() async => true;

  @override
  String? get selectedDeviceId => _devices.firstOrNull?.deviceId;

  @override
  void dispose() {}
}

class _ShowcaseCaptureService implements IControllerInputCapture {
  _ShowcaseCaptureService(this._snapshot);

  final RawControllerSnapshot _snapshot;

  @override
  Stream<ControllerInputFrame> captureStream({
    required CaptureCalibrationConfig config,
  }) => const Stream.empty();

  @override
  double get measuredPollingHz => 120.0;

  @override
  RawControllerSnapshot get latestSnapshot => _snapshot;

  @override
  void injectOverlayButtons(int buttonMask, bool pressed) {}

  @override
  void triggerFallbackTouchpadSwipe({required int x, required int y}) {}

  @override
  void dispose() {}
}

Future<void> _loadRealFonts() async {
  Future<ByteData> readFont(String path) async {
    final bytes = await File(path).readAsBytes();
    return ByteData.sublistView(Uint8List.fromList(bytes));
  }

  const sfProPath = '/System/Library/Fonts/SFNS.ttf';
  const sfMonoPath = '/System/Library/Fonts/SFNSMono.ttf';
  final materialIconsPath =
      '${Directory.current.path}/build/macos/Build/Products/Debug/ps_bridge_app.app/Contents/Frameworks/App.framework/Resources/flutter_assets/fonts/MaterialIcons-Regular.otf';

  if (File(sfProPath).existsSync()) {
    final sfData = await readFont(sfProPath);
    for (final family in [
      'Roboto',
      'FlutterTest',
      'Ahem',
      'CupertinoSystemText',
      'CupertinoSystemDisplay',
      '.SF UI Text',
      '.SF UI Display',
      '.SF Pro Text',
      '.SF Pro Display',
      '.AppleSystemUIFont',
    ]) {
      final loader = FontLoader(family)..addFont(Future<ByteData>.value(sfData));
      await loader.load();
    }
  }

  if (File(sfMonoPath).existsSync()) {
    final monoData = await readFont(sfMonoPath);
    final loader = FontLoader('monospace')..addFont(Future<ByteData>.value(monoData));
    await loader.load();
  }

  if (File(materialIconsPath).existsSync()) {
    final iconData = await readFont(materialIconsPath);
    final loader = FontLoader('MaterialIcons')..addFont(Future<ByteData>.value(iconData));
    await loader.load();
  }
}

TelemetrySnapshot _buildShowcaseTelemetry() {
  final samples = <TelemetrySample>[];
  final baseTs = DateTime.utc(2026, 12, 27, 12, 0, 0).millisecondsSinceEpoch;
  for (var i = 0; i < 36; i++) {
    final wave = math.sin(i * 0.34);
    final ping = 13.8 + wave * 2.4 + (i % 7 == 0 ? 1.9 : 0.0);
    final avg = 14.2 + math.sin(i * 0.18) * 1.1;
    final jitter = 1.25 + (math.cos(i * 0.42).abs() * 0.65);
    final loss = i == 19 ? 0.39 : 0.0;
    samples.add(
      TelemetrySample(
        timestampMs: baseTs + i * 1000,
        pingMs: ping,
        avgLatencyMs: avg,
        jitterMs: jitter,
        packetLossPct: loss,
        txPps: 120.0,
        rxPps: 4.0,
        wireKbps: 76.8,
      ),
    );
  }
  return TelemetrySnapshot(
    pingMs: 14.2,
    avgLatencyMs: 14.5,
    jitterMs: 1.38,
    packetLossPct: 0.08,
    txPackets: 28440,
    rxPackets: 948,
    txPps: 120.0,
    rxPps: 4.0,
    wireKbps: 76.8,
    outOfOrderDrops: 2,
    antiReplayDrops: 0,
    watchdogTrips: 0,
    activeTransport: 'P2P WebRTC UDP',
    icePairKind: IcePairKind.srflx,
    cipherSuite: 'ChaCha20-Poly1305',
    history: samples,
  );
}

RawControllerSnapshot _buildActiveDualSenseSnapshot() {
  return RawControllerSnapshot(
    buttons: PsButtons.cross |
        PsButtons.triangle |
        PsButtons.r1 |
        PsButtons.r2Digital |
        PsButtons.l2Digital |
        PsButtons.dpadRight,
    leftStickX: 19400,
    leftStickY: -12800,
    rightStickX: -14600,
    rightStickY: 7200,
    l2Trigger: 98,
    r2Trigger: 224,
    touch0: const TouchPoint(active: true, id: 3, x: 612, y: 384),
    touch1: const TouchPoint(active: true, id: 4, x: 1348, y: 692),
    gyro: const Vector3Int16(x: 2480, y: -1920, z: 1140),
    accel: const Vector3Int16(x: -540, y: 3980, z: 690),
    controllerType: ControllerType.dualSense,
    batteryLevel: 88,
    charging: true,
    timestampUs: BigInt.from(1735300800000000),
  );
}

void main() {
  final shouldGenerate = Platform.environment['GENERATE_SCREENSHOTS'] == '1';

  testWidgets(
    'Render 6 flagship Retina PlayStation Pro UI showcase screenshots',
    skip: !shouldGenerate,
    (tester) async {
      await tester.runAsync(_loadRealFonts);

      const logicalSize = Size(1180, 820);
      const pixelRatio = 2.0;
      tester.view.physicalSize = logicalSize * pixelRatio;
      tester.view.devicePixelRatio = pixelRatio;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      final docsDir = Directory('${Directory.current.path}/../../docs/screenshots');
      final artifactPath = Platform.environment['SCREENSHOT_ARTIFACT_DIR'] ??
          '/Users/mac/.gemini/antigravity/brain/1a44e03a-4f40-4bc8-b207-90f5ec8bbc3e';
      final artifactDir = Directory(artifactPath);

      await tester.runAsync(() async {
        await docsDir.create(recursive: true);
        if (artifactDir.parent.existsSync()) {
          await artifactDir.create(recursive: true);
        }
      });

      final hostUser = const PrivateUserProfile(
        id: 'usr_host_kaito',
        username: 'kaito_ps5',
        displayName: 'Kaito Nakamura',
        email: 'kaito@psbridge.dev',
        bio: 'PS5 Pro • Low-Latency Co-Op Host',
        online: true,
      );
      const remotePeer = PublicUserProfile(
        id: 'usr_peer_elena',
        username: 'elena_dual',
        displayName: 'Elena Vance',
        bio: 'DualSense Edge • 120 Hz',
        online: true,
      );
      const friendTwo = PublicUserProfile(
        id: 'usr_friend_marcus',
        username: 'mreed_edge',
        displayName: 'Marcus Reed',
        online: true,
      );
      const incomingUser = PublicUserProfile(
        id: 'usr_req_sora',
        username: 'sora_ds4',
        displayName: 'Sora Takahashi',
        online: true,
      );

      final authState = AuthState(
        user: hostUser,
        tokens: TokenPair(
          accessToken: 'showcase_jwt',
          refreshToken: 'showcase_refresh',
          expiresInSeconds: 900,
          refreshExpiresInSeconds: 604800,
          issuedAt: DateTime.utc(2026, 12, 27),
        ),
      );

      final friendsState = const FriendsState(
        accepted: [
          FriendshipView(
            id: 'fr_1',
            status: 'accepted',
            direction: 'outgoing',
            user: remotePeer,
            online: true,
          ),
          FriendshipView(
            id: 'fr_2',
            status: 'accepted',
            direction: 'incoming',
            user: friendTwo,
            online: true,
          ),
        ],
        incoming: [
          FriendshipView(
            id: 'fr_3',
            status: 'pending',
            direction: 'incoming',
            user: incomingUser,
            online: true,
          ),
        ],
      );

      const dualSenseDevice = ConnectedControllerInfo(
        deviceId: 'gc-dualsense-01',
        name: 'DualSense Wireless Controller',
        model: ControllerModel.dualSense,
        vendorId: kSonyVendorId,
        productId: kPidDualSense,
        connectionType: ControllerConnectionType.bluetooth,
        batteryLevel: 88,
        isCharging: true,
        isSelected: true,
      );

      const bridgeStatus = BridgeStatus(
        connected: true,
        bridgeUrl: 'ws://192.168.1.42:9455',
        driverMode: DriverMode.remotePlayLan,
        consoleConnected: true,
        consoleName: 'Living Room PS5 (192.168.1.42)',
        discoveredConsoles: [
          DiscoveredConsole(
            host: '192.168.1.42',
            name: 'Living Room PS5',
            consoleType: ConsoleTargetType.ps5,
            isRegistered: true,
            isAwake: true,
          ),
        ],
      );

      final activeSession = ActiveSessionState(
        session: SessionView(
          id: 'sess_99f1c2e4',
          joinCode: 'K9M4X7',
          hostUserId: hostUser.id,
          peerUserId: remotePeer.id,
          status: 'active',
          driverMode: DriverMode.remotePlayLan,
          consoleType: ConsoleTargetType.ps5,
          consoleName: 'Living Room PS5',
          host: hostUser,
          peer: remotePeer,
        ),
        isHost: true,
        isStreaming: true,
        inputPaused: false,
        handshakeStep: HandshakeStep.ready,
        sasCode: '482917',
        cipherSuiteName: 'ChaCha20-Poly1305',
        transportKind: TransportKind.webrtcUdp,
      );

      final telemetry = _buildShowcaseTelemetry();
      final activeSnap = _buildActiveDualSenseSnapshot();

      final shots = <({String file, String route})>[
        (file: '01-welcome.png', route: '/welcome'),
        (file: '02-home-dashboard.png', route: '/home'),
        (file: '03-controller-test-lab.png', route: '/controller/test'),
        (file: '04-active-session-hud.png', route: '/session/active'),
        (file: '05-network-telemetry.png', route: '/diagnostics/network'),
        (file: '06-create-session.png', route: '/session/create'),
      ];

      for (final shot in shots) {
        final boundaryKey = GlobalKey();

        await tester.pumpWidget(
          ProviderScope(
            overrides: [
              settingsStoreProvider.overrideWithValue(InMemorySettingsStore()),
              authControllerProvider.overrideWith(
                (ref) => _ShowcaseAuthController(ref.watch(authServiceProvider), authState),
              ),
              friendsControllerProvider.overrideWith(
                (ref) => _ShowcaseFriendsController(ref.watch(friendServiceProvider), friendsState),
              ),
              controllerDeviceManagerProvider.overrideWithValue(
                _ShowcaseDeviceManager(const [dualSenseDevice]),
              ),
              connectedControllersProvider.overrideWith(
                (ref) => Stream<List<ConnectedControllerInfo>>.value(const [dualSenseDevice]),
              ),
              bridgeStatusProvider.overrideWith(
                (ref) => Stream<BridgeStatus>.value(bridgeStatus),
              ),
              activeSessionStateProvider.overrideWith(
                (ref) => Stream<ActiveSessionState>.value(activeSession),
              ),
              telemetrySnapshotProvider.overrideWith(
                (ref) => Stream<TelemetrySnapshot>.value(telemetry),
              ),
              controllerInputCaptureProvider.overrideWithValue(
                _ShowcaseCaptureService(activeSnap),
              ),
              virtualSnapshotProvider.overrideWith(
                (ref) => Stream<RawControllerSnapshot>.value(activeSnap),
              ),
            ],
            child: RepaintBoundary(
              key: boundaryKey,
              child: PsBridgeApp(
                key: ValueKey('shot-${shot.file}'),
                initialRoute: shot.route,
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();

        final boundary =
            boundaryKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;

        final pngBytes = await tester.runAsync(() async {
          final image = await boundary.toImage(pixelRatio: pixelRatio);
          final byteData = await image.toByteData(format: ui.ImageByteFormat.png);
          image.dispose();
          return byteData!.buffer.asUint8List();
        });

        expect(pngBytes, isNotNull);
        expect(pngBytes!.length, greaterThan(20000));

        await tester.runAsync(() async {
          await File('${docsDir.path}/${shot.file}').writeAsBytes(pngBytes, flush: true);
          if (artifactDir.existsSync()) {
            await File('${artifactDir.path}/${shot.file}').writeAsBytes(pngBytes, flush: true);
          }
        });
      }
    },
  );
}

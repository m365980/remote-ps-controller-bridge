import 'dart:async';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../input_capture/models.dart';
import '../../providers/app_providers.dart';
import '../../serialization/constants.dart';
import '../../serialization/models.dart';
import '../../session_management/models.dart';
import '../theme/ps_theme.dart';
import '../widgets/controller_painter.dart';
import '../widgets/ps_chrome.dart';
import '../widgets/status_badges.dart';

class ActiveSessionScreen extends ConsumerStatefulWidget {
  const ActiveSessionScreen({super.key});

  @override
  ConsumerState<ActiveSessionScreen> createState() =>
      _ActiveSessionScreenState();
}

class _ActiveSessionScreenState extends ConsumerState<ActiveSessionScreen> {
  StreamSubscription<Uint8List>? _nativeFrameSub;
  Offset? _localTouchNormalized;
  int _touchX = 960;
  int _touchY = 540;
  bool _touchActive = false;
  int _fallbackButtonPreviewMask = 0;

  @override
  void initState() {
    super.initState();
    // Subscribe to hardware binary frames (only fires when real BT/USB packets arrive,
    // zero periodic timers so widget tests pumpAndSettle deterministically).
    _nativeFrameSub = ref
        .read(controllerDeviceManagerProvider)
        .watchRawBinaryFrames()
        .listen((_) {
          if (mounted) setState(() {});
        });
  }

  @override
  void dispose() {
    _nativeFrameSub?.cancel();
    super.dispose();
  }

  void _pulseFallbackButton(int mask) {
    final coordinator = ref.read(sessionCoordinatorProvider);
    coordinator.injectFallbackButton(mask, true);
    setState(() => _fallbackButtonPreviewMask |= mask);
    Future<void>.delayed(const Duration(milliseconds: 140), () {
      coordinator.injectFallbackButton(mask, false);
      if (mounted) {
        setState(() => _fallbackButtonPreviewMask &= ~mask);
      }
    });
  }

  void _handleTouchpadGesture(Offset localPos, Size boxSize) {
    if (boxSize.width <= 0 || boxSize.height <= 0) return;
    final nx = (localPos.dx / boxSize.width).clamp(0.0, 1.0);
    final ny = (localPos.dy / boxSize.height).clamp(0.0, 1.0);
    final tx = (nx * kTouchpadMaxX).round();
    final ty = (ny * kTouchpadMaxYDualSense).round();
    ref
        .read(sessionCoordinatorProvider)
        .injectFallbackTouchpadSwipe(x: tx, y: ty);
    setState(() {
      _localTouchNormalized = Offset(nx, ny);
      _touchX = tx;
      _touchY = ty;
      _touchActive = true;
    });
  }

  List<String> _activeButtonLabels(int mask) {
    const table = <(String, int)>[
      ('×', PsButtons.cross),
      ('○', PsButtons.circle),
      ('□', PsButtons.square),
      ('△', PsButtons.triangle),
      ('L1', PsButtons.l1),
      ('R1', PsButtons.r1),
      ('L2', PsButtons.l2Digital),
      ('R2', PsButtons.r2Digital),
      ('L3', PsButtons.l3),
      ('R3', PsButtons.r3),
      ('UP', PsButtons.dpadUp),
      ('DOWN', PsButtons.dpadDown),
      ('LEFT', PsButtons.dpadLeft),
      ('RIGHT', PsButtons.dpadRight),
      ('OPT', PsButtons.options),
      ('SHARE', PsButtons.shareCreate),
      ('PS', PsButtons.psHome),
      ('TOUCH', PsButtons.touchpadClick),
      ('MUTE', PsButtons.micMute),
    ];
    return [
      for (final item in table)
        if ((mask & item.$2) != 0) item.$1,
    ];
  }

  @override
  Widget build(BuildContext context) {
    final session = ref.watch(activeSessionStateProvider).valueOrNull ??
        ref.read(sessionCoordinatorProvider).state;
    final telemetry = ref.watch(telemetrySnapshotProvider).valueOrNull ??
        ref.read(telemetryCollectorProvider).current;
    final bridge = ref.watch(bridgeStatusProvider).valueOrNull ??
        ref.read(bridgeControlClientProvider).status;
    final controllers =
        ref.watch(connectedControllersProvider).valueOrNull ?? const [];
    final virtualEnabled = ref.watch(virtualEnabledProvider);
    final virtualSnap = ref.watch(virtualSnapshotProvider).valueOrNull;
    final auth = ref.watch(authControllerProvider);
    final coordinator = ref.read(sessionCoordinatorProvider);

    final capture = ref.read(controllerInputCaptureProvider);
    final virtualSource = ref.read(virtualControllerSourceProvider);
    final rawBase = virtualEnabled
        ? (virtualSnap ?? virtualSource.currentSnapshot)
        : capture.latestSnapshot;

    final effectiveSnapshot = session.inputPaused
        ? RawControllerSnapshot.neutral(
            controllerType: rawBase.controllerType,
            batteryLevel: rawBase.batteryLevel,
            charging: rawBase.charging,
            isVirtual: rawBase.isVirtual,
          )
        : RawControllerSnapshot(
            buttons: rawBase.buttons | _fallbackButtonPreviewMask,
            leftStickX: rawBase.leftStickX,
            leftStickY: rawBase.leftStickY,
            rightStickX: rawBase.rightStickX,
            rightStickY: rawBase.rightStickY,
            l2Trigger: rawBase.l2Trigger,
            r2Trigger: rawBase.r2Trigger,
            touch0: _touchActive
                ? TouchPoint(active: true, id: 1, x: _touchX, y: _touchY)
                : rawBase.touch0,
            touch1: rawBase.touch1,
            gyro: rawBase.gyro,
            accel: rawBase.accel,
            controllerType: rawBase.controllerType,
            batteryLevel: rawBase.batteryLevel,
            charging: rawBase.charging,
            timestampUs: rawBase.timestampUs,
            isVirtual: rawBase.isVirtual,
          );

    final padConnected = controllers.isNotEmpty || virtualEnabled;
    final padTitle = session.session?.peer?.displayName ??
        (!session.isHost && auth.user != null
            ? auth.user!.displayName
            : 'Remote Player (User B)');
    final padSubtitle = controllers.isNotEmpty
        ? '${controllers.first.model.displayName} • ${controllers.first.batteryLabel}'
        : (virtualEnabled
              ? 'Virtual DualSense Injector • 100%'
              : 'DualSense / DS4 • Standby');

    final hostTitle = session.session?.consoleName ??
        bridge.consoleName ??
        session.session?.host?.displayName ??
        'PlayStation 5 Host';
    final hostConsoleLabel =
        (session.session?.consoleType ?? ConsoleTargetType.ps5).label;
    final hostDriverLabel =
        (session.session?.driverMode ?? bridge.driverMode).label;

    final rttTrend = telemetry.history
        .map((s) => s.pingMs)
        .toList(growable: false);
    final avgTrend = telemetry.history
        .map((s) => s.avgLatencyMs)
        .toList(growable: false);
    final lossTrend = telemetry.history
        .map((s) => s.packetLossPct)
        .toList(growable: false);
    final txTrend = telemetry.history
        .map((s) => s.txPps)
        .toList(growable: false);

    final pressedLabels = _activeButtonLabels(effectiveSnapshot.buttons);

    return PsAmbientScaffold(
      accentGlow: session.inputPaused ? PsColors.amber : PsColors.psBlue,
      appBar: AppBar(
        title: Text(
          session.session != null
              ? 'Session ${session.session!.joinCode}'
              : 'Active Session HUD',
        ),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 4),
            child: Center(
              child: PsStatusBadge(
                label: session.inputPaused
                    ? 'SAFE LOCK'
                    : (session.isStreaming ? 'LIVE 80B E2EE' : 'HUD STANDBY'),
                color: session.inputPaused
                    ? PsColors.amber
                    : (session.isStreaming ? PsColors.emerald : PsColors.cyan),
                icon: session.inputPaused
                    ? Icons.pause_circle_filled_rounded
                    : Icons.shield_rounded,
              ),
            ),
          ),
          IconButton(
            tooltip: 'Network Diagnostics',
            onPressed: () =>
                Navigator.of(context).pushNamed('/diagnostics/network'),
            icon: const Icon(Icons.insights_rounded),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // A. Dual-Peer Live Session Topology Header (User B <-> Link <-> User A)
            LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 780;
                final userBCard = PsPeerNodeCard(
                  roleLabel: 'USER B • REMOTE PLAYER',
                  title: padTitle,
                  subtitle: padSubtitle,
                  icon: Icons.sports_esports_rounded,
                  accent: PsColors.cyan,
                  connected: padConnected || session.isStreaming,
                  badgeText: session.inputPaused
                      ? 'INPUT PAUSED'
                      : (padConnected ? 'TX STREAM READY' : 'AWAITING PAD'),
                );

                final centerBridge = _CenterTopologyBridgeCard(
                  pingMs: telemetry.pingMs,
                  lossPct: telemetry.packetLossPct,
                  transportLabel: session.transportKind.label,
                  cipherSuite: session.cipherSuiteName,
                  sasCode: session.sasCode,
                );

                final userACard = PsPeerNodeCard(
                  roleLabel: 'USER A • CONSOLE HOST',
                  title: hostTitle,
                  subtitle: '$hostConsoleLabel • $hostDriverLabel',
                  icon: Icons.tv_rounded,
                  accent: PsColors.emerald,
                  connected:
                      bridge.connected ||
                      session.isStreaming ||
                      session.session != null,
                  badgeText: '120 ms Watchdog Armed',
                );

                if (wide) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 4, child: userBCard),
                      const SizedBox(width: 10),
                      Expanded(flex: 3, child: centerBridge),
                      const SizedBox(width: 10),
                      Expanded(flex: 4, child: userACard),
                    ],
                  );
                }
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    userBCard,
                    const SizedBox(height: 8),
                    centerBridge,
                    const SizedBox(height: 8),
                    userACard,
                  ],
                );
              },
            ),
            const SizedBox(height: 14),

            // C. High-Contrast 4-Metric Telemetry Strip
            LayoutBuilder(
              builder: (context, constraints) {
                final fourUp = constraints.maxWidth >= 700;
                final pingCard = PsMetricCard(
                  label: 'Ping',
                  value: telemetry.pingMs.toStringAsFixed(1),
                  unit: 'ms',
                  icon: Icons.network_ping_rounded,
                  accent: telemetry.pingMs < 40
                      ? PsColors.emerald
                      : PsColors.amber,
                  subtitle: 'Target < 40 ms',
                  trendValues: rttTrend,
                );
                final avgCard = PsMetricCard(
                  label: 'Avg RTT',
                  value: telemetry.avgLatencyMs.toStringAsFixed(1),
                  unit: 'ms',
                  icon: Icons.timeline_rounded,
                  accent: PsColors.cyan,
                  subtitle: 'EWMA α=0.125',
                  trendValues: avgTrend,
                );
                final lossCard = PsMetricCard(
                  label: 'Loss',
                  value: telemetry.packetLossPct.toStringAsFixed(1),
                  unit: '%',
                  icon: Icons.grain_rounded,
                  accent: telemetry.packetLossPct < 1.0
                      ? PsColors.emerald
                      : PsColors.crimson,
                  subtitle: '256-seq window',
                  trendValues: lossTrend,
                );
                final txCard = PsMetricCard(
                  label: 'Tx Rate',
                  value: telemetry.txPps.toStringAsFixed(0),
                  unit: 'Hz',
                  icon: Icons.bolt_rounded,
                  accent: PsColors.violet,
                  subtitle: '${telemetry.wireKbps.toStringAsFixed(1)} kbps wire',
                  trendValues: txTrend,
                );

                if (fourUp) {
                  return Row(
                    children: [
                      Expanded(child: pingCard),
                      const SizedBox(width: 10),
                      Expanded(child: avgCard),
                      const SizedBox(width: 10),
                      Expanded(child: lossCard),
                      const SizedBox(width: 10),
                      Expanded(child: txCard),
                    ],
                  );
                }
                return Column(
                  children: [
                    Row(
                      children: [
                        Expanded(child: pingCard),
                        const SizedBox(width: 8),
                        Expanded(child: avgCard),
                      ],
                    ),
                    const SizedBox(height: 8),
                    Row(
                      children: [
                        Expanded(child: lossCard),
                        const SizedBox(width: 8),
                        Expanded(child: txCard),
                      ],
                    ),
                  ],
                );
              },
            ),
            const SizedBox(height: 14),

            // B + D. Responsive 2-Column Esports Deck on Desktop, Stacked on Mobile
            LayoutBuilder(
              builder: (context, deckConstraints) {
                final twoColHud = deckConstraints.maxWidth >= 860;

                // B. Live Real-Time Input Activity Monitor
                final inputMonitorCard = PsSectionCard(
                  title: 'Live DualSense Input Activity Monitor',
                  subtitle:
                      'Real-time 52-byte physical state -> 80-byte AEAD wire payload preview',
                  icon: Icons.gamepad_rounded,
                  accent: PsColors.cyan,
                  trailing: PsStatusBadge(
                    label:
                        '0x${effectiveSnapshot.buttons.toRadixString(16).padLeft(6, '0').toUpperCase()}',
                    color: pressedLabels.isNotEmpty
                        ? PsColors.psGlow
                        : PsColors.textSecondary,
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final wide = constraints.maxWidth >= 620;
                      final schematicBox = Container(
                        height: 176,
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                          color: PsColors.bgDeep.withValues(alpha: 0.78),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: PsColors.surfaceBorder),
                        ),
                        child: CustomPaint(
                          painter: ControllerSchematicPainter(
                            snapshot: effectiveSnapshot,
                            compact: true,
                          ),
                          size: Size.infinite,
                        ),
                      );

                      final liveTelemetrySide = Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          const Text(
                            'ACTIVE BUTTONS & TRIGGERS',
                            style: PsTextStyles.monoLabel,
                          ),
                          const SizedBox(height: 8),
                          if (pressedLabels.isEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 10,
                                vertical: 8,
                              ),
                              decoration: BoxDecoration(
                                color: PsColors.bgDeep.withValues(alpha: 0.65),
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(
                                  color: PsColors.surfaceBorder,
                                ),
                              ),
                              child: Text(
                                session.inputPaused
                                    ? 'ZEROED SAFE HEARTBEAT ACTIVE'
                                    : 'NEUTRAL IDLE • READY FOR INPUT',
                                style: PsTextStyles.monoLabel.copyWith(
                                  color: session.inputPaused
                                      ? PsColors.amber
                                      : PsColors.textSecondary,
                                ),
                              ),
                            )
                          else
                            Wrap(
                              spacing: 6,
                              runSpacing: 6,
                              children: [
                                for (final b in pressedLabels)
                                  PsStatusBadge(label: b, color: PsColors.cyan),
                              ],
                            ),
                          const SizedBox(height: 10),
                          _AnalogMeterBar(
                            label: 'L2 TRIGGER',
                            raw: effectiveSnapshot.l2Trigger,
                            color: PsColors.cyan,
                          ),
                          const SizedBox(height: 8),
                          _AnalogMeterBar(
                            label: 'R2 TRIGGER',
                            raw: effectiveSnapshot.r2Trigger,
                            color: PsColors.emerald,
                          ),
                          const SizedBox(height: 8),
                          Row(
                            children: [
                              Expanded(
                                child: Text(
                                  'LX ${effectiveSnapshot.leftStickX} / LY ${effectiveSnapshot.leftStickY}',
                                  style: PsTextStyles.monoLabel,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'RX ${effectiveSnapshot.rightStickX} / RY ${effectiveSnapshot.rightStickY}',
                                  textAlign: TextAlign.end,
                                  style: PsTextStyles.monoLabel,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ],
                          ),
                        ],
                      );

                      if (wide) {
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.center,
                          children: [
                            Expanded(flex: 6, child: schematicBox),
                            const SizedBox(width: 14),
                            Expanded(flex: 5, child: liveTelemetrySide),
                          ],
                        );
                      }
                      return Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          schematicBox,
                          const SizedBox(height: 12),
                          liveTelemetrySide,
                        ],
                      );
                    },
                  ),
                );

                // D1. Safety Lockdown Card (Pause / Neutralize Inputs)
                final safetyCard = PsGlassCard(
                  accentColor: session.inputPaused
                      ? PsColors.amber
                      : PsColors.surfaceBorder,
                  padding: const EdgeInsets.all(14),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      if (session.inputPaused)
                        Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: PsColors.amber.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: PsColors.amber.withValues(alpha: 0.65),
                            ),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.warning_amber_rounded,
                                color: PsColors.amber,
                                size: 18,
                              ),
                              SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'INPUT STREAM LOCKED IN NEUTRAL',
                                  style: TextStyle(
                                    color: PsColors.amber,
                                    fontWeight: FontWeight.w800,
                                    fontSize: 12,
                                    letterSpacing: 0.6,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      SwitchListTile(
                        contentPadding: EdgeInsets.zero,
                        secondary: Container(
                          padding: const EdgeInsets.all(8),
                          decoration: BoxDecoration(
                            color:
                                (session.inputPaused
                                        ? PsColors.amber
                                        : PsColors.cyan)
                                    .withValues(alpha: 0.15),
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: Icon(
                            session.inputPaused
                                ? Icons.lock_rounded
                                : Icons.health_and_safety_rounded,
                            color: session.inputPaused
                                ? PsColors.amber
                                : PsColors.cyan,
                          ),
                        ),
                        title: const Text(
                          'Pause / Neutralize Inputs',
                          style: TextStyle(fontWeight: FontWeight.w700),
                        ),
                        subtitle: const Text(
                          'Immediately transmits zeroed neutral keepalive frames to prevent stuck inputs',
                          style: TextStyle(
                            color: PsColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        value: session.inputPaused,
                        onChanged: coordinator.setInputPaused,
                      ),
                    ],
                  ),
                );

                // D2. Interactive Capacitive Touchpad & Fallback Console Controls
                final fallbackCard = PsSectionCard(
                  title: 'Fallback Console Controls & Capacitive Touchpad',
                  subtitle:
                      'Swipe/tap 1920×1080 DualSense touchpad or trigger OS-intercepted system keys',
                  icon: Icons.touch_app_rounded,
                  accent: PsColors.psBlue,
                  trailing: PsStatusBadge(
                    label: _touchActive
                        ? 'XY ($_touchX, $_touchY)'
                        : '1920 × 1080 PAD',
                    color: _touchActive
                        ? PsColors.cyan
                        : PsColors.textSecondary,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LayoutBuilder(
                        builder: (context, constraints) {
                          const padHeight = 96.0;
                          final boxSize = Size(
                            constraints.maxWidth,
                            padHeight,
                          );
                          return GestureDetector(
                            behavior: HitTestBehavior.opaque,
                            onTapDown: (d) =>
                                _handleTouchpadGesture(d.localPosition, boxSize),
                            onPanStart: (d) =>
                                _handleTouchpadGesture(d.localPosition, boxSize),
                            onPanUpdate: (d) =>
                                _handleTouchpadGesture(d.localPosition, boxSize),
                            onPanEnd: (_) {
                              if (mounted) setState(() => _touchActive = false);
                            },
                            child: Container(
                              height: padHeight,
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                              ),
                              decoration: BoxDecoration(
                                color: PsColors.bgDeep,
                                borderRadius: BorderRadius.circular(14),
                                border: Border.all(
                                  color: _touchActive
                                      ? PsColors.cyan
                                      : PsColors.borderHighlight,
                                  width: _touchActive ? 1.6 : 1.0,
                                ),
                              ),
                              child: CustomPaint(
                                painter: _CapacitiveTouchpadSurfacePainter(
                                  normalizedTouch: _localTouchNormalized,
                                  active: _touchActive,
                                ),
                                child: Center(
                                  child: Text(
                                    _touchActive
                                        ? 'TOUCH0 ACTIVE • ($_touchX, $_touchY)'
                                        : 'DRAG OR TAP TO SWIPE DUALSENSE CAPACITIVE TOUCHPAD',
                                    textAlign: TextAlign.center,
                                    style: PsTextStyles.monoLabel.copyWith(
                                      color: _touchActive
                                          ? PsColors.cyan
                                          : PsColors.textMuted,
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                      const SizedBox(height: 10),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final fourCols = constraints.maxWidth >= 640;
                          final itemWidth = fourCols
                              ? (constraints.maxWidth - 24) / 4
                              : (constraints.maxWidth - 8) / 2;
                          return Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              SizedBox(
                                width: itemWidth,
                                child: OutlinedButton.icon(
                                  onPressed: () =>
                                      _pulseFallbackButton(PsButtons.psHome),
                                  icon: const Icon(
                                    Icons.home_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('PS Home'),
                                ),
                              ),
                              SizedBox(
                                width: itemWidth,
                                child: OutlinedButton.icon(
                                  onPressed: () {
                                    coordinator.injectFallbackTouchpadSwipe(
                                      x: _touchX,
                                      y: _touchY,
                                    );
                                    _pulseFallbackButton(
                                      PsButtons.touchpadClick,
                                    );
                                  },
                                  icon: const Icon(
                                    Icons.touch_app_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Touchpad Click'),
                                ),
                              ),
                              SizedBox(
                                width: itemWidth,
                                child: OutlinedButton.icon(
                                  onPressed: () =>
                                      _pulseFallbackButton(PsButtons.options),
                                  icon: const Icon(
                                    Icons.menu_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Options'),
                                ),
                              ),
                              SizedBox(
                                width: itemWidth,
                                child: OutlinedButton.icon(
                                  onPressed: () => _pulseFallbackButton(
                                    PsButtons.shareCreate,
                                  ),
                                  icon: const Icon(
                                    Icons.ios_share_rounded,
                                    size: 18,
                                  ),
                                  label: const Text('Share / Create'),
                                ),
                              ),
                            ],
                          );
                        },
                      ),
                    ],
                  ),
                );

                if (twoColHud) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 11, child: inputMonitorCard),
                      const SizedBox(width: 14),
                      Expanded(
                        flex: 10,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            safetyCard,
                            const SizedBox(height: 12),
                            fallbackCard,
                          ],
                        ),
                      ),
                    ],
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    inputMonitorCard,
                    const SizedBox(height: 14),
                    safetyCard,
                    const SizedBox(height: 14),
                    fallbackCard,
                  ],
                );
              },
            ),
            const SizedBox(height: 18),

            // Destructive Disconnect Session CTA
            PsPrimaryButton(
              label: 'Disconnect Session',
              icon: Icons.call_end_rounded,
              isDestructive: true,
              onPressed: () async {
                await coordinator.disconnect();
                if (context.mounted) {
                  Navigator.of(context).popUntil((route) => route.isFirst);
                }
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _CenterTopologyBridgeCard extends StatelessWidget {
  const _CenterTopologyBridgeCard({
    required this.pingMs,
    required this.lossPct,
    required this.transportLabel,
    required this.cipherSuite,
    required this.sasCode,
  });

  final double pingMs;
  final double lossPct;
  final String transportLabel;
  final String cipherSuite;
  final String? sasCode;

  @override
  Widget build(BuildContext context) {
    return PsGlassCard(
      accentColor: PsColors.psBlue,
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          PsSignalBars(pingMs: pingMs, lossPct: lossPct),
          const SizedBox(height: 10),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            alignment: WrapAlignment.center,
            children: [
              PsStatusBadge(
                label: transportLabel,
                color: PsColors.cyan,
                icon: Icons.swap_horiz_rounded,
              ),
              PsStatusBadge(
                label: cipherSuite,
                color: PsColors.emerald,
                icon: Icons.lock_rounded,
              ),
              PsStatusBadge(
                label: sasCode != null ? 'SAS $sasCode' : 'X25519 E2EE',
                color: PsColors.violet,
                icon: Icons.verified_user_rounded,
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _AnalogMeterBar extends StatelessWidget {
  const _AnalogMeterBar({
    required this.label,
    required this.raw,
    required this.color,
  });

  final String label;
  final int raw;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final pct = ((raw / 255.0) * 100).round();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(label, style: PsTextStyles.monoLabel),
            Text(
              '$raw / 255 ($pct%)',
              style: PsTextStyles.monoLabel.copyWith(color: color),
            ),
          ],
        ),
        const SizedBox(height: 4),
        ClipRRect(
          borderRadius: BorderRadius.circular(5),
          child: LinearProgressIndicator(
            value: (raw / 255.0).clamp(0.0, 1.0),
            minHeight: 7,
            backgroundColor: PsColors.bgDeep,
            valueColor: AlwaysStoppedAnimation<Color>(color),
          ),
        ),
      ],
    );
  }
}

class _CapacitiveTouchpadSurfacePainter extends CustomPainter {
  const _CapacitiveTouchpadSurfacePainter({
    required this.normalizedTouch,
    required this.active,
  });

  final Offset? normalizedTouch;
  final bool active;

  @override
  void paint(Canvas canvas, Size size) {
    // DualSense lightbar edge accents
    final edgePaint = Paint()
      ..color = (active ? PsColors.cyan : PsColors.psBlue).withValues(
        alpha: active ? 0.85 : 0.4,
      )
      ..strokeWidth = 3.0
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      const Offset(2, 14),
      Offset(2, size.height - 14),
      edgePaint,
    );
    canvas.drawLine(
      Offset(size.width - 2, 14),
      Offset(size.width - 2, size.height - 14),
      edgePaint,
    );

    // Subtle capacitive micro-dot matrix
    final dotPaint = Paint()
      ..color = PsColors.surfaceBorder.withValues(alpha: 0.65);
    const step = 18.0;
    for (double x = 18; x < size.width - 12; x += step) {
      for (double y = 16; y < size.height - 12; y += step) {
        canvas.drawCircle(Offset(x, y), 1.1, dotPaint);
      }
    }

    final pt = normalizedTouch;
    if (pt == null) return;
    final pos = Offset(pt.dx * size.width, pt.dy * size.height);
    final accent = active ? PsColors.cyan : PsColors.textMuted;

    // Crosshair lines
    final hairPaint = Paint()
      ..color = accent.withValues(alpha: active ? 0.35 : 0.16)
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(0, pos.dy), Offset(size.width, pos.dy), hairPaint);
    canvas.drawLine(Offset(pos.dx, 0), Offset(pos.dx, size.height), hairPaint);

    // Touch ripple halo
    canvas.drawCircle(
      pos,
      active ? 18 : 12,
      Paint()
        ..color = accent.withValues(alpha: active ? 0.22 : 0.1)
        ..style = PaintingStyle.fill,
    );
    canvas.drawCircle(
      pos,
      active ? 18 : 12,
      Paint()
        ..color = accent.withValues(alpha: active ? 0.8 : 0.35)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    canvas.drawCircle(pos, 4.5, Paint()..color = accent);
  }

  @override
  bool shouldRepaint(covariant _CapacitiveTouchpadSurfacePainter oldDelegate) =>
      oldDelegate.normalizedTouch != normalizedTouch ||
      oldDelegate.active != active;
}

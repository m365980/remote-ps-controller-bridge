import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bluetooth_controller/controller_device_manager.dart';
import '../../input_capture/controller_input_capture.dart';
import '../../input_capture/models.dart';
import '../../input_capture/virtual_controller.dart';
import '../../providers/app_providers.dart';
import '../../serialization/constants.dart';
import '../../serialization/models.dart';
import '../theme/ps_theme.dart';
import '../widgets/controller_painter.dart';
import '../widgets/ps_chrome.dart';
import '../widgets/status_badges.dart';

class ControllerTestScreen extends ConsumerStatefulWidget {
  const ControllerTestScreen({super.key});

  @override
  ConsumerState<ControllerTestScreen> createState() =>
      _ControllerTestScreenState();
}

class _ControllerTestScreenState extends ConsumerState<ControllerTestScreen> {
  bool _autoSweep = false;

  int _countPressedButtons(int mask) {
    var count = 0;
    var v = mask & kActiveButtonMask;
    while (v != 0) {
      count += v & 1;
      v >>= 1;
    }
    return count;
  }

  @override
  Widget build(BuildContext context) {
    final virtualEnabled = ref.watch(virtualEnabledProvider);
    final virtualSource = ref.read(virtualControllerSourceProvider);
    final capture = ref.read(controllerInputCaptureProvider);
    final deviceManager = ref.read(controllerDeviceManagerProvider);
    final virtualSnap = ref.watch(virtualSnapshotProvider).valueOrNull;

    final snapshot = virtualEnabled
        ? (virtualSnap ?? virtualSource.currentSnapshot)
        : capture.latestSnapshot;

    final hz = capture.measuredPollingHz;
    final pressedCount = _countPressedButtons(snapshot.buttons);
    final bitmaskHex =
        '0x${(snapshot.buttons & kActiveButtonMask).toRadixString(16).padLeft(6, '0').toUpperCase()}';

    return PsAmbientScaffold(
      accentGlow: PsColors.cyan,
      appBar: AppBar(
        title: const Text('Controller Testing'),
        actions: [
          IconButton(
            tooltip: 'Controller Pairing',
            onPressed: () =>
                Navigator.of(context).pushNamed('/controller/connect'),
            icon: const Icon(Icons.bluetooth_rounded),
          ),
          Padding(
            padding: const EdgeInsets.only(right: 14),
            child: Center(
              child: PsStatusBadge(
                label: '${hz.toStringAsFixed(0)} Hz',
                color: hz >= 50 ? PsColors.emerald : PsColors.cyan,
                pulsing: hz >= 50,
              ),
            ),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 740;
          final horizontalPad = isWide ? 24.0 : 16.0;

          // NOTE: Keep this vertical ListView as the FIRST Scrollable in the
          // screen tree so Test 5 (`find.byType(Scrollable).first`) scrolls cleanly!
          return ListView(
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              12,
              horizontalPad,
              28,
            ),
            children: [
              _TelemetryRibbon(
                hz: hz,
                modelLabel: ControllerType.displayName(snapshot.controllerType),
                isVirtual: virtualEnabled || snapshot.isVirtual,
                bitmaskHex: bitmaskHex,
                l2Pct: ((snapshot.l2Trigger / 255.0) * 100).round(),
                r2Pct: ((snapshot.r2Trigger / 255.0) * 100).round(),
                isWide: isWide,
              ),
              const SizedBox(height: 14),

              // Sculpted DualSense Centerpiece Schematic
              PsGlassCard(
                accentColor: PsColors.cyan,
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Wrap(
                      spacing: 8,
                      runSpacing: 6,
                      alignment: WrapAlignment.spaceBetween,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(
                              Icons.sports_esports_rounded,
                              color: PsColors.cyan,
                              size: 18,
                            ),
                            const SizedBox(width: 8),
                            Flexible(
                              child: Text(
                                'LIVE DUALSENSE SCHEMATIC',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: PsTextStyles.monoLabel.copyWith(
                                  color: PsColors.textPrimary,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ],
                        ),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            PsStatusBadge(
                              label: pressedCount == 0
                                  ? 'Neutral'
                                  : '$pressedCount Active',
                              color: pressedCount == 0
                                  ? PsColors.textSecondary
                                  : PsColors.emerald,
                            ),
                            PsStatusBadge(
                              label: snapshot.batteryLevel == kBatteryUnknown
                                  ? '52B Wire Frame'
                                  : 'Bat ${snapshot.batteryLevel}%',
                              color: PsColors.cyan,
                            ),
                          ],
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    Container(
                      height: isWide ? 275 : 235,
                      padding: const EdgeInsets.all(8),
                      decoration: BoxDecoration(
                        gradient: RadialGradient(
                          center: Alignment.center,
                          radius: 0.85,
                          colors: [
                            PsColors.psBlue.withValues(alpha: 0.16),
                            PsColors.bgDeep.withValues(alpha: 0.85),
                          ],
                        ),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: PsColors.surfaceBorder.withValues(alpha: 0.9),
                        ),
                      ),
                      child: CustomPaint(
                        painter: ControllerSchematicPainter(snapshot: snapshot),
                        size: Size.infinite,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),

              // Interactive Capacitive Touchpad + L/R Stick & Trigger Precision Readouts
              if (isWide)
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _InteractiveTouchpadCard(
                        snapshot: snapshot,
                        virtualEnabled: virtualEnabled,
                        virtualSource: virtualSource,
                        capture: capture,
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(
                      child: _SticksAndTriggersPrecisionCard(
                        snapshot: snapshot,
                      ),
                    ),
                  ],
                )
              else ...[
                _InteractiveTouchpadCard(
                  snapshot: snapshot,
                  virtualEnabled: virtualEnabled,
                  virtualSource: virtualSource,
                  capture: capture,
                ),
                const SizedBox(height: 14),
                _SticksAndTriggersPrecisionCard(snapshot: snapshot),
              ],
              const SizedBox(height: 14),

              // 6-Axis IMU (Gyro & Accelerometer) with ImuHorizonPainter
              PsSectionCard(
                title: '6-Axis IMU (Gyro & Accelerometer)',
                subtitle: '±2000 deg/s Angular Velocity • ±8G Linear Accel',
                icon: Icons.explore_rounded,
                accent: PsColors.violet,
                child: isWide
                    ? Row(
                        crossAxisAlignment: CrossAxisAlignment.center,
                        children: [
                          _ImuHorizonBox(snapshot: snapshot),
                          const SizedBox(width: 18),
                          Expanded(child: _ImuBarsColumn(snapshot: snapshot)),
                        ],
                      )
                    : Column(
                        children: [
                          _ImuHorizonBox(snapshot: snapshot),
                          const SizedBox(height: 14),
                          _ImuBarsColumn(snapshot: snapshot),
                        ],
                      ),
              ),
              const SizedBox(height: 14),

              // Haptic Rumble Test Bench
              _HapticRumbleBenchCard(deviceManager: deviceManager),
              const SizedBox(height: 14),

              // Virtual Test Controller Injector Interactive Deck
              PsSectionCard(
                title: 'Virtual Test Controller Injector',
                subtitle:
                    'Interactive button, trigger, stick, and auto-sweep synthesizer',
                icon: Icons.tune_rounded,
                accent: virtualEnabled ? PsColors.emerald : PsColors.cyan,
                trailing: Switch(
                  value: virtualEnabled,
                  onChanged: (value) {
                    virtualSource.setEnabled(value);
                    ref.read(virtualEnabledProvider.notifier).state = value;
                    if (!value) setState(() => _autoSweep = false);
                  },
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: PsColors.bgDeep.withValues(alpha: 0.55),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(color: PsColors.surfaceBorder),
                      ),
                      child: Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Auto-Sweep Demo',
                                  style: TextStyle(
                                    fontWeight: FontWeight.w700,
                                    fontSize: 13.5,
                                    color: PsColors.textPrimary,
                                  ),
                                ),
                                SizedBox(height: 2),
                                Text(
                                  'Continuously sweeps sticks, triggers, 2-finger touchpad & 6-axis IMU',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: PsColors.textSecondary,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 10),
                          Switch(
                            value: _autoSweep,
                            onChanged: virtualEnabled
                                ? (v) {
                                    setState(() => _autoSweep = v);
                                    virtualSource.setAutoSweep(v);
                                  }
                                : null,
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 12),
                    const Text(
                      'DIGITAL BUTTON MATRIX',
                      style: PsTextStyles.monoLabel,
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final entry in const [
                          ('× Cross', PsButtons.cross),
                          ('○ Circle', PsButtons.circle),
                          ('□ Square', PsButtons.square),
                          ('△ Triangle', PsButtons.triangle),
                          ('Up', PsButtons.dpadUp),
                          ('Down', PsButtons.dpadDown),
                          ('Left', PsButtons.dpadLeft),
                          ('Right', PsButtons.dpadRight),
                          ('L1', PsButtons.l1),
                          ('R1', PsButtons.r1),
                          ('L3', PsButtons.l3),
                          ('R3', PsButtons.r3),
                          ('Options', PsButtons.options),
                          ('Create', PsButtons.shareCreate),
                          ('PS', PsButtons.psHome),
                          ('Pad Click', PsButtons.touchpadClick),
                          ('Mute', PsButtons.micMute),
                          ('FN-L', PsButtons.edgeFnL),
                          ('PD-L', PsButtons.edgePaddleL),
                          ('PD-R', PsButtons.edgePaddleR),
                          ('FN-R', PsButtons.edgeFnR),
                        ])
                          FilterChip(
                            label: Text(
                              entry.$1,
                              style: const TextStyle(
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                            selected: (snapshot.buttons & entry.$2) != 0,
                            onSelected: virtualEnabled
                                ? (pressed) =>
                                    virtualSource.setButton(entry.$2, pressed)
                                : null,
                          ),
                      ],
                    ),
                    const SizedBox(height: 14),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'L2 ANALOG: ${snapshot.l2Trigger}',
                                style: PsTextStyles.monoLabel,
                              ),
                              Slider(
                                min: 0,
                                max: 255,
                                value: snapshot.l2Trigger.toDouble(),
                                onChanged: virtualEnabled
                                    ? (v) => virtualSource.setTriggers(
                                          l2: v.round(),
                                        )
                                    : null,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'R2 ANALOG: ${snapshot.r2Trigger}',
                                style: PsTextStyles.monoLabel,
                              ),
                              Slider(
                                min: 0,
                                max: 255,
                                value: snapshot.r2Trigger.toDouble(),
                                onChanged: virtualEnabled
                                    ? (v) => virtualSource.setTriggers(
                                          r2: v.round(),
                                        )
                                    : null,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'LEFT STICK X: ${snapshot.leftStickX}',
                                style: PsTextStyles.monoLabel,
                              ),
                              Slider(
                                min: kStickMin.toDouble(),
                                max: kStickMax.toDouble(),
                                value: snapshot.leftStickX
                                    .clamp(kStickMin, kStickMax)
                                    .toDouble(),
                                onChanged: virtualEnabled
                                    ? (v) => virtualSource.setLeftStick(
                                          v.round(),
                                          snapshot.leftStickY,
                                        )
                                    : null,
                              ),
                            ],
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'RIGHT STICK X: ${snapshot.rightStickX}',
                                style: PsTextStyles.monoLabel,
                              ),
                              Slider(
                                min: kStickMin.toDouble(),
                                max: kStickMax.toDouble(),
                                value: snapshot.rightStickX
                                    .clamp(kStickMin, kStickMax)
                                    .toDouble(),
                                onChanged: virtualEnabled
                                    ? (v) => virtualSource.setRightStick(
                                          v.round(),
                                          snapshot.rightStickY,
                                        )
                                    : null,
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 10,
                      runSpacing: 8,
                      children: [
                        OutlinedButton.icon(
                          onPressed: virtualEnabled
                              ? () {
                                  virtualSource.setTouch0(
                                    const TouchPoint(
                                      active: true,
                                      id: 1,
                                      x: 960,
                                      y: 540,
                                    ),
                                  );
                                }
                              : null,
                          icon: const Icon(Icons.touch_app_rounded, size: 17),
                          label: const Text('Touch Center (960, 540)'),
                        ),
                        OutlinedButton.icon(
                          onPressed: virtualEnabled
                              ? () {
                                  setState(() => _autoSweep = false);
                                  virtualSource.setAutoSweep(false);
                                  virtualSource.resetNeutral();
                                }
                              : null,
                          icon: const Icon(Icons.restart_alt_rounded, size: 17),
                          label: const Text('Reset Neutral State'),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _TelemetryRibbon extends StatelessWidget {
  const _TelemetryRibbon({
    required this.hz,
    required this.modelLabel,
    required this.isVirtual,
    required this.bitmaskHex,
    required this.l2Pct,
    required this.r2Pct,
    required this.isWide,
  });

  final double hz;
  final String modelLabel;
  final bool isVirtual;
  final String bitmaskHex;
  final int l2Pct;
  final int r2Pct;
  final bool isWide;

  @override
  Widget build(BuildContext context) {
    final cards = [
      PsMetricCard(
        label: 'Polling Rate',
        value: hz.toStringAsFixed(0),
        unit: 'Hz',
        accent: hz >= 50 ? PsColors.emerald : PsColors.cyan,
        subtitle: isVirtual ? 'Virtual Synthesizer' : 'Native HID Stream',
        icon: Icons.speed_rounded,
      ),
      PsMetricCard(
        label: 'Active Model',
        value: modelLabel,
        accent: PsColors.psBlue,
        subtitle: isVirtual ? 'Software Injector' : 'Bluetooth / USB-C',
        icon: Icons.gamepad_rounded,
      ),
      PsMetricCard(
        label: 'Button Bitmask',
        value: bitmaskHex,
        accent: PsColors.violet,
        subtitle: '23 Active Bits (uint32)',
        icon: Icons.tag_rounded,
      ),
      PsMetricCard(
        label: 'L2 / R2 Analog',
        value: '$l2Pct% / $r2Pct%',
        accent: PsColors.emerald,
        subtitle: '8-bit Adaptive Range',
        icon: Icons.tune_rounded,
      ),
    ];

    if (isWide) {
      return Row(
        children: [
          for (var i = 0; i < cards.length; i++) ...[
            Expanded(child: cards[i]),
            if (i < cards.length - 1) const SizedBox(width: 10),
          ],
        ],
      );
    }

    return Column(
      children: [
        Row(
          children: [
            Expanded(child: cards[0]),
            const SizedBox(width: 10),
            Expanded(child: cards[1]),
          ],
        ),
        const SizedBox(height: 10),
        Row(
          children: [
            Expanded(child: cards[2]),
            const SizedBox(width: 10),
            Expanded(child: cards[3]),
          ],
        ),
      ],
    );
  }
}

class _InteractiveTouchpadCard extends StatelessWidget {
  const _InteractiveTouchpadCard({
    required this.snapshot,
    required this.virtualEnabled,
    required this.virtualSource,
    required this.capture,
  });

  final RawControllerSnapshot snapshot;
  final bool virtualEnabled;
  final VirtualTestControllerSource virtualSource;
  final IControllerInputCapture capture;

  void _injectTouchAt(Offset local, Size boxSize) {
    if (boxSize.width <= 0 || boxSize.height <= 0) return;
    final x = ((local.dx / boxSize.width) * kTouchpadMaxX)
        .round()
        .clamp(0, kTouchpadMaxX);
    final y = ((local.dy / boxSize.height) * kTouchpadMaxYDualSense)
        .round()
        .clamp(0, kTouchpadMaxYDualSense);

    if (virtualEnabled) {
      virtualSource.setTouch0(
        TouchPoint(active: true, id: 1, x: x, y: y),
      );
    } else {
      capture.triggerFallbackTouchpadSwipe(x: x, y: y);
    }
  }

  void _releaseTouch() {
    if (virtualEnabled) {
      virtualSource.setTouch0(TouchPoint.inactive);
    }
  }

  @override
  Widget build(BuildContext context) {
    final t0 = snapshot.touch0;
    final t1 = snapshot.touch1;

    return PsSectionCard(
      title: 'Capacitive Touchpad (1920 × 1080)',
      subtitle: virtualEnabled
          ? 'Drag across pad surface to inject live T0 coordinates'
          : '2-finger multi-touch coordinate inspector',
      icon: Icons.touch_app_rounded,
      accent: PsColors.cyan,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          LayoutBuilder(
            builder: (context, box) {
              final padSize = Size(box.maxWidth, 136);
              return GestureDetector(
                behavior: HitTestBehavior.opaque,
                onTapDown: (d) => _injectTouchAt(d.localPosition, padSize),
                onTapUp: (_) => _releaseTouch(),
                onPanStart: (d) => _injectTouchAt(d.localPosition, padSize),
                onPanUpdate: (d) => _injectTouchAt(d.localPosition, padSize),
                onPanEnd: (_) => _releaseTouch(),
                child: Container(
                  height: 136,
                  decoration: BoxDecoration(
                    color: PsColors.bgDeep,
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: t0.active || t1.active
                          ? PsColors.cyan
                          : PsColors.surfaceBorder,
                      width: t0.active || t1.active ? 1.6 : 1.0,
                    ),
                  ),
                  child: CustomPaint(
                    painter: _TouchpadSurfacePainter(touch0: t0, touch1: t1),
                    size: Size.infinite,
                  ),
                ),
              );
            },
          ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: _CoordReadoutPill(
                  tag: 'T0',
                  color: PsColors.cyan,
                  point: t0,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: _CoordReadoutPill(
                  tag: 'T1',
                  color: PsColors.emerald,
                  point: t1,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _TouchpadSurfacePainter extends CustomPainter {
  const _TouchpadSurfacePainter({
    required this.touch0,
    required this.touch1,
  });

  final TouchPoint touch0;
  final TouchPoint touch1;

  @override
  void paint(Canvas canvas, Size size) {
    final dotPaint = Paint()
      ..color = PsColors.surfaceBorder.withValues(alpha: 0.45);
    const spacing = 18.0;
    for (var x = spacing; x < size.width; x += spacing) {
      for (var y = spacing; y < size.height; y += spacing) {
        canvas.drawCircle(Offset(x, y), 1.0, dotPaint);
      }
    }

    // Center divider tick
    canvas.drawLine(
      Offset(size.width / 2, 0),
      Offset(size.width / 2, 12),
      Paint()
        ..color = PsColors.surfaceBorder
        ..strokeWidth = 1.5,
    );

    _drawFinger(canvas, size, touch0, PsColors.cyan);
    _drawFinger(canvas, size, touch1, PsColors.emerald);
  }

  void _drawFinger(Canvas canvas, Size size, TouchPoint p, Color color) {
    if (!p.active) return;
    final px = (p.x / kTouchpadMaxX).clamp(0.0, 1.0) * size.width;
    final py = (p.y / kTouchpadMaxYDualSense).clamp(0.0, 1.0) * size.height;
    final center = Offset(px, py);

    final guidePaint = Paint()
      ..color = color.withValues(alpha: 0.25)
      ..strokeWidth = 1.0;
    canvas.drawLine(Offset(px, 0), Offset(px, size.height), guidePaint);
    canvas.drawLine(Offset(0, py), Offset(size.width, py), guidePaint);

    canvas.drawCircle(
      center,
      16,
      Paint()..color = color.withValues(alpha: 0.18),
    );
    canvas.drawCircle(
      center,
      11,
      Paint()
        ..color = color
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.6,
    );
    canvas.drawCircle(center, 4.5, Paint()..color = color);
  }

  @override
  bool shouldRepaint(covariant _TouchpadSurfacePainter oldDelegate) =>
      oldDelegate.touch0 != touch0 || oldDelegate.touch1 != touch1;
}

class _CoordReadoutPill extends StatelessWidget {
  const _CoordReadoutPill({
    required this.tag,
    required this.color,
    required this.point,
  });

  final String tag;
  final Color color;
  final TouchPoint point;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
      decoration: BoxDecoration(
        color: PsColors.bgDeep.withValues(alpha: 0.7),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(
          color: point.active
              ? color.withValues(alpha: 0.5)
              : PsColors.surfaceBorder,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 8,
            height: 8,
            decoration: BoxDecoration(
              color: point.active ? color : PsColors.textMuted,
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 7),
          Expanded(
            child: Text(
              point.active ? '$tag (${point.x}, ${point.y})' : '$tag IDLE',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PsTextStyles.monoLabel.copyWith(
                color: point.active ? color : PsColors.textSecondary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _SticksAndTriggersPrecisionCard extends StatelessWidget {
  const _SticksAndTriggersPrecisionCard({required this.snapshot});

  final RawControllerSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    return PsSectionCard(
      title: 'Sticks & Triggers Precision',
      subtitle: '16-bit Signed Axes (±32767) & 8-bit Triggers (0..255)',
      icon: Icons.control_camera_rounded,
      accent: PsColors.emerald,
      child: Column(
        children: [
          _SignedAxisRow(
            label: 'LX',
            value: snapshot.leftStickX,
            maxAbs: kStickMax,
            color: PsColors.cyan,
          ),
          _SignedAxisRow(
            label: 'LY',
            value: snapshot.leftStickY,
            maxAbs: kStickMax,
            color: PsColors.cyan,
          ),
          const SizedBox(height: 6),
          _SignedAxisRow(
            label: 'RX',
            value: snapshot.rightStickX,
            maxAbs: kStickMax,
            color: PsColors.violet,
          ),
          _SignedAxisRow(
            label: 'RY',
            value: snapshot.rightStickY,
            maxAbs: kStickMax,
            color: PsColors.violet,
          ),
          const Divider(height: 18),
          _TriggerBarRow(
            label: 'L2',
            value: snapshot.l2Trigger,
            color: PsColors.emerald,
          ),
          const SizedBox(height: 6),
          _TriggerBarRow(
            label: 'R2',
            value: snapshot.r2Trigger,
            color: PsColors.psBlue,
          ),
        ],
      ),
    );
  }
}

class _ImuHorizonBox extends StatelessWidget {
  const _ImuHorizonBox({required this.snapshot});

  final RawControllerSnapshot snapshot;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: 156,
      height: 156,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: PsColors.bgDeep,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: PsColors.surfaceBorder),
      ),
      child: CustomPaint(
        painter: ImuHorizonPainter(
          gyroX: snapshot.gyro.x.toDouble(),
          gyroY: snapshot.gyro.y.toDouble(),
          gyroZ: snapshot.gyro.z.toDouble(),
          accelX: snapshot.accel.x.toDouble(),
          accelY: snapshot.accel.y.toDouble(),
          accelZ: snapshot.accel.z.toDouble(),
        ),
        size: Size.infinite,
      ),
    );
  }
}

class _ImuBarsColumn extends StatelessWidget {
  const _ImuBarsColumn({required this.snapshot});

  final RawControllerSnapshot snapshot;

  String _formatDps(int raw) {
    final dps = (raw / kStickMax) * kGyroFullScaleDps;
    return '${dps.toStringAsFixed(0)}°/s';
  }

  String _formatG(int raw) {
    final g = raw / kAccelOneGRaw;
    return '${g.toStringAsFixed(2)}G';
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        _SignedAxisRow(
          label: 'Pitch X',
          value: snapshot.gyro.x,
          maxAbs: kStickMax,
          color: PsColors.cyan,
          formattedRight: _formatDps(snapshot.gyro.x),
        ),
        _SignedAxisRow(
          label: 'Yaw Y',
          value: snapshot.gyro.y,
          maxAbs: kStickMax,
          color: PsColors.emerald,
          formattedRight: _formatDps(snapshot.gyro.y),
        ),
        _SignedAxisRow(
          label: 'Roll Z',
          value: snapshot.gyro.z,
          maxAbs: kStickMax,
          color: PsColors.violet,
          formattedRight: _formatDps(snapshot.gyro.z),
        ),
        const Divider(height: 14),
        _SignedAxisRow(
          label: 'Accel X',
          value: snapshot.accel.x,
          maxAbs: 16384,
          color: PsColors.amber,
          formattedRight: _formatG(snapshot.accel.x),
        ),
        _SignedAxisRow(
          label: 'Accel Y',
          value: snapshot.accel.y,
          maxAbs: 16384,
          color: PsColors.cyan,
          formattedRight: _formatG(snapshot.accel.y),
        ),
        _SignedAxisRow(
          label: 'Accel Z',
          value: snapshot.accel.z,
          maxAbs: 16384,
          color: PsColors.crimson,
          formattedRight: _formatG(snapshot.accel.z),
        ),
      ],
    );
  }
}

class _SignedAxisRow extends StatelessWidget {
  const _SignedAxisRow({
    required this.label,
    required this.value,
    required this.maxAbs,
    required this.color,
    this.formattedRight,
  });

  final String label;
  final int value;
  final int maxAbs;
  final Color color;
  final String? formattedRight;

  @override
  Widget build(BuildContext context) {
    final norm = (value / maxAbs).clamp(-1.0, 1.0);

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3.5),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PsTextStyles.monoLabel,
            ),
          ),
          Expanded(
            child: ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: (norm + 1.0) / 2.0,
                minHeight: 7,
                backgroundColor: PsColors.bgDeep,
                valueColor: AlwaysStoppedAnimation<Color>(color),
              ),
            ),
          ),
          const SizedBox(width: 8),
          SizedBox(
            width: 80,
            child: Text(
              formattedRight ?? '$value',
              textAlign: TextAlign.end,
              maxLines: 1,
              softWrap: false,
              overflow: TextOverflow.ellipsis,
              style: PsTextStyles.monoLabel.copyWith(
                color: PsColors.textPrimary,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _TriggerBarRow extends StatelessWidget {
  const _TriggerBarRow({
    required this.label,
    required this.value,
    required this.color,
  });

  final String label;
  final int value;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final frac = (value / 255.0).clamp(0.0, 1.0);
    return Row(
      children: [
        SizedBox(
          width: 56,
          child: Text(label, style: PsTextStyles.monoLabel),
        ),
        Expanded(
          child: ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              value: frac,
              minHeight: 8,
              backgroundColor: PsColors.bgDeep,
              valueColor: AlwaysStoppedAnimation<Color>(color),
            ),
          ),
        ),
        const SizedBox(width: 8),
        SizedBox(
          width: 80,
          child: Text(
            '$value / 255',
            textAlign: TextAlign.end,
            maxLines: 1,
            softWrap: false,
            overflow: TextOverflow.ellipsis,
            style: PsTextStyles.monoLabel.copyWith(
              color: PsColors.textPrimary,
              fontWeight: FontWeight.w700,
            ),
          ),
        ),
      ],
    );
  }
}

class _HapticRumbleBenchCard extends StatelessWidget {
  const _HapticRumbleBenchCard({required this.deviceManager});

  final IControllerDeviceManager deviceManager;

  @override
  Widget build(BuildContext context) {
    return PsGlassCard(
      padding: const EdgeInsets.all(16),
      child: LayoutBuilder(
        builder: (context, constraints) {
          final wide = constraints.maxWidth >= 560;
          const header = Row(
            children: [
              Icon(Icons.vibration_rounded, color: PsColors.cyan, size: 20),
              SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Haptic Rumble Test Bench',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14,
                      ),
                    ),
                    SizedBox(height: 2),
                    Text(
                      'Dual-actuator low/high frequency motor verification',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: PsColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          );

          final controls = Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              OutlinedButton.icon(
                onPressed: () => deviceManager.triggerRumble(
                  lowFreqMotor: 85,
                  highFreqMotor: 185,
                  durationMs: 160,
                ),
                icon: const Icon(Icons.waves_rounded, size: 17),
                label: const Text('Light Pulse'),
              ),
              ElevatedButton.icon(
                onPressed: () => deviceManager.triggerRumble(
                  lowFreqMotor: 255,
                  highFreqMotor: 225,
                  durationMs: 360,
                ),
                icon: const Icon(Icons.bolt_rounded, size: 17),
                label: const Text('Heavy Impact'),
              ),
            ],
          );

          if (wide) {
            return Row(
              children: [
                Expanded(child: header),
                const SizedBox(width: 12),
                controls,
              ],
            );
          }
          return Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              header,
              const SizedBox(height: 12),
              controls,
            ],
          );
        },
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../input_capture/models.dart';
import '../../providers/app_providers.dart';
import '../../realtime_comm/models.dart';
import '../theme/ps_theme.dart';
import '../widgets/ps_chrome.dart';
import '../widgets/status_badges.dart';

class SettingsScreen extends ConsumerStatefulWidget {
  const SettingsScreen({super.key});

  @override
  ConsumerState<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends ConsumerState<SettingsScreen> {
  late final TextEditingController _backendUrlController;
  late final TextEditingController _bridgeUrlController;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(appSettingsProvider);
    _backendUrlController = TextEditingController(text: settings.backendUrl);
    _bridgeUrlController = TextEditingController(text: settings.bridgeUrl);
  }

  @override
  void dispose() {
    _backendUrlController.dispose();
    _bridgeUrlController.dispose();
    super.dispose();
  }

  String _pollingSpecText(int hz) => switch (hz) {
    60 => '16.6 ms frame interval • 4.8 KB/s encrypted wire rate',
    250 => '4.0 ms frame interval • 20.0 KB/s esports competitive rate',
    _ => '8.3 ms frame interval • 9.6 KB/s low-latency console standard',
  };

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    final auth = ref.watch(authControllerProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final cal = settings.calibration;

    return PsAmbientScaffold(
      accentGlow: PsColors.psBlue,
      appBar: AppBar(
        title: const Text('Settings'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: PsStatusBadge(
                label: 'Auto-Saved JSON',
                color: PsColors.emerald,
                icon: Icons.save_rounded,
              ),
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          // 1. Stick & Trigger Calibration Studio
          PsSectionCard(
            title: 'Stick & Trigger Calibration',
            subtitle:
                'Radial inner deadzone compensation & L2/R2 response curves',
            icon: Icons.tune_rounded,
            accent: PsColors.cyan,
            trailing: TextButton.icon(
              onPressed: () =>
                  notifier.updateCalibration(const CaptureCalibrationConfig()),
              icon: const Icon(Icons.restart_alt_rounded, size: 16),
              label: const Text('Reset'),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Mini Dual-Stick Deadzone Ring Visualizer
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  decoration: BoxDecoration(
                    color: PsColors.bgDeep.withValues(alpha: 0.72),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(color: PsColors.surfaceBorder),
                  ),
                  child: LayoutBuilder(
                    builder: (context, constraints) {
                      final compact = constraints.maxWidth < 360;
                      if (compact) {
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            _DeadzoneRingPreview(
                              label: 'LEFT STICK',
                              deadzone: cal.leftStickInnerDeadzone,
                              accent: PsColors.cyan,
                            ),
                            Padding(
                              padding: const EdgeInsets.symmetric(vertical: 10),
                              child: Container(
                                height: 1,
                                color: PsColors.surfaceBorder,
                              ),
                            ),
                            _DeadzoneRingPreview(
                              label: 'RIGHT STICK',
                              deadzone: cal.rightStickInnerDeadzone,
                              accent: PsColors.violet,
                            ),
                          ],
                        );
                      }
                      return Row(
                        children: [
                          Expanded(
                            child: _DeadzoneRingPreview(
                              label: 'LEFT STICK',
                              deadzone: cal.leftStickInnerDeadzone,
                              accent: PsColors.cyan,
                            ),
                          ),
                          Container(
                            width: 1,
                            height: 54,
                            margin: const EdgeInsets.symmetric(horizontal: 12),
                            color: PsColors.surfaceBorder,
                          ),
                          Expanded(
                            child: _DeadzoneRingPreview(
                              label: 'RIGHT STICK',
                              deadzone: cal.rightStickInnerDeadzone,
                              accent: PsColors.violet,
                            ),
                          ),
                        ],
                      );
                    },
                  ),
                ),
                const SizedBox(height: 14),

                _CalibrationSliderRow(
                  label: 'LEFT STICK INNER DEADZONE',
                  badgeText: '${(cal.leftStickInnerDeadzone * 100).round()}%',
                  accent: PsColors.cyan,
                  value: cal.leftStickInnerDeadzone,
                  min: 0.0,
                  max: 0.25,
                  divisions: 25,
                  onChanged: (v) => notifier.updateCalibration(
                    cal.copyWith(leftStickInnerDeadzone: v),
                  ),
                ),
                const SizedBox(height: 6),
                _CalibrationSliderRow(
                  label: 'RIGHT STICK INNER DEADZONE',
                  badgeText: '${(cal.rightStickInnerDeadzone * 100).round()}%',
                  accent: PsColors.violet,
                  value: cal.rightStickInnerDeadzone,
                  min: 0.0,
                  max: 0.25,
                  divisions: 25,
                  onChanged: (v) => notifier.updateCalibration(
                    cal.copyWith(rightStickInnerDeadzone: v),
                  ),
                ),
                const SizedBox(height: 6),
                _CalibrationSliderRow(
                  label: 'L2 / R2 TRIGGER DEADZONE',
                  badgeText: '${(cal.triggerDeadzone * 100).round()}%',
                  accent: PsColors.emerald,
                  value: cal.triggerDeadzone,
                  min: 0.0,
                  max: 0.25,
                  divisions: 25,
                  onChanged: (v) => notifier.updateCalibration(
                    cal.copyWith(triggerDeadzone: v),
                  ),
                ),
                const SizedBox(height: 10),

                const Text(
                  'TRIGGER RESPONSE CURVE',
                  style: PsTextStyles.monoLabel,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final curve in TriggerCurve.values)
                      ChoiceChip(
                        label: Text(curve.label),
                        selected: cal.triggerCurve == curve,
                        onSelected: (selected) {
                          if (selected) {
                            notifier.updateCalibration(
                              cal.copyWith(triggerCurve: curve),
                            );
                          }
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 2. Motion & Polling Engine
          PsSectionCard(
            title: 'Motion & Polling Engine',
            subtitle:
                'Configure encrypted frame transmit rate & 6-axis DualSense IMU scaling',
            icon: Icons.speed_rounded,
            accent: PsColors.violet,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text(
                  'TARGET TX POLLING RATE',
                  style: PsTextStyles.monoLabel,
                ),
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(
                      value: 60,
                      icon: Icon(Icons.bolt_rounded, size: 16),
                      label: Text('60 Hz'),
                    ),
                    ButtonSegment(
                      value: 120,
                      icon: Icon(Icons.flash_on_rounded, size: 16),
                      label: Text('120 Hz'),
                    ),
                    ButtonSegment(
                      value: 250,
                      icon: Icon(Icons.rocket_launch_rounded, size: 16),
                      label: Text('250 Hz'),
                    ),
                  ],
                  selected: {cal.targetRateHz},
                  onSelectionChanged: (sel) => notifier.updateCalibration(
                    cal.copyWith(targetRateHz: sel.first),
                  ),
                ),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: PsColors.bgDeep.withValues(alpha: 0.65),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: PsColors.surfaceBorder),
                  ),
                  child: Row(
                    children: [
                      const Icon(
                        Icons.timer_outlined,
                        size: 16,
                        color: PsColors.cyan,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          _pollingSpecText(cal.targetRateHz),
                          style: PsTextStyles.monoLabel.copyWith(
                            color: PsColors.textPrimary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                Material(
                  color: Colors.transparent,
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text(
                      'Enable 6-Axis Gyro / Accelerometer',
                      style: TextStyle(fontWeight: FontWeight.w600),
                    ),
                    subtitle: const Text(
                      'Stream ±2000 deg/s gyroscope & ±8G accelerometer vectors',
                      style: TextStyle(
                        color: PsColors.textSecondary,
                        fontSize: 12,
                      ),
                    ),
                    value: cal.gyroEnabled,
                    onChanged: (v) => notifier.updateCalibration(
                      cal.copyWith(gyroEnabled: v),
                    ),
                  ),
                ),
                const SizedBox(height: 6),
                _CalibrationSliderRow(
                  label: 'GYRO SENSITIVITY MULTIPLIER',
                  badgeText: '${cal.gyroSensitivity.toStringAsFixed(2)}×',
                  accent: PsColors.amber,
                  value: cal.gyroSensitivity,
                  min: 0.2,
                  max: 2.5,
                  divisions: 23,
                  onChanged: cal.gyroEnabled
                      ? (v) => notifier.updateCalibration(
                            cal.copyWith(gyroSensitivity: v),
                          )
                      : null,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 3. Network & Saved PlayStation Bridge Profiles
          PsSectionCard(
            title: 'Network & Saved PlayStation Bridge Profiles',
            subtitle:
                'Persisted locally to ~/.ps_bridge/settings.json with zero cloud leakage',
            icon: Icons.lan_rounded,
            accent: PsColors.emerald,
            trailing: const PsStatusBadge(
              label: 'Local JSON',
              color: PsColors.cyan,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                const Text('TRANSPORT ROUTING MODE', style: PsTextStyles.monoLabel),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final pref in TransportPreference.values)
                      ChoiceChip(
                        avatar: Icon(
                          pref == TransportPreference.autoP2pThenRelay
                              ? Icons.alt_route_rounded
                              : Icons.dns_rounded,
                          size: 16,
                          color: settings.transportPreference == pref
                              ? PsColors.cyan
                              : PsColors.textMuted,
                        ),
                        label: Text(pref.label),
                        selected: settings.transportPreference == pref,
                        onSelected: (sel) {
                          if (sel) notifier.setTransportPreference(pref);
                        },
                      ),
                  ],
                ),
                const SizedBox(height: 14),
                TextField(
                  controller: _backendUrlController,
                  decoration: const InputDecoration(
                    labelText: 'Backend Signaling & Auth API URL',
                    prefixIcon: Icon(Icons.cloud_outlined, size: 18),
                  ),
                  onSubmitted: notifier.setBackendUrl,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _bridgeUrlController,
                  decoration: const InputDecoration(
                    labelText: 'LAN PS Bridge Control WS URL',
                    prefixIcon: Icon(Icons.router_rounded, size: 18),
                  ),
                  onSubmitted: notifier.setBridgeUrl,
                ),
                const SizedBox(height: 12),
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    ElevatedButton.icon(
                      onPressed: () {
                        notifier.setBackendUrl(_backendUrlController.text);
                        notifier.setBridgeUrl(_bridgeUrlController.text);
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(
                            content: Text(
                              'Endpoints persisted to ~/.ps_bridge/settings.json',
                            ),
                          ),
                        );
                      },
                      icon: const Icon(Icons.save_rounded, size: 17),
                      label: const Text('Save Endpoints'),
                    ),
                    OutlinedButton.icon(
                      onPressed: () {
                        final candidate = _bridgeUrlController.text.trim();
                        if (candidate.isEmpty) return;
                        notifier.setBridgeUrl(candidate);
                      },
                      icon: const Icon(Icons.add_link_rounded, size: 17),
                      label: const Text('Add Bridge Profile'),
                    ),
                  ],
                ),
                if (settings.savedBridgeUrls.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  const Text(
                    'SAVED BRIDGE PROFILES (1-TAP SWITCH)',
                    style: PsTextStyles.monoLabel,
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final url in settings.savedBridgeUrls)
                        InputChip(
                          avatar: Icon(
                            url == settings.bridgeUrl
                                ? Icons.check_circle_rounded
                                : Icons.lan_outlined,
                            size: 15,
                            color: url == settings.bridgeUrl
                                ? PsColors.emerald
                                : PsColors.textMuted,
                          ),
                          label: Text(
                            url,
                            style: const TextStyle(fontSize: 12),
                          ),
                          selected: url == settings.bridgeUrl,
                          onPressed: () {
                            _bridgeUrlController.text = url;
                            notifier.setBridgeUrl(url);
                          },
                          onDeleted: settings.savedBridgeUrls.length > 1
                              ? () => notifier.removeSavedBridgeUrl(url)
                              : null,
                        ),
                    ],
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),

          // 4. Account Footer & Sign Out
          PsGlassCard(
            accentColor: PsColors.crimson,
            padding: const EdgeInsets.all(15),
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    CircleAvatar(
                      radius: 18,
                      backgroundColor: PsColors.psBlue.withValues(alpha: 0.25),
                      child: const Icon(
                        Icons.person_rounded,
                        color: PsColors.cyan,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Flexible(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            auth.user?.displayName ?? 'Local Console Profile',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 13.5,
                            ),
                          ),
                          Text(
                            auth.user != null
                                ? '@${auth.user!.username}'
                                : 'Offline / Ephemeral Token Storage',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: PsTextStyles.monoLabel,
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
                OutlinedButton.icon(
                  style: OutlinedButton.styleFrom(
                    foregroundColor: PsColors.crimson,
                    side: BorderSide(
                      color: PsColors.crimson.withValues(alpha: 0.65),
                    ),
                  ),
                  onPressed: () async {
                    await ref.read(authControllerProvider.notifier).logout();
                    if (context.mounted) {
                      Navigator.of(
                        context,
                      ).pushNamedAndRemoveUntil('/welcome', (r) => false);
                    }
                  },
                  icon: const Icon(Icons.logout_rounded, size: 18),
                  label: const Text('Sign Out'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _CalibrationSliderRow extends StatelessWidget {
  const _CalibrationSliderRow({
    required this.label,
    required this.badgeText,
    required this.accent,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final String label;
  final String badgeText;
  final Color accent;
  final double value;
  final double min;
  final double max;
  final int divisions;
  final ValueChanged<double>? onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(child: Text(label, style: PsTextStyles.monoLabel)),
            PsStatusBadge(label: badgeText, color: accent),
          ],
        ),
        Slider(
          min: min,
          max: max,
          divisions: divisions,
          value: value.clamp(min, max),
          activeColor: accent,
          onChanged: onChanged,
        ),
      ],
    );
  }
}

class _DeadzoneRingPreview extends StatelessWidget {
  const _DeadzoneRingPreview({
    required this.label,
    required this.deadzone,
    required this.accent,
  });

  final String label;
  final double deadzone;
  final Color accent;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        SizedBox(
          width: 52,
          height: 52,
          child: CustomPaint(
            painter: _DeadzoneRingPainter(deadzone: deadzone, accent: accent),
          ),
        ),
        const SizedBox(width: 10),
        Flexible(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PsTextStyles.monoLabel,
              ),
              const SizedBox(height: 2),
              Text(
                '${(deadzone * 100).round()}% INNER',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: PsTextStyles.monoMetric.copyWith(
                  fontSize: 13,
                  color: accent,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

class _DeadzoneRingPainter extends CustomPainter {
  const _DeadzoneRingPainter({required this.deadzone, required this.accent});

  final double deadzone;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final outerR = size.width / 2 - 2;
    canvas.drawCircle(center, outerR, Paint()..color = PsColors.surface);
    canvas.drawCircle(
      center,
      outerR,
      Paint()
        ..color = PsColors.borderHighlight
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.4,
    );

    final dzRadius = (outerR * (deadzone / 0.35).clamp(0.08, 0.85));
    canvas.drawCircle(
      center,
      dzRadius,
      Paint()..color = accent.withValues(alpha: 0.22),
    );
    canvas.drawCircle(
      center,
      dzRadius,
      Paint()
        ..color = accent
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5,
    );
    canvas.drawCircle(center, 2.2, Paint()..color = PsColors.textPrimary);
  }

  @override
  bool shouldRepaint(covariant _DeadzoneRingPainter oldDelegate) =>
      oldDelegate.deadzone != deadzone || oldDelegate.accent != accent;
}

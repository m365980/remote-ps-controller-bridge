import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../input_capture/models.dart';
import '../../providers/app_providers.dart';
import '../../realtime_comm/models.dart';
import '../theme/ps_theme.dart';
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

  @override
  Widget build(BuildContext context) {
    final settings = ref.watch(appSettingsProvider);
    final notifier = ref.read(appSettingsProvider.notifier);
    final cal = settings.calibration;

    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          PsSectionCard(
            title: 'Stick & Trigger Calibration',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Left Stick Deadzone: ${(cal.leftStickInnerDeadzone * 100).round()}%',
                  style: PsTextStyles.monoLabel,
                ),
                Slider(
                  min: 0.0,
                  max: 0.25,
                  divisions: 25,
                  value: cal.leftStickInnerDeadzone,
                  onChanged: (v) =>
                      notifier.updateCalibration(cal.copyWith(leftStickInnerDeadzone: v)),
                ),
                Text(
                  'Right Stick Deadzone: ${(cal.rightStickInnerDeadzone * 100).round()}%',
                  style: PsTextStyles.monoLabel,
                ),
                Slider(
                  min: 0.0,
                  max: 0.25,
                  divisions: 25,
                  value: cal.rightStickInnerDeadzone,
                  onChanged: (v) =>
                      notifier.updateCalibration(cal.copyWith(rightStickInnerDeadzone: v)),
                ),
                Text(
                  'L2 / R2 Trigger Deadzone: ${(cal.triggerDeadzone * 100).round()}%',
                  style: PsTextStyles.monoLabel,
                ),
                Slider(
                  min: 0.0,
                  max: 0.25,
                  divisions: 25,
                  value: cal.triggerDeadzone,
                  onChanged: (v) =>
                      notifier.updateCalibration(cal.copyWith(triggerDeadzone: v)),
                ),
                const SizedBox(height: 6),
                DropdownButtonFormField<TriggerCurve>(
                  initialValue: cal.triggerCurve,
                  decoration: const InputDecoration(labelText: 'Trigger Response Curve'),
                  items: [
                    for (final curve in TriggerCurve.values)
                      DropdownMenuItem(value: curve, child: Text(curve.label)),
                  ],
                  onChanged: (c) {
                    if (c != null) {
                      notifier.updateCalibration(cal.copyWith(triggerCurve: c));
                    }
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          PsSectionCard(
            title: 'Motion Sensors & Transmit Rate',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Enable 6-Axis Gyro / Accel'),
                  value: cal.gyroEnabled,
                  onChanged: (v) =>
                      notifier.updateCalibration(cal.copyWith(gyroEnabled: v)),
                ),
                Text(
                  'Gyro Sensitivity: ${cal.gyroSensitivity.toStringAsFixed(2)}×',
                  style: PsTextStyles.monoLabel,
                ),
                Slider(
                  min: 0.2,
                  max: 2.5,
                  divisions: 23,
                  value: cal.gyroSensitivity,
                  onChanged: cal.gyroEnabled
                      ? (v) => notifier.updateCalibration(cal.copyWith(gyroSensitivity: v))
                      : null,
                ),
                const SizedBox(height: 8),
                const Text('TARGET TX POLLING RATE', style: PsTextStyles.monoLabel),
                const SizedBox(height: 8),
                SegmentedButton<int>(
                  segments: const [
                    ButtonSegment(value: 60, label: Text('60 Hz')),
                    ButtonSegment(value: 120, label: Text('120 Hz')),
                    ButtonSegment(value: 250, label: Text('250 Hz')),
                  ],
                  selected: {cal.targetRateHz},
                  onSelectionChanged: (sel) =>
                      notifier.updateCalibration(cal.copyWith(targetRateHz: sel.first)),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          PsSectionCard(
            title: 'Transport & Endpoints',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                DropdownButtonFormField<TransportPreference>(
                  initialValue: settings.transportPreference,
                  decoration: const InputDecoration(labelText: 'Transport Preference'),
                  items: [
                    for (final pref in TransportPreference.values)
                      DropdownMenuItem(value: pref, child: Text(pref.label)),
                  ],
                  onChanged: (p) {
                    if (p != null) notifier.setTransportPreference(p);
                  },
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _backendUrlController,
                  decoration: const InputDecoration(labelText: 'Backend API URL'),
                  onSubmitted: notifier.setBackendUrl,
                ),
                const SizedBox(height: 10),
                TextField(
                  controller: _bridgeUrlController,
                  decoration: const InputDecoration(labelText: 'LAN PS Bridge Control WS'),
                  onSubmitted: notifier.setBridgeUrl,
                ),
                const SizedBox(height: 10),
                OutlinedButton(
                  onPressed: () {
                    notifier.setBackendUrl(_backendUrlController.text);
                    notifier.setBridgeUrl(_bridgeUrlController.text);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(content: Text('Endpoints saved')),
                    );
                  },
                  child: const Text('Save Endpoints'),
                ),
                if (settings.savedBridgeUrls.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('SAVED BRIDGE PROFILES', style: PsTextStyles.monoLabel),
                  const SizedBox(height: 6),
                  Wrap(
                    spacing: 6,
                    runSpacing: 6,
                    children: [
                      for (final url in settings.savedBridgeUrls)
                        InputChip(
                          label: Text(url, style: const TextStyle(fontSize: 11.5)),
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
          OutlinedButton.icon(
            style: OutlinedButton.styleFrom(
              foregroundColor: PsColors.crimson,
              side: const BorderSide(color: PsColors.crimson),
            ),
            onPressed: () async {
              await ref.read(authControllerProvider.notifier).logout();
              if (context.mounted) {
                Navigator.of(context).pushNamedAndRemoveUntil('/welcome', (r) => false);
              }
            },
            icon: const Icon(Icons.logout_rounded),
            label: const Text('Sign Out'),
          ),
        ],
      ),
    );
  }
}

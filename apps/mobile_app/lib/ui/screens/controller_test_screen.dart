import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_providers.dart';
import '../../serialization/constants.dart';
import '../../serialization/models.dart';
import '../theme/ps_theme.dart';
import '../widgets/controller_painter.dart';
import '../widgets/status_badges.dart';

class ControllerTestScreen extends ConsumerStatefulWidget {
  const ControllerTestScreen({super.key});

  @override
  ConsumerState<ControllerTestScreen> createState() => _ControllerTestScreenState();
}

class _ControllerTestScreenState extends ConsumerState<ControllerTestScreen> {
  bool _autoSweep = false;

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

    return Scaffold(
      appBar: AppBar(
        title: const Text('Controller Testing'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: PsStatusBadge(
              label: '${hz.toStringAsFixed(0)} Hz',
              color: hz >= 50 ? PsColors.emerald : PsColors.cyan,
            ),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Live DualSense Schematic
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: SizedBox(
                height: 220,
                child: CustomPaint(
                  painter: ControllerSchematicPainter(snapshot: snapshot),
                  size: Size.infinite,
                ),
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Axis & Trigger Numeric Readouts
          Row(
            children: [
              Expanded(
                child: PsMetricCard(
                  label: 'Left Stick',
                  value: '${snapshot.leftStickX}',
                  subtitle: 'Y: ${snapshot.leftStickY}',
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PsMetricCard(
                  label: 'Right Stick',
                  value: '${snapshot.rightStickX}',
                  subtitle: 'Y: ${snapshot.rightStickY}',
                  accent: PsColors.violet,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: PsMetricCard(
                  label: 'L2 / R2',
                  value: '${snapshot.l2Trigger}',
                  subtitle: 'R2: ${snapshot.r2Trigger}',
                  accent: PsColors.emerald,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: PsMetricCard(
                  label: 'Touchpad',
                  value: snapshot.touch0.active ? 'T0 ON' : 'IDLE',
                  subtitle: snapshot.touch0.active
                      ? '(${snapshot.touch0.x}, ${snapshot.touch0.y})'
                      : '1920 × 1080',
                  accent: PsColors.amber,
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),

          // 6-Axis IMU Readout
          PsSectionCard(
            title: '6-Axis IMU (Gyro & Accelerometer)',
            child: Column(
              children: [
                _ImuBarRow(label: 'Gyro X', value: snapshot.gyro.x, color: PsColors.cyan),
                _ImuBarRow(label: 'Gyro Y', value: snapshot.gyro.y, color: PsColors.emerald),
                _ImuBarRow(label: 'Gyro Z', value: snapshot.gyro.z, color: PsColors.violet),
                const Divider(height: 16),
                _ImuBarRow(label: 'Accel X', value: snapshot.accel.x, maxAbs: 16384, color: PsColors.amber),
                _ImuBarRow(label: 'Accel Y', value: snapshot.accel.y, maxAbs: 16384, color: PsColors.cyan),
                _ImuBarRow(label: 'Accel Z', value: snapshot.accel.z, maxAbs: 16384, color: PsColors.crimson),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Virtual Test Controller Injector Controls
          PsSectionCard(
            title: 'Virtual Test Controller Injector',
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
                Row(
                  children: [
                    Expanded(
                      child: SwitchListTile(
                        dense: true,
                        contentPadding: EdgeInsets.zero,
                        title: const Text('Auto-Sweep Demo'),
                        subtitle: const Text('Sweeps sticks, triggers, 2-finger pad & IMU'),
                        value: _autoSweep,
                        onChanged: virtualEnabled
                            ? (v) {
                                setState(() => _autoSweep = v);
                                virtualSource.setAutoSweep(v);
                              }
                            : null,
                      ),
                    ),
                  ],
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
                      ('L1', PsButtons.l1),
                      ('R1', PsButtons.r1),
                      ('Up', PsButtons.dpadUp),
                      ('Down', PsButtons.dpadDown),
                      ('Left', PsButtons.dpadLeft),
                      ('Right', PsButtons.dpadRight),
                      ('Options', PsButtons.options),
                      ('Create', PsButtons.shareCreate),
                      ('PS', PsButtons.psHome),
                      ('Pad Click', PsButtons.touchpadClick),
                    ])
                      FilterChip(
                        label: Text(entry.$1, style: const TextStyle(fontSize: 11.5)),
                        selected: (snapshot.buttons & entry.$2) != 0,
                        onSelected: virtualEnabled
                            ? (pressed) => virtualSource.setButton(entry.$2, pressed)
                            : null,
                      ),
                  ],
                ),
                const SizedBox(height: 12),
                Text('L2 Analog: ${snapshot.l2Trigger}', style: PsTextStyles.monoLabel),
                Slider(
                  min: 0,
                  max: 255,
                  value: snapshot.l2Trigger.toDouble(),
                  onChanged: virtualEnabled
                      ? (v) => virtualSource.setTriggers(l2: v.round())
                      : null,
                ),
                Text('R2 Analog: ${snapshot.r2Trigger}', style: PsTextStyles.monoLabel),
                Slider(
                  min: 0,
                  max: 255,
                  value: snapshot.r2Trigger.toDouble(),
                  onChanged: virtualEnabled
                      ? (v) => virtualSource.setTriggers(r2: v.round())
                      : null,
                ),
                const SizedBox(height: 6),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: virtualEnabled
                            ? () {
                                virtualSource.setTouch0(
                                  const TouchPoint(active: true, id: 1, x: 960, y: 540),
                                );
                              }
                            : null,
                        icon: const Icon(Icons.touch_app_rounded, size: 18),
                        label: const Text('Touch Center'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => deviceManager.triggerRumble(
                          lowFreqMotor: 200,
                          highFreqMotor: 160,
                          durationMs: 250,
                        ),
                        icon: const Icon(Icons.vibration_rounded, size: 18),
                        label: const Text('Test Rumble'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  onPressed: virtualEnabled ? () => virtualSource.resetNeutral() : null,
                  child: const Text('Reset Neutral State'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ImuBarRow extends StatelessWidget {
  const _ImuBarRow({
    required this.label,
    required this.value,
    required this.color,
    this.maxAbs = kStickMax,
  });

  final String label;
  final int value;
  final int maxAbs;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final norm = (value / maxAbs).clamp(-1.0, 1.0);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(
            width: 58,
            child: Text(label, style: PsTextStyles.monoLabel),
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
          SizedBox(
            width: 56,
            child: Text(
              '$value',
              textAlign: TextAlign.end,
              style: PsTextStyles.monoLabel.copyWith(color: PsColors.textPrimary),
            ),
          ),
        ],
      ),
    );
  }
}

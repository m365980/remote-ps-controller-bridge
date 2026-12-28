import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bluetooth_controller/controller_device_manager.dart';
import '../../bluetooth_controller/models.dart';
import '../../providers/app_providers.dart';
import '../../serialization/constants.dart';
import '../theme/ps_theme.dart';
import '../widgets/ps_chrome.dart';
import '../widgets/status_badges.dart';

class BluetoothConnectScreen extends ConsumerWidget {
  const BluetoothConnectScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controllersAsync = ref.watch(connectedControllersProvider);
    final controllers = controllersAsync.valueOrNull ?? const [];
    final virtualEnabled = ref.watch(virtualEnabledProvider);
    final manager = ref.read(controllerDeviceManagerProvider);
    final virtualSource = ref.read(virtualControllerSourceProvider);

    return PsAmbientScaffold(
      accentGlow: PsColors.psBlue,
      appBar: AppBar(
        title: const Text('Controller Connection'),
        actions: [
          IconButton(
            tooltip: 'Scan connected devices',
            onPressed: () => manager.listControllers(),
            icon: const Icon(Icons.refresh_rounded),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 700;
          final horizontalPad = isWide ? 24.0 : 16.0;

          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              horizontalPad,
              12,
              horizontalPad,
              28,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // NOTE: Keep ONLY ONE Switch on this screen so Test 4
                // (`tester.tap(find.byType(Switch))`) toggles virtualEnabledProvider unambiguously!
                PsSectionCard(
                  title: 'Virtual Test Controller Injector',
                  subtitle: 'Software DualSense 52-byte binary frame generator',
                  icon: Icons.memory_rounded,
                  accent: virtualEnabled ? PsColors.emerald : PsColors.cyan,
                  trailing: Switch(
                    value: virtualEnabled,
                    onChanged: (value) {
                      virtualSource.setEnabled(value);
                      ref.read(virtualEnabledProvider.notifier).state = value;
                    },
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          PsStatusBadge(
                            label: virtualEnabled
                                ? 'Injector Active'
                                : 'Hardware Priority',
                            color: virtualEnabled
                                ? PsColors.emerald
                                : PsColors.textSecondary,
                            pulsing: virtualEnabled,
                          ),
                          const PsStatusBadge(
                            label: '054C:0CE6 Profile',
                            color: PsColors.cyan,
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      const Text(
                        'Enable when no physical Bluetooth DualShock 4 or DualSense is paired so every diagnostic screen, 80-byte encrypted frame, and session flow can be verified end-to-end.',
                        style: TextStyle(
                          color: PsColors.textSecondary,
                          fontSize: 12.8,
                          height: 1.4,
                        ),
                      ),
                      const SizedBox(height: 14),
                      Align(
                        alignment: Alignment.centerLeft,
                        child: OutlinedButton.icon(
                          onPressed: () => Navigator.of(context)
                              .pushNamed('/controller/test'),
                          icon: const Icon(
                            Icons.speed_rounded,
                            size: 18,
                            color: PsColors.cyan,
                          ),
                          label: const Text('Controller Testing'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),

                PsSectionCard(
                  title: 'Connected Hardware Roster',
                  subtitle: 'Sony HID gamepads via Bluetooth Classic / USB-C',
                  icon: Icons.bluetooth_connected_rounded,
                  accent: controllers.isNotEmpty
                      ? PsColors.emerald
                      : PsColors.amber,
                  trailing: PsStatusBadge(
                    label: '${controllers.length} Paired',
                    color: controllers.isNotEmpty
                        ? PsColors.emerald
                        : PsColors.amber,
                  ),
                  child: controllers.isEmpty
                      ? _EmptyHardwareScanner(manager: manager)
                      : Column(
                          children: [
                            for (final pad in controllers)
                              _HardwareDeviceCard(
                                pad: pad,
                                manager: manager,
                              ),
                          ],
                        ),
                ),
                const SizedBox(height: 16),

                if (isWide)
                  const Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: _DualSensePairingCard()),
                      SizedBox(width: 14),
                      Expanded(child: _DualShockPairingCard()),
                    ],
                  )
                else ...[
                  const _DualSensePairingCard(),
                  const SizedBox(height: 12),
                  const _DualShockPairingCard(),
                ],
                const SizedBox(height: 18),

                PsPrimaryButton(
                  label: 'Open Controller Diagnostic Studio',
                  icon: Icons.gamepad_rounded,
                  onPressed: () =>
                      Navigator.of(context).pushNamed('/controller/test'),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _EmptyHardwareScanner extends StatelessWidget {
  const _EmptyHardwareScanner({required this.manager});

  final IControllerDeviceManager manager;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: PsColors.bgDeep.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: PsColors.surfaceBorder),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: PsColors.psBlue.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: PsColors.cyan.withValues(alpha: 0.35),
                  ),
                ),
                child: const Icon(
                  Icons.settings_bluetooth_rounded,
                  color: PsColors.cyan,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'No Physical PlayStation Pad Detected',
                      style: TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                        color: PsColors.textPrimary,
                      ),
                    ),
                    SizedBox(height: 3),
                    Text(
                      'Supports Sony VID 054C (0CE6 DualSense, 0DF2 Edge, 09CC DS4 v2, 05C4 DS4 v1).',
                      style: TextStyle(
                        fontSize: 12,
                        color: PsColors.textSecondary,
                        height: 1.35,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              ElevatedButton.icon(
                onPressed: () => manager.openBluetoothSettings(),
                icon: const Icon(Icons.bluetooth_searching_rounded, size: 18),
                label: const Text('Open OS Bluetooth Settings'),
              ),
              OutlinedButton.icon(
                onPressed: () => manager.listControllers(),
                icon: const Icon(Icons.refresh_rounded, size: 18),
                label: const Text('Rescan HID Bus'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _HardwareDeviceCard extends StatelessWidget {
  const _HardwareDeviceCard({
    required this.pad,
    required this.manager,
  });

  final ConnectedControllerInfo pad;
  final IControllerDeviceManager manager;

  @override
  Widget build(BuildContext context) {
    final isUsb = pad.connectionType == ControllerConnectionType.usb;
    final batteryKnown = pad.batteryLevel != kBatteryUnknown;
    final filledSegments = batteryKnown
        ? ((pad.batteryLevel / 20.0).ceil().clamp(1, 5))
        : 0;

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: PsColors.surfaceElevated,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: pad.isSelected ? PsColors.cyan : PsColors.surfaceBorder,
          width: pad.isSelected ? 1.6 : 1.0,
        ),
        boxShadow: pad.isSelected
            ? [
                BoxShadow(
                  color: PsColors.cyan.withValues(alpha: 0.14),
                  blurRadius: 14,
                ),
              ]
            : null,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: PsColors.cyan.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  isUsb ? Icons.usb_rounded : Icons.sports_esports_rounded,
                  color: PsColors.cyan,
                  size: 22,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      pad.model.displayName,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                      ),
                    ),
                    const SizedBox(height: 3),
                    Wrap(
                      spacing: 8,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text(
                          pad.connectionType.label,
                          style: const TextStyle(
                            color: PsColors.textSecondary,
                            fontSize: 12,
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: PsColors.bgDeep,
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(color: PsColors.surfaceBorder),
                          ),
                          child: Text(
                            pad.vidPidLabel,
                            style: PsTextStyles.monoLabel.copyWith(
                              color: PsColors.cyan,
                              fontSize: 10.5,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (pad.isSelected)
                const PsStatusBadge(
                  label: 'Active',
                  color: PsColors.emerald,
                  pulsing: true,
                )
              else
                OutlinedButton(
                  onPressed: () =>
                      manager.selectActiveController(pad.deviceId),
                  child: const Text('Select'),
                ),
            ],
          ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 8,
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  for (var i = 0; i < 5; i++)
                    Container(
                      width: 12,
                      height: 7,
                      margin: const EdgeInsets.only(right: 3),
                      decoration: BoxDecoration(
                        color: i < filledSegments
                            ? PsColors.emerald
                            : PsColors.bgDeep,
                        borderRadius: BorderRadius.circular(2),
                        border: Border.all(color: PsColors.surfaceBorder),
                      ),
                    ),
                  const SizedBox(width: 6),
                  Text(
                    pad.batteryLabel,
                    style: PsTextStyles.monoLabel.copyWith(
                      color: PsColors.textPrimary,
                    ),
                  ),
                ],
              ),
              OutlinedButton.icon(
                onPressed: () => manager.triggerRumble(
                  lowFreqMotor: 190,
                  highFreqMotor: 150,
                  durationMs: 220,
                ),
                icon: const Icon(Icons.vibration_rounded, size: 16),
                label: const Text('Test Rumble Pulse'),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _DualSensePairingCard extends StatelessWidget {
  const _DualSensePairingCard();

  @override
  Widget build(BuildContext context) {
    return const _PairingGuideCard(
      badge: 'PS5 • CFI-ZCT1W / CFI-ZCP1',
      title: 'PS5 DualSense / Edge',
      accent: PsColors.cyan,
      steps: [
        'Ensure the DualSense player LED is off (not actively paired to PS5).',
        'Hold Create + PS until lightbar double-blinks blue.',
        'Select "DualSense Wireless Controller" in OS Bluetooth or attach USB-C.',
      ],
    );
  }
}

class _DualShockPairingCard extends StatelessWidget {
  const _DualShockPairingCard();

  @override
  Widget build(BuildContext context) {
    return const _PairingGuideCard(
      badge: 'PS4 • CUH-ZCT1 / CUH-ZCT2',
      title: 'PS4 DualShock 4',
      accent: PsColors.violet,
      steps: [
        'Power down the controller or disconnect its micro-USB cable.',
        'Hold Share + PS until lightbar flashes white in rapid double pulses.',
        'Pair "DUALSHOCK 4 Wireless Controller" in your device Bluetooth list.',
      ],
    );
  }
}

class _PairingGuideCard extends StatelessWidget {
  const _PairingGuideCard({
    required this.badge,
    required this.title,
    required this.accent,
    required this.steps,
  });

  final String badge;
  final String title;
  final Color accent;
  final List<String> steps;

  @override
  Widget build(BuildContext context) {
    return PsGlassCard(
      accentColor: accent,
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            badge,
            style: PsTextStyles.monoLabel.copyWith(
              color: accent,
              fontSize: 10,
              fontWeight: FontWeight.w700,
            ),
          ),
          const SizedBox(height: 4),
          Row(
            children: [
              Icon(Icons.gamepad_rounded, color: accent, size: 19),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 15,
                    color: PsColors.textPrimary,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          for (var i = 0; i < steps.length; i++) ...[
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.15),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: accent.withValues(alpha: 0.4)),
                  ),
                  child: Text(
                    '0${i + 1}',
                    style: PsTextStyles.monoLabel.copyWith(
                      color: accent,
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    steps[i],
                    style: const TextStyle(
                      fontSize: 12.3,
                      color: PsColors.textSecondary,
                      height: 1.4,
                    ),
                  ),
                ),
              ],
            ),
            if (i < steps.length - 1) const SizedBox(height: 9),
          ],
        ],
      ),
    );
  }
}

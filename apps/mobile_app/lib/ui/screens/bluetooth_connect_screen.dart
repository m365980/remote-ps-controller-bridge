import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_providers.dart';
import '../theme/ps_theme.dart';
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

    return Scaffold(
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
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          PsSectionCard(
            title: 'Virtual Test Controller Injector',
            trailing: Switch(
              value: virtualEnabled,
              onChanged: (value) {
                virtualSource.setEnabled(value);
                ref.read(virtualEnabledProvider.notifier).state = value;
              },
            ),
            child: const Text(
              'Enable when no physical Bluetooth DualShock 4 or DualSense is paired so every screen, binary frame, and session flow can be tested end-to-end.',
              style: TextStyle(color: PsColors.textSecondary, fontSize: 12.5, height: 1.35),
            ),
          ),
          const SizedBox(height: 14),
          PsSectionCard(
            title: 'Connected Controllers',
            trailing: PsStatusBadge(
              label: '${controllers.length} paired',
              color: controllers.isNotEmpty ? PsColors.emerald : PsColors.amber,
            ),
            child: controllers.isEmpty
                ? Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Text(
                        'No physical PlayStation controllers detected yet.',
                        style: TextStyle(color: PsColors.textSecondary),
                      ),
                      const SizedBox(height: 12),
                      OutlinedButton.icon(
                        onPressed: () => manager.openBluetoothSettings(),
                        icon: const Icon(Icons.settings_bluetooth_rounded),
                        label: const Text('Open OS Bluetooth Settings'),
                      ),
                    ],
                  )
                : Column(
                    children: [
                      for (final pad in controllers)
                        Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: PsColors.surfaceElevated,
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: pad.isSelected
                                  ? PsColors.cyan
                                  : PsColors.surfaceBorder,
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(Icons.sports_esports_rounded, color: PsColors.cyan),
                              const SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(pad.model.displayName,
                                        style: const TextStyle(fontWeight: FontWeight.w700)),
                                    Text(
                                      '${pad.connectionType.label} • ${pad.vidPidLabel} • Battery ${pad.batteryLabel}',
                                      style: const TextStyle(
                                        color: PsColors.textSecondary,
                                        fontSize: 12,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              if (pad.isSelected)
                                const PsStatusBadge(label: 'Active', color: PsColors.emerald)
                              else
                                TextButton(
                                  onPressed: () => manager.selectActiveController(pad.deviceId),
                                  child: const Text('Select'),
                                ),
                            ],
                          ),
                        ),
                    ],
                  ),
          ),
          const SizedBox(height: 14),
          const PsSectionCard(
            title: 'Pairing Guide',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'DualSense / DualSense Edge (PS5)',
                  style: TextStyle(fontWeight: FontWeight.w700, color: PsColors.cyan),
                ),
                SizedBox(height: 4),
                Text(
                  '1. Hold Create + PS button for 3 seconds until the light bar pulses blue rapidly.\n'
                  '2. Open device Bluetooth settings and select "DualSense Wireless Controller".',
                  style: TextStyle(color: PsColors.textSecondary, fontSize: 12.5, height: 1.4),
                ),
                SizedBox(height: 12),
                Text(
                  'DualShock 4 v1 / v2 (PS4)',
                  style: TextStyle(fontWeight: FontWeight.w700, color: PsColors.violet),
                ),
                SizedBox(height: 4),
                Text(
                  '1. Hold Share + PS button until the light bar flashes double-white.\n'
                  '2. Pair "DUALSHOCK 4 Wireless Controller" in Bluetooth settings.',
                  style: TextStyle(color: PsColors.textSecondary, fontSize: 12.5, height: 1.4),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          ElevatedButton.icon(
            onPressed: () => Navigator.of(context).pushNamed('/controller/test'),
            icon: const Icon(Icons.speed_rounded),
            label: const Text('Open Controller Test Visualizer'),
          ),
        ],
      ),
    );
  }
}

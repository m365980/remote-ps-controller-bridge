import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_providers.dart';
import '../../serialization/constants.dart';
import '../theme/ps_theme.dart';
import '../widgets/status_badges.dart';

class ActiveSessionScreen extends ConsumerWidget {
  const ActiveSessionScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(activeSessionStateProvider).valueOrNull ??
        ref.read(sessionCoordinatorProvider).state;
    final telemetry = ref.watch(telemetrySnapshotProvider).valueOrNull ??
        ref.read(telemetryCollectorProvider).current;
    final controllers = ref.watch(connectedControllersProvider).valueOrNull ?? const [];
    final coordinator = ref.read(sessionCoordinatorProvider);
    final batteryText = controllers.isNotEmpty ? controllers.first.batteryLabel : 'Virtual / N/A';

    return Scaffold(
      backgroundColor: PsColors.bgDeep,
      appBar: AppBar(
        title: Text(
          session.session != null
              ? 'Session ${session.session!.joinCode}'
              : 'Active Session HUD',
        ),
        actions: [
          IconButton(
            tooltip: 'Network Diagnostics',
            onPressed: () => Navigator.of(context).pushNamed('/diagnostics/network'),
            icon: const Icon(Icons.insights_rounded),
          ),
        ],
      ),
      body: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Transport & E2EE Lock Strip
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                PsStatusBadge(
                  label: session.transportKind.label,
                  color: PsColors.cyan,
                  icon: Icons.swap_horiz_rounded,
                ),
                PsStatusBadge(
                  label: session.cipherSuiteName,
                  color: PsColors.emerald,
                  icon: Icons.lock_rounded,
                ),
                if (session.sasCode != null)
                  PsStatusBadge(
                    label: 'SAS ${session.sasCode}',
                    color: PsColors.violet,
                    icon: Icons.verified_user_rounded,
                  ),
                PsStatusBadge(
                  label: 'Pad $batteryText',
                  color: PsColors.amber,
                  icon: Icons.battery_std_rounded,
                ),
              ],
            ),
            const SizedBox(height: 16),

            // High-Contrast Low-CPU Metric Strip
            Row(
              children: [
                Expanded(
                  child: PsMetricCard(
                    label: 'Ping',
                    value: telemetry.pingMs.toStringAsFixed(1),
                    unit: 'ms',
                    accent: telemetry.pingMs < 40 ? PsColors.emerald : PsColors.amber,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: PsMetricCard(
                    label: 'Avg RTT',
                    value: telemetry.avgLatencyMs.toStringAsFixed(1),
                    unit: 'ms',
                    accent: PsColors.cyan,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: PsMetricCard(
                    label: 'Loss',
                    value: telemetry.packetLossPct.toStringAsFixed(1),
                    unit: '%',
                    accent: telemetry.packetLossPct < 1.0 ? PsColors.emerald : PsColors.crimson,
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: PsMetricCard(
                    label: 'Tx Rate',
                    value: telemetry.txPps.toStringAsFixed(0),
                    unit: 'Hz',
                    accent: PsColors.violet,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 18),

            // Pause / Neutralize Safety Switch
            Card(
              child: SwitchListTile(
                title: const Text(
                  'Pause / Neutralize Inputs',
                  style: TextStyle(fontWeight: FontWeight.w700),
                ),
                subtitle: const Text(
                  'Immediately sends zeroed safe frames to prevent stuck buttons',
                  style: TextStyle(color: PsColors.textSecondary, fontSize: 12),
                ),
                value: session.inputPaused,
                onChanged: coordinator.setInputPaused,
              ),
            ),
            const SizedBox(height: 14),

            // Fallback OS-intercepted buttons
            PsSectionCard(
              title: 'Fallback Console Controls',
              child: Row(
                children: [
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        coordinator.injectFallbackButton(PsButtons.psHome, true);
                        Future<void>.delayed(
                          const Duration(milliseconds: 120),
                          () => coordinator.injectFallbackButton(PsButtons.psHome, false),
                        );
                      },
                      icon: const Icon(Icons.home_rounded),
                      label: const Text('PS Home'),
                    ),
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: OutlinedButton.icon(
                      onPressed: () {
                        coordinator.injectFallbackTouchpadSwipe(x: 960, y: 540);
                        coordinator.injectFallbackButton(PsButtons.touchpadClick, true);
                        Future<void>.delayed(
                          const Duration(milliseconds: 120),
                          () => coordinator.injectFallbackButton(PsButtons.touchpadClick, false),
                        );
                      },
                      icon: const Icon(Icons.touch_app_rounded),
                      label: const Text('Touchpad Click'),
                    ),
                  ),
                ],
              ),
            ),

            const Spacer(),
            ElevatedButton.icon(
              style: ElevatedButton.styleFrom(
                backgroundColor: PsColors.crimson,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 15),
              ),
              onPressed: () async {
                await coordinator.disconnect();
                if (context.mounted) {
                  Navigator.of(context).popUntil((route) => route.isFirst);
                }
              },
              icon: const Icon(Icons.call_end_rounded),
              label: const Text('Disconnect Session'),
            ),
          ],
        ),
      ),
    );
  }
}

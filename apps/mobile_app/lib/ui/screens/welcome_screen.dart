import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_providers.dart';
import '../theme/ps_theme.dart';
import '../widgets/status_badges.dart';

class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controllers = ref.watch(connectedControllersProvider).valueOrNull ?? const [];
    final virtualEnabled = ref.watch(virtualEnabledProvider);
    final padReady = controllers.isNotEmpty || virtualEnabled;

    return Scaffold(
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              const SizedBox(height: 12),
              Row(
                children: [
                  Container(
                    width: 44,
                    height: 44,
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        colors: [PsColors.cyan, PsColors.cobalt],
                      ),
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: const Icon(Icons.gamepad_rounded, color: PsColors.bgDeep, size: 26),
                  ),
                  const SizedBox(width: 12),
                  const Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'PS Bridge',
                          style: TextStyle(fontSize: 22, fontWeight: FontWeight.w800),
                        ),
                        Text(
                          'Remote PlayStation Controller Bridge',
                          style: TextStyle(fontSize: 12, color: PsColors.textSecondary),
                        ),
                      ],
                    ),
                  ),
                  PsStatusBadge(
                    label: padReady ? 'Pad Ready' : 'No Pad',
                    color: padReady ? PsColors.emerald : PsColors.amber,
                    icon: Icons.bluetooth,
                  ),
                ],
              ),
              const SizedBox(height: 24),
              Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topLeft,
                    end: Alignment.bottomRight,
                    colors: [
                      PsColors.cobalt.withValues(alpha: 0.25),
                      PsColors.surface,
                    ],
                  ),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: PsColors.cyan.withValues(alpha: 0.35)),
                ),
                child: const Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    PsStatusBadge(
                      label: '52B Binary  •  X25519 E2EE  •  120 ms Watchdog',
                      color: PsColors.cyan,
                      icon: Icons.lock_rounded,
                    ),
                    SizedBox(height: 14),
                    Text(
                      'Stream physical DualShock 4 & DualSense inputs directly over the internet.',
                      style: TextStyle(fontSize: 20, fontWeight: FontWeight.w800, height: 1.25),
                    ),
                    SizedBox(height: 8),
                    Text(
                      'Zero video overhead. Fixed 80-byte ChaCha20-Poly1305 frames with 2-finger touchpad, 6-axis IMU, and dead-man safety.',
                      style: TextStyle(color: PsColors.textSecondary, height: 1.4),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 18),
              const _RoleCard(
                icon: Icons.sports_esports_rounded,
                accent: PsColors.cyan,
                title: 'User B — Remote Player',
                description:
                    'Pair a DualShock 4 or DualSense over Bluetooth / USB-C, enter a 6-character code, and transmit 120–250 Hz input.',
              ),
              const SizedBox(height: 10),
              const _RoleCard(
                icon: Icons.router_rounded,
                accent: PsColors.emerald,
                title: 'User A — PlayStation Owner',
                description:
                    'Connect your LAN PS Input Bridge (Remote Play LAN, Virtual DS4, or GIMX UDP), generate a private room, and host.',
              ),
              const SizedBox(height: 22),
              ElevatedButton.icon(
                onPressed: () => Navigator.of(context).pushNamed('/auth', arguments: 1),
                icon: const Icon(Icons.person_add_alt_1_rounded),
                label: const Text('Create Account'),
              ),
              const SizedBox(height: 10),
              OutlinedButton.icon(
                onPressed: () => Navigator.of(context).pushNamed('/auth', arguments: 0),
                icon: const Icon(Icons.login_rounded),
                label: const Text('Sign In'),
              ),
              const SizedBox(height: 10),
              TextButton.icon(
                onPressed: () => Navigator.of(context).pushNamed('/controller/test'),
                icon: const Icon(Icons.speed_rounded, color: PsColors.cyan),
                label: const Text(
                  'Offline Controller Test',
                  style: TextStyle(color: PsColors.cyan, fontWeight: FontWeight.w700),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({
    required this.icon,
    required this.accent,
    required this.title,
    required this.description,
  });

  final IconData icon;
  final Color accent;
  final String title;
  final String description;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, color: accent, size: 22),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                  const SizedBox(height: 4),
                  Text(
                    description,
                    style: const TextStyle(color: PsColors.textSecondary, fontSize: 12.5, height: 1.35),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

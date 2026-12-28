import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_providers.dart';
import '../theme/ps_theme.dart';
import '../widgets/ps_chrome.dart';
import '../widgets/status_badges.dart';

class WelcomeScreen extends ConsumerWidget {
  const WelcomeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final controllers =
        ref.watch(connectedControllersProvider).valueOrNull ?? const [];
    final virtualEnabled = ref.watch(virtualEnabledProvider);
    final padReady = controllers.isNotEmpty || virtualEnabled;

    return PsAmbientScaffold(
      accentGlow: PsColors.psBlue,
      body: SafeArea(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final isWide = constraints.maxWidth >= 720;
            final horizontalPad = isWide ? 28.0 : 18.0;

            return SingleChildScrollView(
              padding: EdgeInsets.fromLTRB(
                horizontalPad,
                18,
                horizontalPad,
                28,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  _TopBrandHeader(
                    padReady: padReady,
                    activeModel: controllers.isNotEmpty
                        ? controllers.first.model.displayName
                        : (virtualEnabled ? 'Virtual DualSense' : null),
                  ),
                  const SizedBox(height: 22),
                  _CinematicPipelineHero(isWide: isWide),
                  const SizedBox(height: 18),
                  if (isWide)
                    const Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(child: _RemotePlayerRoleCard()),
                        SizedBox(width: 14),
                        Expanded(child: _ConsoleHostRoleCard()),
                      ],
                    )
                  else ...[
                    const _RemotePlayerRoleCard(),
                    const SizedBox(height: 12),
                    const _ConsoleHostRoleCard(),
                  ],
                  const SizedBox(height: 20),
                  _ActionLaunchDock(isWide: isWide),
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _TopBrandHeader extends StatelessWidget {
  const _TopBrandHeader({
    required this.padReady,
    required this.activeModel,
  });

  final bool padReady;
  final String? activeModel;

  @override
  Widget build(BuildContext context) {
    return Row(
      children: [
        Container(
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [PsColors.psBlue, PsColors.cyan],
            ),
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                color: PsColors.cyan.withValues(alpha: 0.28),
                blurRadius: 18,
                offset: const Offset(0, 4),
              ),
            ],
          ),
          child: const Icon(
            Icons.sports_esports_rounded,
            color: Colors.white,
            size: 26,
          ),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  const Flexible(
                    child: Text(
                      'PS Bridge',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 23,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.2,
                        color: PsColors.textPrimary,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 7,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: PsColors.psBlue.withValues(alpha: 0.22),
                      borderRadius: BorderRadius.circular(6),
                      border: Border.all(
                        color: PsColors.cyan.withValues(alpha: 0.35),
                      ),
                    ),
                    child: const Text(
                      'PRO',
                      style: TextStyle(
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 1.0,
                        color: PsColors.cyan,
                      ),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 2),
              Text(
                activeModel != null
                    ? 'Active Hardware • $activeModel'
                    : 'Remote DualSense & DualShock 4 Console Telemetry Bridge',
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  fontSize: 12,
                  color: PsColors.textSecondary,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(width: 10),
        GestureDetector(
          onTap: () => Navigator.of(context).pushNamed('/controller/connect'),
          child: PsStatusBadge(
            label: padReady ? 'Pad Ready' : 'No Pad',
            color: padReady ? PsColors.emerald : PsColors.amber,
            icon: padReady
                ? Icons.bluetooth_connected_rounded
                : Icons.bluetooth_rounded,
            pulsing: padReady,
          ),
        ),
      ],
    );
  }
}

class _CinematicPipelineHero extends StatelessWidget {
  const _CinematicPipelineHero({required this.isWide});

  final bool isWide;

  @override
  Widget build(BuildContext context) {
    return PsGlassCard(
      accentColor: PsColors.cyan,
      borderRadius: 20,
      padding: EdgeInsets.all(isWide ? 26 : 18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              const PsStatusBadge(
                label: 'ESPORTS DIRECT INPUT TELEMETRY',
                color: PsColors.cyan,
                icon: Icons.bolt_rounded,
                pulsing: true,
              ),
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 4,
                ),
                decoration: BoxDecoration(
                  color: PsColors.bgDeep.withValues(alpha: 0.7),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: PsColors.surfaceBorder),
                ),
                child: const Text(
                  'ZERO VIDEO OVERHEAD',
                  style: PsTextStyles.monoLabel,
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          Text(
            'Stream Physical DualSense & DualShock 4 Inputs Over the Internet.',
            style: TextStyle(
              fontSize: isWide ? 27 : 21,
              fontWeight: FontWeight.w800,
              height: 1.2,
              letterSpacing: -0.3,
              color: PsColors.textPrimary,
            ),
          ),
          const SizedBox(height: 10),
          const Text(
            'Authenticated end-to-end encrypted binary frames carrying all 19 buttons, 16-bit analog sticks, L2/R2 triggers, 2-finger capacitive touchpad, and 6-axis IMU motion directly to your PlayStation.',
            style: TextStyle(
              fontSize: 13.5,
              color: PsColors.textSecondary,
              height: 1.45,
            ),
          ),
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: PsColors.bgDeep.withValues(alpha: 0.72),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: PsColors.borderHighlight.withValues(alpha: 0.65),
              ),
            ),
            child: isWide
                ? const Row(
                    children: [
                      Expanded(
                        child: _PipelineNodeTile(
                          stepCode: 'NODE 01',
                          icon: Icons.gamepad_rounded,
                          accent: PsColors.cyan,
                          title: 'Physical DualSense / DS4',
                          subtitle: 'BT / USB-C • Raw 52B Capture',
                        ),
                      ),
                      _PipelineArrow(horizontal: true),
                      Expanded(
                        child: _PipelineNodeTile(
                          stepCode: 'WIRE E2EE',
                          icon: Icons.enhanced_encryption_rounded,
                          accent: PsColors.psGlow,
                          title: '80-Byte X25519 E2EE Stream',
                          subtitle: 'WebRTC UDP P2P / Binary Relay',
                        ),
                      ),
                      _PipelineArrow(horizontal: true),
                      Expanded(
                        child: _PipelineNodeTile(
                          stepCode: 'NODE 02',
                          icon: Icons.tv_rounded,
                          accent: PsColors.emerald,
                          title: 'PS4 / PS5 Console',
                          subtitle: 'LAN Remote Play • ViGEm • GIMX',
                        ),
                      ),
                    ],
                  )
                : const Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      _PipelineNodeTile(
                        stepCode: 'NODE 01',
                        icon: Icons.gamepad_rounded,
                        accent: PsColors.cyan,
                        title: 'Physical DualSense / DS4',
                        subtitle: 'BT / USB-C • Raw 52B Capture',
                      ),
                      _PipelineArrow(horizontal: false),
                      _PipelineNodeTile(
                        stepCode: 'WIRE E2EE',
                        icon: Icons.enhanced_encryption_rounded,
                        accent: PsColors.psGlow,
                        title: '80-Byte X25519 E2EE Stream',
                        subtitle: 'WebRTC UDP P2P / Binary Relay',
                      ),
                      _PipelineArrow(horizontal: false),
                      _PipelineNodeTile(
                        stepCode: 'NODE 02',
                        icon: Icons.tv_rounded,
                        accent: PsColors.emerald,
                        title: 'PS4 / PS5 Console',
                        subtitle: 'LAN Remote Play • ViGEm • GIMX',
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 16),
          const Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _SpecPill(icon: Icons.memory_rounded, label: '52B Binary'),
              _SpecPill(
                icon: Icons.shield_outlined,
                label: 'ChaCha20-Poly1305',
              ),
              _SpecPill(
                icon: Icons.health_and_safety_outlined,
                label: '120 ms Dead-Man Watchdog',
              ),
              _SpecPill(icon: Icons.speed_rounded, label: '120–250 Hz'),
            ],
          ),
        ],
      ),
    );
  }
}

class _PipelineNodeTile extends StatelessWidget {
  const _PipelineNodeTile({
    required this.stepCode,
    required this.icon,
    required this.accent,
    required this.title,
    required this.subtitle,
  });

  final String stepCode;
  final IconData icon;
  final Color accent;
  final String title;
  final String subtitle;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: PsColors.surface.withValues(alpha: 0.9),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: accent.withValues(alpha: 0.35)),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: accent.withValues(alpha: 0.38)),
            ),
            child: Icon(icon, color: accent, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  stepCode,
                  style: PsTextStyles.monoLabel.copyWith(
                    color: accent,
                    fontSize: 9.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontWeight: FontWeight.w700,
                    color: PsColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 1),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 11,
                    color: PsColors.textSecondary,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _PipelineArrow extends StatelessWidget {
  const _PipelineArrow({required this.horizontal});

  final bool horizontal;

  @override
  Widget build(BuildContext context) {
    if (horizontal) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: Icon(
          Icons.double_arrow_rounded,
          size: 18,
          color: PsColors.cyan.withValues(alpha: 0.75),
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Center(
        child: Icon(
          Icons.keyboard_double_arrow_down_rounded,
          size: 18,
          color: PsColors.cyan.withValues(alpha: 0.75),
        ),
      ),
    );
  }
}

class _SpecPill extends StatelessWidget {
  const _SpecPill({
    required this.icon,
    required this.label,
  });

  final IconData icon;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: PsColors.surfaceElevated.withValues(alpha: 0.85),
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: PsColors.surfaceBorder),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: PsColors.cyan),
          const SizedBox(width: 6),
          Flexible(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: PsTextStyles.monoLabel.copyWith(
                color: PsColors.textPrimary,
                fontWeight: FontWeight.w700,
                fontSize: 11,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _RemotePlayerRoleCard extends StatelessWidget {
  const _RemotePlayerRoleCard();

  @override
  Widget build(BuildContext context) {
    return const _RoleCard(
      roleTag: 'REMOTE TRANSMITTER',
      icon: Icons.sports_esports_rounded,
      accent: PsColors.cyan,
      title: 'User B — Remote Player',
      description:
          'Pair a DualShock 4 or DualSense over Bluetooth or USB-C, enter a 6-character invite code, and stream sub-8 ms hardware input frames.',
      chips: [
        'Bluetooth / USB-C',
        '6-Char Invite Code',
        'Touchpad & 6-Axis IMU',
      ],
    );
  }
}

class _ConsoleHostRoleCard extends StatelessWidget {
  const _ConsoleHostRoleCard();

  @override
  Widget build(BuildContext context) {
    return const _RoleCard(
      roleTag: 'CONSOLE GATEWAY',
      icon: Icons.router_rounded,
      accent: PsColors.emerald,
      title: 'User A — PlayStation Owner',
      description:
          'Attach your local LAN Input Bridge (Direct Remote Play LAN, Virtual DS4, or GIMX UDP), generate a private room, and host securely.',
      chips: [
        'Zero-Hardware LAN RP',
        'PS4 & PS5 Ready',
        'Instant Neutral Lock',
      ],
    );
  }
}

class _RoleCard extends StatelessWidget {
  const _RoleCard({
    required this.roleTag,
    required this.icon,
    required this.accent,
    required this.title,
    required this.description,
    required this.chips,
  });

  final String roleTag;
  final IconData icon;
  final Color accent;
  final String title;
  final String description;
  final List<String> chips;

  @override
  Widget build(BuildContext context) {
    return PsGlassCard(
      accentColor: accent,
      padding: const EdgeInsets.all(18),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: accent.withValues(alpha: 0.35)),
                ),
                child: Icon(icon, color: accent, size: 22),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      roleTag,
                      style: PsTextStyles.monoLabel.copyWith(
                        color: accent,
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 15.5,
                        color: PsColors.textPrimary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Text(
            description,
            style: const TextStyle(
              color: PsColors.textSecondary,
              fontSize: 12.8,
              height: 1.4,
            ),
          ),
          const SizedBox(height: 14),
          Wrap(
            spacing: 6,
            runSpacing: 6,
            children: [
              for (final chip in chips)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 9,
                    vertical: 4,
                  ),
                  decoration: BoxDecoration(
                    color: accent.withValues(alpha: 0.1),
                    borderRadius: BorderRadius.circular(6),
                    border: Border.all(color: accent.withValues(alpha: 0.28)),
                  ),
                  child: Text(
                    chip,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: accent,
                    ),
                  ),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ActionLaunchDock extends StatelessWidget {
  const _ActionLaunchDock({required this.isWide});

  final bool isWide;

  @override
  Widget build(BuildContext context) {
    final createBtn = PsPrimaryButton(
      label: 'Create Account',
      icon: Icons.person_add_alt_1_rounded,
      onPressed: () =>
          Navigator.of(context).pushNamed('/auth', arguments: 1),
    );

    final signInBtn = SizedBox(
      height: 48,
      child: OutlinedButton.icon(
        onPressed: () =>
            Navigator.of(context).pushNamed('/auth', arguments: 0),
        icon: const Icon(Icons.login_rounded, size: 19),
        label: const Text(
          'Sign In',
          style: TextStyle(fontWeight: FontWeight.w700),
        ),
        style: OutlinedButton.styleFrom(
          foregroundColor: PsColors.textPrimary,
          backgroundColor: PsColors.surfaceElevated.withValues(alpha: 0.7),
          side: BorderSide(
            color: PsColors.borderHighlight.withValues(alpha: 0.9),
          ),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      ),
    );

    final offlineLabPill = Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: () => Navigator.of(context).pushNamed('/controller/test'),
        child: Container(
          height: 48,
          padding: const EdgeInsets.symmetric(horizontal: 16),
          decoration: BoxDecoration(
            color: PsColors.cyan.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: PsColors.cyan.withValues(alpha: 0.4)),
          ),
          child: const Row(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.speed_rounded, color: PsColors.cyan, size: 19),
              SizedBox(width: 8),
              Flexible(
                child: Text(
                  'Offline Controller Test',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: PsColors.cyan,
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );

    return PsGlassCard(
      padding: const EdgeInsets.all(16),
      child: isWide
          ? Row(
              children: [
                Expanded(flex: 3, child: createBtn),
                const SizedBox(width: 12),
                Expanded(flex: 2, child: signInBtn),
                const SizedBox(width: 12),
                offlineLabPill,
              ],
            )
          : Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                createBtn,
                const SizedBox(height: 10),
                signInBtn,
                const SizedBox(height: 10),
                offlineLabPill,
              ],
            ),
    );
  }
}

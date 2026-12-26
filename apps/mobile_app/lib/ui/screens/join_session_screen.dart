import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_providers.dart';
import '../../serialization/validators.dart';
import '../../session_management/models.dart';
import '../theme/ps_theme.dart';
import '../widgets/status_badges.dart';

class JoinSessionScreen extends ConsumerStatefulWidget {
  const JoinSessionScreen({super.key, this.initialCode});

  final String? initialCode;

  @override
  ConsumerState<JoinSessionScreen> createState() => _JoinSessionScreenState();
}

class _JoinSessionScreenState extends ConsumerState<JoinSessionScreen> {
  late final TextEditingController _codeController;
  String? _error;
  bool _joining = false;

  @override
  void initState() {
    super.initState();
    _codeController = TextEditingController(text: widget.initialCode ?? '');
  }

  @override
  void dispose() {
    _codeController.dispose();
    super.dispose();
  }

  Future<void> _join(String code) async {
    final normalized = normalizeRoomCode(code);
    if (!isValidRoomCode(normalized)) {
      setState(() => _error = 'Enter a valid 6-character Crockford Base32 code');
      return;
    }
    setState(() {
      _joining = true;
      _error = null;
    });
    try {
      final settings = ref.read(appSettingsProvider);
      await ref.read(sessionCoordinatorProvider).joinByCode(
        rawCode: normalized,
        calibration: settings.calibration,
        transportPreference: settings.transportPreference,
      );
      if (mounted) {
        Navigator.of(context).pushReplacementNamed('/session/active');
      }
    } catch (e) {
      setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final controllers = ref.watch(connectedControllersProvider).valueOrNull ?? const [];
    final virtualEnabled = ref.watch(virtualEnabledProvider);
    final friends = ref.watch(friendsControllerProvider);
    final sessionState = ref.watch(activeSessionStateProvider).valueOrNull ??
        ref.read(sessionCoordinatorProvider).state;

    final padOk = controllers.isNotEmpty || virtualEnabled;

    return Scaffold(
      appBar: AppBar(title: const Text('Join Session (Player)')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Pre-flight Controller Check
          PsSectionCard(
            title: 'Pre-Flight Controller Check',
            trailing: PsStatusBadge(
              label: padOk ? 'Ready' : 'No Pad',
              color: padOk ? PsColors.emerald : PsColors.amber,
            ),
            child: padOk
                ? Text(
                    controllers.isNotEmpty
                        ? 'Using ${controllers.first.model.displayName} (${controllers.first.batteryLabel})'
                        : 'Virtual Test Controller Injector is enabled for testing.',
                    style: const TextStyle(color: PsColors.textSecondary, fontSize: 12.5),
                  )
                : Row(
                    children: [
                      const Expanded(
                        child: Text(
                          'No physical DS4/DualSense paired.',
                          style: TextStyle(color: PsColors.textSecondary, fontSize: 12.5),
                        ),
                      ),
                      TextButton(
                        onPressed: () {
                          ref.read(virtualControllerSourceProvider).setEnabled(true);
                          ref.read(virtualEnabledProvider.notifier).state = true;
                        },
                        child: const Text('Enable Virtual Pad'),
                      ),
                    ],
                  ),
          ),
          const SizedBox(height: 12),

          // 6-Char Code Input
          PsSectionCard(
            title: 'Enter 6-Character Session Code',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _codeController,
                  textCapitalization: TextCapitalization.characters,
                  maxLength: 7,
                  style: PsTextStyles.monoMetric.copyWith(fontSize: 24, letterSpacing: 6),
                  textAlign: TextAlign.center,
                  decoration: const InputDecoration(
                    hintText: '7K9P2M',
                    counterText: '',
                  ),
                ),
                if (_error != null) ...[
                  const SizedBox(height: 8),
                  Text(_error!, style: const TextStyle(color: PsColors.crimson, fontSize: 12)),
                ],
                const SizedBox(height: 12),
                ElevatedButton.icon(
                  onPressed: _joining ? null : () => _join(_codeController.text),
                  icon: const Icon(Icons.bolt_rounded),
                  label: Text(_joining ? 'Connecting...' : 'Join & Handshake E2EE'),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Live Handshake Stepper
          PsSectionCard(
            title: 'Handshake Progress',
            child: Column(
              children: [
                for (final step in const [
                  HandshakeStep.authorizing,
                  HandshakeStep.connectingSignaling,
                  HandshakeStep.negotiatingIce,
                  HandshakeStep.exchangingKeys,
                  HandshakeStep.ready,
                ])
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 4),
                    child: Row(
                      children: [
                        Icon(
                          sessionState.handshakeStep.index > step.index ||
                                  sessionState.handshakeStep == HandshakeStep.ready
                              ? Icons.check_circle_rounded
                              : (sessionState.handshakeStep == step
                                  ? Icons.radio_button_checked_rounded
                                  : Icons.radio_button_unchecked_rounded),
                          size: 18,
                          color: sessionState.handshakeStep.index >= step.index &&
                                  sessionState.handshakeStep != HandshakeStep.idle &&
                                  sessionState.handshakeStep != HandshakeStep.error
                              ? PsColors.cyan
                              : PsColors.textMuted,
                        ),
                        const SizedBox(width: 10),
                        Text(
                          step.label,
                          style: TextStyle(
                            fontSize: 13,
                            color: sessionState.handshakeStep == step
                                ? PsColors.textPrimary
                                : PsColors.textSecondary,
                          ),
                        ),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Pending Invites
          PsSectionCard(
            title: 'Pending Friend Invitations',
            child: friends.pendingInvites.isEmpty
                ? const Text(
                    'No pending invites. Ask User A to invite you or enter a code above.',
                    style: TextStyle(color: PsColors.textMuted, fontSize: 12.5),
                  )
                : Column(
                    children: [
                      for (final invite in friends.pendingInvites)
                        ListTile(
                          contentPadding: EdgeInsets.zero,
                          leading: const Icon(Icons.gamepad, color: PsColors.emerald),
                          title: Text('${invite.inviter.displayName} • ${invite.joinCode}'),
                          subtitle: Text('${invite.consoleType.toUpperCase()} • ${invite.driverMode}'),
                          trailing: ElevatedButton(
                            onPressed: _joining ? null : () => _join(invite.joinCode),
                            child: const Text('Join'),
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

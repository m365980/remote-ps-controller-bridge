import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bluetooth_controller/models.dart';
import '../../providers/app_providers.dart';
import '../../serialization/validators.dart';
import '../../session_management/models.dart';
import '../theme/ps_theme.dart';
import '../widgets/ps_chrome.dart';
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

  Future<void> _pasteFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    final raw = data?.text?.trim();
    if (raw == null || raw.isEmpty || !mounted) return;
    final cleaned = normalizeRoomCode(raw);
    final clipped = cleaned.length > 6 ? cleaned.substring(0, 6) : cleaned;
    setState(() {
      _codeController.text = clipped;
      _error = null;
    });
  }

  Future<void> _join(String code) async {
    if (_joining) return;
    final normalized = normalizeRoomCode(code);
    if (!isValidRoomCode(normalized)) {
      setState(
        () => _error = 'Enter a valid 6-character Crockford Base32 code',
      );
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
      if (mounted) setState(() => _error = e.toString());
    } finally {
      if (mounted) setState(() => _joining = false);
    }
  }

  int _activeStageIndex(HandshakeStep step) => switch (step) {
    HandshakeStep.idle || HandshakeStep.error => -1,
    HandshakeStep.authorizing => 0,
    HandshakeStep.connectingSignaling || HandshakeStep.negotiatingIce => 1,
    HandshakeStep.exchangingKeys => 2,
    HandshakeStep.ready => 3,
  };

  @override
  Widget build(BuildContext context) {
    final controllers =
        ref.watch(connectedControllersProvider).valueOrNull ?? const [];
    final virtualEnabled = ref.watch(virtualEnabledProvider);
    final friends = ref.watch(friendsControllerProvider);
    final sessionState = ref.watch(activeSessionStateProvider).valueOrNull ??
        ref.read(sessionCoordinatorProvider).state;

    final padOk = controllers.isNotEmpty || virtualEnabled;
    final activePad = controllers.isNotEmpty ? controllers.first : null;
    final previewCode = normalizeRoomCode(_codeController.text);
    final stageIdx = _activeStageIndex(sessionState.handshakeStep);

    return PsAmbientScaffold(
      accentGlow: PsColors.cyan,
      appBar: AppBar(
        title: const Text('Join Session (Player)'),
        actions: [
          IconButton(
            tooltip: 'Pair Bluetooth Controller',
            onPressed: () =>
                Navigator.of(context).pushNamed('/controller/connect'),
            icon: const Icon(Icons.gamepad_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        children: [
          // 1. Pre-Flight Hardware Readiness Banner
          _PreFlightHardwareBanner(
            padOk: padOk,
            activePad: activePad,
            virtualEnabled: virtualEnabled,
            onEnableVirtual: () {
              ref.read(virtualControllerSourceProvider).setEnabled(true);
              ref.read(virtualEnabledProvider.notifier).state = true;
            },
            onOpenBluetooth: () =>
                Navigator.of(context).pushNamed('/controller/connect'),
          ),
          const SizedBox(height: 14),

          // 2. Live 6-Keycap Preview & Crockford Base32 Room Code Input
          PsSectionCard(
            title: 'Enter 6-Character Session Code',
            subtitle:
                'Ambiguous characters (O/0, I/1/L) auto-normalize via Crockford Base32',
            icon: Icons.dialpad_rounded,
            accent: PsColors.cyan,
            trailing: PsStatusBadge(
              label: '${previewCode.length}/6 CHARS',
              color: previewCode.length == 6
                  ? PsColors.emerald
                  : PsColors.textSecondary,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                PsCodeDisplay(
                  code: previewCode.length > 6
                      ? previewCode.substring(0, 6)
                      : previewCode,
                  label: 'LIVE 6-KEYCAP INVITE PREVIEW',
                ),
                const SizedBox(height: 14),

                // IMPORTANT: Keep ONLY ONE TextField on JoinSessionScreen for Test 7!
                TextField(
                  controller: _codeController,
                  textCapitalization: TextCapitalization.characters,
                  maxLength: 7,
                  onChanged: (_) {
                    setState(() {
                      if (_error != null) _error = null;
                    });
                  },
                  onSubmitted: _join,
                  style: PsTextStyles.monoMetric.copyWith(
                    fontSize: 22,
                    letterSpacing: 6,
                    color: PsColors.cyan,
                  ),
                  textAlign: TextAlign.center,
                  decoration: InputDecoration(
                    hintText: '7K9P2M',
                    counterText: '',
                    prefixIcon: const Icon(Icons.vpn_key_rounded, size: 19),
                    suffixIcon: _codeController.text.isNotEmpty
                        ? IconButton(
                            tooltip: 'Clear code',
                            onPressed: () => setState(() {
                              _codeController.clear();
                              _error = null;
                            }),
                            icon: const Icon(Icons.clear_rounded, size: 18),
                          )
                        : IconButton(
                            tooltip: 'Paste clipboard',
                            onPressed: _pasteFromClipboard,
                            icon: const Icon(
                              Icons.content_paste_rounded,
                              size: 18,
                            ),
                          ),
                  ),
                ),

                if (_error != null) ...[
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 10,
                    ),
                    decoration: BoxDecoration(
                      color: PsColors.crimson.withValues(alpha: 0.12),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: PsColors.crimson.withValues(alpha: 0.5),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          size: 17,
                          color: PsColors.crimson,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _error!,
                            style: const TextStyle(
                              color: PsColors.crimson,
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
                const SizedBox(height: 14),
                PsPrimaryButton(
                  label: 'Join & Handshake E2EE',
                  icon: Icons.bolt_rounded,
                  isLoading: _joining,
                  onPressed: () => _join(_codeController.text),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 3. 4-Stage Visual Connection & X25519 E2EE Handshake Stepper
          PsSectionCard(
            title: 'Connection & X25519 E2EE Handshake Pipeline',
            subtitle:
                'Zero-trust cryptographic tunnel negotiation before controller frames leave device',
            icon: Icons.enhanced_encryption_rounded,
            accent: PsColors.violet,
            trailing: PsStatusBadge(
              label: sessionState.handshakeStep.label,
              color: sessionState.handshakeStep == HandshakeStep.ready
                  ? PsColors.emerald
                  : (sessionState.handshakeStep == HandshakeStep.error
                        ? PsColors.crimson
                        : PsColors.cyan),
            ),
            child: Column(
              children: [
                _HandshakeStageTile(
                  stageNumber: '01',
                  title: 'Room Auth',
                  subtitle:
                      'Validate 6-char Crockford Base32 room code & issue peer ticket',
                  icon: Icons.verified_rounded,
                  isCompleted: stageIdx > 0 ||
                      sessionState.handshakeStep == HandshakeStep.ready,
                  isActive: stageIdx == 0,
                ),
                const SizedBox(height: 8),
                _HandshakeStageTile(
                  stageNumber: '02',
                  title: 'ICE / Relay Tunnel',
                  subtitle:
                      'P2P WebRTC UDP DataChannel probe with automatic WS Binary Relay failover',
                  icon: Icons.swap_calls_rounded,
                  isCompleted: stageIdx > 1 ||
                      sessionState.handshakeStep == HandshakeStep.ready,
                  isActive: stageIdx == 1,
                ),
                const SizedBox(height: 8),
                _HandshakeStageTile(
                  stageNumber: '03',
                  title: 'X25519 Key Exchange',
                  subtitle:
                      'Ephemeral ECDH + HKDF-SHA256 directional AEAD keys & 6-digit SAS',
                  icon: Icons.key_rounded,
                  isCompleted: stageIdx > 2 ||
                      sessionState.handshakeStep == HandshakeStep.ready,
                  isActive: stageIdx == 2,
                ),
                const SizedBox(height: 8),
                _HandshakeStageTile(
                  stageNumber: '04',
                  title: '120 Hz Stream Ready',
                  subtitle:
                      '80-byte ChaCha20-Poly1305 encrypted DualSense frames + rumble return',
                  icon: Icons.speed_rounded,
                  isCompleted:
                      sessionState.handshakeStep == HandshakeStep.ready,
                  isActive: false,
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),

          // 4. Pending Friend Invitations Quick-Join Cards
          PsSectionCard(
            title: 'Pending Friend Invitations',
            subtitle: '1-tap direct join when User A invites your account',
            icon: Icons.mark_email_unread_rounded,
            accent: PsColors.emerald,
            trailing: IconButton(
              tooltip: 'Refresh invitations',
              visualDensity: VisualDensity.compact,
              onPressed: () =>
                  ref.read(friendsControllerProvider.notifier).refresh(),
              icon: const Icon(Icons.refresh_rounded, size: 18),
            ),
            child: friends.pendingInvites.isEmpty
                ? Container(
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: PsColors.bgDeep.withValues(alpha: 0.65),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: PsColors.surfaceBorder),
                    ),
                    child: const Row(
                      children: [
                        Icon(
                          Icons.mail_outline_rounded,
                          color: PsColors.textMuted,
                          size: 20,
                        ),
                        SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            'No pending invites right now. Ask User A to send a 1-tap invite or enter their 6-character code above.',
                            style: TextStyle(
                              color: PsColors.textSecondary,
                              fontSize: 12.5,
                              height: 1.35,
                            ),
                          ),
                        ),
                      ],
                    ),
                  )
                : Column(
                    children: [
                      for (final invite in friends.pendingInvites)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: PsGlassCard(
                            accentColor: PsColors.emerald,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 12,
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 19,
                                  backgroundColor: PsColors.emerald.withValues(
                                    alpha: 0.16,
                                  ),
                                  child: Text(
                                    invite.inviter.displayName.isNotEmpty
                                        ? invite.inviter.displayName[0]
                                              .toUpperCase()
                                        : 'P',
                                    style: const TextStyle(
                                      color: PsColors.emerald,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        invite.inviter.displayName,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        'CODE ${invite.joinCode} • ${invite.consoleType.toUpperCase()} (${invite.driverMode})',
                                        style: PsTextStyles.monoLabel.copyWith(
                                          color: PsColors.cyan,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                ElevatedButton.icon(
                                  onPressed: _joining
                                      ? null
                                      : () => _join(invite.joinCode),
                                  icon: const Icon(
                                    Icons.login_rounded,
                                    size: 16,
                                  ),
                                  label: const Text('Join'),
                                ),
                              ],
                            ),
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

class _PreFlightHardwareBanner extends StatelessWidget {
  const _PreFlightHardwareBanner({
    required this.padOk,
    required this.activePad,
    required this.virtualEnabled,
    required this.onEnableVirtual,
    required this.onOpenBluetooth,
  });

  final bool padOk;
  final ConnectedControllerInfo? activePad;
  final bool virtualEnabled;
  final VoidCallback onEnableVirtual;
  final VoidCallback onOpenBluetooth;

  @override
  Widget build(BuildContext context) {
    final accent = padOk ? PsColors.emerald : PsColors.amber;
    return PsGlassCard(
      accentColor: accent,
      padding: const EdgeInsets.all(15),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(11),
                  border: Border.all(color: accent.withValues(alpha: 0.45)),
                ),
                child: Icon(
                  activePad != null
                      ? Icons.sports_esports_rounded
                      : (virtualEnabled
                            ? Icons.memory_rounded
                            : Icons.bluetooth_searching_rounded),
                  color: accent,
                  size: 20,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'PRE-FLIGHT CONTROLLER READINESS',
                      style: PsTextStyles.monoLabel,
                    ),
                    const SizedBox(height: 3),
                    Text(
                      activePad != null
                          ? activePad!.model.displayName
                          : (virtualEnabled
                                ? 'Virtual DualSense Test Injector Active'
                                : 'No Physical DualSense / DS4 Paired'),
                      style: const TextStyle(
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
              PsStatusBadge(
                label: padOk ? 'Pad Ready' : 'No Pad',
                color: accent,
                icon: padOk
                    ? Icons.check_circle_rounded
                    : Icons.warning_amber_rounded,
              ),
            ],
          ),
          const SizedBox(height: 10),
          if (activePad != null)
            Wrap(
              spacing: 8,
              runSpacing: 6,
              children: [
                PsStatusBadge(
                  label: activePad!.connectionType.label,
                  color: PsColors.cyan,
                  icon: Icons.bluetooth_connected_rounded,
                ),
                PsStatusBadge(
                  label: 'Battery ${activePad!.batteryLabel}',
                  color: PsColors.emerald,
                  icon: Icons.battery_charging_full_rounded,
                ),
                PsStatusBadge(
                  label: 'VID:PID ${activePad!.vidPidLabel}',
                  color: PsColors.violet,
                ),
              ],
            )
          else if (virtualEnabled)
            const Text(
              'Synthetic 52-byte DualSense input generator armed for immediate testing.',
              style: TextStyle(color: PsColors.textSecondary, fontSize: 12.5),
            )
          else
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: onOpenBluetooth,
                  icon: const Icon(Icons.bluetooth_rounded, size: 17),
                  label: const Text('Pair Bluetooth'),
                ),
                TextButton.icon(
                  onPressed: onEnableVirtual,
                  icon: const Icon(Icons.science_rounded, size: 17),
                  label: const Text('Enable Virtual Pad'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}

class _HandshakeStageTile extends StatelessWidget {
  const _HandshakeStageTile({
    required this.stageNumber,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.isCompleted,
    required this.isActive,
  });

  final String stageNumber;
  final String title;
  final String subtitle;
  final IconData icon;
  final bool isCompleted;
  final bool isActive;

  @override
  Widget build(BuildContext context) {
    final color = isCompleted
        ? PsColors.emerald
        : (isActive ? PsColors.cyan : PsColors.textMuted);

    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
      decoration: BoxDecoration(
        color: isActive
            ? PsColors.cyan.withValues(alpha: 0.1)
            : PsColors.bgDeep.withValues(alpha: 0.6),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: isActive || isCompleted
              ? color.withValues(alpha: 0.5)
              : PsColors.surfaceBorder,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 32,
            height: 32,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withValues(alpha: 0.16),
              border: Border.all(color: color.withValues(alpha: 0.5)),
            ),
            child: isCompleted
                ? Icon(Icons.check_rounded, size: 17, color: color)
                : Text(
                    stageNumber,
                    style: PsTextStyles.monoLabel.copyWith(
                      color: color,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13,
                    color: isCompleted || isActive
                        ? PsColors.textPrimary
                        : PsColors.textSecondary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 11.5,
                    color: PsColors.textMuted,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(icon, size: 17, color: color),
        ],
      ),
    );
  }
}

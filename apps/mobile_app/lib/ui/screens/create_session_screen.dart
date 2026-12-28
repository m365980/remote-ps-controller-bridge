import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_providers.dart';
import '../../session_management/models.dart';
import '../theme/ps_theme.dart';
import '../widgets/ps_chrome.dart';
import '../widgets/status_badges.dart';

class CreateSessionScreen extends ConsumerStatefulWidget {
  const CreateSessionScreen({super.key});

  @override
  ConsumerState<CreateSessionScreen> createState() =>
      _CreateSessionScreenState();
}

class _CreateSessionScreenState extends ConsumerState<CreateSessionScreen> {
  late final TextEditingController _bridgeUrlController;
  final _consoleNameController = TextEditingController(text: 'Living Room PS5');
  final _manualHostController = TextEditingController(text: '192.168.1.50');
  final _pinController = TextEditingController();
  final _psnIdController = TextEditingController();

  ConsoleTargetType _consoleType = ConsoleTargetType.ps5;
  DriverMode _driverMode = DriverMode.remotePlayLan;
  String? _statusNote;
  bool _isErrorNote = false;
  bool _creating = false;
  bool _launching = false;

  @override
  void initState() {
    super.initState();
    final settings = ref.read(appSettingsProvider);
    _bridgeUrlController = TextEditingController(text: settings.bridgeUrl);
    _driverMode = settings.preferredDriver;
  }

  @override
  void dispose() {
    _bridgeUrlController.dispose();
    _consoleNameController.dispose();
    _manualHostController.dispose();
    _pinController.dispose();
    _psnIdController.dispose();
    super.dispose();
  }

  Future<void> _connectBridge() async {
    final url = _bridgeUrlController.text.trim();
    if (url.isEmpty) return;
    await ref.read(appSettingsProvider.notifier).setBridgeUrl(url);
    try {
      await ref.read(bridgeControlClientProvider).connect(url);
      if (!mounted) return;
      setState(() {
        _isErrorNote = false;
        _statusNote = 'Connected to LAN PlayStation Bridge at $url';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isErrorNote = true;
        _statusNote = 'Bridge connection failed: $e';
      });
    }
  }

  Future<void> _selectDriver(DriverMode mode) async {
    setState(() => _driverMode = mode);
    await ref.read(appSettingsProvider.notifier).setPreferredDriver(mode);
    final bridge = ref.read(bridgeControlClientProvider);
    if (bridge.status.connected) {
      await bridge.selectDriver(mode);
    }
  }

  Future<void> _showPinModal([DiscoveredConsole? console]) async {
    if (console != null) {
      _manualHostController.text = console.host;
    }
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: PsColors.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: PsColors.borderHighlight),
        ),
        title: Row(
          children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: PsColors.psBlue.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: PsColors.cyan.withValues(alpha: 0.45),
                ),
              ),
              child: const Icon(
                Icons.pin_rounded,
                color: PsColors.cyan,
                size: 20,
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                console != null
                    ? 'Pair ${console.name}'
                    : 'Remote Play 8-Digit PIN Pairing',
                style: const TextStyle(
                  fontSize: 16,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
        content: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: PsColors.bgDeep,
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: PsColors.surfaceBorder),
                ),
                child: const Text(
                  'On PS5/PS4: Settings -> System -> Remote Play -> Link Device to display your 8-digit pairing code.',
                  style: TextStyle(
                    color: PsColors.textSecondary,
                    fontSize: 12,
                    height: 1.35,
                  ),
                ),
              ),
              const SizedBox(height: 12),
              if (console == null) ...[
                TextField(
                  controller: _manualHostController,
                  decoration: const InputDecoration(
                    labelText: 'PlayStation LAN IP Address',
                    prefixIcon: Icon(Icons.lan_rounded, size: 18),
                  ),
                ),
                const SizedBox(height: 10),
              ],
              TextField(
                controller: _psnIdController,
                decoration: const InputDecoration(
                  labelText: 'PSN Account ID (base64)',
                  prefixIcon: Icon(Icons.badge_rounded, size: 18),
                ),
              ),
              const SizedBox(height: 10),
              TextField(
                controller: _pinController,
                keyboardType: TextInputType.number,
                maxLength: 8,
                style: PsTextStyles.monoMetric.copyWith(
                  fontSize: 20,
                  letterSpacing: 4,
                  color: PsColors.cyan,
                ),
                decoration: const InputDecoration(
                  labelText: '8-Digit Remote Play PIN',
                  hintText: '12345678',
                  counterText: '',
                  prefixIcon: Icon(Icons.lock_clock_rounded, size: 18),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: const Text('Cancel'),
          ),
          ElevatedButton.icon(
            onPressed: () async {
              final targetHost = console?.host ?? _manualHostController.text.trim();
              final ok = await ref
                  .read(bridgeControlClientProvider)
                  .registerConsolePin(
                    host: targetHost,
                    psnAccountId: _psnIdController.text.trim(),
                    pin: _pinController.text.trim(),
                  );
              if (!ctx.mounted) return;
              Navigator.of(ctx).pop();
              setState(() {
                _isErrorNote = !ok;
                _statusNote = ok
                    ? 'Remote Play PIN paired with ${console?.name ?? targetHost}'
                    : 'PIN pairing failed — verify bridge connection & 8-digit code';
              });
            },
            icon: const Icon(Icons.check_circle_outline_rounded, size: 18),
            label: const Text('Pair Console'),
          ),
        ],
      ),
    );
  }

  Future<void> _createSession() async {
    if (_creating) return;
    setState(() {
      _creating = true;
      _statusNote = null;
    });
    try {
      final session = await ref
          .read(sessionCoordinatorProvider)
          .createHostSession(
            driverMode: _driverMode,
            consoleType: _consoleType,
            consoleName: _consoleNameController.text,
          );
      if (!mounted) return;
      setState(() {
        _isErrorNote = false;
        _statusNote =
            'Private room locked — share invite code ${session.joinCode} with User B';
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _isErrorNote = true;
        _statusNote = 'Failed to create session: $e';
      });
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  void _copyJoinCode(String code) {
    if (code.isEmpty) return;
    Clipboard.setData(ClipboardData(text: code));
    setState(() {
      _isErrorNote = false;
      _statusNote = 'Copied invite code $code to clipboard';
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text('Invite code $code copied to clipboard')),
    );
  }

  Future<void> _launchHud() async {
    if (_launching) return;
    final active = ref.read(sessionCoordinatorProvider).state;
    if (active.session == null) {
      setState(() {
        _isErrorNote = true;
        _statusNote =
            'Generate a 6-character session code in Step 2 before launching the HUD.';
      });
      return;
    }
    setState(() => _launching = true);
    try {
      final settings = ref.read(appSettingsProvider);
      await ref.read(sessionCoordinatorProvider).startActiveStreaming(
            calibration: settings.calibration,
            transportPreference: settings.transportPreference,
          );
      if (mounted) {
        await Navigator.of(context).pushNamed('/session/active');
      }
    } finally {
      if (mounted) setState(() => _launching = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.watch(bridgeStatusProvider).valueOrNull ??
        ref.read(bridgeControlClientProvider).status;
    final activeSession = ref.watch(activeSessionStateProvider).valueOrNull ??
        ref.read(sessionCoordinatorProvider).state;
    final friends = ref.watch(friendsControllerProvider);

    final hasSession = activeSession.session != null;
    final peerJoined = activeSession.session?.peer != null ||
        activeSession.session?.peerUserId != null;
    final stepIndex = hasSession
        ? (peerJoined || activeSession.isStreaming ? 2 : 1)
        : 0;

    return PsAmbientScaffold(
      accentGlow: PsColors.psBlue,
      appBar: AppBar(
        title: const Text('Create Session (Host)'),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 12),
            child: Center(
              child: PsStatusBadge(
                label: bridge.connected ? 'Bridge Ready' : 'Bridge Standby',
                color: bridge.connected ? PsColors.emerald : PsColors.amber,
                icon: bridge.connected
                    ? Icons.router_rounded
                    : Icons.portable_wifi_off_rounded,
              ),
            ),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // Wizard Header & Step Progression
            PsGlassCard(
              accentColor: PsColors.psBlue,
              padding: const EdgeInsets.all(16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            colors: [
                              PsColors.psBlue.withValues(alpha: 0.35),
                              PsColors.cyan.withValues(alpha: 0.16),
                            ],
                          ),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: PsColors.cyan.withValues(alpha: 0.45),
                          ),
                        ),
                        child: const Icon(
                          Icons.cast_connected_rounded,
                          color: PsColors.cyan,
                          size: 22,
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'USER A • PLAYSTATION HOST CONSOLE WIZARD',
                              style: PsTextStyles.monoLabel,
                            ),
                            const SizedBox(height: 3),
                            Text(
                              'Bind your LAN PS4/PS5 output driver, mint a 6-character Crockford room code, and verify X25519 E2EE.',
                              style: TextStyle(
                                color: PsColors.textSecondary.withValues(
                                  alpha: 0.95,
                                ),
                                fontSize: 12.5,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  PsStepPillBar(
                    steps: const [
                      'Bridge & Driver',
                      'Private Room Code',
                      'Peer & E2EE Lock',
                    ],
                    currentIndex: stepIndex,
                  ),
                ],
              ),
            ),

            if (_statusNote != null) ...[
              const SizedBox(height: 12),
              PsGlassCard(
                accentColor: _isErrorNote ? PsColors.crimson : PsColors.cyan,
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 11,
                ),
                child: Row(
                  children: [
                    Icon(
                      _isErrorNote
                          ? Icons.warning_amber_rounded
                          : Icons.check_circle_rounded,
                      size: 18,
                      color: _isErrorNote ? PsColors.crimson : PsColors.cyan,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        _statusNote!,
                        style: TextStyle(
                          fontSize: 12.5,
                          color: _isErrorNote
                              ? PsColors.crimson
                              : PsColors.textPrimary,
                        ),
                      ),
                    ),
                    IconButton(
                      visualDensity: VisualDensity.compact,
                      padding: EdgeInsets.zero,
                      constraints: const BoxConstraints(),
                      onPressed: () => setState(() => _statusNote = null),
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 16,
                        color: PsColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ],
            const SizedBox(height: 14),

            LayoutBuilder(
              builder: (context, outerConstraints) {
                final twoColumnStudio = outerConstraints.maxWidth >= 860;

                // STEP 1: LAN PlayStation Input Bridge & Visual Driver Selector
                final step1Card = PsSectionCard(
                  title: '1. LAN PlayStation Input Bridge',
                  subtitle:
                      'Connect local ps-bridge daemon, discover LAN consoles & pick injection pipeline',
                  icon: Icons.settings_ethernet_rounded,
                  accent: PsColors.cyan,
                  trailing: PsStatusBadge(
                    label: bridge.connected ? 'Connected' : 'Offline',
                    color: bridge.connected ? PsColors.emerald : PsColors.amber,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      TextField(
                        controller: _bridgeUrlController,
                        onSubmitted: (_) => _connectBridge(),
                        decoration: const InputDecoration(
                          labelText: 'Bridge Control WS URL',
                          hintText: 'ws://127.0.0.1:9455',
                          prefixIcon: Icon(Icons.hub_rounded, size: 18),
                        ),
                      ),
                      const SizedBox(height: 10),
                      Wrap(
                        spacing: 8,
                        runSpacing: 8,
                        children: [
                          OutlinedButton.icon(
                            onPressed: _connectBridge,
                            icon: const Icon(Icons.link_rounded, size: 18),
                            label: const Text('Connect Bridge'),
                          ),
                          OutlinedButton.icon(
                            onPressed: bridge.connected
                                ? () => ref
                                      .read(bridgeControlClientProvider)
                                      .discoverConsoles()
                                : null,
                            icon: const Icon(Icons.radar_rounded, size: 18),
                            label: const Text('Discover PS4/PS5'),
                          ),
                          OutlinedButton.icon(
                            onPressed: () => _showPinModal(),
                            icon: const Icon(Icons.pin_rounded, size: 18),
                            label: const Text('Pair 8-Digit PIN'),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),

                      // Target Console Platform & Label
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final wide = constraints.maxWidth >= 460;
                          final platformSelector =
                              SegmentedButton<ConsoleTargetType>(
                                segments: const [
                                  ButtonSegment(
                                    value: ConsoleTargetType.ps5,
                                    icon: Icon(
                                      Icons.sports_esports_rounded,
                                      size: 16,
                                    ),
                                    label: Text('PS5'),
                                  ),
                                  ButtonSegment(
                                    value: ConsoleTargetType.ps4,
                                    icon: Icon(
                                      Icons.videogame_asset_rounded,
                                      size: 16,
                                    ),
                                    label: Text('PS4'),
                                  ),
                                ],
                                selected: {_consoleType},
                                onSelectionChanged: (sel) =>
                                    setState(() => _consoleType = sel.first),
                              );
                          final nameInput = TextField(
                            controller: _consoleNameController,
                            decoration: const InputDecoration(
                              labelText: 'Target Console Alias',
                              prefixIcon: Icon(Icons.tv_rounded, size: 18),
                            ),
                          );
                          if (wide) {
                            return Row(
                              children: [
                                SizedBox(width: 196, child: platformSelector),
                                const SizedBox(width: 10),
                                Expanded(child: nameInput),
                              ],
                            );
                          }
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              platformSelector,
                              const SizedBox(height: 10),
                              nameInput,
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 14),

                      const Text(
                        'SELECT CONSOLE OUTPUT DRIVER',
                        style: PsTextStyles.monoLabel,
                      ),
                      const SizedBox(height: 8),
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final twoCol = constraints.maxWidth >= 440;
                          final cardWidth = twoCol
                              ? (constraints.maxWidth - 10) / 2
                              : constraints.maxWidth;
                          return Wrap(
                            spacing: 10,
                            runSpacing: 10,
                            children: [
                              for (final mode in DriverMode.values)
                                SizedBox(
                                  width: cardWidth,
                                  child: _DriverModeCard(
                                    mode: mode,
                                    selected: _driverMode == mode,
                                    onTap: () => _selectDriver(mode),
                                  ),
                                ),
                            ],
                          );
                        },
                      ),

                      if (bridge.discoveredConsoles.isNotEmpty) ...[
                        const SizedBox(height: 14),
                        const Text(
                          'DISCOVERED LAN CONSOLES (DDP / REMOTE PLAY)',
                          style: PsTextStyles.monoLabel,
                        ),
                        const SizedBox(height: 8),
                        for (final console in bridge.discoveredConsoles)
                          Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: PsGlassCard(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 10,
                              ),
                              accentColor: console.isRegistered
                                  ? PsColors.emerald
                                  : PsColors.cyan,
                              child: Row(
                                children: [
                                  Icon(
                                    Icons.tv_rounded,
                                    color: console.isAwake
                                        ? PsColors.emerald
                                        : PsColors.cyan,
                                    size: 22,
                                  ),
                                  const SizedBox(width: 12),
                                  Expanded(
                                    child: Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Text(
                                          '${console.name} • ${console.consoleType.label}',
                                          style: const TextStyle(
                                            fontWeight: FontWeight.w700,
                                            fontSize: 13.5,
                                          ),
                                        ),
                                        const SizedBox(height: 2),
                                        Text(
                                          '${console.host} • ${console.isAwake ? 'Awake on LAN' : 'Standby'}',
                                          style: PsTextStyles.monoLabel,
                                        ),
                                      ],
                                    ),
                                  ),
                                  TextButton.icon(
                                    onPressed: () => _showPinModal(console),
                                    icon: Icon(
                                      console.isRegistered
                                          ? Icons.verified_rounded
                                          : Icons.key_rounded,
                                      size: 16,
                                    ),
                                    label: Text(
                                      console.isRegistered
                                          ? 'Paired'
                                          : 'Pair PIN',
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                      ],
                    ],
                  ),
                );

                // STEP 2: Private Room Code & Quick Friend Invites
                final step2Card = PsSectionCard(
                  title: '2. Private Room & Friend Invites',
                  subtitle:
                      '32-symbol unambiguous Crockford Base32 room code + 1-tap friend invites',
                  icon: Icons.vpn_key_rounded,
                  accent: PsColors.psBlue,
                  trailing: hasSession
                      ? const PsStatusBadge(
                          label: 'Room Active',
                          color: PsColors.emerald,
                          icon: Icons.meeting_room_rounded,
                        )
                      : const PsStatusBadge(
                          label: 'Awaiting Code',
                          color: PsColors.textSecondary,
                        ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      PsCodeDisplay(
                        code: activeSession.session?.joinCode ?? '',
                        onCopy: hasSession
                            ? () =>
                                  _copyJoinCode(activeSession.session!.joinCode)
                            : null,
                      ),
                      const SizedBox(height: 12),
                      if (!hasSession)
                        PsPrimaryButton(
                          label: 'Generate 6-Char Session Code',
                          icon: Icons.auto_awesome_rounded,
                          isLoading: _creating,
                          onPressed: _createSession,
                        )
                      else
                        Wrap(
                          spacing: 10,
                          runSpacing: 8,
                          alignment: WrapAlignment.spaceBetween,
                          crossAxisAlignment: WrapCrossAlignment.center,
                          children: [
                            PsStatusBadge(
                              label:
                                  'Target: ${activeSession.session!.consoleType.label} • ${activeSession.session!.driverMode.label}',
                              color: PsColors.cyan,
                              icon: Icons.memory_rounded,
                            ),
                            TextButton.icon(
                              onPressed: _creating ? null : _createSession,
                              icon: const Icon(Icons.refresh_rounded, size: 16),
                              label: const Text('Mint Fresh Code'),
                            ),
                          ],
                        ),
                      const SizedBox(height: 12),
                      const Text(
                        'QUICK 1-TAP FRIEND INVITES',
                        style: PsTextStyles.monoLabel,
                      ),
                      const SizedBox(height: 8),
                      if (friends.accepted.isEmpty)
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: PsColors.bgDeep.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: PsColors.surfaceBorder),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.group_add_rounded,
                                size: 17,
                                color: PsColors.textMuted,
                              ),
                              SizedBox(width: 10),
                              Expanded(
                                child: Text(
                                  'Share the 6-character keycap code directly, or add PSN friends from the Dashboard.',
                                  style: TextStyle(
                                    fontSize: 12,
                                    color: PsColors.textSecondary,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final f in friends.accepted)
                              ActionChip(
                                avatar: Icon(
                                  Icons.circle,
                                  size: 9,
                                  color: (f.online || f.user.online)
                                      ? PsColors.emerald
                                      : PsColors.textMuted,
                                ),
                                label: Text('Invite ${f.user.displayName}'),
                                onPressed: hasSession
                                    ? () async {
                                        await ref
                                            .read(sessionCoordinatorProvider)
                                            .inviteFriend(f.user.id);
                                        if (!mounted) return;
                                        setState(() {
                                          _isErrorNote = false;
                                          _statusNote =
                                              'Sent instant invite to ${f.user.displayName}';
                                        });
                                      }
                                    : null,
                              ),
                          ],
                        ),
                    ],
                  ),
                );

                // STEP 3: Peer Lobby & X25519 E2EE Security Shield
                final step3Card = PsSectionCard(
                  title: '3. Peer Lobby & X25519 E2EE Lock',
                  subtitle:
                      'Verify 6-digit Short Authentication String (SAS) & launch live esports HUD',
                  icon: Icons.shield_rounded,
                  accent: PsColors.emerald,
                  trailing: PsStatusBadge(
                    label: peerJoined ? 'Peer Linked' : 'Lobby Armed',
                    color: peerJoined ? PsColors.emerald : PsColors.cyan,
                    icon: Icons.verified_user_rounded,
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      LayoutBuilder(
                        builder: (context, constraints) {
                          final wide = constraints.maxWidth >= 520;
                          final peerCard = PsGlassCard(
                            accentColor: peerJoined
                                ? PsColors.emerald
                                : PsColors.surfaceBorder,
                            padding: const EdgeInsets.all(13),
                            child: Row(
                              children: [
                                Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color:
                                        (peerJoined
                                                ? PsColors.emerald
                                                : PsColors.cyan)
                                            .withValues(alpha: 0.16),
                                    border: Border.all(
                                      color:
                                          (peerJoined
                                                  ? PsColors.emerald
                                                  : PsColors.cyan)
                                              .withValues(alpha: 0.5),
                                    ),
                                  ),
                                  child: Icon(
                                    peerJoined
                                        ? Icons.sports_esports_rounded
                                        : Icons.hourglass_top_rounded,
                                    color: peerJoined
                                        ? PsColors.emerald
                                        : PsColors.cyan,
                                    size: 19,
                                  ),
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'REMOTE PLAYER SLOT (USER B)',
                                        style: PsTextStyles.monoLabel,
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        activeSession
                                                .session
                                                ?.peer
                                                ?.displayName ??
                                            (hasSession
                                                ? 'Waiting for peer join...'
                                                : 'Create room to open lobby'),
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );

                          final sasCard = PsGlassCard(
                            accentColor: activeSession.sasCode != null
                                ? PsColors.emerald
                                : PsColors.violet,
                            padding: const EdgeInsets.all(13),
                            child: Row(
                              children: [
                                Container(
                                  width: 38,
                                  height: 38,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: PsColors.violet.withValues(
                                      alpha: 0.16,
                                    ),
                                    border: Border.all(
                                      color: PsColors.violet.withValues(
                                        alpha: 0.5,
                                      ),
                                    ),
                                  ),
                                  child: const Icon(
                                    Icons.enhanced_encryption_rounded,
                                    color: PsColors.violet,
                                    size: 19,
                                  ),
                                ),
                                const SizedBox(width: 11),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'X25519 SAS VERIFICATION SHIELD',
                                        style: PsTextStyles.monoLabel,
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        activeSession.sasCode != null
                                            ? 'SAS ${activeSession.sasCode} • ${activeSession.cipherSuiteName}'
                                            : '${activeSession.cipherSuiteName} • 120ms Watchdog',
                                        style: PsTextStyles.monoMetric.copyWith(
                                          fontSize: 12.5,
                                          color: activeSession.sasCode != null
                                              ? PsColors.emerald
                                              : PsColors.textPrimary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );

                          if (wide) {
                            return Row(
                              children: [
                                Expanded(child: peerCard),
                                const SizedBox(width: 10),
                                Expanded(child: sasCard),
                              ],
                            );
                          }
                          return Column(
                            children: [
                              peerCard,
                              const SizedBox(height: 8),
                              sasCard,
                            ],
                          );
                        },
                      ),
                      const SizedBox(height: 12),
                      PsPrimaryButton(
                        label: 'Launch Active Gaming HUD',
                        icon: Icons.rocket_launch_rounded,
                        isLoading: _launching,
                        onPressed: _launchHud,
                      ),
                    ],
                  ),
                );

                if (twoColumnStudio) {
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(flex: 11, child: step1Card),
                      const SizedBox(width: 14),
                      Expanded(
                        flex: 10,
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            step2Card,
                            const SizedBox(height: 14),
                            step3Card,
                          ],
                        ),
                      ),
                    ],
                  );
                }

                return Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    step1Card,
                    const SizedBox(height: 14),
                    step2Card,
                    const SizedBox(height: 14),
                    step3Card,
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _DriverModeCard extends StatelessWidget {
  const _DriverModeCard({
    required this.mode,
    required this.selected,
    required this.onTap,
  });

  final DriverMode mode;
  final bool selected;
  final VoidCallback onTap;

  (IconData, String, Color) _meta() => switch (mode) {
    DriverMode.remotePlayLan => (
      Icons.wifi_tethering_rounded,
      'ZERO HARDWARE',
      PsColors.emerald,
    ),
    DriverMode.virtualGamepad => (
      Icons.gamepad_rounded,
      'VIGEM / UINPUT',
      PsColors.cyan,
    ),
    DriverMode.gimxUdp => (
      Icons.usb_rounded,
      'USB ADAPTER',
      PsColors.amber,
    ),
    DriverMode.mockLoopback => (
      Icons.science_rounded,
      'LOOPBACK SINK',
      PsColors.violet,
    ),
  };

  @override
  Widget build(BuildContext context) {
    final (icon, badge, badgeColor) = _meta();
    return PsGlassCard(
      onTap: onTap,
      padding: const EdgeInsets.all(13),
      accentColor: selected ? PsColors.cyan : PsColors.surfaceBorder,
      borderRadius: 14,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(7),
                decoration: BoxDecoration(
                  color: (selected ? PsColors.cyan : PsColors.textMuted)
                      .withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Icon(
                  icon,
                  size: 18,
                  color: selected ? PsColors.cyan : PsColors.textSecondary,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Align(
                  alignment: Alignment.centerLeft,
                  child: PsStatusBadge(label: badge, color: badgeColor),
                ),
              ),
              Icon(
                selected
                    ? Icons.radio_button_checked_rounded
                    : Icons.radio_button_off_rounded,
                size: 18,
                color: selected ? PsColors.cyan : PsColors.textMuted,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Text(
            mode.label,
            style: TextStyle(
              fontWeight: FontWeight.w700,
              fontSize: 13.5,
              color: selected ? PsColors.textPrimary : PsColors.textSecondary,
            ),
          ),
          const SizedBox(height: 3),
          Text(
            mode.subtitle,
            style: const TextStyle(fontSize: 11.5, color: PsColors.textMuted),
          ),
        ],
      ),
    );
  }
}

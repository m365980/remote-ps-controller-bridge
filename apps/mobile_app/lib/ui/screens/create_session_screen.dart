import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_providers.dart';
import '../../session_management/models.dart';
import '../theme/ps_theme.dart';
import '../widgets/status_badges.dart';

class CreateSessionScreen extends ConsumerStatefulWidget {
  const CreateSessionScreen({super.key});

  @override
  ConsumerState<CreateSessionScreen> createState() => _CreateSessionScreenState();
}

class _CreateSessionScreenState extends ConsumerState<CreateSessionScreen> {
  late final TextEditingController _bridgeUrlController;
  final _consoleNameController = TextEditingController(text: 'Living Room PS5');
  final _pinController = TextEditingController();
  final _psnIdController = TextEditingController();
  ConsoleTargetType _consoleType = ConsoleTargetType.ps5;
  DriverMode _driverMode = DriverMode.remotePlayLan;
  String? _statusNote;
  bool _creating = false;

  @override
  void initState() {
    super.initState();
    _bridgeUrlController = TextEditingController(
      text: ref.read(appSettingsProvider).bridgeUrl,
    );
    _driverMode = ref.read(appSettingsProvider).preferredDriver;
  }

  @override
  void dispose() {
    _bridgeUrlController.dispose();
    _consoleNameController.dispose();
    _pinController.dispose();
    _psnIdController.dispose();
    super.dispose();
  }

  Future<void> _connectBridge() async {
    final url = _bridgeUrlController.text.trim();
    ref.read(appSettingsProvider.notifier).setBridgeUrl(url);
    try {
      await ref.read(bridgeControlClientProvider).connect(url);
      setState(() => _statusNote = 'Connected to bridge at $url');
    } catch (e) {
      setState(() => _statusNote = 'Bridge connection failed: $e');
    }
  }

  Future<void> _showPinModal(DiscoveredConsole console) async {
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: PsColors.surface,
        title: Text('Pair ${console.name}'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Host: ${console.host}\nEnter your base64 PSN Account ID and the 8-digit Remote Play PIN.',
              style: const TextStyle(color: PsColors.textSecondary, fontSize: 12.5),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: _psnIdController,
              decoration: const InputDecoration(labelText: 'PSN Account ID (base64)'),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _pinController,
              keyboardType: TextInputType.number,
              maxLength: 8,
              decoration: const InputDecoration(labelText: '8-Digit Pairing PIN'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(ctx).pop(), child: const Text('Cancel')),
          ElevatedButton(
            onPressed: () async {
              final ok = await ref.read(bridgeControlClientProvider).registerConsolePin(
                host: console.host,
                psnAccountId: _psnIdController.text,
                pin: _pinController.text,
              );
              if (!ctx.mounted) return;
              Navigator.of(ctx).pop();
              setState(() => _statusNote = ok
                  ? 'PIN registration succeeded for ${console.name}'
                  : 'PIN registration failed');
            },
            child: const Text('Pair Console'),
          ),
        ],
      ),
    );
  }

  Future<void> _createSession() async {
    setState(() {
      _creating = true;
      _statusNote = null;
    });
    try {
      final session = await ref.read(sessionCoordinatorProvider).createHostSession(
        driverMode: _driverMode,
        consoleType: _consoleType,
        consoleName: _consoleNameController.text,
      );
      setState(() => _statusNote = 'Session ready — share code ${session.joinCode}');
    } catch (e) {
      setState(() => _statusNote = 'Failed to create session: $e');
    } finally {
      if (mounted) setState(() => _creating = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final bridge = ref.watch(bridgeStatusProvider).valueOrNull ??
        ref.read(bridgeControlClientProvider).status;
    final activeSession = ref.watch(activeSessionStateProvider).valueOrNull ??
        ref.read(sessionCoordinatorProvider).state;
    final friends = ref.watch(friendsControllerProvider);

    return Scaffold(
      appBar: AppBar(title: const Text('Create Session (Host)')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          if (_statusNote != null)
            Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: PsColors.surfaceElevated,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: PsColors.cyan.withValues(alpha: 0.45)),
              ),
              child: Text(_statusNote!, style: const TextStyle(fontSize: 12.5)),
            ),

          // Bridge Connection
          PsSectionCard(
            title: '1. LAN PlayStation Input Bridge',
            trailing: PsStatusBadge(
              label: bridge.connected ? 'Connected' : 'Offline',
              color: bridge.connected ? PsColors.emerald : PsColors.amber,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _bridgeUrlController,
                  decoration: const InputDecoration(
                    labelText: 'Bridge Control WS URL',
                    hintText: 'ws://127.0.0.1:9455',
                  ),
                ),
                const SizedBox(height: 10),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: _connectBridge,
                        icon: const Icon(Icons.link_rounded),
                        label: const Text('Connect Bridge'),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: bridge.connected
                            ? () => ref.read(bridgeControlClientProvider).discoverConsoles()
                            : null,
                        icon: const Icon(Icons.search_rounded),
                        label: const Text('Discover PS4/PS5'),
                      ),
                    ),
                  ],
                ),
                if (bridge.discoveredConsoles.isNotEmpty) ...[
                  const SizedBox(height: 10),
                  for (final console in bridge.discoveredConsoles)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.tv_rounded, color: PsColors.cyan),
                      title: Text('${console.name} (${console.consoleType.label})'),
                      subtitle: Text(console.host),
                      trailing: TextButton(
                        onPressed: () => _showPinModal(console),
                        child: Text(console.isRegistered ? 'Paired' : 'Pair PIN'),
                      ),
                    ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Output Driver & Target Console
          PsSectionCard(
            title: '2. Console & Output Driver',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                SegmentedButton<ConsoleTargetType>(
                  segments: const [
                    ButtonSegment(value: ConsoleTargetType.ps5, label: Text('PS5')),
                    ButtonSegment(value: ConsoleTargetType.ps4, label: Text('PS4')),
                  ],
                  selected: {_consoleType},
                  onSelectionChanged: (sel) => setState(() => _consoleType = sel.first),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _consoleNameController,
                  decoration: const InputDecoration(labelText: 'Console Label'),
                ),
                const SizedBox(height: 12),
                DropdownButtonFormField<DriverMode>(
                  initialValue: _driverMode,
                  decoration: const InputDecoration(labelText: 'Output Driver'),
                  items: [
                    for (final mode in DriverMode.values)
                      DropdownMenuItem(
                        value: mode,
                        child: Text(mode.label),
                      ),
                  ],
                  onChanged: (mode) {
                    if (mode == null) return;
                    setState(() => _driverMode = mode);
                    ref.read(bridgeControlClientProvider).selectDriver(mode);
                  },
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),

          // Session Code & Lobby
          PsSectionCard(
            title: '3. Private Room Code & E2EE Lobby',
            child: activeSession.session == null
                ? ElevatedButton.icon(
                    onPressed: _creating ? null : _createSession,
                    icon: const Icon(Icons.add_box_rounded),
                    label: Text(_creating ? 'Generating...' : 'Generate 6-Char Session Code'),
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
                        decoration: BoxDecoration(
                          color: PsColors.bgDeep,
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: PsColors.cyan),
                        ),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              activeSession.session!.joinCode,
                              style: PsTextStyles.monoMetric.copyWith(
                                fontSize: 32,
                                letterSpacing: 6,
                                color: PsColors.cyan,
                              ),
                            ),
                            const SizedBox(width: 12),
                            IconButton(
                              tooltip: 'Copy code',
                              onPressed: () {
                                Clipboard.setData(
                                  ClipboardData(text: activeSession.session!.joinCode),
                                );
                                setState(() => _statusNote = 'Copied room code!');
                              },
                              icon: const Icon(Icons.copy_rounded, color: PsColors.cyan),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 12),
                      if (activeSession.sasCode != null)
                        PsStatusBadge(
                          label: 'E2EE SAS Verification: ${activeSession.sasCode}',
                          color: PsColors.emerald,
                          icon: Icons.verified_user_rounded,
                        ),
                      if (friends.accepted.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        const Text('INVITE ONLINE FRIEND', style: PsTextStyles.monoLabel),
                        const SizedBox(height: 6),
                        Wrap(
                          spacing: 6,
                          runSpacing: 6,
                          children: [
                            for (final f in friends.accepted)
                              ActionChip(
                                label: Text('Invite ${f.user.displayName}'),
                                onPressed: () => ref
                                    .read(sessionCoordinatorProvider)
                                    .inviteFriend(f.user.id),
                              ),
                          ],
                        ),
                      ],
                      const SizedBox(height: 14),
                      ElevatedButton.icon(
                        onPressed: () async {
                          final settings = ref.read(appSettingsProvider);
                          await ref.read(sessionCoordinatorProvider).startActiveStreaming(
                            calibration: settings.calibration,
                            transportPreference: settings.transportPreference,
                          );
                          if (context.mounted) {
                            Navigator.of(context).pushNamed('/session/active');
                          }
                        },
                        icon: const Icon(Icons.play_arrow_rounded),
                        label: const Text('Start Active Session'),
                      ),
                    ],
                  ),
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_providers.dart';
import '../theme/ps_theme.dart';
import '../widgets/status_badges.dart';

class HomeDashboardScreen extends ConsumerStatefulWidget {
  const HomeDashboardScreen({super.key});

  @override
  ConsumerState<HomeDashboardScreen> createState() => _HomeDashboardScreenState();
}

class _HomeDashboardScreenState extends ConsumerState<HomeDashboardScreen> {
  final _addFriendController = TextEditingController();

  @override
  void dispose() {
    _addFriendController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final friends = ref.watch(friendsControllerProvider);
    final controllers = ref.watch(connectedControllersProvider).valueOrNull ?? const [];
    final virtualEnabled = ref.watch(virtualEnabledProvider);
    final bridge = ref.watch(bridgeStatusProvider).valueOrNull ??
        ref.read(bridgeControlClientProvider).status;
    final activeSession = ref.watch(activeSessionStateProvider).valueOrNull ??
        ref.read(sessionCoordinatorProvider).state;

    final activePad = controllers.isNotEmpty ? controllers.first : null;
    final userName = auth.user?.displayName ?? 'Guest Player';
    final userHandle = auth.user != null ? '@${auth.user!.username}' : 'Offline Mode';

    return Scaffold(
      appBar: AppBar(
        title: const Text('PS Bridge Dashboard'),
        actions: [
          IconButton(
            tooltip: 'Refresh friends & invites',
            onPressed: () => ref.read(friendsControllerProvider.notifier).refresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () => Navigator.of(context).pushNamed('/settings'),
            icon: const Icon(Icons.settings_rounded),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          // Profile Header
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: Row(
                children: [
                  CircleAvatar(
                    radius: 24,
                    backgroundColor: PsColors.cobalt.withValues(alpha: 0.35),
                    child: Text(
                      userName.isNotEmpty ? userName[0].toUpperCase() : 'P',
                      style: const TextStyle(
                        fontSize: 20,
                        fontWeight: FontWeight.w800,
                        color: PsColors.cyan,
                      ),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(userName, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 16)),
                        Text(userHandle, style: const TextStyle(color: PsColors.textSecondary, fontSize: 12.5)),
                      ],
                    ),
                  ),
                  PsStatusBadge(
                    label: auth.isAuthenticated ? 'Online' : 'Local',
                    color: auth.isAuthenticated ? PsColors.emerald : PsColors.amber,
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 12),

          // Live Status Row
          Row(
            children: [
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => Navigator.of(context).pushNamed('/controller/connect'),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('CONTROLLER', style: PsTextStyles.monoLabel),
                          const SizedBox(height: 6),
                          Text(
                            activePad != null
                                ? activePad.model.displayName
                                : (virtualEnabled ? 'Virtual DualSense' : 'Not Connected'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(fontWeight: FontWeight.w700),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            activePad != null
                                ? 'Battery: ${activePad.batteryLabel}'
                                : (virtualEnabled ? 'Injector Active' : 'Tap to pair BT pad'),
                            style: const TextStyle(color: PsColors.textSecondary, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: InkWell(
                  borderRadius: BorderRadius.circular(14),
                  onTap: () => Navigator.of(context).pushNamed('/session/create'),
                  child: Card(
                    child: Padding(
                      padding: const EdgeInsets.all(14),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          const Text('LAN PS BRIDGE', style: PsTextStyles.monoLabel),
                          const SizedBox(height: 6),
                          Text(
                            bridge.connected ? 'Connected' : 'Standby',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              color: bridge.connected ? PsColors.emerald : PsColors.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 4),
                          Text(
                            bridge.driverMode.label,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(color: PsColors.textSecondary, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),

          // Quick Actions Grid
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              _ActionTile(
                icon: Icons.add_circle_outline_rounded,
                label: 'Host Session',
                subtitle: 'User A • PS Bridge',
                accent: PsColors.cyan,
                onTap: () => Navigator.of(context).pushNamed('/session/create'),
              ),
              _ActionTile(
                icon: Icons.login_rounded,
                label: 'Join Session',
                subtitle: 'User B • 6-Char Code',
                accent: PsColors.emerald,
                onTap: () => Navigator.of(context).pushNamed('/session/join'),
              ),
              _ActionTile(
                icon: Icons.gamepad_rounded,
                label: 'Test Controller',
                subtitle: '19 Buttons • IMU • Pad',
                accent: PsColors.violet,
                onTap: () => Navigator.of(context).pushNamed('/controller/test'),
              ),
              _ActionTile(
                icon: Icons.insights_rounded,
                label: 'Network HUD',
                subtitle: 'RTT • Jitter • Loss',
                accent: PsColors.amber,
                onTap: () => Navigator.of(context).pushNamed('/diagnostics/network'),
              ),
            ],
          ),
          if (activeSession.isStreaming) ...[
            const SizedBox(height: 14),
            ElevatedButton.icon(
              onPressed: () => Navigator.of(context).pushNamed('/session/active'),
              icon: const Icon(Icons.play_arrow_rounded),
              label: const Text('Return to Active Gaming Session'),
            ),
          ],
          const SizedBox(height: 16),

          // Friends & Invitations Panel
          PsSectionCard(
            title: 'Friends & Invitations',
            trailing: PsStatusBadge(
              label: '${friends.accepted.length} friends',
              color: PsColors.cyan,
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _addFriendController,
                        decoration: const InputDecoration(
                          hintText: 'Add friend by username...',
                          isDense: true,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    ElevatedButton(
                      onPressed: () {
                        final name = _addFriendController.text.trim();
                        if (name.isEmpty) return;
                        ref
                            .read(friendsControllerProvider.notifier)
                            .sendRequest(username: name);
                        _addFriendController.clear();
                      },
                      child: const Text('Add'),
                    ),
                  ],
                ),
                if (friends.pendingInvites.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('PENDING SESSION INVITES', style: PsTextStyles.monoLabel),
                  const SizedBox(height: 6),
                  for (final invite in friends.pendingInvites)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: const Icon(Icons.videogame_asset, color: PsColors.emerald),
                      title: Text('${invite.inviter.displayName} • ${invite.joinCode}'),
                      subtitle: Text('${invite.consoleType.toUpperCase()} • ${invite.driverMode}'),
                      trailing: TextButton(
                        onPressed: () => Navigator.of(context)
                            .pushNamed('/session/join', arguments: invite.joinCode),
                        child: const Text('Join'),
                      ),
                    ),
                ],
                if (friends.incoming.isNotEmpty) ...[
                  const SizedBox(height: 12),
                  const Text('FRIEND REQUESTS', style: PsTextStyles.monoLabel),
                  for (final req in friends.incoming)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      title: Text(req.user.displayName),
                      subtitle: Text('@${req.user.username}'),
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          IconButton(
                            icon: const Icon(Icons.check_circle, color: PsColors.emerald),
                            onPressed: () =>
                                ref.read(friendsControllerProvider.notifier).accept(req.id),
                          ),
                          IconButton(
                            icon: const Icon(Icons.cancel, color: PsColors.crimson),
                            onPressed: () =>
                                ref.read(friendsControllerProvider.notifier).decline(req.id),
                          ),
                        ],
                      ),
                    ),
                ],
                const SizedBox(height: 10),
                if (friends.accepted.isEmpty)
                  const Text(
                    'No friends listed yet. Add a friend above or share your 6-character session code.',
                    style: TextStyle(color: PsColors.textMuted, fontSize: 12.5),
                  )
                else
                  for (final f in friends.accepted)
                    ListTile(
                      dense: true,
                      contentPadding: EdgeInsets.zero,
                      leading: Icon(
                        Icons.circle,
                        size: 11,
                        color: f.online ? PsColors.emerald : PsColors.textMuted,
                      ),
                      title: Text(f.user.displayName),
                      subtitle: Text('@${f.user.username}'),
                      trailing: activeSession.session != null
                          ? TextButton(
                              onPressed: () => ref
                                  .read(sessionCoordinatorProvider)
                                  .inviteFriend(f.user.id),
                              child: const Text('Invite'),
                            )
                          : IconButton(
                              icon: const Icon(Icons.person_remove_outlined, size: 18),
                              onPressed: () =>
                                  ref.read(friendsControllerProvider.notifier).remove(f.id),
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

class _ActionTile extends StatelessWidget {
  const _ActionTile({
    required this.icon,
    required this.label,
    required this.subtitle,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final String subtitle;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final width = (MediaQuery.of(context).size.width - 42) / 2;
    return SizedBox(
      width: width.clamp(140.0, 280.0),
      child: InkWell(
        borderRadius: BorderRadius.circular(14),
        onTap: onTap,
        child: Card(
          child: Padding(
            padding: const EdgeInsets.all(14),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(icon, color: accent, size: 24),
                const SizedBox(height: 10),
                Text(label, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14)),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  style: const TextStyle(color: PsColors.textSecondary, fontSize: 11.5),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../bluetooth_controller/models.dart';
import '../../providers/app_providers.dart';
import '../../serialization/constants.dart';
import '../../session_management/models.dart';
import '../theme/ps_theme.dart';
import '../widgets/ps_chrome.dart';
import '../widgets/status_badges.dart';

class HomeDashboardScreen extends ConsumerStatefulWidget {
  const HomeDashboardScreen({super.key});

  @override
  ConsumerState<HomeDashboardScreen> createState() =>
      _HomeDashboardScreenState();
}

class _HomeDashboardScreenState extends ConsumerState<HomeDashboardScreen> {
  final _addFriendController = TextEditingController();

  @override
  void dispose() {
    _addFriendController.dispose();
    super.dispose();
  }

  void _submitAddFriend() {
    final name = _addFriendController.text.trim();
    if (name.isEmpty) return;
    ref.read(friendsControllerProvider.notifier).sendRequest(username: name);
    _addFriendController.clear();
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final friends = ref.watch(friendsControllerProvider);
    final controllers =
        ref.watch(connectedControllersProvider).valueOrNull ?? const [];
    final virtualEnabled = ref.watch(virtualEnabledProvider);
    final bridge = ref.watch(bridgeStatusProvider).valueOrNull ??
        ref.read(bridgeControlClientProvider).status;
    final activeSession = ref.watch(activeSessionStateProvider).valueOrNull ??
        ref.read(sessionCoordinatorProvider).state;

    final activePad = controllers.isNotEmpty ? controllers.first : null;
    final userName = auth.user?.displayName ?? 'Guest Operator';
    final userHandle =
        auth.user != null ? '@${auth.user!.username}' : '@local_sandbox';

    return PsAmbientScaffold(
      accentGlow: PsColors.psBlue,
      appBar: AppBar(
        title: const Text('PS Bridge Dashboard'),
        actions: [
          IconButton(
            tooltip: 'Network Telemetry',
            onPressed: () =>
                Navigator.of(context).pushNamed('/diagnostics/network'),
            icon: const Icon(Icons.insights_rounded),
          ),
          IconButton(
            tooltip: 'Refresh friends & invites',
            onPressed: () =>
                ref.read(friendsControllerProvider.notifier).refresh(),
            icon: const Icon(Icons.refresh_rounded),
          ),
          IconButton(
            tooltip: 'Settings',
            onPressed: () => Navigator.of(context).pushNamed('/settings'),
            icon: const Icon(Icons.settings_rounded),
          ),
        ],
      ),
      body: LayoutBuilder(
        builder: (context, constraints) {
          final isWide = constraints.maxWidth >= 680;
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
                if (activeSession.isStreaming) ...[
                  _ActiveStreamingBanner(
                    joinCode: activeSession.session?.joinCode ?? 'LIVE',
                    onResume: () =>
                        Navigator.of(context).pushNamed('/session/active'),
                  ),
                  const SizedBox(height: 14),
                ],
                _GamerProfileHeader(
                  userName: userName,
                  userHandle: userHandle,
                  isOnline: auth.isAuthenticated,
                  isWide: isWide,
                ),
                const SizedBox(height: 14),
                if (isWide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _ControllerHardwareBentoCard(
                          activePad: activePad,
                          virtualEnabled: virtualEnabled,
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: _LanBridgeBentoCard(bridge: bridge),
                      ),
                    ],
                  )
                else ...[
                  _ControllerHardwareBentoCard(
                    activePad: activePad,
                    virtualEnabled: virtualEnabled,
                  ),
                  const SizedBox(height: 12),
                  _LanBridgeBentoCard(bridge: bridge),
                ],
                const SizedBox(height: 14),
                if (isWide)
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _PrimaryRoleHeroCard(
                          roleBadge: 'USER A • CONSOLE HOST',
                          title: 'Host Session',
                          subtitle:
                              'Attach LAN Remote Play / ViGEm / GIMX bridge and issue a 6-char room code.',
                          icon: Icons.router_rounded,
                          accent: PsColors.cyan,
                          onTap: () => Navigator.of(context)
                              .pushNamed('/session/create'),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(
                        child: _PrimaryRoleHeroCard(
                          roleBadge: 'USER B • REMOTE PLAYER',
                          title: 'Join Session',
                          subtitle:
                              'Enter a 6-char Crockford Base32 invite code and establish X25519 E2EE stream.',
                          icon: Icons.sports_esports_rounded,
                          accent: PsColors.emerald,
                          onTap: () => Navigator.of(context)
                              .pushNamed('/session/join'),
                        ),
                      ),
                    ],
                  )
                else ...[
                  _PrimaryRoleHeroCard(
                    roleBadge: 'USER A • CONSOLE HOST',
                    title: 'Host Session',
                    subtitle:
                        'Attach LAN Remote Play / ViGEm / GIMX bridge and issue a 6-char room code.',
                    icon: Icons.router_rounded,
                    accent: PsColors.cyan,
                    onTap: () =>
                        Navigator.of(context).pushNamed('/session/create'),
                  ),
                  const SizedBox(height: 12),
                  _PrimaryRoleHeroCard(
                    roleBadge: 'USER B • REMOTE PLAYER',
                    title: 'Join Session',
                    subtitle:
                        'Enter a 6-char Crockford Base32 invite code and establish X25519 E2EE stream.',
                    icon: Icons.sports_esports_rounded,
                    accent: PsColors.emerald,
                    onTap: () =>
                        Navigator.of(context).pushNamed('/session/join'),
                  ),
                ],
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: _UtilityQuickTile(
                        icon: Icons.gamepad_rounded,
                        title: 'Controller Lab',
                        subtitle: '19 Buttons • Pad • IMU',
                        accent: PsColors.violet,
                        onTap: () =>
                            Navigator.of(context).pushNamed('/controller/test'),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: _UtilityQuickTile(
                        icon: Icons.insights_rounded,
                        title: 'Network Telemetry',
                        subtitle: 'RTT • Jitter • Loss',
                        accent: PsColors.amber,
                        onTap: () => Navigator.of(context)
                            .pushNamed('/diagnostics/network'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 16),
                PsSectionCard(
                  title: 'Friends & Invitations',
                  subtitle:
                      'Direct session invites and real-time operator presence',
                  icon: Icons.people_alt_rounded,
                  accent: PsColors.cyan,
                  trailing: PsStatusBadge(
                    label: '${friends.accepted.length} Friends',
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
                              onSubmitted: (_) => _submitAddFriend(),
                              decoration: const InputDecoration(
                                hintText: 'Add friend by @username...',
                                prefixIcon: Icon(
                                  Icons.person_search_rounded,
                                  size: 20,
                                ),
                                isDense: true,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                          SizedBox(
                            height: 44,
                            child: ElevatedButton.icon(
                              onPressed: _submitAddFriend,
                              icon: const Icon(
                                Icons.person_add_alt_1_rounded,
                                size: 18,
                              ),
                              label: const Text('Add'),
                            ),
                          ),
                        ],
                      ),
                      if (friends.pendingInvites.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        const Text(
                          'INCOMING SESSION INVITES',
                          style: PsTextStyles.monoLabel,
                        ),
                        const SizedBox(height: 8),
                        for (final invite in friends.pendingInvites)
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.all(12),
                            decoration: BoxDecoration(
                              color: PsColors.emerald.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(
                                color: PsColors.emerald.withValues(alpha: 0.35),
                              ),
                            ),
                            child: Row(
                              children: [
                                const Icon(
                                  Icons.videogame_asset_rounded,
                                  color: PsColors.emerald,
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        '${invite.inviter.displayName} • ${invite.joinCode}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        '${invite.consoleType.toUpperCase()} • ${invite.driverMode}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: PsColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                ElevatedButton(
                                  onPressed: () => Navigator.of(context)
                                      .pushNamed(
                                        '/session/join',
                                        arguments: invite.joinCode,
                                      ),
                                  child: const Text('Join'),
                                ),
                              ],
                            ),
                          ),
                      ],
                      if (friends.incoming.isNotEmpty) ...[
                        const SizedBox(height: 16),
                        const Text(
                          'PENDING FRIEND REQUESTS',
                          style: PsTextStyles.monoLabel,
                        ),
                        const SizedBox(height: 8),
                        for (final req in friends.incoming)
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: PsColors.surfaceElevated,
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: PsColors.surfaceBorder),
                            ),
                            child: Row(
                              children: [
                                CircleAvatar(
                                  radius: 16,
                                  backgroundColor:
                                      PsColors.psBlue.withValues(alpha: 0.28),
                                  child: Text(
                                    req.user.displayName.isNotEmpty
                                        ? req.user.displayName[0].toUpperCase()
                                        : 'P',
                                    style: const TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                      color: PsColors.cyan,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        req.user.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                          fontSize: 13.5,
                                        ),
                                      ),
                                      Text(
                                        '@${req.user.username}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontSize: 11.5,
                                          color: PsColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                TextButton.icon(
                                  onPressed: () => ref
                                      .read(friendsControllerProvider.notifier)
                                      .accept(req.id),
                                  icon: const Icon(
                                    Icons.check_circle_rounded,
                                    color: PsColors.emerald,
                                    size: 18,
                                  ),
                                  label: const Text(
                                    'Accept',
                                    style: TextStyle(color: PsColors.emerald),
                                  ),
                                ),
                                IconButton(
                                  tooltip: 'Decline',
                                  onPressed: () => ref
                                      .read(friendsControllerProvider.notifier)
                                      .decline(req.id),
                                  icon: const Icon(
                                    Icons.close_rounded,
                                    color: PsColors.textMuted,
                                    size: 18,
                                  ),
                                ),
                              ],
                            ),
                          ),
                      ],
                      const SizedBox(height: 14),
                      if (friends.accepted.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(16),
                          decoration: BoxDecoration(
                            color: PsColors.bgDeep.withValues(alpha: 0.55),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: PsColors.surfaceBorder),
                          ),
                          child: const Row(
                            children: [
                              Icon(
                                Icons.group_add_outlined,
                                color: PsColors.textMuted,
                                size: 24,
                              ),
                              SizedBox(width: 12),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      'No friends on your roster yet',
                                      style: TextStyle(
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                        color: PsColors.textPrimary,
                                      ),
                                    ),
                                    SizedBox(height: 2),
                                    Text(
                                      'Add a friend by @username above, or share a 6-character session invite code directly.',
                                      style: TextStyle(
                                        color: PsColors.textSecondary,
                                        fontSize: 12,
                                        height: 1.35,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        for (final f in friends.accepted)
                          Container(
                            margin: const EdgeInsets.only(bottom: 8),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 12,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: PsColors.surfaceElevated
                                  .withValues(alpha: 0.7),
                              borderRadius: BorderRadius.circular(12),
                              border: Border.all(color: PsColors.surfaceBorder),
                            ),
                            child: Row(
                              children: [
                                Stack(
                                  children: [
                                    CircleAvatar(
                                      radius: 18,
                                      backgroundColor: PsColors.psBlue
                                          .withValues(alpha: 0.25),
                                      child: Text(
                                        f.user.displayName.isNotEmpty
                                            ? f.user.displayName[0]
                                                .toUpperCase()
                                            : 'P',
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w800,
                                          color: PsColors.cyan,
                                        ),
                                      ),
                                    ),
                                    Positioned(
                                      right: 0,
                                      bottom: 0,
                                      child: Container(
                                        width: 11,
                                        height: 11,
                                        decoration: BoxDecoration(
                                          color: f.online
                                              ? PsColors.emerald
                                              : PsColors.textMuted,
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: PsColors.surface,
                                            width: 2,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(width: 12),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      Text(
                                        f.user.displayName,
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: const TextStyle(
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      Text(
                                        '@${f.user.username} • ${f.online ? 'Online' : 'Offline'}',
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          fontSize: 11.5,
                                          color: f.online
                                              ? PsColors.emerald
                                              : PsColors.textSecondary,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                if (activeSession.session != null)
                                  OutlinedButton.icon(
                                    onPressed: () => ref
                                        .read(sessionCoordinatorProvider)
                                        .inviteFriend(f.user.id),
                                    icon: const Icon(
                                      Icons.send_rounded,
                                      size: 15,
                                    ),
                                    label: const Text('Invite'),
                                  )
                                else
                                  IconButton(
                                    tooltip: 'Remove friend',
                                    icon: const Icon(
                                      Icons.person_remove_outlined,
                                      size: 18,
                                      color: PsColors.textMuted,
                                    ),
                                    onPressed: () => ref
                                        .read(
                                          friendsControllerProvider.notifier,
                                        )
                                        .remove(f.id),
                                  ),
                              ],
                            ),
                          ),
                    ],
                  ),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}

class _ActiveStreamingBanner extends StatelessWidget {
  const _ActiveStreamingBanner({
    required this.joinCode,
    required this.onResume,
  });

  final String joinCode;
  final VoidCallback onResume;

  @override
  Widget build(BuildContext context) {
    return PsGlassCard(
      accentColor: PsColors.emerald,
      onTap: onResume,
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
      child: Row(
        children: [
          const PsStatusBadge(
            label: 'LIVE E2EE SESSION',
            color: PsColors.emerald,
            pulsing: true,
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              'Room $joinCode • Return to Active Gaming Session',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: PsColors.textPrimary,
              ),
            ),
          ),
          const Icon(
            Icons.arrow_forward_ios_rounded,
            size: 15,
            color: PsColors.emerald,
          ),
        ],
      ),
    );
  }
}

class _GamerProfileHeader extends StatelessWidget {
  const _GamerProfileHeader({
    required this.userName,
    required this.userHandle,
    required this.isOnline,
    required this.isWide,
  });

  final String userName;
  final String userHandle;
  final bool isOnline;
  final bool isWide;

  @override
  Widget build(BuildContext context) {
    final ringColor = isOnline ? PsColors.emerald : PsColors.amber;

    return PsGlassCard(
      accentColor: PsColors.psBlue,
      padding: const EdgeInsets.all(16),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(2.5),
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              border: Border.all(color: ringColor, width: 2),
              boxShadow: [
                BoxShadow(
                  color: ringColor.withValues(alpha: 0.28),
                  blurRadius: 12,
                ),
              ],
            ),
            child: CircleAvatar(
              radius: 23,
              backgroundColor: PsColors.psBlue.withValues(alpha: 0.35),
              child: Text(
                userName.isNotEmpty ? userName[0].toUpperCase() : 'P',
                style: const TextStyle(
                  fontSize: 20,
                  fontWeight: FontWeight.w800,
                  color: PsColors.cyan,
                ),
              ),
            ),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  userName,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w800,
                    fontSize: 17,
                    color: PsColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  userHandle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PsTextStyles.monoLabel.copyWith(
                    color: PsColors.textSecondary,
                    fontSize: 11.5,
                  ),
                ),
              ],
            ),
          ),
          if (isWide) ...[
            OutlinedButton.icon(
              onPressed: () =>
                  Navigator.of(context).pushNamed('/controller/connect'),
              icon: const Icon(Icons.bluetooth_rounded, size: 16),
              label: const Text('Devices'),
            ),
            const SizedBox(width: 10),
          ],
          PsStatusBadge(
            label: isOnline ? 'Online' : 'Local Mode',
            color: ringColor,
            pulsing: isOnline,
          ),
        ],
      ),
    );
  }
}

class _ControllerHardwareBentoCard extends StatelessWidget {
  const _ControllerHardwareBentoCard({
    required this.activePad,
    required this.virtualEnabled,
  });

  final ConnectedControllerInfo? activePad;
  final bool virtualEnabled;

  @override
  Widget build(BuildContext context) {
    final hasPad = activePad != null || virtualEnabled;
    final accent = hasPad ? PsColors.cyan : PsColors.amber;
    final batteryPct = activePad != null
        ? (activePad!.batteryLevel == kBatteryUnknown
            ? 1.0
            : (activePad!.batteryLevel / 100.0).clamp(0.0, 1.0))
        : (virtualEnabled ? 0.84 : 0.0);

    final modelTitle = activePad != null
        ? activePad!.model.displayName
        : (virtualEnabled ? 'Virtual DualSense Pad' : 'No Controller Paired');

    final badgeLabel = activePad != null
        ? activePad!.connectionType.label
        : (virtualEnabled ? 'Virtual Injector' : 'Tap to Pair');

    return PsGlassCard(
      accentColor: accent,
      onTap: () => Navigator.of(context).pushNamed('/controller/connect'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'CONTROLLER HARDWARE',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PsTextStyles.monoLabel,
                ),
              ),
              PsStatusBadge(
                label: badgeLabel,
                color: accent,
                icon: activePad?.connectionType == ControllerConnectionType.usb
                    ? Icons.usb_rounded
                    : Icons.bluetooth_rounded,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.sports_esports_rounded,
                  color: accent,
                  size: 22,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      modelTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      activePad != null
                          ? '${activePad!.vidPidLabel} • Battery ${activePad!.batteryLabel}'
                          : (virtualEnabled
                              ? 'Simulated 84% • Full 52B Telemetry'
                              : 'Pair PS5 DualSense or PS4 DualShock 4'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: PsColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          ClipRRect(
            borderRadius: BorderRadius.circular(99),
            child: LinearProgressIndicator(
              value: batteryPct,
              minHeight: 5,
              backgroundColor: PsColors.bgDeep,
              valueColor: AlwaysStoppedAnimation<Color>(
                hasPad ? PsColors.emerald : PsColors.surfaceBorder,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _LanBridgeBentoCard extends StatelessWidget {
  const _LanBridgeBentoCard({required this.bridge});

  final BridgeStatus bridge;

  @override
  Widget build(BuildContext context) {
    final accent = bridge.connected ? PsColors.emerald : PsColors.psBlue;

    return PsGlassCard(
      accentColor: accent,
      onTap: () => Navigator.of(context).pushNamed('/session/create'),
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'LAN PLAYSTATION BRIDGE',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PsTextStyles.monoLabel,
                ),
              ),
              PsStatusBadge(
                label: bridge.connected ? 'Bridge Active' : 'Standby',
                color: bridge.connected ? PsColors.emerald : PsColors.cyan,
                pulsing: bridge.connected,
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: accent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  Icons.settings_ethernet_rounded,
                  color: accent,
                  size: 22,
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      bridge.driverMode.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontWeight: FontWeight.w800,
                        fontSize: 14.5,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      bridge.consoleName != null
                          ? 'Target: ${bridge.consoleName}'
                          : bridge.bridgeUrl,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: PsColors.textSecondary,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Icon(
                Icons.health_and_safety_outlined,
                size: 13,
                color: bridge.watchdogTripped
                    ? PsColors.amber
                    : PsColors.textMuted,
              ),
              const SizedBox(width: 5),
              Expanded(
                child: Text(
                  '120 ms Dead-Man Failsafe Armed',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PsTextStyles.monoLabel.copyWith(fontSize: 10.5),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _PrimaryRoleHeroCard extends StatelessWidget {
  const _PrimaryRoleHeroCard({
    required this.roleBadge,
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.accent,
    required this.onTap,
  });

  final String roleBadge;
  final String title;
  final String subtitle;
  final IconData icon;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PsGlassCard(
      accentColor: accent,
      onTap: onTap,
      padding: const EdgeInsets.all(18),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 48,
            height: 48,
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: [
                  accent.withValues(alpha: 0.28),
                  accent.withValues(alpha: 0.08),
                ],
              ),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: accent.withValues(alpha: 0.45)),
            ),
            child: Icon(icon, color: accent, size: 25),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  roleBadge,
                  style: PsTextStyles.monoLabel.copyWith(
                    color: accent,
                    fontSize: 10,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  title,
                  style: const TextStyle(
                    fontSize: 17.5,
                    fontWeight: FontWeight.w800,
                    color: PsColors.textPrimary,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  subtitle,
                  style: const TextStyle(
                    fontSize: 12.2,
                    color: PsColors.textSecondary,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Icon(
            Icons.arrow_forward_rounded,
            color: accent,
            size: 20,
          ),
        ],
      ),
    );
  }
}

class _UtilityQuickTile extends StatelessWidget {
  const _UtilityQuickTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.accent,
    required this.onTap,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Color accent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return PsGlassCard(
      onTap: onTap,
      padding: const EdgeInsets.all(14),
      child: Row(
        children: [
          Container(
            padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, color: accent, size: 20),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontWeight: FontWeight.w700,
                    fontSize: 13.5,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  subtitle,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: PsColors.textSecondary,
                    fontSize: 11,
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

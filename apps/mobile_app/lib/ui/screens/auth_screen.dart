import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../providers/app_providers.dart';
import '../theme/ps_theme.dart';
import '../widgets/ps_chrome.dart';
import '../widgets/status_badges.dart';

class AuthScreen extends ConsumerStatefulWidget {
  const AuthScreen({super.key, this.initialTab = 0});

  final int initialTab;

  @override
  ConsumerState<AuthScreen> createState() => _AuthScreenState();
}

class _AuthScreenState extends ConsumerState<AuthScreen> {
  late int _activeTab;
  bool _obscureLoginPassword = true;
  bool _obscureRegPassword = true;

  final _loginFormKey = GlobalKey<FormState>();
  final _registerFormKey = GlobalKey<FormState>();

  final _loginIdController = TextEditingController();
  final _loginPasswordController = TextEditingController();

  final _regUsernameController = TextEditingController();
  final _regEmailController = TextEditingController();
  final _regDisplayNameController = TextEditingController();
  final _regPasswordController = TextEditingController();

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab.clamp(0, 1);
    _regPasswordController.addListener(_onPasswordChanged);
  }

  void _onPasswordChanged() {
    if (mounted && _activeTab == 1) {
      setState(() {});
    }
  }

  @override
  void dispose() {
    _regPasswordController.removeListener(_onPasswordChanged);
    _loginIdController.dispose();
    _loginPasswordController.dispose();
    _regUsernameController.dispose();
    _regEmailController.dispose();
    _regDisplayNameController.dispose();
    _regPasswordController.dispose();
    super.dispose();
  }

  Future<void> _submitLogin() async {
    if (!(_loginFormKey.currentState?.validate() ?? false)) return;
    final ok = await ref.read(authControllerProvider.notifier).login(
          _loginIdController.text,
          _loginPasswordController.text,
        );
    if (ok && mounted) {
      Navigator.of(context).pushReplacementNamed('/home');
    }
  }

  Future<void> _submitRegister() async {
    if (!(_registerFormKey.currentState?.validate() ?? false)) return;
    final ok = await ref.read(authControllerProvider.notifier).register(
          username: _regUsernameController.text,
          email: _regEmailController.text,
          password: _regPasswordController.text,
          displayName: _regDisplayNameController.text,
        );
    if (ok && mounted) {
      Navigator.of(context).pushReplacementNamed('/home');
    }
  }

  @override
  Widget build(BuildContext context) {
    final auth = ref.watch(authControllerProvider);
    final settings = ref.watch(appSettingsProvider);

    return PsAmbientScaffold(
      maxContentWidth: 540,
      accentGlow: PsColors.psBlue,
      appBar: AppBar(
        title: const Text('Account Access'),
        actions: [
          IconButton(
            tooltip: 'Configure endpoints',
            onPressed: () => Navigator.of(context).pushNamed('/settings'),
            icon: const Icon(Icons.tune_rounded),
          ),
        ],
      ),
      body: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(20, 12, 20, 28),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _ConsoleIdentityBanner(backendUrl: settings.backendUrl),
            const SizedBox(height: 16),
            _SegmentedAuthTabs(
              activeIndex: _activeTab,
              onChanged: (index) => setState(() => _activeTab = index),
            ),
            if (auth.errorMessage != null) ...[
              const SizedBox(height: 14),
              _ErrorAlertBanner(message: auth.errorMessage!),
            ],
            const SizedBox(height: 16),
            PsGlassCard(
              accentColor: PsColors.cyan,
              padding: const EdgeInsets.all(22),
              child: _activeTab == 0
                  ? _buildLoginForm(auth.isLoading)
                  : _buildRegisterForm(auth.isLoading),
            ),
            const SizedBox(height: 14),
            const _SecurityAssuranceFooter(),
          ],
        ),
      ),
    );
  }

  Widget _buildLoginForm(bool isLoading) {
    return Form(
      key: _loginFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'CONSOLE NETWORK SIGN-IN',
            style: PsTextStyles.monoLabel,
          ),
          const SizedBox(height: 4),
          const Text(
            'Authenticate to synchronize friends, session invites, and relay tickets.',
            style: TextStyle(fontSize: 12.5, color: PsColors.textSecondary),
          ),
          const SizedBox(height: 18),
          TextFormField(
            controller: _loginIdController,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Username or Email',
              hintText: 'player_one or player@domain.com',
              prefixIcon: Icon(Icons.alternate_email_rounded),
            ),
            validator: (v) => (v == null || v.trim().isEmpty)
                ? 'Enter your username or email'
                : null,
          ),
          const SizedBox(height: 14),
          TextFormField(
            controller: _loginPasswordController,
            obscureText: _obscureLoginPassword,
            onFieldSubmitted: (_) => _submitLogin(),
            decoration: InputDecoration(
              labelText: 'Password',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                tooltip: _obscureLoginPassword
                    ? 'Show password'
                    : 'Hide password',
                onPressed: () => setState(
                  () => _obscureLoginPassword = !_obscureLoginPassword,
                ),
                icon: Icon(
                  _obscureLoginPassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 20,
                ),
              ),
            ),
            validator: (v) =>
                (v == null || v.length < 8) ? 'Minimum 8 characters' : null,
          ),
          const SizedBox(height: 22),
          PsPrimaryButton(
            label: isLoading ? 'Signing In...' : 'Sign In',
            icon: Icons.login_rounded,
            isLoading: isLoading,
            onPressed: isLoading ? null : _submitLogin,
          ),
        ],
      ),
    );
  }

  Widget _buildRegisterForm(bool isLoading) {
    return Form(
      key: _registerFormKey,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Text(
            'NEW PLAYER PROFILE',
            style: PsTextStyles.monoLabel,
          ),
          const SizedBox(height: 4),
          const Text(
            'Create an encrypted operator profile for hosting and joining private sessions.',
            style: TextStyle(fontSize: 12.5, color: PsColors.textSecondary),
          ),
          const SizedBox(height: 18),
          TextFormField(
            controller: _regUsernameController,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Username',
              hintText: 'dualsense_ace',
              prefixIcon: Icon(Icons.person_outline_rounded),
            ),
            validator: (v) => (v == null || v.trim().length < 3)
                ? 'At least 3 characters'
                : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _regDisplayNameController,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Display Name',
              hintText: 'Player One',
              prefixIcon: Icon(Icons.badge_outlined),
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _regEmailController,
            keyboardType: TextInputType.emailAddress,
            textInputAction: TextInputAction.next,
            decoration: const InputDecoration(
              labelText: 'Email',
              hintText: 'player@domain.com',
              prefixIcon: Icon(Icons.email_outlined),
            ),
            validator: (v) => (v == null || !v.contains('@'))
                ? 'Enter a valid email address'
                : null,
          ),
          const SizedBox(height: 12),
          TextFormField(
            controller: _regPasswordController,
            obscureText: _obscureRegPassword,
            onFieldSubmitted: (_) => _submitRegister(),
            decoration: InputDecoration(
              labelText: 'Password',
              prefixIcon: const Icon(Icons.lock_outline_rounded),
              suffixIcon: IconButton(
                tooltip:
                    _obscureRegPassword ? 'Show password' : 'Hide password',
                onPressed: () => setState(
                  () => _obscureRegPassword = !_obscureRegPassword,
                ),
                icon: Icon(
                  _obscureRegPassword
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                  size: 20,
                ),
              ),
            ),
            validator: (v) =>
                (v == null || v.length < 8) ? 'Minimum 8 characters' : null,
          ),
          const SizedBox(height: 10),
          _PasswordStrengthMeter(password: _regPasswordController.text),
          const SizedBox(height: 20),
          PsPrimaryButton(
            label: isLoading ? 'Creating...' : 'Create Account',
            icon: Icons.person_add_alt_1_rounded,
            isLoading: isLoading,
            onPressed: isLoading ? null : _submitRegister,
          ),
        ],
      ),
    );
  }
}

class _ConsoleIdentityBanner extends StatelessWidget {
  const _ConsoleIdentityBanner({required this.backendUrl});

  final String backendUrl;

  @override
  Widget build(BuildContext context) {
    return PsGlassCard(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                colors: [PsColors.psBlue, PsColors.cyan],
              ),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.verified_user_rounded,
              color: Colors.white,
              size: 19,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  'SIGNALING & AUTH ENDPOINT',
                  style: PsTextStyles.monoLabel,
                ),
                const SizedBox(height: 2),
                Text(
                  backendUrl,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: PsTextStyles.monoLabel.copyWith(
                    color: PsColors.cyan,
                    fontWeight: FontWeight.w700,
                    fontSize: 12,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          const PsStatusBadge(
            label: 'Argon2id + JWT',
            color: PsColors.emerald,
            icon: Icons.shield_rounded,
          ),
        ],
      ),
    );
  }
}

class _SegmentedAuthTabs extends StatelessWidget {
  const _SegmentedAuthTabs({
    required this.activeIndex,
    required this.onChanged,
  });

  final int activeIndex;
  final ValueChanged<int> onChanged;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: PsColors.surface,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: PsColors.surfaceBorder),
      ),
      child: Row(
        children: [
          Expanded(
            child: _SegmentButton(
              label: 'Sign In',
              icon: Icons.login_rounded,
              selected: activeIndex == 0,
              onTap: () => onChanged(0),
            ),
          ),
          const SizedBox(width: 4),
          Expanded(
            child: _SegmentButton(
              label: 'Register',
              icon: Icons.person_add_alt_1_rounded,
              selected: activeIndex == 1,
              onTap: () => onChanged(1),
            ),
          ),
        ],
      ),
    );
  }
}

class _SegmentButton extends StatelessWidget {
  const _SegmentButton({
    required this.label,
    required this.icon,
    required this.selected,
    required this.onTap,
  });

  final String label;
  final IconData icon;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        child: AnimatedContainer(
        duration: const Duration(milliseconds: 160),
        padding: const EdgeInsets.symmetric(vertical: 11, horizontal: 12),
        decoration: BoxDecoration(
          gradient: selected
              ? const LinearGradient(
                  colors: [PsColors.psBlue, PsColors.cobalt],
                )
              : null,
          borderRadius: BorderRadius.circular(10),
          border: selected
              ? Border.all(color: PsColors.cyan.withValues(alpha: 0.6))
              : null,
          boxShadow: selected
              ? [
                  BoxShadow(
                    color: PsColors.psBlue.withValues(alpha: 0.32),
                    blurRadius: 12,
                    offset: const Offset(0, 2),
                  ),
                ]
              : null,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Icon(
              icon,
              size: 17,
              color: selected ? Colors.white : PsColors.textSecondary,
            ),
            const SizedBox(width: 7),
            Flexible(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13.5,
                  fontWeight: FontWeight.w700,
                  color: selected ? Colors.white : PsColors.textSecondary,
                ),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

class _ErrorAlertBanner extends StatelessWidget {
  const _ErrorAlertBanner({required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: PsColors.crimson.withValues(alpha: 0.14),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: PsColors.crimson.withValues(alpha: 0.55)),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const Icon(
            Icons.error_outline_rounded,
            color: PsColors.crimson,
            size: 19,
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: const TextStyle(
                color: PsColors.crimson,
                fontSize: 12.5,
                height: 1.35,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _PasswordStrengthMeter extends StatelessWidget {
  const _PasswordStrengthMeter({required this.password});

  final String password;

  int _computeScore(String value) {
    if (value.isEmpty) return 0;
    var score = 0;
    if (value.length >= 8) score++;
    if (value.length >= 12) score++;
    if (RegExp(r'[A-Z]').hasMatch(value) && RegExp(r'[0-9]').hasMatch(value)) {
      score++;
    }
    if (RegExp(r'[^A-Za-z0-9]').hasMatch(value)) score++;
    return score.clamp(1, 4);
  }

  @override
  Widget build(BuildContext context) {
    final score = _computeScore(password);
    final (label, color) = switch (score) {
      0 => ('8+ chars recommended', PsColors.textMuted),
      1 => ('Weak', PsColors.crimson),
      2 => ('Fair', PsColors.amber),
      3 => ('Strong', PsColors.cyan),
      _ => ('Esports Grade', PsColors.emerald),
    };

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            for (var i = 0; i < 4; i++) ...[
              Expanded(
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 160),
                  height: 5,
                  decoration: BoxDecoration(
                    color: i < score ? color : PsColors.surfaceBorder,
                    borderRadius: BorderRadius.circular(99),
                  ),
                ),
              ),
              if (i < 3) const SizedBox(width: 5),
            ],
          ],
        ),
        const SizedBox(height: 5),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            const Text(
              'KEY ENTROPY',
              style: PsTextStyles.monoLabel,
            ),
            Text(
              label,
              style: TextStyle(
                fontSize: 11,
                fontWeight: FontWeight.w700,
                color: color,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _SecurityAssuranceFooter extends StatelessWidget {
  const _SecurityAssuranceFooter();

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(
            Icons.lock_rounded,
            size: 14,
            color: PsColors.textMuted.withValues(alpha: 0.9),
          ),
          const SizedBox(width: 6),
          const Flexible(
            child: Text(
              'Controller input streams stay X25519 end-to-end encrypted between peers.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 11.5,
                color: PsColors.textMuted,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

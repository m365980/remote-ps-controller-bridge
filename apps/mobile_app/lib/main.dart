import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'ui/screens/active_session_screen.dart';
import 'ui/screens/auth_screen.dart';
import 'ui/screens/bluetooth_connect_screen.dart';
import 'ui/screens/controller_test_screen.dart';
import 'ui/screens/create_session_screen.dart';
import 'ui/screens/home_dashboard_screen.dart';
import 'ui/screens/join_session_screen.dart';
import 'ui/screens/network_dashboard_screen.dart';
import 'ui/screens/settings_screen.dart';
import 'ui/screens/welcome_screen.dart';
import 'ui/theme/ps_theme.dart';

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const ProviderScope(child: PsBridgeApp()));
}

class PsBridgeApp extends StatelessWidget {
  const PsBridgeApp({super.key, this.initialRoute = '/welcome'});

  final String initialRoute;

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'PS Bridge',
      debugShowCheckedModeBanner: false,
      theme: buildPsDarkTheme(),
      initialRoute: initialRoute,
      onGenerateRoute: (settings) {
        final name = settings.name ?? '/welcome';
        final Widget page = switch (name) {
          '/welcome' => const WelcomeScreen(),
          '/auth' => AuthScreen(
              initialTab:
                  settings.arguments is int ? settings.arguments as int : 0,
            ),
          '/home' => const HomeDashboardScreen(),
          '/controller/connect' => const BluetoothConnectScreen(),
          '/controller/test' => const ControllerTestScreen(),
          '/session/create' => const CreateSessionScreen(),
          '/session/join' => JoinSessionScreen(
              initialCode: settings.arguments is String
                  ? settings.arguments as String
                  : null,
            ),
          '/session/active' => const ActiveSessionScreen(),
          '/diagnostics/network' => const NetworkDashboardScreen(),
          '/settings' => const SettingsScreen(),
          _ => const WelcomeScreen(),
        };

        return PageRouteBuilder<void>(
          settings: settings,
          transitionDuration: const Duration(milliseconds: 180),
          reverseTransitionDuration: const Duration(milliseconds: 150),
          pageBuilder: (context, animation, secondaryAnimation) => page,
          transitionsBuilder: (context, animation, secondaryAnimation, child) {
            final curved = CurvedAnimation(
              parent: animation,
              curve: Curves.easeOutCubic,
              reverseCurve: Curves.easeInCubic,
            );
            return FadeTransition(
              opacity: curved,
              child: SlideTransition(
                position: Tween<Offset>(
                  begin: const Offset(0.0, 0.02),
                  end: Offset.zero,
                ).animate(curved),
                child: child,
              ),
            );
          },
        );
      },
    );
  }
}

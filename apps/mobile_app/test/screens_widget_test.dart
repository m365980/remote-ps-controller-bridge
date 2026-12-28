import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ps_bridge_app/main.dart';
import 'package:ps_bridge_app/providers/app_providers.dart';

Widget _wrap(String initialRoute) {
  return ProviderScope(
    overrides: [settingsStoreProvider.overrideWithValue(InMemorySettingsStore())],
    child: PsBridgeApp(initialRoute: initialRoute),
  );
}

void _useTallViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1170, 2532);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  testWidgets('1. WelcomeScreen renders CTAs and role cards', (tester) async {
    _useTallViewport(tester);
    await tester.pumpWidget(_wrap('/welcome'));
    await tester.pumpAndSettle();
    expect(find.text('PS Bridge'), findsOneWidget);
    expect(find.text('Create Account'), findsOneWidget);
    expect(find.text('Sign In'), findsOneWidget);
    expect(find.text('Offline Controller Test'), findsOneWidget);
  });

  testWidgets('2. AuthScreen renders Login and Register tabs', (tester) async {
    _useTallViewport(tester);
    await tester.pumpWidget(_wrap('/auth'));
    await tester.pumpAndSettle();
    expect(find.text('Account Access'), findsOneWidget);
    expect(find.text('Sign In'), findsWidgets);
    await tester.tap(find.text('Register'));
    await tester.pumpAndSettle();
    expect(find.text('Create Account'), findsOneWidget);
  });

  testWidgets('3. HomeDashboardScreen renders status cards and friends panel', (tester) async {
    _useTallViewport(tester);
    await tester.pumpWidget(_wrap('/home'));
    await tester.pumpAndSettle();
    expect(find.text('PS Bridge Dashboard'), findsOneWidget);
    expect(find.text('Host Session'), findsOneWidget);
    expect(find.text('Join Session'), findsOneWidget);
    expect(find.text('Friends & Invitations'), findsOneWidget);
  });

  testWidgets('4. BluetoothConnectScreen toggles Virtual Test Controller Injector', (tester) async {
    _useTallViewport(tester);
    final container = ProviderContainer();
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PsBridgeApp(initialRoute: '/controller/connect'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Controller Connection'), findsOneWidget);
    expect(find.text('Virtual Test Controller Injector'), findsOneWidget);
    await tester.tap(find.byType(Switch));
    await tester.pumpAndSettle();
    expect(container.read(virtualEnabledProvider), isTrue);
  });

  testWidgets('5. ControllerTestScreen enables virtual injector & triggers Cross button', (tester) async {
    _useTallViewport(tester);
    final container = ProviderContainer();
    addTearDown(container.dispose);

    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const PsBridgeApp(initialRoute: '/controller/test'),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Controller Testing'), findsOneWidget);
    expect(find.text('6-Axis IMU (Gyro & Accelerometer)'), findsOneWidget);

    container.read(virtualControllerSourceProvider).setEnabled(true);
    container.read(virtualEnabledProvider.notifier).state = true;
    await tester.pumpAndSettle();

    final crossChip = find.text('× Cross');
    await tester.scrollUntilVisible(
      crossChip,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.ensureVisible(crossChip);
    await tester.pumpAndSettle();
    await tester.tap(crossChip);
    await tester.pumpAndSettle();
    expect(
      container.read(virtualControllerSourceProvider).currentSnapshot.buttons,
      isNonZero,
    );
  });

  testWidgets('6. CreateSessionScreen renders bridge controls and console selector', (tester) async {
    _useTallViewport(tester);
    await tester.pumpWidget(_wrap('/session/create'));
    await tester.pumpAndSettle();
    expect(find.text('Create Session (Host)'), findsOneWidget);
    expect(find.text('1. LAN PlayStation Input Bridge'), findsOneWidget);
    expect(find.text('Generate 6-Char Session Code'), findsOneWidget);
  });

  testWidgets('7. JoinSessionScreen validates invalid room code', (tester) async {
    _useTallViewport(tester);
    await tester.pumpWidget(_wrap('/session/join'));
    await tester.pumpAndSettle();
    expect(find.text('Join Session (Player)'), findsOneWidget);
    await tester.enterText(find.byType(TextField), 'BAD');
    await tester.tap(find.text('Join & Handshake E2EE'));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter a valid 6-character Crockford Base32 code'),
      findsOneWidget,
    );
  });

  testWidgets('8. ActiveSessionScreen renders HUD metrics and Pause toggle', (tester) async {
    _useTallViewport(tester);
    await tester.pumpWidget(_wrap('/session/active'));
    await tester.pumpAndSettle();
    expect(find.text('Active Session HUD'), findsOneWidget);
    expect(find.text('Pause / Neutralize Inputs'), findsOneWidget);
    expect(find.text('PS Home'), findsOneWidget);
    expect(find.text('Touchpad Click'), findsOneWidget);
    expect(find.text('Disconnect Session'), findsOneWidget);
  });

  testWidgets('9. NetworkDashboardScreen renders sparklines & export button', (tester) async {
    _useTallViewport(tester);
    await tester.pumpWidget(_wrap('/diagnostics/network'));
    await tester.pumpAndSettle();
    expect(find.text('Network Performance'), findsOneWidget);
    expect(find.text('Ping RTT'), findsOneWidget);
    expect(find.text('EWMA Average Latency'), findsOneWidget);
    expect(find.text('RFC 3550 Jitter'), findsOneWidget);
    expect(find.text('Rolling Packet Loss (256-seq)'), findsOneWidget);
    final exportBtn = find.text('Export JSON Diagnostic Report');
    await tester.scrollUntilVisible(
      exportBtn,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(exportBtn, findsOneWidget);
  });

  testWidgets('10. SettingsScreen renders deadzones, polling rate & endpoints', (tester) async {
    _useTallViewport(tester);
    await tester.pumpWidget(_wrap('/settings'));
    await tester.pumpAndSettle();
    expect(find.text('Settings'), findsOneWidget);
    expect(find.text('Stick & Trigger Calibration'), findsOneWidget);
    expect(find.text('60 Hz'), findsOneWidget);
    expect(find.text('120 Hz'), findsOneWidget);
    expect(find.text('250 Hz'), findsOneWidget);
    final signOutBtn = find.text('Sign Out');
    await tester.scrollUntilVisible(
      signOutBtn,
      250,
      scrollable: find.byType(Scrollable).first,
    );
    expect(signOutBtn, findsOneWidget);
  });

  const allRoutes = <String>[
    '/welcome',
    '/auth',
    '/home',
    '/controller/connect',
    '/controller/test',
    '/session/create',
    '/session/join',
    '/session/active',
    '/diagnostics/network',
    '/settings',
  ];

  for (final route in allRoutes) {
    testWidgets('11. Phone viewport 390x844 renders $route with zero overflow', (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsStoreProvider.overrideWithValue(InMemorySettingsStore()),
            if (route == '/controller/test' || route == '/controller/connect')
              virtualEnabledProvider.overrideWith((ref) {
                ref.read(virtualControllerSourceProvider).setEnabled(true);
                return true;
              }),
          ],
          child: PsBridgeApp(initialRoute: route),
        ),
      );
      await tester.pumpAndSettle();

      // Scroll through lazy ListViews so off-screen items are also laid out.
      final scrollables = find.byType(Scrollable);
      if (scrollables.evaluate().isNotEmpty) {
        await tester.drag(scrollables.first, const Offset(0, -1200));
        await tester.pumpAndSettle();
        await tester.drag(scrollables.first, const Offset(0, -1200));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('12. Desktop viewport 1280x860 renders $route with zero overflow', (tester) async {
      tester.view.physicalSize = const Size(1280, 860);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(() {
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });

      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            settingsStoreProvider.overrideWithValue(InMemorySettingsStore()),
            if (route == '/controller/test' || route == '/controller/connect')
              virtualEnabledProvider.overrideWith((ref) {
                ref.read(virtualControllerSourceProvider).setEnabled(true);
                return true;
              }),
          ],
          child: PsBridgeApp(initialRoute: route),
        ),
      );
      await tester.pumpAndSettle();

      final scrollables = find.byType(Scrollable);
      if (scrollables.evaluate().isNotEmpty) {
        await tester.drag(scrollables.first, const Offset(0, -1200));
        await tester.pumpAndSettle();
        await tester.drag(scrollables.first, const Offset(0, -1200));
        await tester.pumpAndSettle();
      }
    });
  }
}

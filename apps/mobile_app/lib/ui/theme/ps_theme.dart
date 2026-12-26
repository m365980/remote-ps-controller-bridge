import 'package:flutter/material.dart';

abstract final class PsColors {
  static const Color bgDeep = Color(0xFF060A13);
  static const Color surface = Color(0xFF0D1424);
  static const Color surfaceElevated = Color(0xFF131D33);
  static const Color surfaceBorder = Color(0xFF1F2E4D);

  static const Color cyan = Color(0xFF00D4FF);
  static const Color cobalt = Color(0xFF2962FF);
  static const Color emerald = Color(0xFF10E598);
  static const Color amber = Color(0xFFFFB020);
  static const Color crimson = Color(0xFFFF4D6D);
  static const Color violet = Color(0xFF9D7BFF);

  static const Color textPrimary = Color(0xFFF1F5FF);
  static const Color textSecondary = Color(0xFF98A7C7);
  static const Color textMuted = Color(0xFF5F7094);
}

abstract final class PsTextStyles {
  static const TextStyle monoMetric = TextStyle(
    fontFamily: 'monospace',
    fontFeatures: [FontFeature.tabularFigures()],
    fontWeight: FontWeight.w700,
    color: PsColors.textPrimary,
  );

  static const TextStyle monoLabel = TextStyle(
    fontFamily: 'monospace',
    fontFeatures: [FontFeature.tabularFigures()],
    fontSize: 11,
    letterSpacing: 0.6,
    color: PsColors.textSecondary,
  );
}

ThemeData buildPsDarkTheme() {
  const colorScheme = ColorScheme.dark(
    primary: PsColors.cyan,
    onPrimary: PsColors.bgDeep,
    secondary: PsColors.cobalt,
    onSecondary: Colors.white,
    surface: PsColors.surface,
    onSurface: PsColors.textPrimary,
    error: PsColors.crimson,
    onError: Colors.white,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: PsColors.bgDeep,
    appBarTheme: const AppBarTheme(
      backgroundColor: PsColors.bgDeep,
      foregroundColor: PsColors.textPrimary,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 18,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.2,
        color: PsColors.textPrimary,
      ),
    ),
    cardTheme: CardThemeData(
      color: PsColors.surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: PsColors.surfaceBorder),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: PsColors.surfaceElevated,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: PsColors.surfaceBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: PsColors.surfaceBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(10),
        borderSide: const BorderSide(color: PsColors.cyan, width: 1.5),
      ),
      labelStyle: const TextStyle(color: PsColors.textSecondary),
      hintStyle: const TextStyle(color: PsColors.textMuted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: PsColors.cyan,
        foregroundColor: PsColors.bgDeep,
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        textStyle: const TextStyle(fontWeight: FontWeight.w700, fontSize: 14),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: PsColors.textPrimary,
        side: const BorderSide(color: PsColors.surfaceBorder),
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    dividerTheme: const DividerThemeData(color: PsColors.surfaceBorder, space: 1),
    sliderTheme: const SliderThemeData(
      activeTrackColor: PsColors.cyan,
      thumbColor: PsColors.cyan,
      inactiveTrackColor: PsColors.surfaceBorder,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? PsColors.bgDeep : PsColors.textSecondary),
      trackColor: WidgetStateProperty.resolveWith((states) =>
          states.contains(WidgetState.selected) ? PsColors.cyan : PsColors.surfaceElevated),
    ),
  );
}

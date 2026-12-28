import 'package:flutter/material.dart';

const String _kUiFontFamily = 'Roboto';
const List<String> _kUiFontFallback = <String>[
  '.AppleSystemUIFont',
  '.SF Pro Text',
  'sans-serif',
];
const List<String> _kMonoFontFallback = <String>[
  'SF Mono',
  'Menlo',
  'monospace',
];

abstract final class PsColors {
  static const Color bgDeep = Color(0xFF060A13);
  static const Color bgCosmic = Color(0xFF0A1228);
  static const Color surface = Color(0xFF0D1424);
  static const Color surfaceElevated = Color(0xFF131D33);
  static const Color surfaceGlass = Color(0xD90E172B);
  static const Color surfaceBorder = Color(0xFF1F2E4D);
  static const Color borderHighlight = Color(0xFF2B4375);

  static const Color psBlue = Color(0xFF0070D1);
  static const Color psGlow = Color(0xFF38EAFF);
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
  static const TextStyle heroTitle = TextStyle(
    fontFamily: _kUiFontFamily,
    fontFamilyFallback: _kUiFontFallback,
    fontSize: 28,
    fontWeight: FontWeight.w800,
    letterSpacing: -0.4,
    height: 1.16,
    color: PsColors.textPrimary,
  );

  static const TextStyle sectionHeader = TextStyle(
    fontFamily: _kUiFontFamily,
    fontFamilyFallback: _kUiFontFallback,
    fontSize: 15,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.25,
    height: 1.25,
    color: PsColors.textPrimary,
  );

  static const TextStyle monoMetric = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: _kMonoFontFallback,
    fontFeatures: [FontFeature.tabularFigures()],
    fontWeight: FontWeight.w700,
    color: PsColors.textPrimary,
  );

  static const TextStyle monoLabel = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: _kMonoFontFallback,
    fontFeatures: [FontFeature.tabularFigures()],
    fontSize: 11,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.65,
    color: PsColors.textSecondary,
  );

  static const TextStyle hudCode = TextStyle(
    fontFamily: 'monospace',
    fontFamilyFallback: _kMonoFontFallback,
    fontFeatures: [FontFeature.tabularFigures()],
    fontSize: 20,
    fontWeight: FontWeight.w800,
    letterSpacing: 2.2,
    color: PsColors.psGlow,
  );

  static const TextStyle pillLabel = TextStyle(
    fontFamily: _kUiFontFamily,
    fontFamilyFallback: _kUiFontFallback,
    fontSize: 11,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.55,
    color: PsColors.textPrimary,
  );
}

ThemeData buildPsDarkTheme() {
  const colorScheme = ColorScheme.dark(
    primary: PsColors.cyan,
    onPrimary: PsColors.bgDeep,
    primaryContainer: PsColors.psBlue,
    onPrimaryContainer: PsColors.textPrimary,
    secondary: PsColors.cobalt,
    onSecondary: Colors.white,
    secondaryContainer: PsColors.surfaceElevated,
    onSecondaryContainer: PsColors.textPrimary,
    tertiary: PsColors.emerald,
    onTertiary: PsColors.bgDeep,
    surface: PsColors.surface,
    onSurface: PsColors.textPrimary,
    onSurfaceVariant: PsColors.textSecondary,
    outline: PsColors.borderHighlight,
    outlineVariant: PsColors.surfaceBorder,
    error: PsColors.crimson,
    onError: Colors.white,
  );

  const baseTextTheme = TextTheme(
    displayLarge: TextStyle(
      fontFamily: _kUiFontFamily,
      fontFamilyFallback: _kUiFontFallback,
      fontSize: 40,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.6,
      color: PsColors.textPrimary,
    ),
    displayMedium: TextStyle(
      fontFamily: _kUiFontFamily,
      fontFamilyFallback: _kUiFontFallback,
      fontSize: 34,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.5,
      color: PsColors.textPrimary,
    ),
    displaySmall: TextStyle(
      fontFamily: _kUiFontFamily,
      fontFamilyFallback: _kUiFontFallback,
      fontSize: 30,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.5,
      color: PsColors.textPrimary,
    ),
    headlineLarge: TextStyle(
      fontFamily: _kUiFontFamily,
      fontFamilyFallback: _kUiFontFallback,
      fontSize: 30,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.4,
      color: PsColors.textPrimary,
    ),
    headlineMedium: PsTextStyles.heroTitle,
    headlineSmall: TextStyle(
      fontFamily: _kUiFontFamily,
      fontFamilyFallback: _kUiFontFallback,
      fontSize: 22,
      fontWeight: FontWeight.w800,
      letterSpacing: -0.2,
      color: PsColors.textPrimary,
    ),
    titleLarge: TextStyle(
      fontFamily: _kUiFontFamily,
      fontFamilyFallback: _kUiFontFallback,
      fontSize: 18,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.15,
      color: PsColors.textPrimary,
    ),
    titleMedium: PsTextStyles.sectionHeader,
    titleSmall: TextStyle(
      fontFamily: _kUiFontFamily,
      fontFamilyFallback: _kUiFontFallback,
      fontSize: 13,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.2,
      color: PsColors.textPrimary,
    ),
    bodyLarge: TextStyle(
      fontFamily: _kUiFontFamily,
      fontFamilyFallback: _kUiFontFallback,
      fontSize: 15,
      fontWeight: FontWeight.w400,
      height: 1.45,
      color: PsColors.textPrimary,
    ),
    bodyMedium: TextStyle(
      fontFamily: _kUiFontFamily,
      fontFamilyFallback: _kUiFontFallback,
      fontSize: 13.5,
      fontWeight: FontWeight.w400,
      height: 1.45,
      color: PsColors.textPrimary,
    ),
    bodySmall: TextStyle(
      fontFamily: _kUiFontFamily,
      fontFamilyFallback: _kUiFontFallback,
      fontSize: 12,
      fontWeight: FontWeight.w400,
      height: 1.4,
      color: PsColors.textSecondary,
    ),
    labelLarge: TextStyle(
      fontFamily: _kUiFontFamily,
      fontFamilyFallback: _kUiFontFallback,
      fontSize: 13.5,
      fontWeight: FontWeight.w700,
      letterSpacing: 0.3,
      color: PsColors.textPrimary,
    ),
    labelMedium: PsTextStyles.pillLabel,
    labelSmall: PsTextStyles.monoLabel,
  );

  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    fontFamily: _kUiFontFamily,
    fontFamilyFallback: _kUiFontFallback,
    colorScheme: colorScheme,
    scaffoldBackgroundColor: PsColors.bgDeep,
    canvasColor: PsColors.bgDeep,
    textTheme: baseTextTheme,
    primaryTextTheme: baseTextTheme,
    iconTheme: const IconThemeData(color: PsColors.textSecondary, size: 20),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      surfaceTintColor: Colors.transparent,
      scrolledUnderElevation: 0,
      foregroundColor: PsColors.textPrimary,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        fontSize: 18,
        fontWeight: FontWeight.w800,
        letterSpacing: 0.25,
        color: PsColors.textPrimary,
      ),
    ),
    cardTheme: CardThemeData(
      color: PsColors.surface,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: const BorderSide(color: PsColors.surfaceBorder),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: PsColors.surfaceElevated.withValues(alpha: 0.88),
      hoverColor: PsColors.bgCosmic,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: PsColors.surfaceBorder),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: PsColors.surfaceBorder),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: PsColors.psGlow, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: PsColors.crimson, width: 1.3),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: PsColors.crimson, width: 1.6),
      ),
      labelStyle: const TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        color: PsColors.textSecondary,
        fontSize: 13,
      ),
      floatingLabelStyle: const TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        color: PsColors.psGlow,
        fontSize: 12.5,
        fontWeight: FontWeight.w600,
      ),
      hintStyle: const TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        color: PsColors.textMuted,
        fontSize: 13,
      ),
      errorStyle: const TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        color: PsColors.crimson,
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
      ),
      helperStyle: const TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        color: PsColors.textMuted,
        fontSize: 11.5,
      ),
      prefixIconColor: PsColors.textSecondary,
      suffixIconColor: PsColors.textSecondary,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 13),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: PsColors.cyan,
        foregroundColor: PsColors.bgDeep,
        disabledBackgroundColor: PsColors.surfaceElevated,
        disabledForegroundColor: PsColors.textMuted,
        elevation: 0,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        textStyle: const TextStyle(
          fontFamily: _kUiFontFamily,
          fontFamilyFallback: _kUiFontFallback,
          fontWeight: FontWeight.w800,
          fontSize: 13.5,
          letterSpacing: 0.3,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: PsColors.psBlue,
        foregroundColor: PsColors.textPrimary,
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 13),
        textStyle: const TextStyle(
          fontFamily: _kUiFontFamily,
          fontFamilyFallback: _kUiFontFallback,
          fontWeight: FontWeight.w700,
          fontSize: 13.5,
          letterSpacing: 0.25,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: PsColors.textPrimary,
        backgroundColor: PsColors.surface.withValues(alpha: 0.65),
        side: const BorderSide(color: PsColors.borderHighlight),
        padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 13),
        textStyle: const TextStyle(
          fontFamily: _kUiFontFamily,
          fontFamilyFallback: _kUiFontFallback,
          fontWeight: FontWeight.w700,
          fontSize: 13.5,
          letterSpacing: 0.25,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: PsColors.cyan,
        textStyle: const TextStyle(
          fontFamily: _kUiFontFamily,
          fontFamilyFallback: _kUiFontFallback,
          fontWeight: FontWeight.w700,
          fontSize: 13,
          letterSpacing: 0.2,
        ),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: PsColors.surfaceElevated,
      selectedColor: PsColors.psBlue.withValues(alpha: 0.38),
      disabledColor: PsColors.surface,
      secondarySelectedColor: PsColors.cyan.withValues(alpha: 0.24),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      labelStyle: const TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        fontSize: 12,
        fontWeight: FontWeight.w600,
        color: PsColors.textPrimary,
      ),
      secondaryLabelStyle: const TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        fontSize: 12,
        fontWeight: FontWeight.w700,
        color: PsColors.psGlow,
      ),
      side: const BorderSide(color: PsColors.surfaceBorder),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      checkmarkColor: PsColors.psGlow,
    ),
    tabBarTheme: const TabBarThemeData(
      labelColor: PsColors.psGlow,
      unselectedLabelColor: PsColors.textSecondary,
      indicatorColor: PsColors.cyan,
      dividerColor: PsColors.surfaceBorder,
      indicatorSize: TabBarIndicatorSize.tab,
      labelStyle: TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        fontSize: 13.5,
        fontWeight: FontWeight.w700,
        letterSpacing: 0.3,
      ),
      unselectedLabelStyle: TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
      ),
    ),
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: ButtonStyle(
        backgroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return PsColors.psBlue.withValues(alpha: 0.42);
          }
          return PsColors.surfaceElevated;
        }),
        foregroundColor: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return PsColors.psGlow;
          }
          return PsColors.textSecondary;
        }),
        side: WidgetStateProperty.resolveWith((states) {
          if (states.contains(WidgetState.selected)) {
            return const BorderSide(color: PsColors.cyan, width: 1.2);
          }
          return const BorderSide(color: PsColors.surfaceBorder);
        }),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        ),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(
            fontFamily: _kUiFontFamily,
            fontFamilyFallback: _kUiFontFallback,
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: PsColors.surfaceElevated,
      contentTextStyle: const TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        color: PsColors.textPrimary,
        fontSize: 13,
        fontWeight: FontWeight.w600,
      ),
      actionTextColor: PsColors.psGlow,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: PsColors.borderHighlight),
      ),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: PsColors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(18),
        side: const BorderSide(color: PsColors.borderHighlight),
      ),
      titleTextStyle: const TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        fontSize: 17,
        fontWeight: FontWeight.w800,
        color: PsColors.textPrimary,
      ),
      contentTextStyle: const TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        fontSize: 13.5,
        color: PsColors.textSecondary,
        height: 1.45,
      ),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: PsColors.surfaceGlass,
      surfaceTintColor: Colors.transparent,
      indicatorColor: PsColors.psBlue.withValues(alpha: 0.35),
      labelTextStyle: WidgetStateProperty.resolveWith((states) {
        final selected = states.contains(WidgetState.selected);
        return TextStyle(
          fontFamily: _kUiFontFamily,
          fontFamilyFallback: _kUiFontFallback,
          fontSize: 11.5,
          fontWeight: selected ? FontWeight.w700 : FontWeight.w500,
          color: selected ? PsColors.psGlow : PsColors.textSecondary,
        );
      }),
    ),
    dividerTheme: const DividerThemeData(
      color: PsColors.surfaceBorder,
      space: 1,
      thickness: 1,
    ),
    sliderTheme: SliderThemeData(
      activeTrackColor: PsColors.cyan,
      inactiveTrackColor: PsColors.surfaceBorder,
      thumbColor: PsColors.psGlow,
      overlayColor: PsColors.cyan.withValues(alpha: 0.16),
      trackHeight: 4.0,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? PsColors.bgDeep
            : PsColors.textSecondary,
      ),
      trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? PsColors.cyan
            : PsColors.surfaceElevated,
      ),
      trackOutlineColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected)
            ? PsColors.psGlow
            : PsColors.surfaceBorder,
      ),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: PsColors.bgCosmic,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: PsColors.borderHighlight),
      ),
      textStyle: const TextStyle(
        fontFamily: _kUiFontFamily,
        fontFamilyFallback: _kUiFontFallback,
        color: PsColors.textPrimary,
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
      ),
    ),
  );
}

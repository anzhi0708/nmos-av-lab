/// Shared NMOS AV Lab UI theme: dark/light, neutral, minimal monitoring style.
library;

import 'package:material_ui/material_ui.dart';

class NmosColors {
  NmosColors._();

  static const Color accent = Color(0xFF3FA9F5);
  static const Color ok = Color(0xFF2FBF71);
  static const Color warning = Color(0xFFF2A93B);
  static const Color error = Color(0xFFE5484D);
  static const Color idle = Color(0xFF8A94A6);

  static const Color darkBg = Color(0xFF0E1116);
  static const Color darkSurface = Color(0xFF161B22);
  static const Color darkSurface2 = Color(0xFF1E2530);
  static const Color darkBorder = Color(0xFF2A3340);

  static const Color lightBg = Color(0xFFF4F6F9);
  static const Color lightSurface = Color(0xFFFFFFFF);
  static const Color lightSurface2 = Color(0xFFEDF1F6);
  static const Color lightBorder = Color(0xFFD5DCE6);
}

ThemeData buildNmosTheme(Brightness brightness) {
  final isDark = brightness == Brightness.dark;
  final scheme = ColorScheme.fromSeed(
    seedColor: NmosColors.accent,
    brightness: brightness,
    surface: isDark ? NmosColors.darkSurface : NmosColors.lightSurface,
    error: NmosColors.error,
  );
  final bg = isDark ? NmosColors.darkBg : NmosColors.lightBg;
  final surface = isDark ? NmosColors.darkSurface : NmosColors.lightSurface;
  final border = isDark ? NmosColors.darkBorder : NmosColors.lightBorder;
  final onSurface = isDark ? const Color(0xFFE6EDF3) : const Color(0xFF1B2430);

  final base = ThemeData(
    useMaterial3: true,
    brightness: brightness,
    colorScheme: scheme.copyWith(
      surface: surface,
      onSurface: onSurface,
      primary: NmosColors.accent,
    ),
    scaffoldBackgroundColor: bg,
    visualDensity: VisualDensity.compact,
    dividerColor: border,
  );

  return base.copyWith(
    textTheme: base.textTheme.apply(
      bodyColor: onSurface,
      displayColor: onSurface,
      fontFamily: 'Segoe UI',
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: surface,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(10),
        side: BorderSide(color: border),
      ),
    ),
    appBarTheme: AppBarTheme(
      elevation: 0,
      backgroundColor: surface,
      foregroundColor: onSurface,
      surfaceTintColor: Colors.transparent,
      shape: Border(bottom: BorderSide(color: border)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: true,
      filled: true,
      fillColor: isDark ? NmosColors.darkSurface2 : NmosColors.lightSurface2,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(8),
        borderSide: BorderSide(color: border),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8)),
        side: BorderSide(color: border),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      ),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: surface,
      indicatorColor: NmosColors.accent.withValues(alpha: 0.16),
      selectedIconTheme: const IconThemeData(color: NmosColors.accent),
      selectedLabelTextStyle: const TextStyle(color: NmosColors.accent),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      indicatorColor: NmosColors.accent.withValues(alpha: 0.18),
      elevation: 0,
    ),
    chipTheme: base.chipTheme.copyWith(
      side: BorderSide(color: border),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
    ),
  );
}

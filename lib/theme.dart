// Sakina theme — Edition B visual identity (the ONE theme file).
// Bismillah Ar-Rahman Ar-Raheem.
//
// Palette (binding, from the Edition B spec; no indigo, no blue, no emoji):
//   primary  #05B34D  (sakina green)
//   accent   #F2B91C  (warm gold)
//   dark     #181F25  (ink, dark scaffold)
//   light    #E9FBF1  (pale mint, light scaffold)
import 'package:flutter/material.dart';

const Color sakinaPrimary = Color(0xFF05B34D);
const Color sakinaAccent = Color(0xFFF2B91C);
const Color sakinaDark = Color(0xFF181F25);
const Color sakinaLight = Color(0xFFE9FBF1);

const Color sakinaDarkSurface = Color(0xFF222B33);
const Color sakinaDarkCard = Color(0xFF2A3540);
const Color sakinaLightCard = Colors.white;

ThemeData buildSakinaTheme(Brightness brightness) {
  final ColorScheme scheme = brightness == Brightness.dark
      ? ColorScheme(
          brightness: brightness,
          primary: sakinaPrimary,
          onPrimary: Colors.white,
          secondary: sakinaAccent,
          onSecondary: sakinaDark,
          error: const Color(0xFFB3261E),
          onError: Colors.white,
          surface: sakinaDarkSurface,
          onSurface: const Color(0xFFE6EEF2),
          surfaceContainerHighest: sakinaDarkCard,
          onSurfaceVariant: const Color(0xFFB9C6CE),
          outline: const Color(0xFF46545F),
        )
      : ColorScheme(
          brightness: brightness,
          primary: sakinaPrimary,
          onPrimary: Colors.white,
          secondary: const Color(0xFFC99700),
          onSecondary: sakinaDark,
          error: const Color(0xFFB3261E),
          onError: Colors.white,
          surface: sakinaLight,
          onSurface: const Color(0xFF16211A),
          surfaceContainerHighest: sakinaLightCard,
          onSurfaceVariant: const Color(0xFF3D4A42),
          outline: const Color(0xFF9DB4A6),
        );

  final ThemeData base = ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    brightness: brightness,
    scaffoldBackgroundColor: scheme.surface,
  );

  return base.copyWith(
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      elevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        color: scheme.onSurface,
        fontSize: 20,
        fontWeight: FontWeight.w600,
      ),
    ),
    cardTheme: CardThemeData(
      color: scheme.surfaceContainerHighest,
      elevation: 0,
      margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: BorderSide(color: scheme.outline.withValues(alpha: 0.35)),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: scheme.primary,
        foregroundColor: scheme.onPrimary,
        minimumSize: const Size(44, 44),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: scheme.primary,
        minimumSize: const Size(44, 44),
        side: BorderSide(color: scheme.primary),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHighest,
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outline.withValues(alpha: 0.4)),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.outline.withValues(alpha: 0.4)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: scheme.primary, width: 1.6),
      ),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: scheme.surfaceContainerHighest,
      side: BorderSide(color: scheme.outline.withValues(alpha: 0.4)),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      indicatorColor: scheme.primary.withValues(alpha: 0.18),
      iconTheme: WidgetStateProperty.resolveWith((Set<WidgetState> states) {
        return IconThemeData(
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
        );
      }),
      labelTextStyle: WidgetStateProperty.resolveWith((Set<WidgetState> states) {
        return TextStyle(
          fontSize: 11.5,
          fontWeight:
              states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: states.contains(WidgetState.selected)
              ? scheme.primary
              : scheme.onSurfaceVariant,
        );
      }),
    ),
    dividerTheme: DividerThemeData(
      color: scheme.outline.withValues(alpha: 0.25),
      thickness: 1,
      space: 1,
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: brightness == Brightness.dark ? sakinaDarkCard : sakinaDark,
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}

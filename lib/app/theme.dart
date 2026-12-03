/// Shared colours, surfaces and controls for Aret's mobile and desktop layouts.
library;

import 'package:material_ui/material_ui.dart';

/// The light theme.
ThemeData lightTheme() => _theme(false);

/// The dark theme.
ThemeData darkTheme() => _theme(true);

ThemeData _theme(bool dark) {
  final background = dark ? const Color(0xFF121719) : const Color(0xFFF5F4F0);
  final surface = dark ? const Color(0xFF1B2326) : Colors.white;
  final secondarySurface = dark ? const Color(0xFF263135) : const Color(0xFFECEDE7);
  final ink = dark ? const Color(0xFFF1F4F1) : const Color(0xFF182220);
  final muted = dark ? const Color(0xFFAFBAB4) : const Color(0xFF59635E);
  final action = dark ? const Color(0xFFFF8A5B) : const Color(0xFFC6451B);
  final actionInk = dark ? background : Colors.white;
  final scheme =
      ColorScheme.fromSeed(
        seedColor: action,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: action,
        onPrimary: actionInk,
        surface: surface,
        surfaceContainer: secondarySurface,
        surfaceContainerLow: surface,
        surfaceContainerHighest: secondarySurface,
        secondaryContainer: secondarySurface,
        onSecondaryContainer: ink,
        onSurface: ink,
        onSurfaceVariant: muted,
        outline: muted,
      );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
  const minimum = Size(48, 48);
  return ThemeData(
    fontFamily: 'Inter',
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(minimumSize: minimum, shape: shape),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        minimumSize: minimum,
        foregroundColor: dark ? action : const Color(0xFF9F3515),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: minimum,
        foregroundColor: dark ? action : const Color(0xFF9F3515),
      ),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      shape: shape.copyWith(side: BorderSide(color: scheme.outlineVariant)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      indicatorColor: secondarySurface,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: surface,
      indicatorColor: secondarySurface,
    ),
    searchBarTheme: SearchBarThemeData(
      backgroundColor: WidgetStatePropertyAll(surface),
      shape: WidgetStatePropertyAll(shape),
      side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}

/// Aret's look: Material 3 from one mountain green, light and dark.
library;

import 'package:material_ui/material_ui.dart';

/// The seed colour every other colour is derived from.
const _seed = Color(0xFF2E6B3F);

/// The light theme.
ThemeData lightTheme() =>
    ThemeData(colorScheme: ColorScheme.fromSeed(seedColor: _seed), useMaterial3: true);

/// The dark theme.
ThemeData darkTheme() => ThemeData(
  colorScheme: ColorScheme.fromSeed(seedColor: _seed, brightness: Brightness.dark),
  useMaterial3: true,
);

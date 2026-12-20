/// The hiker's appearance choices (theme and palette), kept on the device.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'settings_store.dart';

/// The app's colour palettes (Ossidiana, Ardesia alpina, Petrolio), each light and dark.
enum Palette { obsidian, slate, petroleum }

/// Light, dark or following the system; the system's by default.
final themeModeProvider = NotifierProvider<Choice<ThemeMode>, ThemeMode>(
  () => Choice('ui.theme', ThemeMode.values, ThemeMode.system),
);

/// The chosen [Palette]; Ossidiana by default.
final paletteProvider = NotifierProvider<Choice<Palette>, Palette>(
  () => Choice('ui.palette', Palette.values, Palette.obsidian),
);

/// One of [options], saved under [key] in the shared preferences; [fallback] until chosen or if the
/// saved name is unknown.
class Choice<T extends Enum> extends Notifier<T> {
  Choice(this.key, this.options, this.fallback);

  final String key;
  final List<T> options;
  final T fallback;

  @override
  T build() {
    final stored = ref.watch(sharedPreferencesProvider).getString(key);
    return options.firstWhere((option) => option.name == stored, orElse: () => fallback);
  }

  /// Saves [option], then shows it. Returns false, keeping the previous choice, if saving failed.
  Future<bool> select(T option) async {
    try {
      if (!await ref.read(sharedPreferencesProvider).setString(key, option.name)) return false;
    } on Exception {
      return false;
    }
    state = option;
    return true;
  }
}

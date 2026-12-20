import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'settings_store.dart';

enum Palette { obsidian, slate, petroleum }

final themeModeProvider = NotifierProvider<Choice<ThemeMode>, ThemeMode>(
  () => Choice('ui.theme', ThemeMode.values, ThemeMode.system),
);
final paletteProvider = NotifierProvider<Choice<Palette>, Palette>(
  () => Choice('ui.palette', Palette.values, Palette.obsidian),
);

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

  Future<void> select(T option) async {
    state = option;
    await ref.read(sharedPreferencesProvider).setString(key, option.name);
  }
}

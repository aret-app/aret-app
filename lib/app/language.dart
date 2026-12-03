/// Language preference shared by all four branches of the app.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'settings_store.dart';

/// Null follows the device preferences.
final languageProvider = NotifierProvider<LanguagePreference, String?>(LanguagePreference.new);

/// Stores an explicit language choice in the existing settings store.
class LanguagePreference extends Notifier<String?> {
  static const _key = 'ui.language';

  @override
  String? build() => switch (ref.watch(sharedPreferencesProvider).getString(_key)) {
    'it' => 'it',
    'en' => 'en',
    _ => null,
  };

  /// Applies the new preference and persists it for the next launch.
  Future<void> select(String? language) async {
    final settings = ref.read(sharedPreferencesProvider);
    state = language;
    if (language == null) {
      await settings.remove(_key);
    } else {
      await settings.setString(_key, language);
    }
  }
}

const aretLocales = [Locale('en'), Locale('it')];

/// Prefer the first supported device language, falling back to English.
Locale resolveLanguage(List<Locale>? requested, Iterable<Locale> supported) {
  for (final candidate in requested ?? const <Locale>[]) {
    for (final locale in supported) {
      if (locale.languageCode == candidate.languageCode) return locale;
    }
  }
  return const Locale('en');
}

/// Client-authored copy in the active language.
extension AppLanguage on BuildContext {
  /// Whether the current language is Italian.
  bool get italian => Localizations.localeOf(this).languageCode == 'it';

  /// Selects the translation while listening for system and preference changes.
  String words(String english, String italian) => this.italian ? italian : english;
}

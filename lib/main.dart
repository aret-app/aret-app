import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app/app.dart';
import 'app/providers.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // Phones are portrait-only (iPhones through Info.plist); tablets and the web rotate freely.
  // An unknown screen size (0) leaves it free.
  final screen = PlatformDispatcher.instance.views.first.display;
  final shortestSide = screen.size.shortestSide / screen.devicePixelRatio;
  if (!kIsWeb &&
      defaultTargetPlatform == TargetPlatform.android &&
      shortestSide > 0 &&
      shortestSide < 600) {
    await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  }
  final preferences = await SharedPreferences.getInstance();
  runApp(
    ProviderScope(
      overrides: [sharedPreferencesProvider.overrideWithValue(preferences)],
      child: const AretApp(),
    ),
  );
}

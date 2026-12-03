/// The root widget.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import 'backend_check.dart';
import 'language.dart';
import 'providers.dart';
import 'router.dart';
import 'theme.dart';

/// Aret, as one app for every platform.
class AretApp extends ConsumerStatefulWidget {
  const AretApp({super.key, this.initialLocation = '/map'});

  /// Where the app opens (tests open other sections).
  final String initialLocation;

  @override
  ConsumerState<AretApp> createState() => _AretAppState();
}

class _AretAppState extends ConsumerState<AretApp> {
  late final GoRouter _router = buildRouter(initialLocation: widget.initialLocation);

  @override
  void dispose() {
    _router.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(appConfigProvider);
    final language = ref.watch(languageProvider);
    return MaterialApp.router(
      locale: language == null ? null : Locale(language),
      supportedLocales: const [Locale('en'), Locale('it')],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      localeListResolutionCallback: resolveLanguage,
      title: config.appName,
      theme: lightTheme(),
      darkTheme: darkTheme(),
      routerConfig: _router,
      // A corner banner so a dev build is never mistaken for the real app
      debugShowCheckedModeBanner: false,
      builder: (context, child) => config.isDev
          ? Banner(
              message: 'DEV',
              location: BannerLocation.topEnd,
              color: Colors.deepOrange,
              child: BackendCheck(onSetAddress: () => _router.go('/me'), child: child!),
            )
          : child!,
    );
  }
}

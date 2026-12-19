/// The root widget.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../features/account/account.dart';
import '../features/recording/track_sync.dart';
import 'appearance.dart';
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
  /// Whether the account is known to be signed out: every page but the login pages then leads to
  /// the login page. Not known (loading, or no network) keeps the app open: it works offline.
  final _signedOut = ValueNotifier<bool>(false);
  late final GoRouter _router = buildRouter(
    initialLocation: widget.initialLocation,
    signedOut: _signedOut,
    devTools: ref.read(appConfigProvider).isDev,
  );

  @override
  void initState() {
    super.initState();
    ref.listenManual(
      accountProvider,
      (_, account) => _signedOut.value = account is AsyncData && account.value == null,
      fireImmediately: true,
    );
    // Uploads recordings in the background, whatever section is open
    ref.listenManual(trackSyncProvider, (_, _) {});
  }

  @override
  void dispose() {
    _router.dispose();
    _signedOut.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final config = ref.watch(appConfigProvider);
    final language = ref.watch(languageProvider);
    final palette = ref.watch(paletteProvider);
    return MaterialApp.router(
      themeMode: ref.watch(themeModeProvider),
      locale: language == null ? null : Locale(language),
      supportedLocales: aretLocales,
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      localeListResolutionCallback: resolveLanguage,
      title: config.appName,
      theme: lightTheme(palette),
      darkTheme: darkTheme(palette),
      routerConfig: _router,
      // A corner banner so a dev build is never mistaken for the real app
      debugShowCheckedModeBanner: false,
      builder: (context, child) => config.isDev
          ? Banner(
              message: 'DEV',
              location: BannerLocation.topEnd,
              color: Colors.deepOrange,
              child: BackendCheck(onSetAddress: () => _router.go('/dev'), child: child!),
            )
          : child!,
    );
  }
}

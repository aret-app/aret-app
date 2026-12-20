import 'package:aret/app/app.dart';
import 'package:aret/app/appearance.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/app/router.dart';
import 'package:aret/features/account/account.dart';
import 'package:aret/features/me/appearance_card.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_kratos.dart';

Future<void> pumpApp(
  WidgetTester tester, {
  Map<String, Object> saved = const {},
  Flavor flavor = Flavor.dev,
  bool signedIn = true,
  String location = '/me',
  FakeKratos? kratos,
  bool closedBeta = false,
  bool canRecord = false,
}) async {
  SharedPreferences.setMockInitialValues(saved);
  final preferences = await SharedPreferences.getInstance();
  // Tall enough that "Me" builds all of its sections (a list builds only what's on screen)
  tester.view.physicalSize = const Size(800, 2400);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  // The map needs a platform view, so tests open on "Me"
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        appConfigProvider.overrideWithValue(
          AppConfig(flavor: flavor, apiBaseUrl: AppConfig.localStack, closedBeta: closedBeta),
        ),
        sharedPreferencesProvider.overrideWithValue(preferences),
        freeRecordingSupportedProvider.overrideWithValue(canRecord),
        // A fake Kratos and no secure storage: no network or plugins in tests
        dioProvider.overrideWithValue(((kratos ?? FakeKratos())..signedIn = signedIn).api.dio()),
        sessionStoreProvider.overrideWithValue(
          MemorySessionStore()..token = signedIn ? 'token-1' : null,
        ),
      ],
      child: AretApp(initialLocation: location),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('theme and palette apply independently and survive a restart', (tester) async {
    await pumpApp(tester);
    ProviderContainer scope() => ProviderScope.containerOf(tester.element(find.byType(AretApp)));
    ColorScheme scheme() => Theme.of(tester.element(find.text('Appearance'))).colorScheme;
    expect(scope().read(themeModeProvider), ThemeMode.system);
    expect(scope().read(paletteProvider), Palette.obsidian);
    await tester.tap(find.text('Palette'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Alpine slate'));
    await tester.pumpAndSettle();
    expect(scope().read(themeModeProvider), ThemeMode.system);
    expect(scheme().primary, const Color(0xff145b85));
    await tester.tap(find.text('Dark'));
    await tester.pumpAndSettle();
    expect(scheme().primary, const Color(0xff9bd3f2));
    await tester.tap(find.text('Teal'));
    await tester.pumpAndSettle();
    expect(scheme().primary, const Color(0xff79dcd0));
    final prefs = await SharedPreferences.getInstance();
    final saved = {
      for (final key in ['ui.theme', 'ui.palette']) key: prefs.getString(key)!,
    };
    await tester.pumpWidget(const SizedBox());
    await pumpApp(tester, saved: saved);
    expect(scope().read(themeModeProvider), ThemeMode.dark);
    expect(scope().read(paletteProvider), Palette.petroleum);
    expect(scheme().primary, const Color(0xff79dcd0));
    await tester.tap(find.text('Light'));
    await tester.pumpAndSettle();
    expect(scheme().primary, const Color(0xff105c64));
  });

  testWidgets('the chosen theme is marked by a check and for screen readers', (tester) async {
    await pumpApp(tester);
    // The language card has options with the same names
    Finder option(String label) =>
        find.descendant(of: find.byType(AppearanceCard), matching: find.text(label));
    final semantics = tester.ensureSemantics();
    await tester.tap(find.text('Palette'));
    await tester.pumpAndSettle();
    // System's and Obsidian's checks
    expect(
      find.descendant(of: find.byType(AppearanceCard), matching: find.byIcon(Icons.check)),
      findsNWidgets(2),
    );
    await tester.tap(option('Dark'));
    await tester.pumpAndSettle();
    expect(
      find.descendant(
        of: find.ancestor(of: option('Dark'), matching: find.byType(InkWell)),
        matching: find.byIcon(Icons.check),
      ),
      findsOneWidget,
    );
    expect(tester.getSemantics(option('Dark')), isSemantics(isSelected: true, isButton: true));
    expect(tester.getSemantics(option('System')), isSemantics(isSelected: false, isButton: true));
    semantics.dispose();
  });

  for (final failure in ['refused', 'threw']) {
    testWidgets('a choice the device $failure to save keeps the previous one and says so', (
      tester,
    ) async {
      final scope = ProviderContainer(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(_Unsaved(throws: failure == 'threw')),
        ],
      );
      addTearDown(scope.dispose);
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: scope,
          child: const MaterialApp(home: Scaffold(body: AppearanceCard())),
        ),
      );
      await tester.tap(find.text('Dark'));
      await tester.pumpAndSettle();
      expect(scope.read(themeModeProvider), ThemeMode.system);
      expect(find.text("Couldn't save the choice"), findsOneWidget);
    });
  }

  testWidgets('a dev build says so and shows the developer tools', (tester) async {
    await pumpApp(tester);
    expect(find.text('Aret Dev'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is Banner && w.message == 'DEV'), findsOneWidget);
    expect(find.text('Developer tools'), findsOneWidget);
    expect(find.textContaining('Backend: http://127.0.0.1:8080'), findsOneWidget);
    // Signed in: the account, not a login form
    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();
    expect(find.text('Log out'), findsOneWidget);
  });

  testWidgets('production profile hides debug information and request logs', (tester) async {
    await pumpApp(tester, flavor: Flavor.prod);
    await tester.tap(find.text('Sources and credits'));
    await tester.pumpAndSettle();
    expect(find.text('Aret'), findsOneWidget);
    expect(find.text('Language'), findsOneWidget);
    expect(find.textContaining('Backend:'), findsNothing);
    expect(find.text('Developer tools'), findsNothing);
    expect(find.text('No calls yet.'), findsNothing);
  });

  testWidgets('Me switches saving hikes to the account, on phones that record', (tester) async {
    await pumpApp(tester);
    expect(find.text('Save hikes to your account'), findsNothing);
    await pumpApp(tester, canRecord: true, saved: {'recording.sync': false});
    await tester.tap(find.text('Sync'));
    await tester.pumpAndSettle();
    final toggle = find.widgetWithText(SwitchListTile, 'Save hikes to your account');
    expect(tester.widget<SwitchListTile>(toggle).value, isFalse);
    await tester.tap(toggle);
    await tester.pumpAndSettle();
    expect(tester.widget<SwitchListTile>(toggle).value, isTrue);
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getBool('recording.sync'), isTrue);
  });

  testWidgets('has the four sections', (tester) async {
    await pumpApp(tester);
    for (final label in ['Map', 'Plan', 'Tracks', 'Me']) {
      expect(find.text(label), findsWidgets);
    }
    // Every other section shows a map, which needs a platform view: the test stays on Me
    expect(find.text('Developer tools'), findsOneWidget);
  });

  testWidgets('the backend address can be changed and is remembered', (tester) async {
    await pumpApp(tester);
    await tester.enterText(find.byType(TextField), 'http://192.168.1.20:8080/');
    await tester.tap(find.text('Use this address'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Backend: http://192.168.1.20:8080'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'nonsense');
    await tester.tap(find.text('Use this address'));
    await tester.pumpAndSettle();
    expect(find.text('Not an http(s) address'), findsOneWidget);

    await tester.tap(find.text('Back to the build\'s'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Backend: http://127.0.0.1:8080'), findsOneWidget);
  });

  testWidgets('language follows the device and a selection survives a restart', (tester) async {
    tester.platformDispatcher.localesTestValue = const [Locale('it', 'IT')];
    await tester.binding.setSurfaceSize(const Size(1024, 1600));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    addTearDown(tester.platformDispatcher.clearLocalesTestValue);
    await pumpApp(tester);
    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();
    expect(find.text('Esci'), findsOneWidget);
    expect(find.text('Pianifica'), findsWidgets);
    await tester.tap(find.text('Lingua'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.widgetWithText(DropdownButtonFormField<String>, 'Sistema'));
    await tester.tap(find.widgetWithText(DropdownButtonFormField<String>, 'Sistema'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('English').last);
    await tester.pumpAndSettle();
    final preferences = await SharedPreferences.getInstance();
    expect(preferences.getString('ui.language'), 'en');
    await tester.pumpWidget(const SizedBox());
    await pumpApp(tester, saved: {'ui.language': preferences.getString('ui.language')!});
    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();
    expect(find.text('Log out'), findsOneWidget);
  });

  testWidgets('an address saved earlier is used at start', (tester) async {
    await pumpApp(tester, saved: {'dev.apiBaseUrl': 'https://beta.example.org'});
    expect(find.textContaining('Backend: https://beta.example.org'), findsOneWidget);
  });

  testWidgets('signed out, every page leads to the login page', (tester) async {
    for (final location in ['/me', '/tracks', '/plan', '/me/password']) {
      await pumpApp(tester, signedIn: false, location: location);
      expect(find.text('Aret needs an account: log in, or create one below.'), findsOneWidget);
      expect(find.byType(NavigationBar), findsNothing, reason: '$location: no way around it');
    }
    // A dev build can still be pointed at its backend before logging in
    await tester.tap(find.text('Developer tools'));
    await tester.pumpAndSettle();
    expect(find.text('Use this address'), findsOneWidget);
  });

  testWidgets('when the session ends while the app is open, the login page comes up', (
    tester,
  ) async {
    final kratos = FakeKratos();
    await pumpApp(tester, kratos: kratos);
    await tester.tap(find.text('Account'));
    await tester.pumpAndSettle();
    expect(find.text('Log out'), findsOneWidget);
    kratos.signedIn = false; // expired, or the password changed on another device
    final container = ProviderScope.containerOf(tester.element(find.byType(AretApp)));
    await tester.runAsync(() => container.read(accountProvider.notifier).jwt(fresh: true));
    await tester.pumpAndSettle();
    expect(find.text('Aret needs an account: log in, or create one below.'), findsOneWidget);
    expect(find.byType(NavigationBar), findsNothing);
  });

  testWidgets('the closed beta offers neither sign-up nor recovery by email', (tester) async {
    await pumpApp(tester, signedIn: false, location: '/login', closedBeta: true);
    expect(find.textContaining('closed beta'), findsOneWidget);
    expect(find.text('No account yet? Create one'), findsNothing);
    expect(find.text('Forgot your password?'), findsNothing);
    expect(find.text('Forgot your password? Ask the Aret team for a new one.'), findsOneWidget);
    // Open sign-up (local development): both are there
    await pumpApp(tester, signedIn: false, location: '/login');
    expect(find.text('No account yet? Create one'), findsOneWidget);
    expect(find.text('Forgot your password?'), findsOneWidget);
  });

  testWidgets('a release build has no developer tools page', (tester) async {
    final release = buildRouter(signedOut: ValueNotifier(false));
    final dev = buildRouter(signedOut: ValueNotifier(false), devTools: true);
    List<String> paths(GoRouter router) =>
        router.configuration.routes.whereType<GoRoute>().map((route) => route.path).toList();
    expect(paths(release), isNot(contains('/dev')));
    expect(paths(dev), contains('/dev'));
  });

  testWidgets('in the login\'s last week a banner asks for the password, which extends it', (
    tester,
  ) async {
    final kratos = FakeKratos()..expiresAt = DateTime.now().add(const Duration(days: 3));
    await pumpApp(tester, kratos: kratos);
    expect(find.textContaining('Your login ends on'), findsOneWidget);
    await tester.tap(find.text('Confirm password'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField).last, 'right-password');
    await tester.tap(find.text('Confirm'));
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    // Extended 30 days from now, without logging out: no banner
    expect(find.textContaining('Your login ends on'), findsNothing);
    final container = ProviderScope.containerOf(tester.element(find.byType(AretApp)));
    final ends = container.read(accountProvider).value!.expiresAt!;
    expect(ends.difference(DateTime.now()).inDays, greaterThanOrEqualTo(29));
  });
}

/// Preferences that hold nothing and fail to save: refusing, or throwing as a broken platform does.
class _Unsaved implements SharedPreferences {
  _Unsaved({required this.throws});

  final bool throws;

  @override
  String? getString(String key) => null;

  @override
  Future<bool> setString(String key, String value) async =>
      throws ? throw PlatformException(code: 'unsaved') : false;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

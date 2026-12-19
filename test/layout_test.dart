// Every screen that can render without a map, at phone, landscape, tablet and desktop sizes, with
// normal and doubled text (accessibility setting): no overflow anywhere. A layout error fails the
// test by itself.

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/app.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/app/theme.dart';
import 'package:aret/features/account/account.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/recording/recording_widgets.dart';
import 'package:aret/features/route/route_card.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:aret/features/weather/rain_along_the_way.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';
import 'support/fake_kratos.dart';

/// Small phone, phone, phone in landscape, tablet, desktop.
const sizes = [Size(320, 568), Size(390, 844), Size(844, 390), Size(1024, 768), Size(1440, 900)];
const textScales = [1.0, 2.0];

void main() {
  void atEverySize(String name, Future<void> Function(WidgetTester tester) body) {
    for (final size in sizes) {
      for (final scale in textScales) {
        for (final brightness in Brightness.values) {
          testWidgets(
            '$brightness $name at ${size.width.round()}×${size.height.round()}, text ×$scale',
            (tester) async {
              tester.platformDispatcher.platformBrightnessTestValue = brightness;
              addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
              tester.view.physicalSize = size;
              tester.view.devicePixelRatio = 1;
              tester.platformDispatcher.textScaleFactorTestValue = scale;
              addTearDown(tester.view.reset);
              addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
              await body(tester);
            },
          );
        }
      }
    }
  }

  Future<void> app(WidgetTester tester, String location, {bool signedIn = false}) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          // Shows what only recording phones have (the sync switch on Me)
          freeRecordingSupportedProvider.overrideWithValue(true),
          dioProvider.overrideWithValue((FakeKratos()..signedIn = signedIn).api.dio()),
          sessionStoreProvider.overrideWithValue(
            MemorySessionStore()..token = signedIn ? 'token-1' : null,
          ),
        ],
        child: AretApp(initialLocation: location),
      ),
    );
    await tester.pumpAndSettle();
  }

  // Signed out: the pages open without a login
  for (final location in ['/login', '/register', '/recover', '/verify', '/dev']) {
    atEverySize(location, (tester) => app(tester, location));
  }
  atEverySize('/me signed in', (tester) => app(tester, '/me', signedIn: true));

  atEverySize('the stop dialog', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme(),
        darkTheme: darkTheme(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => askCompleted(context, suggested: true),
            child: const Text('Stop'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Stop'));
    await tester.pumpAndSettle();
    expect(find.text('Hike completed?'), findsOneWidget);
  });

  atEverySize('a tour card in the panel', (tester) async {
    final route = RouteView.fromTour(TourDetailAnswer.fromJson(fixture('tour_detail_answer')).tour);
    // The panel's width: the whole phone, or the side panel on wide screens
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme(),
        darkTheme: darkTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: RouteCard(route: route, credit: '© OpenStreetMap contributors', onMark: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  });

  atEverySize('the rain panel and its details', (tester) async {
    final route = RouteView.fromTour(TourDetailAnswer.fromJson(fixture('tour_detail_answer')).tour);
    final api = FakeApi({
      '/api/weather/v1/route': (_) => (
        status: 200,
        body: {
          ...fixture('route_rain_answer'),
          'stale': true,
          'alerts': [
            {
              'date': '2026-12-02',
              'zone': 'Serchio-Garfagnana-Lima',
              'level': 'orange',
              'storms': 'orange',
              'floods': 'yellow',
              'landslides': 'yellow',
              'distance_m': 2300,
            },
          ],
        },
      ),
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dioProvider.overrideWithValue(api.dio())],
        child: MaterialApp(
          theme: lightTheme(),
          darkTheme: darkTheme(),
          home: Scaffold(
            body: SingleChildScrollView(child: RainAlongTheWay(route: route)),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.info_outline));
    await tester.pumpAndSettle();
    expect(find.text('Rain along the way'), findsOneWidget);
  });
}

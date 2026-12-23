// Search results say where each place is, so same-named places can be told apart.

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/app/theme.dart';
import 'package:aret/features/map/map_screen.dart';
import 'package:aret/features/map/peak_tap.dart';
import 'package:aret/features/map/place_search_field.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/recording/position.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';

/// Two peaks called Monte Croce (one known down to its comune, one only by region), and a hut with
/// long names everywhere.
Map<String, Object?> monteCroceAnswer() => {
  'places': [
    {
      'id': 'node/1',
      'kind': 'peak',
      'type': 'peak',
      'name': 'Monte Croce',
      'ele': 1314,
      'position': [10.25, 44.0],
      'area': {
        'comune': 'Stazzema',
        'province': 'Lucca',
        'province_code': 'LU',
        'region': 'Toscana',
      },
      'score': 1.2,
    },
    {
      'id': 'node/2',
      'kind': 'peak',
      'type': 'peak',
      'name': 'Monte Croce',
      'ele': 808,
      'position': [11.1, 44.3],
      'area': {'region': 'Emilia-Romagna'},
      'score': 1.2,
    },
    {
      'id': 'node/3',
      'kind': 'hut',
      'type': 'alpine_hut',
      'name': 'Rifugio Monte Croce di Comelico al Passo di Monte Croce Carnico',
      'ele': 1360,
      'position': [12.9, 46.6],
      'area': {
        'comune': 'San Giorgio di Valle Venosta e Sesto in Pusteria',
        'province': 'Bolzano',
        'province_code': 'BZ',
        'region': 'Trentino-Alto Adige',
      },
      'score': 0.9,
    },
    {
      'id': 'node/4',
      'kind': 'peak',
      'type': 'peak',
      'name': 'Monte Croce di Ferro',
      'position': [7.0, 45.9],
      'score': 0.8,
    },
  ],
  'data': {'attribution': '© OpenStreetMap contributors', 'license': 'ODbL-1.0'},
};

/// Twenty peaks called Monte Croce, each in its own comune ("Comune 1" to "Comune 20").
Map<String, Object?> twentyMonteCroce() => {
  'places': [
    for (var i = 1; i <= 20; i++)
      {
        'id': 'node/$i',
        'kind': 'peak',
        'type': 'peak',
        'name': 'Monte Croce',
        'ele': 1000 + i,
        'position': [10.0 + i / 10, 44.0],
        'area': {'comune': 'Comune $i', 'province_code': 'LU', 'region': 'Toscana'},
        'score': 2.1,
      },
  ],
  'data': {'attribution': '© OpenStreetMap contributors', 'license': 'ODbL-1.0'},
};

/// The search field over [answer], with "monte croce" typed and the results shown; [near] as the
/// field's (the map's centre). The fake API, with the requests it got.
Future<FakeApi> pumpSearch(
  WidgetTester tester,
  Map<String, Object?> answer, {
  LatLng? Function()? near,
  LatLng? here,
  bool planner = false,
}) async {
  final api = FakeApi({'/api/places/v1/places': (_) => (status: 200, body: answer)});
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dioProvider.overrideWithValue(api.dio())],
      child: MaterialApp(
        theme: lightTheme(),
        darkTheme: darkTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: PlaceSearchField(near: near, planner: planner, onSelected: (_) {}),
          ),
        ),
      ),
    ),
  );
  if (here != null) {
    ProviderScope.containerOf(tester.element(find.byType(PlaceSearchField)))
        .read(userPositionProvider.notifier)
        .update(here);
  }
  await tester.enterText(find.byType(TextField), 'monte croce');
  await tester.pump(const Duration(milliseconds: 310));
  await tester.pumpAndSettle();
  return api;
}

/// The map section with "monte croce" typed in its search bar and [twentyMonteCroce] found.
Future<void> pumpMapSearch(WidgetTester tester) async {
  SharedPreferences.setMockInitialValues({});
  final preferences = await SharedPreferences.getInstance();
  final api = FakeApi({'/api/places/v1/places': (_) => (status: 200, body: twentyMonteCroce())});
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        dioProvider.overrideWithValue(api.dio()),
        sharedPreferencesProvider.overrideWithValue(preferences),
        freeRecordingSupportedProvider.overrideWithValue(false),
      ],
      child: MaterialApp(
        theme: lightTheme(),
        darkTheme: darkTheme(),
        home: const Scaffold(body: MapScreen()),
      ),
    ),
  );
  await tester.pump();
  await tester.enterText(find.byType(TextField), 'monte croce');
  await tester.pump(const Duration(milliseconds: 310));
  await tester.pump();
  await tester.pump();
}

/// Scrolls the map's search results to the last of [twentyMonteCroce]; the field stays on screen.
Future<void> scrollToTheLastResult(WidgetTester tester) async {
  final last = find.textContaining('Comune 20 (LU)');
  await tester.scrollUntilVisible(
    last,
    // Rows are tall with doubled text on a small phone
    400,
    // The results' own list, not the overlay around them
    scrollable: find.descendant(
      of: find.descendant(of: find.byType(PlaceSearchField), matching: find.byType(ListView)),
      matching: find.byType(Scrollable),
    ),
  );
  await tester.pump();
  expect(last.hitTestable(), findsOneWidget);
  expect(find.byType(TextField).hitTestable(), findsOneWidget, reason: 'the field stays');
}

void main() {
  testWidgets('same-named places are told apart by comune, province and region', (tester) async {
    await pumpSearch(tester, monteCroceAnswer());
    expect(find.text('Monte Croce'), findsNWidgets(2));
    expect(find.text('Peak · 1314 m · Stazzema (LU) · Toscana'), findsOneWidget);
    expect(find.text('Peak · 808 m · Emilia-Romagna'), findsOneWidget, reason: 'region only');
    expect(find.text('Peak'), findsOneWidget, reason: 'nothing known: kind only, as before');
  });

  testWidgets('asks for 20 places, the nearest to the map\'s centre first', (tester) async {
    final api = await pumpSearch(
      tester,
      monteCroceAnswer(),
      near: () => const LatLng(44.0, 10.3),
      here: const LatLng(43.57, 12.14),
    );
    expect(api.requests.single.uri.queryParameters, {
      'q': 'monte croce',
      'limit': '20',
      'near': '10.30000,44.00000',
    });
  });

  // Before the map is ready the hiker's position; unknown or abroad (Paris), none
  for (final (here, near) in [
    (const LatLng(43.57, 12.14), '12.14000,43.57000'),
    (const LatLng(48.86, 2.35), null),
    (null, null),
  ]) {
    testWidgets('without the map, near is $near for the hiker at $here', (tester) async {
      final api = await pumpSearch(tester, monteCroceAnswer(), near: () => null, here: here);
      expect(api.requests.single.uri.queryParameters['near'], near);
    });
  }

  testWidgets('over the map, all 20 results scroll under the field', (tester) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpMapSearch(tester);
    expect(find.textContaining('Comune 1 (LU)').hitTestable(), findsOneWidget);
    await scrollToTheLastResult(tester);
  });

  testWidgets('in the planner, 20 results scroll in a box, not stretching the panel', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 568);
    tester.view.devicePixelRatio = 1;
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.view.reset);
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpSearch(tester, twentyMonteCroce(), planner: true);
    final list = find.descendant(
      of: find.byType(PlaceSearchField),
      matching: find.byType(ListView),
    );
    expect(tester.getSize(list).height, lessThanOrEqualTo(568 * 0.4));
    await tester.scrollUntilVisible(
      find.textContaining('Comune 20 (LU)'),
      400,
      scrollable: find.descendant(of: list, matching: find.byType(Scrollable)),
    );
    expect(find.textContaining('Comune 20 (LU)').hitTestable(), findsOneWidget);
  });

  test('a tapped peak is looked up near where it is', () async {
    final api = FakeApi({'/api/places/v1/places': (_) => (status: 200, body: twentyMonteCroce())});
    final hit = await findPeak(AretApi(api.dio()), (
      name: 'Monte Croce',
      at: const LatLng(44.0, 10.7),
    ));
    expect(api.requests.single.uri.queryParameters, {
      'q': 'Monte Croce',
      'limit': '10',
      'near': '10.70000,44.00000',
    });
    expect(hit?.id, 'node/7');
  });
}

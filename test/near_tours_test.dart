// A place no tour reaches: the tours coming closest, shown like the others with how close they
// come; the place stays marked while one is open; with none near, the nearest routes as before.

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/app/theme.dart';
import 'package:aret/features/map/explore.dart';
import 'package:aret/features/map/map_screen.dart';
import 'package:aret/features/route/backend_labels.dart';
import 'package:aret/features/route/format.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';

/// Where the fixture's tours come closest (on the way up, below the summit).
const _approach = {
  'ele': 1700.0,
  'distance_m': 3900.0,
  'position': [10.3232, 44.0366],
};

/// [tour] as the backend sends a tour that doesn't reach its place: titled "Towards…", with how
/// close it comes.
Map<String, Object?> _near(Object? tour, num metres) {
  final fields = tour! as Map<String, Object?>;
  return {
    ...fields,
    'title': 'Towards ${fields['title']}',
    'approach_m': metres,
    'approach': _approach,
  };
}

/// The fixture's tours as if none reached the place: each passes 650, 750… m from it.
Map<String, Object?> nearToursAnswer() {
  final answer = fixture('tours_answer');
  return {
    ...answer,
    'reaches': false,
    'tours': [
      for (final (i, tour) in (answer['tours']! as List<Object?>).indexed)
        _near(tour, 650 + 100 * i),
    ],
  };
}

/// The place the fixtures are about, as found by search.
final pania = PlaceHit(
  id: 'node/3140315349',
  kind: 'peak',
  type: 'peak',
  name: 'Pania della Croce',
  ele: 1859,
  position: [10.324105, 44.034456],
  score: 1,
);

void main() {
  Future<void> panel(WidgetTester tester, Map<String, Object?> answer, {FakeApi? api}) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dioProvider.overrideWithValue((api ?? FakeApi({})).dio())],
        child: MaterialApp(
          theme: lightTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ToursPanel(place: pania, tours: AsyncData(ToursAnswer.fromJson(answer))),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('tours coming closest are listed like the others, with how close', (tester) async {
    await panel(tester, nearToursAnswer());
    expect(find.text('Closest tours'), findsOneWidget);
    expect(find.text('Tours to Pania della Croce'), findsNothing);
    expect(find.text('passes 650 m from the summit'), findsOneWidget);
    expect(find.text('passes 750 m from the summit'), findsOneWidget);
    expect(find.text('passes 850 m from the summit'), findsOneWidget);
    // The same rows as tours that reach: time, distance, ascent
    expect(find.text('Time'), findsNWidgets(3));
    expect(find.textContaining('No tours'), findsNothing);
  });

  testWidgets('tours that reach the place show no approach', (tester) async {
    await panel(tester, fixture('tours_answer'));
    expect(find.text('Tours to Pania della Croce'), findsOneWidget);
    expect(find.textContaining('passes'), findsNothing);
  });

  testWidgets('with no tour near either, the nearest routes as before', (tester) async {
    final api = FakeApi({
      '/api/places/v1/routes': (_) => (
        status: 200,
        body: {
          'place': fixture('tours_answer')['place']!,
          'radius_m': 10000,
          'routes': [
            {
              'osm_id': 1610744,
              'ref': '7',
              'cai': true,
              'difficulty': 'EE',
              'length_m': 8151.0,
              'complete': true,
              'relation': 'nearby',
              'distance_m': 3400,
              'start': [10.3432, 44.0526],
            },
          ],
          'data': fixture('tours_answer')['data']!,
        },
      ),
    });
    await panel(tester, {
      ...fixture('tours_answer'),
      'reaches': false,
      'tours': <Object>[],
    }, api: api);
    // The routes' answer comes over (fake) HTTP
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('No tours from a car park or village reach this place.'), findsOneWidget);
    expect(find.text('Nearest routes'), findsOneWidget);
    expect(find.textContaining('3400 m away'), findsOneWidget);
    expect(find.text('Closest tours'), findsNothing);
  });

  test('asks for the closest tours; the place stays marked while one is open', () async {
    final detail = fixture('tour_detail_answer');
    final api = FakeApi({
      '/api/places/v1/tours': (_) => (status: 200, body: nearToursAnswer()),
      '/api/places/v1/tours/detail': (_) =>
          (status: 200, body: {...detail, 'tour': _near(detail['tour'], 650)}),
    });
    final container = ProviderContainer(overrides: [dioProvider.overrideWithValue(api.dio())]);
    addTearDown(container.dispose);
    final explore = container.read(exploreProvider.notifier);
    ExploreState state() => container.read(exploreProvider);

    explore.select(pania);
    await explore.loadTours();
    expect(api.requests.last.uri.queryParameters, {'to': pania.id, 'closest': 'true'});
    expect(nearTourTarget(state()), isNull, reason: 'the list marks the place as before');

    await explore.openTour(state().tours!.value!.tours.first);
    final target = nearTourTarget(state())!;
    expect(target.name, 'Pania della Croce');
    expect(target.place.longitude, closeTo(10.324105, 1e-9));
    expect(target.place.latitude, closeTo(44.034456, 1e-9));
    expect(target.approach.longitude, closeTo(10.3232, 1e-9));
    expect(target.approach.latitude, closeTo(44.0366, 1e-9));

    // The recording's name and the GPX file's: towards the place, not to it
    final open = state().tour!.value!;
    String title({required bool italian}) => catalogueTourTitle(
      title: open.tour.title,
      destination: open.place.name,
      start: open.tour.start.name,
      startKind: open.tour.start.kind.toJson(),
      italian: italian,
    );
    expect(
      title(italian: false),
      'Towards Pania della Croce from car park near Foce del Piglionico',
    );
    expect(
      title(italian: true),
      'Verso Pania della Croce da parcheggio vicino a Foce del Piglionico',
    );
    expect(
      gpxFileName(title(italian: true)),
      'aret-verso-pania-della-croce-da-parcheggio-vicino-a-foce-del-piglionico.gpx',
    );

    explore.closeTour();
    expect(nearTourTarget(state()), isNull);
  });

  test('a tour that reaches the place needs no extra mark', () async {
    final api = FakeApi({
      '/api/places/v1/tours': (_) => (status: 200, body: fixture('tours_answer')),
      '/api/places/v1/tours/detail': (_) => (status: 200, body: fixture('tour_detail_answer')),
    });
    final container = ProviderContainer(overrides: [dioProvider.overrideWithValue(api.dio())]);
    addTearDown(container.dispose);
    final explore = container.read(exploreProvider.notifier)..select(pania);
    await explore.loadTours();
    await explore.openTour(container.read(exploreProvider).tours!.value!.tours.first);
    expect(container.read(exploreProvider).tour!.value!.tour.approachM, isNull);
    expect(nearTourTarget(container.read(exploreProvider)), isNull);
  });

  test("a near tour's card is headed towards the place, never as reaching it", () {
    expect(tourCardTitle('Pania Secca', reaches: false, italian: true), 'Verso Pania Secca');
    expect(tourCardTitle('Pania Secca', reaches: false, italian: false), 'Towards Pania Secca');
    expect(tourCardTitle('Pania della Croce', reaches: true, italian: true), 'Pania della Croce');
  });

  test('the approach in words, by the kind of place', () {
    expect(approachLabel(650, 'peak', italian: true), 'passa a 650 m dalla vetta');
    expect(approachLabel(1240, 'hut', italian: true), 'passa a 1,2 km dal rifugio');
    expect(approachLabel(400, 'pass', italian: false), 'passes 400 m from the pass');
    expect(approachLabel(320, 'viewpoint', italian: true), 'passa a 320 m dal luogo');
    expect(approachLabel(320, 'viewpoint', italian: false), 'passes 320 m from the place');
  });
}

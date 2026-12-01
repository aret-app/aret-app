import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/features/map/explore.dart';
import 'package:aret/features/map/prebuilt_route.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // Made-up routes in the shape of the route tiles' features (aret-maps scripts/build-routes.sh)
  Map<String, Object?> feature(Map<String, Object?> properties) => {
    'type': 'Feature',
    'properties': properties,
    'geometry': {'type': 'LineString', 'coordinates': <Object>[]},
  };

  test('a tapped feature: every field, numbers from ints, doubles or text', () {
    final route = firstPrebuiltRoute([
      feature({
        'osm_id': 1234567,
        'name': 'Sentiero di prova',
        'ref': '12',
        'network': 'lwn',
        'difficulty': 'EE',
        'complete': true,
        'length_m': 5432.0,
        'ascent_m': 640,
        'descent_m': '120',
        'ele_max': 1502.4,
        'duration_min': 150,
        'duration_reverse_min': 95,
      }),
    ])!;
    expect(route.osmId, 1234567);
    expect(route.title, 'Sentiero di prova');
    expect(route.ref, '12');
    expect(route.networkScope, 'local network');
    expect(route.difficulty, 'EE');
    expect(route.complete, isTrue);
    expect(route.lengthM, 5432);
    expect((route.ascentM, route.descentM, route.eleMax), (640, 120, 1502));
    expect((route.durationMin, route.durationReverseMin), (150, 95));
    expect(route.osmUrl.toString(), 'https://www.openstreetmap.org/relation/1234567');
  });

  test('missing fields stay missing: no invented name, difficulty or times', () {
    final numbered = firstPrebuiltRoute([
      feature({'osm_id': 7, 'ref': '00', 'length_m': 900}),
    ])!;
    expect(numbered.title, 'CAI 00');
    expect(numbered.difficulty, 'unknown');
    expect(numbered.complete, isFalse);
    expect(numbered.ascentM, isNull);
    expect(numbered.durationMin, isNull);
    expect(numbered.networkScope, isNull);

    expect(
      firstPrebuiltRoute([
        feature({'osm_id': 8, 'name': ' '}),
      ])!.title,
      'Unnamed route',
    );
  });

  test('the first feature with an OpenStreetMap id wins; none gives null', () {
    expect(
      firstPrebuiltRoute([
        feature({'name': 'no id'}),
        'not a feature',
        feature({'osm_id': 2, 'name': 'second'}),
        feature({'osm_id': 3, 'name': 'third'}),
      ])?.title,
      'second',
    );
    expect(firstPrebuiltRoute([]), isNull);
  });

  test('opening a route forgets the place; searching a place forgets the route', () {
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final explore = container.read(exploreProvider.notifier);
    final route = PrebuiltRoute.fromProperties({'osm_id': 5, 'name': 'Anello'})!;

    explore.openRoute(route);
    expect(container.read(exploreProvider).route, route);
    expect(container.read(exploreProvider).place, isNull);

    explore.select(
      const PlaceHit(id: 'node/1', kind: 'peak', type: 'peak', position: [10.3, 44.0], score: 1),
    );
    expect(container.read(exploreProvider).route, isNull);

    explore.openRoute(route);
    explore.clear();
    expect(container.read(exploreProvider).route, isNull);
  });
}

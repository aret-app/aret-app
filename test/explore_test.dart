import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/map/explore.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';

void main() {
  test('from a place to its tours and one tour, and back', () async {
    final api = FakeApi({
      '/api/places/v1/tours': (_) => (status: 200, body: fixture('tours_answer')),
      '/api/places/v1/tours/detail': (_) => (status: 200, body: fixture('tour_detail_answer')),
    });
    final container = ProviderContainer(overrides: [dioProvider.overrideWithValue(api.dio())]);
    addTearDown(container.dispose);
    final explore = container.read(exploreProvider.notifier);
    ExploreState state() => container.read(exploreProvider);

    final pania = PlaceHit(
      id: 'node/3140315349',
      kind: 'peak',
      type: 'peak',
      name: 'Pania della Croce',
      ele: 1859,
      position: [10.324105, 44.034456],
      score: 1,
    );
    explore.select(pania);
    expect(state().place, pania);
    expect(state().tours, isNull);

    await explore.loadTours();
    final tours = state().tours!.value!.tours;
    expect(tours, hasLength(3));
    expect(api.requests.last.uri.queryParameters, {'to': 'node/3140315349'});

    await explore.openTour(tours.first);
    expect(api.requests.last.uri.queryParameters, {
      'to': 'node/3140315349',
      'from': tours.first.start.id,
    });
    expect(state().tour!.value!.tour.title, startsWith('Pania della Croce from'));

    explore.closeTour();
    expect(state().tour, isNull);
    expect(state().tours!.value!.tours, hasLength(3));

    explore.clear();
    expect(state().place, isNull);
  });
}

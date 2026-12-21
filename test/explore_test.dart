import 'dart:async';
import 'dart:typed_data';

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/map/explore.dart';
import 'package:aret/features/map/prebuilt_route.dart';
import 'package:dio/dio.dart';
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
    expect(api.requests.last.uri.queryParameters, {'to': 'node/3140315349', 'closest': 'true'});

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

  test('a late answer for a place closed and chosen again opens no stale list', () async {
    final gate = _Gated({
      '/api/places/v1/tours': (_) => (status: 200, body: fixture('tours_answer')),
    });
    final container = ProviderContainer(overrides: [dioProvider.overrideWithValue(gate.dio())]);
    addTearDown(container.dispose);
    final explore = container.read(exploreProvider.notifier);
    final pania = PlaceHit(
      id: 'node/3140315349',
      kind: 'peak',
      type: 'peak',
      name: 'Pania della Croce',
      position: [10.324105, 44.034456],
      score: 1,
    );
    explore.select(pania);
    final loading = explore.loadTours();
    await Future<void>.delayed(Duration.zero);
    // The same place again while its tours are on the way
    explore.clear();
    explore.select(pania);
    gate.open.complete();
    await loading;
    expect(container.read(exploreProvider).place, pania);
    expect(container.read(exploreProvider).tours, isNull, reason: 'the late list is dropped');
  });

  test('routes near a place, for when no tour reaches it, open as pre-built routes', () async {
    final api = FakeApi({
      '/api/places/v1/routes': (_) => (
        status: 200,
        body: {
          'place': {
            'id': 'node/1',
            'name': 'Etna',
            'kind': 'peak',
            'position': [14.994, 37.751],
          },
          'radius_m': 10000,
          'routes': [
            {
              'osm_id': 7841426,
              'name': 'Pista ai Crateri Sommitali',
              'cai': false,
              'difficulty': 'EE',
              'length_m': 4321.6,
              'complete': true,
              'ascent_m': 512.4,
              'start': [14.99, 37.74],
              'relation': 'nearby',
              'distance_m': 516,
            },
          ],
          'data': {
            'attribution': '© OpenStreetMap contributors',
            'license': 'ODbL-1.0',
            'catalogue_built_at': '2026-12-18T00:43:00Z',
            'osm_data_at': '2026-12-17T21:00:00Z',
          },
        },
      ),
    });
    final container = ProviderContainer(overrides: [dioProvider.overrideWithValue(api.dio())]);
    addTearDown(container.dispose);

    final answer = await container.read(nearbyRoutesProvider('node/1').future);
    expect(api.requests.last.uri.queryParameters, {'near': 'node/1', 'radius_m': '10000'});
    final route = PrebuiltRoute.fromNearby(answer.routes.single);
    expect(route.osmId, 7841426);
    expect(route.displayTitle(), 'Pista ai Crateri Sommitali');
    expect(route.lengthM, 4322);
    expect(route.ascentM, 512);
    expect(route.start, (lon: 14.99, lat: 37.74));

    container.read(exploreProvider.notifier).openRoute(route);
    expect(container.read(exploreProvider).route?.osmId, 7841426);
    expect(container.read(exploreProvider).place, isNull);
  });
}

/// Holds every answer until [open] completes.
class _Gated extends FakeApi {
  _Gated(super.routes);

  final open = Completer<void>();

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await open.future;
    return super.fetch(options, requestStream, cancelFuture);
  }
}

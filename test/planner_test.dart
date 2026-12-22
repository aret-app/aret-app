import 'package:aret/app/providers.dart';
import 'package:aret/features/plan/planner.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'support/fake_api.dart';

void main() {
  const piglionico = PlanPoint('Foce del Piglionico', LatLng(44.052598, 10.342544));
  const pania = PlanPoint('Pania della Croce', LatLng(44.034456, 10.324105));
  const rossi = PlanPoint('Rifugio Enrico Rossi', LatLng(44.0388, 10.3324));

  late FakeApi api;
  late ProviderContainer container;
  Planner planner() => container.read(plannerProvider.notifier);
  PlannerState state() => container.read(plannerProvider);
  Map<String, Object?> lastBody() => jsonBody(api.requests.last);

  setUp(() {
    api = FakeApi({
      '/api/places/v1/plan/trace': (_) => (status: 200, body: fixture('plan_answer')),
      '/api/places/v1/plan': (request) {
        final body = jsonBody(request);
        if ((body['points'] as List).length > 3) {
          return (
            status: 422,
            body: {
              'type': 'about:blank',
              'title': 'Unprocessable Entity',
              'status': 422,
              'detail': 'point 4 is far from any path',
            },
          );
        }
        return (status: 200, body: fixture('plan_answer'));
      },
    });
    container = ProviderContainer(overrides: [dioProvider.overrideWithValue(api.dio())]);
  });
  tearDown(() => container.dispose());

  test('plans once there are two points, with no difficulty limit by default', () async {
    await planner().add(piglionico);
    expect(state().route, isNull);
    expect(api.requests, isEmpty);

    await planner().add(pania);
    expect(lastBody(), {
      'points': [
        [10.342544, 44.052598],
        [10.324105, 44.034456],
      ],
      'round_trip': false,
    });
    final route = state().route!.requireValue.route;
    expect(route.lengthM, 3887);
    final line = RouteView.fromPlan(route, title: state().title).lines.single;
    expect(line.length, greaterThan(2));
    expect(line.first, piglionico.position);
    expect(line.last, pania.position);
    expect(state().title, 'Foce del Piglionico → Pania della Croce');
  });

  test('round trip, difficulty limit and reordering are sent', () async {
    await planner().add(piglionico);
    await planner().add(pania);
    await planner().setRoundTrip(true);
    await planner().setMaxSac(3);
    expect(lastBody()['round_trip'], true);
    expect(lastBody()['max_sac'], 3);
    expect(state().title, 'Foce del Piglionico → Pania della Croce and back');

    await planner().add(rossi);
    await planner().move(2, 1);
    expect(
      [for (final p in state().points) p.name],
      ['Foce del Piglionico', 'Rifugio Enrico Rossi', 'Pania della Croce'],
    );
    expect((lastBody()['points'] as List)[1], [10.3324, 44.0388]);

    await planner().setMaxSac(null);
    expect(lastBody().containsKey('max_sac'), isFalse);
  });

  test('shows why a route can\'t be planned, and forgets it below two points', () async {
    for (final point in [piglionico, rossi, pania, pania]) {
      await planner().add(point);
    }
    expect(state().route!.hasError, isTrue);

    await planner().remove(3);
    expect(state().route!.hasValue, isTrue);
    await planner().remove(0);
    await planner().remove(0);
    expect(state().points.single.name, 'Pania della Croce');
    expect(state().route, isNull);

    planner().clear();
    expect(state().points, isEmpty);
  });

  test('a point picked on the map is named by its coordinates', () {
    expect(PlanPoint.picked(const LatLng(44.03446, 10.32411)).name, '44.0345 N, 10.3241 E');
  });

  test('a plan takes at most 8 points, as the backend', () async {
    for (var i = 0; i < maxPlanPoints + 1; i++) {
      await planner().add(PlanPoint('Point $i', LatLng(44.0 + i / 1000, 10.3)));
    }
    expect(state().points, hasLength(maxPlanPoints));
    expect(state().full, isTrue);
    expect(state().points.last.name, 'Point ${maxPlanPoints - 1}');
  });

  test('along a walked trace until the hiker changes the plan', () async {
    final trace = [piglionico.position, rossi.position, pania.position];
    await planner().loadTrace(trace);
    expect(api.requests.single.path, '/api/places/v1/plan/trace');
    expect(lastBody(), {
      'trace': [
        [10.342544, 44.052598],
        [10.3324, 44.0388],
        [10.324105, 44.034456],
      ],
    });
    expect(state().trace, trace);
    expect([for (final p in state().points) p.position], [piglionico.position, pania.position]);
    expect(state().route?.value, isNotNull);

    // Any change plans through the points again: here, start and end
    await planner().setMaxSac(3);
    expect(api.requests.last.path, '/api/places/v1/plan');
    expect(lastBody()['points'], hasLength(2));
    expect(state().trace, isNull);
  });
}

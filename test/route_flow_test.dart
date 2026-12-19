import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/features/map/route_flow.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import 'support/fake_api.dart';

void main() {
  // 0.009° of latitude ≈ 1 km, due north, in two lines that continue one another
  const a = LatLng(44.0, 10.3);
  const b = LatLng(44.009, 10.3);
  const c = LatLng(44.018, 10.3);
  final path = FlowPath([
    [a, b],
    [b, c],
  ]);

  test('joins lines in walking order and measures them', () {
    expect(path.length, closeTo(2001, 2));
    expect(path.at(0), a);
    expect(path.at(path.length), c);
    expect(path.at(path.length / 2).latitude, closeTo(44.009, 1e-6));
    expect(path.at(-5), a, reason: 'clamped');
  });

  test('spaces dots by screen distance, so zooming in spreads them', () {
    expect(metresPerPixel(0, 0), closeTo(78271.5, 0.1));
    expect(metresPerPixel(13, 44), closeTo(6.88, 0.01));
    final near = flowDots(path, Duration.zero, 15); // ~103 m apart
    final far = flowDots(path, Duration.zero, 12); // ~826 m apart
    expect(near.length, greaterThan(far.length));
    expect(far.length, 3);
  });

  test('dots move forward along the route, one spacing per period', () {
    final start = flowDots(path, Duration.zero, 14);
    final later = flowDots(path, flowPeriod ~/ 2, 14);
    expect(later.first.latitude, greaterThan(start.first.latitude), reason: 'northwards');
    final round = flowDots(path, flowPeriod, 14);
    expect(round.first.latitude, closeTo(start.first.latitude, 1e-9), reason: 'seamless loop');
  });

  test('a long route at a low zoom gets fewer dots', () {
    final long = FlowPath([
      [for (var i = 0; i <= 100; i++) LatLng(44 + i * 0.009, 10.3)],
    ]);
    expect(long.dots(0, 10).length, lessThanOrEqualTo(flowMaxDots + 1));
    expect(FlowPath(const []).dots(0, 10), isEmpty);
  });

  test('a tour\'s lines make one path, recognised as the same route', () {
    final tour = RouteView.fromTour(TourDetailAnswer.fromJson(fixture('tour_detail_answer')).tour);
    final flow = FlowPath(tour.lines);
    expect(flow.length, greaterThan(2000));
    expect(flow.sameAs(tour.lines), isTrue);
    expect(
      flow.sameAs([
        [a, b],
      ]),
      isFalse,
    );
  });

  test('a restarted animation draws at once (the bug when changing route)', () {
    final clock = FlowClock(const Duration(milliseconds: 66));
    expect(clock.due(Duration.zero), isTrue);
    expect(clock.due(const Duration(milliseconds: 30)), isFalse);
    expect(clock.due(const Duration(seconds: 50)), isTrue);
    // A new route: the ticker counts from zero again
    expect(clock.due(const Duration(milliseconds: 70)), isFalse, reason: 'without a restart');
    clock.restart();
    expect(clock.due(Duration.zero), isTrue);
  });

  test('an out-and-back goes there and back (A/R)', () {
    final up = [
      [a, b],
      [b, c],
    ];
    final there = FlowPath(flowLines(up, outAndBack: false));
    final andBack = FlowPath(flowLines(up, outAndBack: true));
    expect(andBack.length, closeTo(there.length * 2, 1));
    expect(andBack.at(0), a);
    expect(andBack.at(andBack.length / 2), c, reason: 'turns at the end of the way up');
    expect(andBack.at(andBack.length), a, reason: 'back at the start');
    // Some dots on the way up, some on the way down
    final dots = andBack.dots(0, 500);
    expect(dots.length, 9);
    expect(dots[3].latitude, lessThan(dots[4].latitude));
    expect(dots[5].latitude, lessThan(dots[4].latitude));
  });

  test('distance to a route: to its segments, not only to its points', () {
    const route = [
      [LatLng(44.0, 10.0), LatLng(44.0, 10.1)], // ~8 km going east
      [LatLng(45.0, 10.0)], // a lone point far away
    ];
    // Beside the middle of the long segment, ~4 km from either end
    expect(metresToRoute(const LatLng(44.001, 10.05), route), closeTo(111, 1));
    // Past its end: the distance to the end
    expect(metresToRoute(const LatLng(44.0, 10.11), route), closeTo(800, 5));
    expect(metresToRoute(const LatLng(44.0, 10.0), const []), isNull);
  });
}

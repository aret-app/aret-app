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
}

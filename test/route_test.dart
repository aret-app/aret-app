import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/features/route/format.dart';
import 'package:aret/features/route/grades.dart';
import 'package:aret/features/route/route_card.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:aret/features/route/steepness.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_api.dart';

void main() {
  final tour = TourDetailAnswer.fromJson(fixture('tour_detail_answer')).tour;
  final route = RouteView.fromTour(tour);

  test('writes numbers the same way everywhere', () {
    expect(hoursMinutes(45), '45 min');
    expect(hoursMinutes(330), '5 h 30');
    expect(hoursMinutes(605), '10 h 05');
    expect(km(7974), '8.0 km');
    expect(metresText(840.6), '841 m');
    expect(
      gpxFileName('Pania della Croce from Col di Favilla'),
      'aret-pania-della-croce-from-col-di-favilla.gpx',
    );
    expect(gpxFileName('Foce → Città, è più'), 'aret-foce-citta-e-piu.gpx');
  });

  test('the stats line is data only', () {
    expect(
      RouteCard.stats(route),
      // The backend says `unknown` when any stretch is ungraded: never assume a stretch is easy
      '⏱ 5 h 30 · 8.0 km · ↗ 841 m · ↘ 841 m · highest 1853 m · lowest 1139 m · unknown · out & back',
    );
  });

  test('totals the distance per grade, easiest first', () {
    final totals = gradeTotals(tour.difficulties);
    final grades = [for (final (grade, _) in totals) grade];
    expect(grades.first, 'E');
    expect(grades, containsAllInOrder(['E', 'EE']));
    final walked = totals.fold<double>(0, (sum, t) => sum + t.$2);
    expect(walked, closeTo(tour.lengthM.toDouble(), 1));

    final eea = gradeTotals([
      GradedStretch(fromM: 0, toM: 100, difficulty: 'EEA-F'),
      GradedStretch(fromM: 100, toM: 300, difficulty: 'T2'),
      GradedStretch(fromM: 300, toM: 350, difficulty: 'EEA'),
    ]);
    expect(eea, [('EEA', 150.0), ('T2', 200.0)]);
  });

  test('colours by the gradient over ~250 m', () {
    expect(steepnessOf(0).label, '< 5%');
    expect(steepnessOf(4.99).label, '< 5%');
    expect(steepnessOf(5).label, '5–10%');
    expect(steepnessOf(40).label, '≥ 35%');

    // A steady 20% climb reads as one class, also at the ends
    final ramp = [for (var i = 0; i <= 10; i++) (distance: i * 50.0, ele: i * 10.0)];
    for (var i = 0; i < 10; i++) {
      expect(gradientAt(ramp, i), closeTo(20, 1e-9));
    }
    final totals = steepnessTotals(route.samples);
    expect(totals.fold<double>(0, (sum, t) => sum + t.$2), closeTo(route.samples.last.distance, 1));
  });

  test('finds the spot at a distance along the route', () {
    expect(route.positionAt(0), route.positions.first);
    expect(route.positionAt(1e9), route.positions.last);
    expect(route.lines, isNotEmpty);
    expect(route.placesPassed.map((p) => p.name), contains('Rifugio Enrico Rossi'));
  });
}

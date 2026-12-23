import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/features/route/backend_labels.dart';
import 'package:aret/features/route/elevation_chart.dart';
import 'package:aret/features/route/route_card.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';

void main() {
  testWidgets('the card shows the route\'s data and marks spots on the map', (tester) async {
    final route = RouteView.fromTour(TourDetailAnswer.fromJson(fixture('tour_detail_answer')).tour);
    final marked = <LatLng?>[];
    var gpx = 0;
    tester.view.physicalSize = const Size(900, 2400);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: RouteCard(
              route: route,
              credit: '© OpenStreetMap contributors (ODbL-1.0)',
              onMark: marked.add,
              onGpx: () => gpx++,
              weather: const Text('Rain along the way'),
            ),
          ),
        ),
      ),
    );

    expect(find.text(route.title), findsOneWidget);
    for (final value in ['5 h 30', '8.0 km', '+841 m', 'Distance', 'Ascent', 'Est. time']) {
      expect(find.text(value), findsWidgets);
    }
    expect(find.byType(ElevationChart), findsOneWidget);
    // Folded, the card still shows the hardest grade and the data's credit
    expect(route.difficulty, isNotNull);
    expect(find.textContaining(routeGradeLabel(route.difficulty, italian: false)), findsOneWidget);
    expect(find.text('© OpenStreetMap contributors (ODbL-1.0)'), findsOneWidget);
    await tester.tap(find.text('Route details'));
    await tester.pumpAndSettle();
    expect(find.text('Difficulty along the way'), findsOneWidget);
    expect(find.byType(ElevationChart), findsOneWidget);
    final weatherTop = tester.getTopLeft(find.text('Rain along the way')).dy;
    expect(weatherTop, greaterThan(tester.getBottomLeft(find.text('Est. time')).dy));
    expect(weatherTop, greaterThan(tester.getTopLeft(find.byType(ElevationChart)).dy));
    expect(find.text('Climbs and descents'), findsOneWidget);
    expect(find.text('Rifugio Enrico Rossi'), findsOneWidget);
    expect(find.text('© OpenStreetMap contributors (ODbL-1.0)'), findsOneWidget);

    await tester.tap(find.text('Rifugio Enrico Rossi'));
    expect(marked.last, isNotNull);

    // Touching the chart marks the spot, letting go retains it
    final chart = tester.getRect(find.byType(ElevationChart));
    final gesture = await tester.startGesture(chart.center);
    await gesture.moveBy(const Offset(40, 0));
    expect(marked.last, isNotNull);
    await gesture.up();
    expect(marked.last, isNotNull);

    await tester.ensureVisible(find.text('Download GPX'));
    await tester.tap(find.text('Download GPX'));
    expect(gpx, 1);
  });

  testWidgets('a nearby summit is distinct from the sampled maximum', (tester) async {
    final tour = TourDetailAnswer.fromJson(fixture('tour_detail_answer')).tour;
    final route = RouteView.fromTour(tour);
    final peak = route.placesPassed.singleWhere((p) => p.kind == 'peak');
    final highest = route.highest!;
    final marks = <LatLng?>[];
    expect(highest.ele, lessThan(peak.ele!));
    expect(route.samples.map((p) => p.ele).reduce((a, b) => a > b ? a : b).round(), highest.ele);
    expect(
      route.positionAt(highest.distanceM.toDouble()),
      LatLng(highest.position.last.toDouble(), highest.position.first.toDouble()),
    );
    expect(route.samples.last.distance, closeTo(route.lengthM, 2));
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: RouteCard(route: route, credit: 'OSM', onMark: marks.add),
          ),
        ),
      ),
    );
    await tester.ensureVisible(find.text('Route details'));
    await tester.tap(find.text('Route details'));
    await tester.pumpAndSettle();
    expect(find.text('Track elevations'), findsOneWidget);
    expect(find.text('${highest.ele.round()} m'), findsOneWidget);
    final more = find.text('See all').last;
    await tester.ensureVisible(more);
    await tester.tap(more);
    await tester.pumpAndSettle();
    final target = find.textContaining('${peak.ele!.round()} m · catalogue');
    await tester.ensureVisible(target);
    await tester.tap(target);
    expect(marks.single, LatLng(peak.position.last.toDouble(), peak.position.first.toDouble()));
    expect(marks.single, isNot(route.positionAt(peak.distanceM.toDouble())));
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('readout stays in bounds and slopes reflow at text x$scale', (tester) async {
      tester.view.physicalSize = const Size(320, 568);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final route = RouteView.fromTour(
        TourDetailAnswer.fromJson(fixture('tour_detail_answer')).tour,
      );
      await tester.pumpWidget(
        MaterialApp(
          locale: const Locale('it'),
          supportedLocales: const [Locale('it')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: RouteCard(route: route, credit: 'OSM'),
            ),
          ),
        ),
      );
      await tester.ensureVisible(find.text('Dettagli del percorso'));
      await tester.tap(find.text('Dettagli del percorso'));
      await tester.pumpAndSettle();
      final chart = find.byType(ElevationChart);
      await tester.ensureVisible(chart);
      await tester.pumpAndSettle();
      for (final dx in [1.0, 287.0]) {
        final bounds = tester.getRect(chart);
        await tester.tapAt(Offset(bounds.left + dx, bounds.center.dy));
        await tester.pumpAndSettle();
        final tip = tester.getRect(find.byKey(const ValueKey('elevation-readout')));
        expect(tip.left, greaterThanOrEqualTo(bounds.left));
        expect(tip.right, lessThanOrEqualTo(bounds.right));
      }
      final slope = find.textContaining('↗ salita').first;
      await tester.ensureVisible(slope);
      await tester.tap(slope);
      await tester.pumpAndSettle();
      for (final label in ['Lunghezza', 'Dislivello', 'Media', 'Massima']) {
        for (final rect in tester.renderObjectList<RenderBox>(find.text(label))) {
          expect(rect.localToGlobal(Offset.zero).dx + rect.size.width, lessThanOrEqualTo(304));
        }
        expect(find.text(label), findsWidgets);
      }
    });
  }

  testWidgets('a track that never moved draws no chart and doesn\'t throw', (tester) async {
    const still = [(distance: 0.0, ele: 900.0), (distance: 0.0, ele: 900.0)];
    await tester.pumpWidget(
      const MaterialApp(
        home: Scaffold(body: ElevationChart(samples: still)),
      ),
    );
    await tester.tapAt(tester.getCenter(find.byType(ElevationChart)));
    expect(tester.takeException(), isNull);
  });
}

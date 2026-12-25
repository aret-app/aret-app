import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/map_with_panel.dart';
import 'package:aret/app/theme.dart';
import 'package:aret/features/map/map_sources.dart';
import 'package:aret/features/map/route_layers.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/recording/recording_widgets.dart';
import 'package:aret/features/route/elevation_chart.dart';
import 'package:aret/features/route/route_card.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';

void main() {
  for (final dark in [true, false]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('one chart, continuous drag after expansion, dark $dark text $scale', (t) async {
        final size = scale == 1 ? const Size(402, 874) : const Size(320, 568);
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(t.view.reset);
        addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
        final route = RouteView.fromTour(
          TourDetailAnswer.fromJson(fixture('tour_detail_answer')).tour,
        );
        final marks = <LatLng?>[];
        const map = ValueKey('map');
        await t.pumpWidget(
          MaterialApp(
            theme: dark ? darkTheme() : lightTheme(),
            home: Scaffold(
              body: MapWithPanel(
                profile: true,
                action: const SizedBox(height: 54),
                map: const SizedBox.expand(key: map),
                panel: RouteCard(route: route, credit: 'OSM', onMark: marks.add),
              ),
            ),
          ),
        );
        final chart = find.byType(ElevationChart);
        expect(chart, findsOneWidget);
        final sheet = t
            .widget<DraggableScrollableSheet>(find.byType(DraggableScrollableSheet))
            .controller!;
        // The profile opens fully raised, at half the window
        expect(sheet.size, closeTo(.50, .001));
        final opened = t.getRect(chart);
        final action = t.getTopLeft(find.byKey(const ValueKey('route-action'))).dy;
        // At normal text the chart starts inside the opened sheet; scrolling the sheet shows it whole
        if (scale == 1) {
          expect(opened.top, inInclusiveRange(action - sheet.pixels, action - 40));
        }
        // Raised as far as it goes: half the map still shows above it
        sheet.jumpTo(1);
        await t.pumpAndSettle();
        expect(sheet.size, closeTo(.50, .001));
        await t.ensureVisible(chart);
        await t.pumpAndSettle();
        final rect = t.getRect(chart);
        final g = await t.startGesture(rect.center);
        await g.moveBy(const Offset(30, 0));
        await t.pumpAndSettle();
        expect(sheet.size, closeTo(.50, .001));
        final padding = MediaQuery.paddingOf(t.element(find.byKey(map)));
        expect(padding.bottom, closeTo(sheet.pixels, 1));
        final viewport = t.getSize(find.byKey(map));
        expect(viewport.height, t.getTopLeft(find.byKey(const ValueKey('route-action'))).dy);
        final visible = markerViewport(viewport, padding);
        expect(visible.height, greaterThan(30));
        for (final point in [Offset.zero, visible.center, Offset(size.width, size.height)]) {
          final after = point - markerPan(visible, point);
          expect(visible.inflate(.01).contains(after), isTrue);
          expect(after.dy + 10, lessThan(viewport.height - sheet.pixels));
        }
        expect(visible.bottom, lessThan(viewport.height - sheet.pixels - 10));
        expect(t.getRect(chart).bottom, lessThanOrEqualTo(viewport.height + 1));
        await g.moveTo(rect.centerLeft);
        await t.pump();
        expect(marks.last, route.positions.first);
        await g.moveTo(rect.center);
        await t.pump();
        expect(marks.last, isNot(route.positions.first));
        await g.moveTo(rect.centerRight);
        await g.up();
        await t.pump();
        expect(marks.last, route.positions.last);
        expect(
          t.widget<Text>(find.byKey(const ValueKey('elevation-readout'))).data,
          contains('8.0 km'),
        );
        expect(chart, findsOneWidget);
      });
    }
  }
  testWidgets('source rows and GPS values at 200%', (t) async {
    t.view.physicalSize = const Size(320, 568);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(t.view.reset);
    addTearDown(t.platformDispatcher.clearTextScaleFactorTestValue);
    Future<void> show(List<RecordedFix> fixes) => t.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: Column(
                children: [
                  const MapSources(),
                  RecordingMetrics(fixes: fixes),
                ],
              ),
            ),
          ),
        ),
      ),
    );
    await show([]);
    expect(find.text('— m'), findsNWidgets(2));
    expect(find.text('— km'), findsOneWidget);
    expect(find.text('00:00:00'), findsOneWidget);
    await t.tap(find.textContaining('OpenMapTiles'));
    await t.pumpAndSettle();
    expect(find.text('OpenStreetMap'), findsOneWidget);
    expect(find.text('TINITALY / INGV'), findsOneWidget);
    expect(find.textContaining('MapLibre'), findsOneWidget);
    await t.tap(find.byType(CloseButton));
    await t.pumpAndSettle();
    await show([
      RecordedFix(
        const LatLng(44, 10),
        DateTime.now().subtract(const Duration(minutes: 1)),
        elevation: 200,
      ),
      RecordedFix(const LatLng(44.001, 10), DateTime.now(), elevation: 212),
    ]);
    expect(find.text('+12 m'), findsOneWidget);
    expect(find.text('212 m'), findsOneWidget);
    await t.pumpWidget(const SizedBox());
  });
}

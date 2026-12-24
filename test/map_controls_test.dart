// The map's top-right buttons on Mappa and Pianifica (product owner, 2026-12-24): no X back to the
// start, a column that becomes a row when a raised panel would cover it, and a button that frames
// the path.

import 'dart:math' show Point;

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/app.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/glass.dart';
import 'package:aret/features/map/aret_map.dart';
import 'package:aret/features/map/explore.dart';
import 'package:aret/features/map/layer_toggles.dart';
import 'package:aret/features/map/place_search_field.dart';
import 'package:aret/features/map/route_layers.dart';
import 'package:aret/features/plan/planner.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show pumpApp;
import 'minimal_map_test.dart' show MapSurface;
import 'support/fake_api.dart';
import 'support/fake_kratos.dart';

const _layers = ['Rilievo', 'Percorsi', 'Radar meteo'];
const _fit = 'Centra sul percorso';

/// Records the camera moves [RouteLayers] asks for, animated or not, as JSON.
class RecordingCamera implements MapLibreMapController {
  final moves = <List<Object?>>[];

  /// Where the camera is: north up and flat when null.
  @override
  CameraPosition? cameraPosition;

  /// Where every spot is on the screen.
  Point<double> screen = const Point(200, 300);

  @override
  final onFeatureTapped = <OnFeatureInteractionCallback>[];

  @override
  Future<bool?> animateCamera(CameraUpdate cameraUpdate, {Duration? duration}) async {
    moves.add(cameraUpdate.toJson() as List<Object?>);
    return true;
  }

  @override
  Future<bool?> moveCamera(CameraUpdate cameraUpdate) => animateCamera(cameraUpdate);

  @override
  Future<Point<num>> toScreenLocation(LatLng latLng) async => screen;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

/// Hands the map on screen its layers, drawing on [camera] and seeing the map as laid out.
Future<void> mapReady(WidgetTester tester, RecordingCamera camera) async {
  final map = find.byType(AretMap);
  // As AretMap reads it, outside the tester's guarded calls
  final element = tester.element(map);
  tester
      .widget<AretMap>(map)
      .onReady(
        RouteLayers(
          camera,
          frame: () => (size: element.size!, padding: MediaQuery.paddingOf(element)),
        ),
      );
  // The screens draw after the frame and a short wait for the map's new size
  await tester.pump();
  await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
  await tester.pump();
}

/// The bounds and the padding (left, top, right, bottom) of a fit.
({double south, double west, double north, double east, List<double> padding}) fitOf(
  List<Object?> move,
) {
  expect(move.first, 'newLatLngBounds');
  final [sw, ne] = move[1]! as List<Object?>;
  final [south, west] = (sw! as List<Object?>).cast<double>();
  final [north, east] = (ne! as List<Object?>).cast<double>();
  return (
    south: south,
    west: west,
    north: north,
    east: east,
    padding: move.sublist(2).cast<num>().map((p) => p.toDouble()).toList(),
  );
}

void main() {
  for (final screen in [const Size(390, 844), const Size(320, 568)]) {
    for (final scale in [1.0, 2.0]) {
      testWidgets('no X; the buttons make way for the panel at $screen, text x$scale', (
        tester,
      ) async {
        final original = MapLibrePlatform.createInstance;
        MapLibrePlatform.createInstance = MapSurface.new;
        addTearDown(() => MapLibrePlatform.createInstance = original);
        tester.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
        final kratos = FakeKratos();
        kratos.api.routes.addAll({
          '/api/places/v1/tours': (_) => (status: 200, body: fixture('tours_answer')),
          '/api/places/v1/tours/detail': (_) => (status: 200, body: fixture('tour_detail_answer')),
          '/api/places/v1/plan': (_) => (status: 200, body: fixture('plan_answer')),
          '/api/weather/v1/route': (_) => (status: 200, body: fixture('route_rain_answer')),
        });
        await pumpApp(
          tester,
          location: '/map',
          flavor: Flavor.prod,
          kratos: kratos,
          canRecord: true,
          saved: {'ui.language': 'it'},
        );
        tester.view.physicalSize = screen;
        tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
        Future<void> settle() async {
          for (var i = 0; i < 4; i++) {
            await tester.pump();
            await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 60)));
          }
          // Movement along the route keeps a ticker alive
          await tester.pump(const Duration(milliseconds: 500));
        }

        final sheetFinder = find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.byType(Material),
        );
        DraggableScrollableController sheet() => tester
            .widget<DraggableScrollableSheet>(find.byType(DraggableScrollableSheet))
            .controller!;

        /// The buttons, clear of the status bar, [top] (on Mappa) and the panel, and [reachable]
        /// there; whether they form a row.
        bool row(String reason, {Finder? top, bool reachable = true}) {
          final buttons = [
            for (final b in [..._layers, _fit]) tester.getRect(find.byTooltip(b)),
          ];
          final above = top == null ? Rect.zero : tester.getRect(top);
          final panel = tester.getRect(sheetFinder.first);
          for (final (i, b) in buttons.indexed) {
            final why = '$reason, button $i';
            expect(b.size, const Size.square(44), reason: why);
            expect(b.top, greaterThan(47), reason: why);
            expect(b.right, lessThanOrEqualTo(screen.width - 10), reason: why);
            expect(b.overlaps(above), isFalse, reason: why);
            // Out of reach, they are clipped by the overlay, which ends above the credits
            if (reachable) expect(b.bottom, lessThanOrEqualTo(panel.top - 56), reason: why);
            if (i > 0) expect(b.overlaps(buttons[i - 1]), isFalse, reason: why);
          }
          for (final b in [..._layers, _fit]) {
            if (!reachable) break;
            expect(find.byTooltip(b).hitTestable(), findsOneWidget, reason: '$reason, $b');
          }
          if (buttons.every((b) => (b.top - buttons.first.top).abs() < 1)) return true;
          expect(
            buttons.every((b) => (b.right - buttons.first.right).abs() < 1),
            isTrue,
            reason: '$reason: a column or a row',
          );
          return false;
        }

        /// In a column, the first button starts at [top]: the corner's margin, or under the search.
        void startsAt(String reason, double top) {
          // The round glass, whose 1 px border is outside the 44 pt button
          Rect glass(String b) =>
              tester.getRect(find.ancestor(of: find.byTooltip(b), matching: find.byType(Glass)));
          final first = glass(_layers[0]);
          final second = glass(_layers[1]);
          if ((first.right - second.right).abs() > 1) return; // a row
          expect(first.top, closeTo(top, .5), reason: reason);
          expect(first.right, closeTo(screen.width - 11, .5), reason: reason);
        }

        const corner = 47 + 10.0;
        double underSearch() => tester.getRect(find.byType(PlaceSearchField)).bottom + 10;

        final scope = ProviderScope.containerOf(tester.element(find.byType(AretApp)));
        final explore = scope.read(exploreProvider.notifier);
        // The bare map and a place: nothing to frame
        await settle();
        await mapReady(tester, RecordingCamera());
        expect(find.byTooltip(_fit), findsNothing);
        startsAt('bare map', underSearch());
        final tours = fixture('tours_answer');
        explore.select(
          PlaceHit.fromJson({
            ...tours['place']! as Map<String, Object?>,
            'type': 'peak',
            'score': 1,
          }),
        );
        await settle();
        expect(find.byTooltip(_fit), findsNothing);
        startsAt('place', underSearch());
        // The place panel at its own height: the column stays clear of it
        final place = tester.getRect(find.byKey(const ValueKey('place-sheet')));
        for (final b in _layers) {
          expect(tester.getRect(find.byTooltip(b)).bottom, lessThanOrEqualTo(place.top), reason: b);
        }

        await tester.runAsync(explore.loadTours);
        await settle();
        expect(find.byTooltip(_fit), findsOneWidget, reason: 'the tours to a place');
        startsAt('tours', underSearch());
        final first = scope.read(exploreProvider).tours!.value!.tours.first;
        await tester.runAsync(() => explore.openTour(first));
        await settle();
        // The way back is Escursione; no X back to the start. A small phone shows a tour's map only
        // between the status bar and the credits: there the overlay scrolls (see the report on #76)
        final roomy = screen.height > 800;
        final escursione = find.text('Escursione');
        expect(roomy ? escursione.hitTestable() : escursione, findsOneWidget);
        expect(find.byTooltip('Chiudi'), findsNothing);
        expect(find.byIcon(Icons.close), findsNothing);
        final back = find.ancestor(of: find.text('Escursione'), matching: find.byType(TextButton));
        sheet().jumpTo(1);
        await settle();
        expect(sheet().size, lessThanOrEqualTo(.60 + 1e-9));
        expect(row('Mappa raised', top: back, reachable: roomy), isTrue);
        // Beside Escursione, where the X was, when both fit on the line
        final line = tester.getRect(back);
        final fit = tester.getRect(find.byTooltip(_fit));
        if (fit.top < line.bottom) expect(fit.right, closeTo(screen.width - 11, 1));
        sheet().jumpTo(0);
        await settle();
        final folded = row('Mappa folded', top: back, reachable: roomy || scale == 1);
        if (roomy) expect(folded, isFalse, reason: 'back to a column');
        // The corner right of Escursione is free: level with it
        startsAt('tour', corner);
        if (!folded) {
          expect(tester.getRect(find.byTooltip(_layers[0])).top, tester.getRect(back).top);
        }
        // Escursione leads back to the list, whose panel has its own back and close
        await tester.tap(find.text('Escursione'));
        await settle();
        expect(find.byTooltip('Indietro'), findsOneWidget);
        expect(find.byTooltip('Chiudi'), findsOneWidget);

        await tester.tap(find.text('Pianifica'));
        await settle();
        await mapReady(tester, RecordingCamera());
        expect(find.byTooltip('Chiudi'), findsNothing);
        expect(find.byTooltip(_fit), findsNothing, reason: 'nothing planned yet');
        startsAt('Pianifica, empty', corner);
        final planner = scope.read(plannerProvider.notifier);
        await tester.runAsync(() => planner.add(PlanPoint.picked(const LatLng(43.4765, 10.3619))));
        await tester.runAsync(() => planner.add(PlanPoint.picked(const LatLng(43.4724, 10.3609))));
        await settle();
        expect(find.byTooltip(_fit), findsOneWidget, reason: 'a planned route');
        sheet().jumpTo(1);
        await settle();
        expect(sheet().size, lessThanOrEqualTo(.60 + 1e-9));
        expect(row('Pianifica raised', reachable: roomy || scale == 1), isTrue);
        sheet().jumpTo(0);
        await settle();
        final plannedFolded = row('Pianifica folded', reachable: roomy || scale == 1);
        if (roomy) expect(plannedFolded, isFalse, reason: 'back to a column');
        startsAt('Pianifica, planned', corner);
        await tester.pumpWidget(const SizedBox());
        await tester.pump(const Duration(milliseconds: 200));
      });
    }
  }

  testWidgets('the fourth button asks for the fit', (tester) async {
    var fits = 0;
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          home: Scaffold(body: LayerToggles(onFit: () => fits++)),
        ),
      ),
    );
    expect(
      tester.getSemantics(find.byTooltip('Fit the route')),
      isSemantics(isButton: true, tooltip: 'Fit the route', hasTapAction: true),
    );
    expect(find.byIcon(Icons.crop_free), findsOneWidget);
    expect(tester.getSize(find.byTooltip('Fit the route')), const Size.square(44));
    await tester.tap(find.byTooltip('Fit the route'));
    expect(fits, 1);
  });

  test('the fit keeps clear what the panel covers', () async {
    final camera = RecordingCamera();
    // AretMap passes the map's bottom padding (the panel) plus 60
    final layers = RouteLayers(camera)..bottomInset = 480 + 60;
    await layers.fit(const [LatLng(44, 10.3), LatLng(44.1, 10.4)]);
    expect(fitOf(camera.moves.single).padding.last, 540);
  });

  const path = [LatLng(44, 10.3), LatLng(44.1, 10.4)];

  /// The fit's padding for a map of [size] whose panel covers [covered] under a [top] safe area.
  Future<List<double>> fitPadding(Size size, double top, double covered) async {
    final camera = RecordingCamera();
    final padding = EdgeInsets.only(top: top, bottom: covered);
    await RouteLayers(camera, frame: () => (size: size, padding: padding)).fit(path);
    expect(camera.moves, hasLength(1), reason: 'a fit at $size under $covered');
    return fitOf(camera.moves.single).padding;
  }

  test('over the elevation profile the fit still leaves the route room', () async {
    // The maps a tour's profile (the sheet at 56 %) leaves on an iPhone 15, normal text, and on
    // an iPhone SE with text x2 (measured in the app): 67 px and nothing before
    for (final (size, top, covered) in [
      (const Size(390, 682), 47.0, 381.9),
      (const Size(375, 389), 20.0, 217.8),
    ]) {
      final [_, above, _, under] = await fitPadding(size, top, covered);
      expect(size.height - above - under, closeTo(RouteLayers.fitRoom, .01), reason: '$size');
      // Never under the status bar or the panel
      expect(above, greaterThanOrEqualTo(top + 10));
      expect(under, greaterThanOrEqualTo(covered + 8));
    }
    // A folded sheet leaves room: the controls' and credits' margins as before
    expect(await fitPadding(const Size(390, 682), 47, 95.5), [40, 47 + 88, 80, 95.5 + 60]);
  });

  testWidgets("the fit wins over the map following the chart's cursor", (tester) async {
    final camera = RecordingCamera()..screen = const Point(200, 640);
    final layers = RouteLayers(
      camera,
      frame: () =>
          (size: const Size(390, 682), padding: const EdgeInsets.only(top: 47, bottom: 381.9)),
    );
    await layers.install();
    // The cursor moves, then the button is tapped before the map follows it
    final marking = layers.mark(const LatLng(44.05, 10.35), follow: true);
    await layers.fit(path);
    await tester.pump();
    await marking;
    await tester.pump();
    // The sheet grows: it would bring the cursor's spot back into view
    layers.bottomInset = 500;
    await tester.pump();
    await tester.pump();
    expect(camera.moves.map((m) => m.first), ['newLatLngBounds']);
    // Moving the cursor again follows it again, at the end of a frame
    final again = layers.mark(const LatLng(44.05, 10.35), follow: true);
    await tester.pump();
    await tester.pump();
    await again;
    expect(camera.moves.last.first, 'scrollBy');
  });

  test('the fit turns a rotated or tilted map north up and flat first', () async {
    final camera = RecordingCamera()
      ..cameraPosition = const CameraPosition(
        target: LatLng(44.05, 10.35),
        zoom: 12,
        bearing: 40,
        tilt: 30,
      );
    await RouteLayers(camera).fit(path);
    expect(camera.moves, hasLength(2));
    final [kind, position] = camera.moves.first;
    expect(kind, 'newCameraPosition');
    expect(position, containsPair('bearing', 0.0));
    expect(position, containsPair('tilt', 0.0));
    expect(position, containsPair('zoom', 12.0));
    expect(camera.moves.last.first, 'newLatLngBounds');
  });

  test('two points at one spot get some ground around them', () async {
    final camera = RecordingCamera();
    const spot = LatLng(44.05, 10.35);
    await RouteLayers(camera).fit(const [spot, spot]);
    final box = fitOf(camera.moves.single);
    // About 400 m across, around the spot
    expect(box.north - box.south, closeTo(.0036, 1e-9));
    expect((box.north + box.south) / 2, closeTo(spot.latitude, 1e-9));
    expect(box.east - box.west, greaterThan(.0036));
  });

  testWidgets('the fit button waits for the map, then frames the path from a row or a column', (
    tester,
  ) async {
    final original = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = original);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final kratos = FakeKratos();
    kratos.api.routes.addAll({
      '/api/places/v1/tours': (_) => (status: 200, body: fixture('tours_answer')),
      '/api/places/v1/tours/detail': (_) => (status: 200, body: fixture('tour_detail_answer')),
      '/api/places/v1/plan': (_) => (status: 200, body: fixture('plan_answer')),
      '/api/weather/v1/route': (_) => (status: 200, body: fixture('route_rain_answer')),
    });
    await pumpApp(
      tester,
      location: '/map',
      flavor: Flavor.prod,
      kratos: kratos,
      canRecord: true,
      saved: {'ui.language': 'it'},
    );
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pumpAndSettle();
    }

    final scope = ProviderScope.containerOf(tester.element(find.byType(AretApp)));
    final explore = scope.read(exploreProvider.notifier);
    final tours = fixture('tours_answer');
    explore.select(
      PlaceHit.fromJson({...tours['place']! as Map<String, Object?>, 'type': 'peak', 'score': 1}),
    );
    await tester.runAsync(explore.loadTours);
    await tester.runAsync(
      () => explore.openTour(scope.read(exploreProvider).tours!.value!.tours.first),
    );
    await settle();
    expect(find.byTooltip(_fit), findsNothing, reason: 'the map is not ready yet');
    final camera = RecordingCamera();
    await mapReady(tester, camera);
    await settle();
    final tour = RouteView.fromTour(scope.read(exploreProvider).tour!.value!.tour);
    final points = tour.lines.expand((line) => line).toList();
    final map = find.byType(AretMap);
    final sheet = tester
        .widget<DraggableScrollableSheet>(find.byType(DraggableScrollableSheet))
        .controller!;

    /// Taps the button: one fit, around the whole tour, above the panel as it is now.
    Future<void> tapFit(String reason) async {
      camera.moves.clear();
      await tester.tap(find.byTooltip(_fit));
      await tester.pump();
      final fit = fitOf(camera.moves.single);
      for (final p in points) {
        expect(p.latitude, inInclusiveRange(fit.south, fit.north), reason: reason);
        expect(p.longitude, inInclusiveRange(fit.west, fit.east), reason: reason);
      }
      final covered = MediaQuery.paddingOf(tester.element(map)).bottom;
      expect(fit.padding.last, greaterThanOrEqualTo(covered + 8), reason: reason);
      expect(
        tester.getSize(map).height - fit.padding[1] - fit.padding.last,
        greaterThanOrEqualTo(RouteLayers.fitRoom - .01),
        reason: reason,
      );
    }

    // The elevation profile at 56 %, then the sheet raised (a row) and folded (a column)
    await tapFit('profile');
    sheet.jumpTo(1);
    await settle();
    await tapFit('raised');
    sheet.jumpTo(0);
    await settle();
    await tapFit('folded');

    await tester.tap(find.text('Pianifica'));
    await settle();
    final planner = scope.read(plannerProvider.notifier);
    await tester.runAsync(() => planner.add(PlanPoint.picked(const LatLng(43.4765, 10.3619))));
    await tester.runAsync(() => planner.add(PlanPoint.picked(const LatLng(43.4724, 10.3609))));
    await settle();
    expect(find.byTooltip(_fit), findsNothing, reason: "Pianifica's map is not ready yet");
    await mapReady(tester, camera);
    await settle();
    camera.moves.clear();
    await tester.tap(find.byTooltip(_fit));
    await tester.pump();
    expect(fitOf(camera.moves.single).padding, hasLength(4));
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 200));
  });
}

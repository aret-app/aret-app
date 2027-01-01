// The map's top-right buttons on Mappa and Pianifica (product owner, 2026-12-24): no X back to the
// start, a column that becomes a row when a raised panel would cover it, and a button that frames
// the path.

import 'dart:math' show Point, min;

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/app.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/glass.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/map/aret_map.dart';
import 'package:aret/features/map/explore.dart';
import 'package:aret/features/map/layer_toggles.dart';
import 'package:aret/features/map/map_layers.dart';
import 'package:aret/features/map/map_sources.dart';
import 'package:aret/features/map/place_search_field.dart';
import 'package:aret/features/map/prebuilt_route.dart';
import 'package:aret/features/map/route_layers.dart';
import 'package:aret/features/plan/planner.dart';
import 'package:aret/features/recording/position.dart';
import 'package:aret/features/recording/recording_widgets.dart';
import 'package:aret/features/route/elevation_chart.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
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
const _menu = 'Livelli e vista';

/// The least height a raised panel keeps in these tests, its handle included: a tour with Inizia
/// at 320 × 568 with text x2 (97 pt). The panel never rises less than it folds (72 pt).
const minimumPanel = 96.0;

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

/// Synthetic tile hits, using the same map callbacks as the native view.
class _TrailLayers extends RouteLayers {
  _TrailLayers() : super(RecordingCamera());
  int id = 1;
  @override
  Future<Never?> peakAt(Point<double> point) async => null;
  @override
  Future<PrebuiltRoute?> prebuiltRouteAt(Point<double> point) async => PrebuiltRoute.fromProperties(
    {'osm_id': id, 'name': 'Sentiero $id', 'length_m': 2000, 'complete': true},
  );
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
  for (final screen in [const Size(390, 844), const Size(360, 640), const Size(320, 568)]) {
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

        // Mappa with a tour, raised and folded, then Pianifica's route raised and folded: the panel
        // now stops under one button, so the row (or the menu) always shows whole
        final (column, row, collapsed) = (
          TogglesLayout.column,
          TogglesLayout.row,
          TogglesLayout.collapsed,
        );
        final expected = {
          (390, 1.0): [column, column, column, column],
          (390, 2.0): [row, column, row, column],
          (360, 1.0): [row, column, row, column],
          (360, 2.0): [collapsed, row, row, row],
          (320, 1.0): [collapsed, column, row, column],
          (320, 2.0): [collapsed, row, row, row],
        }[(screen.width.round(), scale)]!;

        final sheetFinder = find.descendant(
          of: find.byType(DraggableScrollableSheet),
          matching: find.byType(Material),
        );
        DraggableScrollableController sheet() => tester
            .widget<DraggableScrollableSheet>(find.byType(DraggableScrollableSheet))
            .controller!;

        /// The panel: the sheet, a place's panel at its own height, or none.
        Rect? panel() => switch (find.byKey(const ValueKey('place-sheet'))) {
          final place when place.evaluate().isNotEmpty => tester.getRect(place),
          _ when sheetFinder.evaluate().isNotEmpty => tester.getRect(sheetFinder.first),
          _ => null,
        };
        final credits = find.descendant(
          of: find.byType(MapSources),
          matching: find.byType(TextButton),
        );

        /// The top of the floating navigation bar, which the map runs under: nothing interactive
        /// goes there.
        double barTop() => tester.getRect(find.byKey(const ValueKey('navigation-footer'))).top;

        /// The map's buttons whole and tappable: under the status bar and [top] (Escursione or the
        /// search field), above the credits, apart; the credits tappable above the panel. Which
        /// layout they take.
        TogglesLayout check(String reason, {Finder? top}) {
          final collapsed = find.byTooltip(_menu).evaluate().isNotEmpty;
          final fit = find.byTooltip(_fit).evaluate().isNotEmpty;
          final names = collapsed ? [_menu] : [..._layers, if (fit) _fit];
          final buttons = [for (final b in names) tester.getRect(find.byTooltip(b))];
          final above = top == null ? Rect.zero : tester.getRect(top);
          final source = tester.getRect(credits);
          for (final (i, b) in buttons.indexed) {
            final why = '$reason, ${names[i]}';
            expect(b.size, const Size.square(44), reason: why);
            expect(b.top, greaterThan(47), reason: why);
            expect(b.right, lessThanOrEqualTo(screen.width - 10), reason: why);
            expect(b.overlaps(above), isFalse, reason: why);
            expect(b.bottom, lessThanOrEqualTo(source.top + .01), reason: why);
            expect(b.bottom, lessThanOrEqualTo(barTop()), reason: why);
            if (i > 0) expect(b.overlaps(buttons[i - 1]), isFalse, reason: why);
            expect(find.byTooltip(names[i]).hitTestable(), findsOneWidget, reason: why);
          }
          expect(source.height, greaterThanOrEqualTo(44), reason: '$reason, credits');
          expect(source.top, greaterThanOrEqualTo(47), reason: '$reason, credits');
          expect(source.bottom, lessThanOrEqualTo(barTop()), reason: '$reason, credits');
          if (panel() case final panel?) {
            expect(source.bottom, lessThanOrEqualTo(panel.top + .01), reason: '$reason, credits');
          }
          expect(credits.hitTestable(), findsOneWidget, reason: '$reason, credits');
          if (collapsed) {
            for (final b in [..._layers, _fit]) {
              expect(find.byTooltip(b), findsNothing, reason: '$reason: only the menu');
            }
            return TogglesLayout.collapsed;
          }
          if (buttons.every((b) => (b.top - buttons.first.top).abs() < 1)) return TogglesLayout.row;
          expect(
            buttons.every((b) => (b.right - buttons.first.right).abs() < 1),
            isTrue,
            reason: '$reason: a column or a row',
          );
          return TogglesLayout.column;
        }

        /// The full credits line where the map has room, its ⓘ chip where it has not.
        bool compactCredits() =>
            find.text('© OpenMapTiles · © OpenStreetMap contributors').evaluate().isEmpty;

        /// In a column or collapsed, the first button starts at [top]: the corner's margin, or
        /// under the search.
        void startsAt(String reason, double top) {
          // The shared glass starts at the first toggle in a column.
          Rect glass(String b) =>
              tester.getRect(find.ancestor(of: find.byTooltip(b), matching: find.byType(Glass)));
          final collapsed = find.byTooltip(_menu).evaluate().isNotEmpty;
          final first = glass(collapsed ? _menu : _layers[0]);
          if (!collapsed && first.width > first.height) return; // a row
          expect(first.top, closeTo(top, .5), reason: reason);
          expect(first.right, closeTo(screen.width - 11, .5), reason: reason);
        }

        /// The open menu: inside the screen's safe area, its items reachable by scrolling; a tap
        /// outside closes it.
        Future<void> menuFits(String reason) async {
          await tester.tap(find.byTooltip(_menu));
          await settle();
          final menu = tester.getRect(
            find.ancestor(of: find.text(_layers[0]), matching: find.byType(SingleChildScrollView)),
          );
          expect(menu.top, greaterThanOrEqualTo(47), reason: reason);
          expect(menu.bottom, lessThanOrEqualTo(barTop()), reason: reason);
          expect(menu.left, greaterThanOrEqualTo(0), reason: reason);
          expect(menu.right, lessThanOrEqualTo(screen.width), reason: reason);
          for (final item in [..._layers, if (find.text(_fit).evaluate().isNotEmpty) _fit]) {
            await tester.ensureVisible(find.text(item));
            await tester.pump();
            expect(find.text(item).hitTestable(), findsOneWidget, reason: '$reason, $item');
            expect(tester.getRect(find.text(item)).bottom, lessThanOrEqualTo(barTop()));
          }
          await tester.tapAt(const Offset(20, 300));
          await settle();
          expect(find.text(_layers[0]), findsNothing, reason: reason);
        }

        /// [check] with the sheet raised, then folded; the raised panel's height above the bar
        /// (or Inizia's strip), at most half of the map there.
        Future<double> raiseAndFold(String reason, {Finder? top}) async {
          sheet().jumpTo(1);
          await settle();
          final rect = tester.getRect(sheetFinder.first);
          final end = min(rect.bottom, barTop());
          expect(end - rect.top, lessThanOrEqualTo(end * .50 + 1e-6), reason: reason);
          final layout = check('$reason raised', top: top);
          final raised = end - rect.top;
          if (layout == TogglesLayout.collapsed) await menuFits('$reason raised');
          sheet().jumpTo(0);
          await settle();
          check('$reason folded', top: top);
          return raised;
        }

        /// Whether the buttons, or the menu's items, include the fit; Escape closes the menu.
        Future<bool> offersFit() async {
          if (find.byTooltip(_menu).evaluate().isEmpty) {
            return find.byTooltip(_fit).evaluate().isNotEmpty;
          }
          await tester.tap(find.byTooltip(_menu));
          await settle();
          final offered = find.text(_fit).evaluate().isNotEmpty;
          await tester.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle();
          expect(find.text(_layers[0]), findsNothing, reason: 'Escape closes the menu');
          return offered;
        }

        const corner = 47 + 10.0;
        double underSearch() => tester.getRect(find.byType(PlaceSearchField)).bottom + 10;
        final search = find.byType(PlaceSearchField);
        final small = screen.height < 800;

        final scope = ProviderScope.containerOf(tester.element(find.byType(AretApp)));
        final explore = scope.read(exploreProvider.notifier);
        // The bare map and a place: nothing to frame
        await settle();
        await mapReady(tester, RecordingCamera());
        expect(find.byTooltip(_fit), findsNothing);
        startsAt('bare map', underSearch());
        check('bare map', top: search);
        // The bare map runs under the floating bar; Registra belongs to the bar
        expect(tester.getRect(find.byType(AretMap)).bottom, screen.height);
        expect(find.byType(RecordButton), findsNothing);
        expect(tester.getRect(find.text('Registra')).top, greaterThanOrEqualTo(barTop()));
        expect(compactCredits(), isFalse, reason: 'the full line over the bare map');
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

        await tester.runAsync(explore.loadTours);
        await settle();
        expect(await offersFit(), isTrue, reason: 'the tours to a place');
        startsAt('tours', underSearch());
        final list = await raiseAndFold('tours', top: search);
        final first = scope.read(exploreProvider).tours!.value!.tours.first;
        await tester.runAsync(() => explore.openTour(first));
        await settle();
        // The way back is Escursione; no X back to the start
        expect(find.text('Escursione').hitTestable(), findsOneWidget);
        expect(find.byTooltip('Chiudi'), findsNothing);
        expect(find.byIcon(Icons.close), findsNothing);
        final back = find.ancestor(of: find.text('Escursione'), matching: find.byType(TextButton));
        sheet().jumpTo(1);
        await settle();
        final raised = check('Mappa raised', top: back);
        expect(raised, expected[0], reason: 'Mappa raised');
        // Beside Escursione, where the X was, when both fit on the line
        final line = tester.getRect(back);
        final last = tester.getRect(
          find.byTooltip(raised == TogglesLayout.collapsed ? _menu : _fit),
        );
        if (last.top < line.bottom) expect(last.right, closeTo(screen.width - 11, 1));
        final tour = await raiseAndFold('tour', top: back);
        // A small phone's tour with text x2: the ⓘ chip leaves the panel its room
        if (screen.width < 350 && scale > 1) expect(compactCredits(), isTrue, reason: 'the chip');
        expect(check('Mappa folded', top: back), expected[1], reason: 'Mappa folded');
        // The corner right of Escursione is free: level with it
        startsAt('tour', corner);
        if (expected[1] != TogglesLayout.row) {
          final first = expected[1] == TogglesLayout.collapsed ? _menu : _layers[0];
          expect(tester.getRect(find.byTooltip(first)).top, tester.getRect(back).top);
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
        expect(
          tester.getRect(find.byType(AretMap)).bottom,
          tester.getRect(find.byKey(const ValueKey('route-action'))).top,
        );
        final empty = await raiseAndFold('Pianifica empty');
        final planner = scope.read(plannerProvider.notifier);
        await tester.runAsync(() => planner.add(PlanPoint.picked(const LatLng(43.4765, 10.3619))));
        await settle();
        final point = await raiseAndFold('Pianifica one point');
        await tester.runAsync(() => planner.add(PlanPoint.picked(const LatLng(43.4724, 10.3609))));
        await settle();
        expect(await offersFit(), isTrue, reason: 'a planned route');
        final route = await raiseAndFold('Pianifica route');
        sheet().jumpTo(1);
        await settle();
        expect(check('Pianifica raised'), expected[2], reason: 'Pianifica raised');
        sheet().jumpTo(0);
        await settle();
        expect(check('Pianifica folded'), expected[3], reason: 'Pianifica folded');
        startsAt('Pianifica, planned', corner);
        // Inizia whole under the panel, never scrolled out of its area
        final action = find.byKey(const ValueKey('route-action'));
        final start = find.descendant(of: action, matching: find.byType(FilledButton));
        expect(tester.getRect(action).contains(tester.getRect(start).center), isTrue);
        expect(tester.getRect(start).bottom, lessThanOrEqualTo(tester.getRect(action).bottom));
        // The strip runs under the floating bar, Inizia above it
        expect(tester.getRect(action).bottom, screen.height);
        expect(tester.getRect(start).bottom, lessThanOrEqualTo(barTop()));
        expect(start.hitTestable(), findsOneWidget);
        // The room a raised panel always keeps for its content, and the phones' 50 %
        for (final height in [list, tour, empty, point, route]) {
          expect(height, greaterThanOrEqualTo(minimumPanel), reason: 'a raised panel');
        }
        if (!small) expect(compactCredits(), isFalse, reason: 'the full line on a large phone');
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

  for (final gesture in [false, true]) {
    testWidgets('initial map fix only once, cancelled by a gesture: $gesture', (tester) async {
      final original = MapLibrePlatform.createInstance;
      MapLibrePlatform.createInstance = MapSurface.new;
      addTearDown(() => MapLibrePlatform.createInstance = original);
      await pumpApp(tester, location: '/map', flavor: Flavor.prod);
      final camera = RecordingCamera();
      await mapReady(tester, camera);
      await tester.pump(const Duration(milliseconds: 150));
      final scope = ProviderScope.containerOf(tester.element(find.byType(AretApp)), listen: false);
      final position = scope.read(userPositionProvider.notifier);
      position.update(const LatLng(44, 10), observed: DateTime(2000));
      expect(camera.moves, isEmpty);
      if (gesture) {
        tester.widget<MapLibreMap>(find.byType(MapLibreMap)).onCameraMoveStarted!(
          CameraMoveReason.gesture,
        );
      }
      position.update(const LatLng(44, 10));
      await tester.pump();
      position.update(const LatLng(44.1, 10.1));
      await tester.pump(const Duration(milliseconds: 150));
      expect(
        camera.moves,
        gesture ? isEmpty : equals([CameraUpdate.newLatLngZoom(const LatLng(44, 10), 14).toJson()]),
      );
    });
  }

  for (final scenario in ['ready', 'late', 'pan', 'point']) {
    testWidgets('initial plan fix from the tab: $scenario', (tester) async {
      final original = MapLibrePlatform.createInstance;
      MapLibrePlatform.createInstance = MapSurface.new;
      addTearDown(() => MapLibrePlatform.createInstance = original);
      await pumpApp(tester, location: '/map', flavor: Flavor.prod, saved: {'ui.language': 'it'});
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      final scope = ProviderScope.containerOf(tester.element(find.byType(AretApp)), listen: false);
      final position = scope.read(userPositionProvider.notifier);
      const here = LatLng(44, 10);
      if (scenario == 'ready') position.update(here);
      await tester.tap(find.text('Pianifica'));
      await tester.pumpAndSettle();
      final camera = RecordingCamera();
      await mapReady(tester, camera);
      if (scenario != 'ready') expect(camera.moves, isEmpty);
      if (scenario == 'pan') {
        tester.widget<MapLibreMap>(find.byType(MapLibreMap)).onCameraMoveStarted!(
          CameraMoveReason.gesture,
        );
      }
      const start = LatLng(43, 11);
      if (scenario == 'point') {
        scope.read(plannerProvider.notifier).stage([PlanPoint.picked(start)]);
        await tester.pumpAndSettle();
      }
      position.update(here);
      await tester.pump();
      position.update(const LatLng(44.1, 10.1));
      await tester.pumpAndSettle();
      expect(camera.moves, [
        if (scenario == 'point')
          CameraUpdate.newLatLngZoom(start, 13).toJson()
        else if (scenario != 'pan')
          CameraUpdate.newLatLngZoom(here, 14).toJson(),
      ]);
    });
  }

  testWidgets('record from a trail tap, inspect, return and change on a small phone', (
    tester,
  ) async {
    final original = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = original);
    final kratos = FakeKratos();
    for (final id in [1, 2]) {
      kratos.api.routes['/api/places/v1/routes/$id'] = (_) => (
        status: 200,
        body: {
          'data': fixture('tours_answer')['data'],
          'route': {
            'osm_id': id,
            'name': 'Sentiero $id',
            'cai': false,
            'difficulty': 'E',
            'length_m': 2000,
            'complete': true,
            'start': [10, 44],
            'pieces': 1,
            'missing_ways': 0,
            'has_sub_routes': false,
            'osm_url': 'https://www.openstreetmap.org/relation/$id',
            'ascent_m': 120,
            'duration_min': 45,
            if (id == 1)
              'profiles': [
                [
                  [0, 300],
                  [1000, 420],
                  [2000, 380],
                ],
              ],
            'geometry': {
              'type': 'MultiLineString',
              'coordinates': [
                [
                  [10, 44],
                  [10.02, 44],
                ],
              ],
            },
          },
        },
      );
    }
    await pumpApp(
      tester,
      location: '/map',
      flavor: Flavor.prod,
      canRecord: true,
      kratos: kratos,
      saved: {'ui.language': 'it'},
    );
    tester.view.physicalSize = const Size(320, 568);
    await tester.pumpAndSettle();
    final layers = _TrailLayers();
    MapLibreMap map() => tester.widget<MapLibreMap>(find.byType(MapLibreMap));
    tester.widget<AretMap>(find.byType(AretMap)).onReady(layers);
    Future<void> settle() async {
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 120)));
      await tester.pumpAndSettle();
    }

    Future<void> tapTrail() async {
      map().onMapClick!(const Point(30.0, 80.0), const LatLng(44, 10));
      await settle();
    }

    await settle();
    await tester.tap(find.text('Registra'));
    await settle();
    await tester.ensureVisible(find.text('Segui un itinerario'));
    await tester.tap(find.text('Segui un itinerario'));
    await settle();
    expect(find.text('Tocca un sentiero sulla mappa'), findsOneWidget);
    final nativeMap = tester.element(find.byType(MapLibreMap));
    await tapTrail();
    expect(find.text('Sentiero 1'), findsOneWidget);
    expect(find.text('Registrazione libera'), findsNothing);
    expect(find.bySemanticsLabel('La mia posizione').hitTestable(), findsOneWidget);
    expect(find.text('Fonti').hitTestable(), findsOneWidget);
    expect(map().zoomGesturesEnabled, isTrue);
    expect(map().scrollGesturesEnabled, isTrue);
    final change = find.text('Cambia');
    final start = find.text('Avvia');
    expect(tester.getCenter(change).dy, closeTo(tester.getCenter(start).dy, 1));
    expect(tester.widget<StartRecordingButton>(find.byType(StartRecordingButton)).confirm, isTrue);
    expect(
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Avvia')).onPressed,
      isNull,
    );
    expect(find.text('La registrazione GPS non è disponibile.'), findsOneWidget);
    map().onCameraMoveStarted!(CameraMoveReason.gesture);
    for (final fromMap in [true, false]) {
      if (fromMap) {
        await tapTrail();
      } else {
        await tester.tap(find.byTooltip('Dettagli sentiero'));
        await settle();
      }
      expect(find.text('Lunghezza'), findsOneWidget);
      expect(find.text('Dislivello'), findsOneWidget);
      expect(find.text('Tempo stimato'), findsOneWidget);
      expect(tester.widget<ElevationChart>(find.byType(ElevationChart)).samples[1].ele, 420);
      expect(find.byType(StartRecordingButton), findsNothing);
      final back = find.text('Torna a Registra');
      await tester.ensureVisible(back);
      await tester.pumpAndSettle();
      await tester.tap(back);
      await settle();
      expect(tester.element(find.byType(MapLibreMap)), same(nativeMap));
      expect(find.text('Sentiero 1'), findsOneWidget);
    }
    await tester.tap(change);
    await settle();
    layers.id = 2;
    await tapTrail();
    expect(find.text('Sentiero 2'), findsOneWidget);
    expect(find.text('Sentiero 1'), findsNothing);
    await tapTrail();
    expect(find.byType(ElevationChart), findsNothing);
    expect(find.text('Torna a Registra'), findsOneWidget);
  });

  testWidgets('location waits for a fix and pans only on demand', (tester) async {
    final camera = RecordingCamera();
    final scope = ProviderContainer.test();
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          home: Scaffold(
            body: SizedBox(height: 56, child: LiveMapCredits(layers: () => RouteLayers(camera))),
          ),
        ),
      ),
    );
    final crosshair = find.bySemanticsLabel('My location');
    expect(tester.getSemantics(crosshair), isSemantics(isButton: true, label: 'My location'));
    expect(tester.getSize(crosshair).width, greaterThanOrEqualTo(44));
    await tester.longPress(crosshair);
    await tester.pump();
    expect(find.byTooltip('My location'), findsNothing);
    expect(find.text('My location'), findsNothing);
    await tester.tap(crosshair);
    await tester.pump();
    expect(find.textContaining('No GPS fix'), findsOneWidget);
    expect(camera.moves, isEmpty);
    final position = scope.read(userPositionProvider.notifier);
    position.update(const LatLng(44, 10), observed: DateTime(2000));
    await tester.tap(crosshair);
    await tester.pump();
    expect(camera.moves, isEmpty);
    position.update(const LatLng(44, 10));
    await tester.tap(crosshair);
    await tester.pump();
    position.update(const LatLng(44.1, 10.1));
    await tester.pump();
    expect(camera.moves.single, CameraUpdate.newLatLng(const LatLng(44, 10)).toJson());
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
    // The maps a tour's profile (the sheet at 50 %) leaves on an iPhone 15, normal text, and on
    // an iPhone SE with text x2
    for (final (size, top, covered) in [
      (const Size(390, 682), 47.0, 341.0),
      (const Size(375, 389), 20.0, 194.5),
    ]) {
      final [_, above, _, under] = await fitPadding(size, top, covered);
      expect(size.height - above - under, greaterThanOrEqualTo(RouteLayers.fitRoom - .01));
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
          (size: const Size(390, 682), padding: const EdgeInsets.only(top: 47, bottom: 341.0)),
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
      // Never under the floating navigation bar either
      final bar = tester.getRect(find.byKey(const ValueKey('navigation-footer'))).top;
      expect(fit.padding.last, greaterThan(tester.getRect(map).bottom - bar), reason: reason);
      expect(
        tester.getSize(map).height - fit.padding[1] - fit.padding.last,
        greaterThanOrEqualTo(RouteLayers.fitRoom - .01),
        reason: reason,
      );
    }

    // The elevation profile at 50 %, fully raised, then folded (a column)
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

  const platforms = TargetPlatformVariant({TargetPlatform.iOS, TargetPlatform.android});

  /// The collapsed buttons in the top right corner, in English, with [onFit] and [radar].
  Future<ProviderContainer> pumpMenu(
    WidgetTester tester, {
    VoidCallback? onFit,
    bool radar = true,
  }) async {
    // Turning the radar on loads its frames: unavailable here
    final api = FakeApi({
      '/api/weather/v1/radar': (_) => (status: 503, body: {'title': 'Unavailable', 'status': 503}),
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dioProvider.overrideWithValue(api.dio())],
        child: MaterialApp(
          home: Scaffold(
            body: SafeArea(
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(11),
                  child: LayerToggles(layout: TogglesLayout.collapsed, radar: radar, onFit: onFit),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    // Glass learns the transparency setting after its first frame
    await tester.pump();
    return ProviderScope.containerOf(tester.element(find.byType(LayerToggles)));
  }

  testWidgets('collapsed, one button: its label, size and a dot while a layer is on', (
    tester,
  ) async {
    final scope = await pumpMenu(tester, onFit: () {});
    final button = find.byTooltip('Layers and view');
    expect(tester.getSize(button), const Size.square(44));
    expect(find.byIcon(Icons.layers_outlined), findsOneWidget);
    for (final b in ['Relief', 'Routes', 'Weather radar', 'Fit the route']) {
      expect(find.byTooltip(b), findsNothing, reason: 'folded into the menu: $b');
    }
    // Relief and routes are on at first: the dot, and its count for screen readers
    bool dot() => tester.widget<Badge>(find.byType(Badge)).isLabelVisible;
    expect(dot(), isTrue);
    expect(
      tester.getSemantics(button),
      isSemantics(isButton: true, tooltip: 'Layers and view', value: '2 on'),
    );
    scope.read(mapLayersProvider.notifier)
      ..setRelief(false)
      ..setRoutes(false);
    await tester.pump();
    expect(dot(), isFalse, reason: 'no layer on');
    expect(tester.getSemantics(button), isNot(isSemantics(value: '2 on')));
    scope.read(mapLayersProvider.notifier).setRoutes(true);
    await tester.pump();
    expect(dot(), isTrue);
    expect(tester.getSemantics(button), isSemantics(value: '1 on'));
  }, variant: platforms);

  testWidgets('the menu: each item switches its layer or fits, then closes', (tester) async {
    var fits = 0;
    final scope = await pumpMenu(tester, onFit: () => fits++);
    MapLayers layers() => scope.read(mapLayersProvider);
    Future<void> choose(String item) async {
      await tester.tap(find.byTooltip('Layers and view'));
      await tester.pumpAndSettle();
      await tester.tap(find.text(item));
      await tester.pumpAndSettle();
      expect(find.text(item), findsNothing, reason: 'closed after $item');
    }

    await tester.tap(find.byTooltip('Layers and view'));
    await tester.pumpAndSettle();
    // Anchored under the button, inside the screen
    final menu = tester.getRect(
      find.ancestor(of: find.text('Relief'), matching: find.byType(SingleChildScrollView)),
    );
    expect(menu.top, greaterThanOrEqualTo(tester.getRect(find.byTooltip('Layers and view')).top));
    expect(menu.right, lessThanOrEqualTo(tester.view.physicalSize.width));
    // On: filled icon and selected; off: outlined
    expect(find.byIcon(Icons.terrain), findsOneWidget);
    expect(find.byIcon(Icons.route), findsOneWidget);
    expect(find.byIcon(Icons.radar_outlined), findsOneWidget);
    expect(find.byIcon(Icons.crop_free), findsOneWidget);
    expect(
      tester.getSemantics(find.text('Relief')),
      isSemantics(isButton: true, isSelected: true, label: 'Relief'),
    );
    expect(
      tester.getSemantics(find.text('Weather radar')),
      isSemantics(isButton: true, isSelected: false, label: 'Weather radar'),
    );
    expect(
      tester.getSemantics(find.text('Fit the route')),
      isSemantics(isButton: true, label: 'Fit the route'),
    );
    // The keyboard's focus moved into the menu
    expect(
      ModalRoute.of(FocusManager.instance.primaryFocus!.context!),
      ModalRoute.of(tester.element(find.text('Relief'))),
    );
    await tester.tapAt(const Offset(20, 500));
    await tester.pumpAndSettle();

    await choose('Relief');
    expect(layers().relief, isFalse);
    await tester.tap(find.byTooltip('Layers and view'));
    await tester.pumpAndSettle();
    expect(find.byIcon(Icons.terrain_outlined), findsOneWidget, reason: 'off: outlined');
    expect(
      tester.getSemantics(find.text('Relief')),
      isSemantics(isSelected: false, label: 'Relief'),
    );
    await tester.sendKeyEvent(LogicalKeyboardKey.escape);
    await tester.pumpAndSettle();
    expect(find.text('Relief'), findsNothing, reason: 'Escape closes it');
    await choose('Routes');
    expect(layers().routes, isFalse);
    await choose('Weather radar');
    expect(layers().radar, isTrue);
    await choose('Weather radar');
    expect(layers().radar, isFalse);
    await choose('Fit the route');
    expect(fits, 1);
    expect((layers().relief, layers().routes), (false, false), reason: 'the fit switches nothing');
  }, variant: platforms);

  testWidgets('the menu without a path or a radar lists only what the buttons would', (
    tester,
  ) async {
    await pumpMenu(tester, radar: false);
    await tester.tap(find.byTooltip('Layers and view'));
    await tester.pumpAndSettle();
    expect(find.text('Relief'), findsOneWidget);
    expect(find.text('Routes'), findsOneWidget);
    expect(find.text('Weather radar'), findsNothing);
    expect(find.text('Fit the route'), findsNothing);
  }, variant: platforms);

  testWidgets('on a small phone the system back and a tap outside close the menu, not the tour', (
    tester,
  ) async {
    final original = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = original);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    // iOS's Reduce Transparency, off
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('aret/reduceTransparency'),
      MockStreamHandler.inline(onListen: (_, events) => events.success(false)),
    );
    final kratos = FakeKratos();
    kratos.api.routes.addAll({
      '/api/places/v1/tours': (_) => (status: 200, body: fixture('tours_answer')),
      '/api/places/v1/tours/detail': (_) => (status: 200, body: fixture('tour_detail_answer')),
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
    // A small phone with text x2 (the buttons fold into the menu): Android's status bar and
    // gesture bar over edge-to-edge content
    tester.view.physicalSize = const Size(320, 568);
    tester.view.padding = const FakeViewPadding(top: 24, bottom: 16);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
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
    final camera = RecordingCamera();
    await mapReady(tester, camera);
    tester
        .widget<DraggableScrollableSheet>(find.byType(DraggableScrollableSheet))
        .controller!
        .jumpTo(1);
    await settle();
    final menu = find.byTooltip(_menu).hitTestable();
    expect(menu, findsOneWidget);

    Future<void> open() async {
      await tester.tap(menu);
      await settle();
      expect(find.text(_fit), findsOneWidget);
      // Inside the safe area, above the system bars
      final items = tester.getRect(
        find.ancestor(of: find.text(_layers[0]), matching: find.byType(SingleChildScrollView)),
      );
      expect(items.top, greaterThanOrEqualTo(24));
      expect(items.bottom, lessThanOrEqualTo(568 - 16));
    }

    bool tourOpen() => scope.read(exploreProvider).tour != null;
    // The system back (Android's button or gesture) closes the menu and stays on the tour
    await open();
    expect(await tester.binding.handlePopRoute(), isTrue);
    await settle();
    expect(find.text(_fit), findsNothing);
    expect(tourOpen(), isTrue);
    expect(find.text('Escursione'), findsOneWidget);
    // Android's predictive back gesture (if the app opts in to it) does the same
    if (defaultTargetPlatform == TargetPlatform.android) {
      await open();
      Future<void> gesture(String method, [Object? arguments]) =>
          tester.binding.defaultBinaryMessenger.handlePlatformMessage(
            SystemChannels.backGesture.name,
            SystemChannels.backGesture.codec.encodeMethodCall(MethodCall(method, arguments)),
            (_) {},
          );
      for (final progress in [0.0, .5]) {
        await gesture(progress == 0 ? 'startBackGesture' : 'updateBackGestureProgress', {
          'touchOffset': [2.0, 300.0],
          'progress': progress,
          'swipeEdge': 0,
        });
        await tester.pump();
      }
      await gesture('commitBackGesture');
      await settle();
      expect(find.text(_fit), findsNothing, reason: 'the back gesture closes the menu');
      expect(tourOpen(), isTrue);
    }
    // A tap outside, on the map, closes it too and selects nothing
    await open();
    await tester.tapAt(const Offset(60, 130));
    await settle();
    expect(find.text(_fit), findsNothing);
    expect(tourOpen(), isTrue);
    // Centra closes the menu and frames the path, as its button does
    await open();
    camera.moves.clear();
    await tester.tap(find.text(_fit));
    await settle();
    expect(find.text(_fit), findsNothing);
    expect(fitOf(camera.moves.single).padding, hasLength(4));
    // A second back, with the menu closed, leaves the tour for its list as before
    await tester.binding.handlePopRoute();
    await settle();
    expect(tourOpen(), isFalse);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 200));
  }, variant: platforms);
}

// The map's top-right buttons on Mappa and Pianifica (product owner, 2026-12-24): no X back to the
// start, a column that becomes a row when a raised panel would cover it, and a button that frames
// the path.

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/app.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/glass.dart';
import 'package:aret/features/map/explore.dart';
import 'package:aret/features/map/layer_toggles.dart';
import 'package:aret/features/map/place_search_field.dart';
import 'package:aret/features/map/route_layers.dart';
import 'package:aret/features/plan/planner.dart';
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

/// Records the camera moves [RouteLayers] asks for.
class _Camera implements MapLibreMapController {
  final moves = <CameraUpdate>[];

  @override
  Future<bool?> animateCamera(CameraUpdate cameraUpdate, {Duration? duration}) async {
    moves.add(cameraUpdate);
    return true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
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
    final camera = _Camera();
    // AretMap passes the map's bottom padding (the panel) plus 60
    final layers = RouteLayers(camera)..bottomInset = 480 + 60;
    await layers.fit(const [LatLng(44, 10.3), LatLng(44.1, 10.4)]);
    final json = camera.moves.single.toJson() as List<Object?>;
    expect(json.first, 'newLatLngBounds');
    expect(json.last, 540);
  });
}

import 'dart:convert';

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/app.dart';
import 'package:aret/app/appearance.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/glass.dart';
import 'package:aret/app/map_with_panel.dart';
import 'package:aret/app/minimal.dart';
import 'package:aret/app/theme.dart';
import 'package:aret/features/map/aret_map.dart';
import 'package:aret/features/map/base_colors.dart';
import 'package:aret/features/map/explore.dart';
import 'package:aret/features/map/map_layers.dart';
import 'package:aret/features/plan/planner.dart';
import 'package:aret/features/route/route_card.dart';
import 'package:aret/features/weather/radar_bar.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show pumpApp;
import 'support/fake_api.dart';
import 'support/fake_kratos.dart';
import 'tracks_test.dart' show summary;

// No native MapLibre view in widget tests. Leave its area empty to exercise
// the production shell, overlays, safe areas and resizing independently.
class _MapSurface extends MapLibrePlatform {
  @override
  Widget buildView(Object params, Object callback, Object? recognizers) => const SizedBox.expand();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('labels meet 4.5:1 on glass over black and white, and on opaque cards', () {
    for (final palette in Palette.values) {
      for (final dark in [false, true]) {
        final colors = colorsFor(palette, dark);
        for (final background in [
          colors.surface,
          Color.alphaBlend(colors.glass, Colors.black),
          Color.alphaBlend(colors.glass, Colors.white),
        ]) {
          for (final text in [colors.ink, colors.muted, colors.action]) {
            final a = text.computeLuminance() + .05;
            final b = background.computeLuminance() + .05;
            expect(
              a > b ? a / b : b / a,
              greaterThanOrEqualTo(4.5),
              reason: '$palette dark=$dark, $text on $background',
            );
          }
        }
      }
    }
  });

  test('base paint patches touch only existing colour properties', () async {
    final style =
        jsonDecode(await rootBundle.loadString('assets/map/style.json')) as Map<String, dynamic>;
    final layers = (style['layers'] as List<dynamic>).cast<Map<String, dynamic>>();
    for (final dark in [true, false]) {
      for (final entry in baseColors(dark).entries) {
        final layer = layers.singleWhere((l) => l['id'] == entry.key);
        if (entry.key == 'hillshade') {
          expect(layer['source'], 'terrain');
          expect(layer['type'], 'hillshade');
        } else {
          expect(layer['source'], anyOf(isNull, 'aret'));
        }
        final paint = layer['paint'] as Map<String, dynamic>;
        for (final key in entry.value.toJson().keys) {
          expect(key, endsWith('-color'));
          expect(paint.containsKey(key), isTrue);
        }
      }
    }
  });
  for (final scale in [1.0, 2.0]) {
    testWidgets('map controls stay reachable while resizing, text x$scale', (tester) async {
      final create = MapLibrePlatform.createInstance;
      MapLibrePlatform.createInstance = _MapSurface.new;
      addTearDown(() => MapLibrePlatform.createInstance = create);
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(
        tester,
        location: '/map',
        flavor: Flavor.prod,
        saved: {'ui.language': 'it'},
        canRecord: true,
      );
      for (final size in [
        const Size(320, 568),
        const Size(332, 662),
        const Size(390, 844),
        // Short browser windows (phones are portrait-only): under the one breakpoint, so the bottom
        // bar, not the rail
        const Size(568, 320),
        const Size(667, 375),
        const Size(844, 390),
        const Size(1100, 800),
      ]) {
        tester.view.physicalSize = size;
        tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
        await tester.pumpAndSettle();
        expect(find.byType(Slider), findsNothing);
        expect(find.text('Cerca una meta'), findsOneWidget);
        expect(find.text('Radar').hitTestable(), findsOneWidget);
        expect(tester.getTopLeft(find.byType(TextField)).dy, greaterThan(47));
        expect(tester.getBottomLeft(find.text('Radar')).dy, lessThan(size.height - 34));
        final nav = tester.getRect(find.text('Profilo'));
        // Registra, centred, clear of the radar button, the layers button and the navigation
        final record = tester.getRect(find.widgetWithText(FilledButton, 'Registra').hitTestable());
        final radar = tester.getRect(
          find.ancestor(of: find.text('Radar'), matching: find.byType(Glass)).first,
        );
        final mapWidth = size.width < wideLayout
            ? size.width
            : tester.getSize(find.byType(AretMap)).width;
        expect(
          record.center.dx - (size.width - mapWidth),
          closeTo(mapWidth / 2, 1),
          reason: 'centred at $size',
        );
        for (final other in [radar, tester.getRect(find.byTooltip('Livelli mappa'))]) {
          expect(record.overlaps(other), isFalse, reason: 'Registra over $other at $size');
        }
        // One layers button, in the radar's pill at the bottom right (none at the top)
        expect(find.byTooltip('Livelli mappa'), findsOneWidget);
        expect(radar.contains(tester.getCenter(find.byTooltip('Livelli mappa'))), isTrue);
        // The credit (i) at the map's bottom left, on the radar pill's bottom line
        final mapLibre = tester.widget<MapLibreMap>(find.byType(MapLibreMap));
        final padding = MediaQuery.paddingOf(tester.element(find.byType(MapLibreMap)));
        expect(mapLibre.attributionButtonPosition, AttributionButtonPosition.bottomLeft);
        expect(mapLibre.attributionButtonMargins, attributionMargins(padding));
        expect(size.height - padding.bottom, closeTo(radar.bottom + 14, 1), reason: '$size');
        if (size.width < wideLayout) {
          expect(record.bottom, lessThan(nav.top), reason: 'above the bar at $size');
        }
        for (final label in ['Mappa', 'Pianifica', 'Attività', 'Profilo']) {
          expect(find.text(label), findsOneWidget);
        }
        // The navigation switches at wideLayout, as the panels do (MapWithPanel)
        if (size.width < wideLayout) {
          expect(nav.top, greaterThan(size.height / 2), reason: 'bottom bar at $size');
        } else {
          expect(nav.left, lessThan(size.width / 4), reason: 'side rail at $size');
        }
      }
    });
  }

  testWidgets('on phones every map runs under the bar, and its sheet reaches the bottom edge', (
    tester,
  ) async {
    final create = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = _MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = create);
    final kratos = FakeKratos();
    kratos.api.routes['/api/weather/v1/radar'] = (_) =>
        (status: 200, body: fixture('radar_answer'));
    await pumpApp(
      tester,
      location: '/map',
      flavor: Flavor.prod,
      kratos: kratos,
      saved: {'ui.language': 'it'},
    );
    const screen = Size(390, 844);
    tester.view.physicalSize = screen;
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    final scope = ProviderScope.containerOf(tester.element(find.byType(AretApp)));
    scope
        .read(exploreProvider.notifier)
        .select(
          const PlaceHit(
            id: 'node/1',
            kind: 'peak',
            type: 'peak',
            name: 'Pania della Croce',
            position: [10.32, 44.03],
            score: 1,
          ),
        );
    await tester.pumpAndSettle();
    Rect sheet() => find.byKey(const ValueKey('place-sheet')).evaluate().isNotEmpty
        ? tester.getRect(find.byKey(const ValueKey('place-sheet')))
        : tester.getRect(
            find
                .descendant(
                  of: find.byType(DraggableScrollableSheet),
                  matching: find.byType(Material),
                )
                .first,
          );
    expect(sheet().height, lessThan(screen.height * .4));
    expect(find.text('Escursioni fino a qui').hitTestable(), findsOneWidget);
    expect(find.text('Aggiungi al piano').hitTestable(), findsOneWidget);
    for (final radar in [false, true]) {
      if (radar) {
        await tester.runAsync(() => scope.read(mapLayersProvider.notifier).setRadar(true));
      }
      // Attività has no map behind its list, and no radar (past hikes): see below
      for (final tab in ['Mappa', 'Pianifica']) {
        await tester.tap(find.text(tab));
        await tester.pumpAndSettle();
        final reason = '$tab, radar $radar';
        expect(tester.getRect(find.byType(AretMap)), Offset.zero & screen, reason: reason);
        expect(sheet().bottom, screen.height, reason: reason);
        // The radar rides on the sheet's top edge, above the bar, with nothing under the sheet
        final control = radar ? find.byType(Slider) : find.text('Radar');
        expect(control.hitTestable(), findsOneWidget, reason: reason);
        expect(tester.getRect(control).bottom, lessThan(sheet().top), reason: reason);
        if (radar) {
          // Opening the radar folded the sheet down, but it still shows its top
          expect(sheet().top, greaterThan(screen.height / 2), reason: reason);
          expect(sheet().top, lessThan(screen.height - 120), reason: reason);
          if (find.byType(DraggableScrollableSheet).evaluate().isNotEmpty) {
            // The map's credit (i) sits just above the folded sheet
            final covered = MediaQuery.paddingOf(tester.element(find.byType(MapLibreMap))).bottom;
            expect(screen.height - covered, closeTo(sheet().top, 1), reason: reason);
          }
        }
      }
    }
    await tester.tap(find.text('Mappa'));
    await tester.pumpAndSettle();
    // A short window with side insets (phones are portrait-only; small windows remain)
    tester.view.physicalSize = const Size(568, 320);
    tester.view.padding = const FakeViewPadding(left: 30, right: 30, bottom: 20);
    await tester.pumpAndSettle();
    expect(find.byTooltip('Chiudi radar').hitTestable(), findsOneWidget);
    expect(tester.getTopLeft(find.text('Pania della Croce').last).dx, greaterThan(30));
    tester.view.physicalSize = screen;
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    await scope.read(mapLayersProvider.notifier).setRadar(false);
    await tester.pumpAndSettle();
    await tester.tap(find.byType(TextField));
    tester.view.viewInsets = const FakeViewPadding(bottom: 300);
    await tester.pumpAndSettle();
    expect(find.text('Escursioni fino a qui'), findsNothing);
    expect(find.byType(DraggableScrollableSheet), findsNothing);
    expect(find.text('Radar'), findsNothing);
    // Typing keeps the place: leaving the field without a choice brings it back
    expect(scope.read(exploreProvider).place?.name, 'Pania della Croce');
    FocusManager.instance.primaryFocus?.unfocus();
    tester.view.viewInsets = FakeViewPadding.zero;
    await tester.pumpAndSettle();
    expect(find.text('Escursioni fino a qui').hitTestable(), findsOneWidget);
  });

  for (final screen in [const Size(390, 844), const Size(1024, 768)]) {
    testWidgets('a tour and Pianifica, empty or planned, keep the map full at $screen', (
      tester,
    ) async {
      final original = MapLibrePlatform.createInstance;
      MapLibrePlatform.createInstance = _MapSurface.new;
      addTearDown(() => MapLibrePlatform.createInstance = original);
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

      void fullMap(Finder inPanel, String reason) {
        expect(inPanel, findsWidgets, reason: reason);
        final map = tester.getRect(find.byType(AretMap));
        final panel = tester.getRect(inPanel.first);
        if (screen.width < wideLayout) {
          // The map fills the screen; the sheet over it ends at the screen's bottom edge
          expect(map, Offset.zero & screen, reason: reason);
          final sheet = tester.getRect(
            find
                .descendant(
                  of: find.byType(DraggableScrollableSheet),
                  matching: find.byType(Material),
                )
                .first,
          );
          expect(sheet.bottom, screen.height, reason: reason);
          expect(sheet.top, greaterThan(screen.height / 3), reason: reason);
        } else {
          // Full height, with the panel beside it
          expect(find.byType(DraggableScrollableSheet), findsNothing, reason: reason);
          expect(map.top, 0, reason: reason);
          expect(map.height, screen.height, reason: reason);
          expect(map.overlaps(panel), isFalse, reason: reason);
        }
      }

      final scope = ProviderScope.containerOf(tester.element(find.byType(AretApp)));
      final explore = scope.read(exploreProvider.notifier);
      final tours = fixture('tours_answer');
      explore.select(
        PlaceHit.fromJson({...tours['place']! as Map<String, Object?>, 'type': 'peak', 'score': 1}),
      );
      await tester.runAsync(explore.loadTours);
      final first = scope.read(exploreProvider).tours!.value!.tours.first;
      await tester.runAsync(() => explore.openTour(first));
      await settle();
      expect(find.byType(MinimalPage), findsNothing);
      fullMap(find.text('Profilo e tappe'), 'tour');
      // The back link is a button for screen readers
      expect(
        tester.getSemantics(find.textContaining('↙  Escursione')),
        isSemantics(isButton: true, hasTapAction: true),
      );

      await tester.tap(find.text('Pianifica'));
      await settle();
      fullMap(find.text('Scegli partenza e arrivo.'), 'Pianifica, empty');

      final planner = scope.read(plannerProvider.notifier);
      await tester.runAsync(() => planner.add(PlanPoint.picked(const LatLng(43.4765, 10.3619))));
      await tester.runAsync(() => planner.add(PlanPoint.picked(const LatLng(43.4724, 10.3609))));
      await settle();
      expect(find.byType(RouteCard), findsOneWidget);
      fullMap(find.text('Scegli partenza e arrivo.'), 'Pianifica, planned');
      await tester.pumpWidget(const SizedBox());
      // The map section's last camera move waits 100 ms
      await tester.pump(const Duration(milliseconds: 200));
    });
  }
  testWidgets('the controls draw what they do: layers, radar, a quiet search hint', (tester) async {
    final create = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = _MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = create);
    await pumpApp(tester, location: '/map', flavor: Flavor.prod, saved: {'ui.language': 'it'});
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(
      tester
          .widget<LineIcon>(
            find.descendant(of: find.byTooltip('Livelli mappa'), matching: find.byType(LineIcon)),
          )
          .glyph,
      Glyph.layers,
    );
    final radar = find.ancestor(of: find.text('Radar'), matching: find.byType(InkWell));
    expect(find.descendant(of: radar, matching: find.byIcon(Icons.radar)), findsOneWidget);
    expect(find.descendant(of: radar, matching: find.byType(LineIcon)), findsNothing);
    // A hint, not typed text: the secondary colour, regular weight
    final field = tester.widget<TextField>(find.byType(TextField));
    final hint = field.decoration!.hintStyle!;
    final colors = Theme.of(tester.element(find.byType(TextField))).colorScheme;
    expect(field.decoration!.hintText, 'Cerca una meta');
    expect(hint.color, colors.onSurfaceVariant);
    expect(hint.fontWeight, FontWeight.normal);
  });

  testWidgets('planner with text x2 and keyboard fits a small window', (tester) async {
    final original = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = _MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = original);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, location: '/plan', flavor: Flavor.prod, saved: {'ui.language': 'it'});
    tester.view.physicalSize = const Size(320, 568);
    tester.view.padding = const FakeViewPadding(top: 40, bottom: 24);
    await tester.pumpAndSettle();
    // In the sheet: dragging grows it to its full height, then scrolls its content
    final sheet = find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.byType(Scrollable),
    );
    await tester.dragUntilVisible(find.text('Opzioni percorso'), sheet, const Offset(0, -100));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Opzioni percorso'));
    await tester.pumpAndSettle();
    await tester.dragUntilVisible(find.text('Difficoltà'), sheet, const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(find.text('Difficoltà').hitTestable(), findsOneWidget);
    final start = find.byType(TextField).first;
    await tester.dragUntilVisible(start, sheet, const Offset(0, 100));
    await tester.pumpAndSettle();
    await tester.tap(start);
    tester.view.viewInsets = const FakeViewPadding(bottom: 230);
    await tester.pumpAndSettle();
    expect(start.hitTestable(), findsOneWidget);
  });
  testWidgets('Pania: one surface from search to the route, weather and radar', (tester) async {
    final original = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = _MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = original);
    final kratos = FakeKratos();
    final api = kratos.api.routes;
    final tours = fixture('tours_answer');
    api['/api/places/v1/places'] = (_) => (
      status: 200,
      body: {
        'places': [
          {...tours['place']! as Map<String, Object?>, 'type': 'peak', 'score': 1},
        ],
        'data': tours['data'],
      },
    );
    api['/api/places/v1/tours'] = (_) => (status: 200, body: tours);
    api['/api/places/v1/tours/detail'] = (_) => (status: 200, body: fixture('tour_detail_answer'));
    api['/api/weather/v1/route'] = (_) => (status: 200, body: fixture('route_rain_answer'));
    api['/api/weather/v1/radar'] = (_) => (status: 200, body: fixture('radar_answer'));
    await pumpApp(
      tester,
      location: '/map',
      flavor: Flavor.prod,
      kratos: kratos,
      canRecord: true,
      saved: {'ui.language': 'it'},
    );
    tester.view.physicalSize = const Size(332, 662);
    tester.view.padding = const FakeViewPadding(top: 33);
    Future<void> settle() async {
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 90)));
      // Movement along the route keeps a ticker alive.
      await tester.pump(const Duration(milliseconds: 500));
      await tester.pump(const Duration(milliseconds: 500));
    }

    await settle();
    await tester.enterText(find.byType(TextField), 'pania');
    await tester.pump(const Duration(milliseconds: 310));
    await settle();
    expect(find.text('Radar'), findsNothing);
    await tester.tap(find.text('Pania della Croce'));
    await settle();
    await tester.tap(find.text('Escursioni fino a qui'));
    await settle();
    Future<void> waitFor(Finder finder) async {
      for (var i = 0; i < 20 && finder.evaluate().isEmpty; i++) {
        await settle();
      }
      expect(
        finder,
        findsWidgets,
        reason: tester.widgetList<Text>(find.byType(Text)).map((t) => t.data).join(' / '),
      );
    }

    await waitFor(find.textContaining('Foce del Piglionico'));
    await tester.tap(find.textContaining('Foce del Piglionico').first);
    await settle();
    await settle();
    // The tour opens in the sheet over the whole map, the search still on top
    expect(find.byType(DraggableScrollableSheet), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(tester.getRect(find.byType(AretMap)), Offset.zero & const Size(332, 662));
    await waitFor(find.text('Inizia'));
    expect(find.text('Profilo e tappe'), findsOneWidget);
    final sheet = find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.byType(Scrollable),
    );
    await tester.dragUntilVisible(find.text('Meteo sul percorso'), sheet, const Offset(0, -100));
    await settle();
    await tester.tap(find.text('Meteo sul percorso'));
    await settle();
    expect(find.text('Meteo'), findsOneWidget);
    await tester.ensureVisible(find.text('Radar osservato'));
    await tester.tap(find.text('Radar osservato'));
    await settle();
    await settle();
    // Back on the map, the radar's card folded the sheet down (and the search did not take the
    // focus back: no keyboard, the radar shows)
    expect(find.byType(Slider), findsOneWidget);
    await tester.dragUntilVisible(find.textContaining('↙  Escursione'), sheet, const Offset(0, 80));
    await settle();
    await tester.tap(find.textContaining('↙  Escursione'));
    await settle();
    expect(find.textContaining('Foce del Piglionico'), findsWidgets);
    await tester.tap(find.byTooltip('Chiudi'));
    await settle();
    expect(find.byType(DraggableScrollableSheet), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('Registra rides above the radar card; Attività and a hike show no weather', (
    tester,
  ) async {
    final create = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = _MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = create);
    // No travelling dots on the hike's line: the test can settle
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const recorder = MethodChannel('app.aret/free_recording');
    messenger.setMockMethodCallHandler(
      recorder,
      (call) async => call.method == 'list' ? <Object>[] : {'recording': false, 'points': 0},
    );
    addTearDown(() => messenger.setMockMethodCallHandler(recorder, null));
    final kratos = FakeKratos();
    kratos.api.routes.addAll({
      '/api/weather/v1/radar': (_) => (status: 200, body: fixture('radar_answer')),
      '/api/tracks/v1/tracks': (_) => (
        status: 200,
        body: {
          'items': [summary('t1', 'Procinto', '09-02')],
        },
      ),
      '/api/tracks/v1/tracks/t1': (_) => (
        status: 200,
        body: {
          ...summary('t1', 'Procinto', '09-02'),
          'points': [
            {'lat': 44.0, 'lon': 10.3, 'ele': 1000.0, 'time': '2026-09-02T08:00:00Z'},
            {'lat': 44.0018, 'lon': 10.3, 'ele': 1100.0, 'time': '2026-09-02T11:30:00Z'},
          ],
          'breaks': <Object>[],
        },
      ),
    });
    await pumpApp(
      tester,
      location: '/map',
      flavor: Flavor.prod,
      kratos: kratos,
      saved: {'ui.language': 'it', 'recording.sync': false},
      canRecord: true,
    );
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    final scope = ProviderScope.containerOf(tester.element(find.byType(AretApp)));
    await tester.runAsync(() => scope.read(mapLayersProvider.notifier).setRadar(true));
    await tester.pumpAndSettle();
    final record = tester.getRect(find.widgetWithText(FilledButton, 'Registra'));
    expect(record.bottom, lessThan(tester.getRect(find.byType(RadarBar)).top));

    await tester.tap(find.text('Attività'));
    await tester.pumpAndSettle();
    expect(find.text('Procinto'), findsOneWidget);
    expect(find.byType(AretMap), findsNothing, reason: 'the list needs no map');
    expect(find.byType(Slider), findsNothing);
    expect(find.text('Radar'), findsNothing);

    await tester.tap(find.text('Procinto'));
    await tester.pumpAndSettle();
    expect(find.text('Tempo totale'), findsOneWidget);
    expect(tester.widget<AretMap>(find.byType(AretMap)).radar, isFalse, reason: 'no radar layer');
    expect(find.byType(Slider), findsNothing);
    expect(find.text('Radar'), findsNothing);
    // The layers at the bottom right of the visible map, riding on the sheet as on the other maps
    final layers = tester.getRect(find.byTooltip('Livelli mappa'));
    final sheet = tester.getRect(
      find
          .descendant(of: find.byType(DraggableScrollableSheet), matching: find.byType(Material))
          .first,
    );
    expect(layers.bottom, closeTo(sheet.top - 14, 1));
    expect(layers.right, closeTo(390 - 13, 1));
    await tester.tap(find.byTooltip('Livelli mappa'));
    await tester.pumpAndSettle();
    expect(find.text('Rilievo'), findsOneWidget);
    expect(find.text('Radar pioggia'), findsNothing);
  });
}

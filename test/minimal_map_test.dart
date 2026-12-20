import 'dart:convert';

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/app.dart';
import 'package:aret/app/appearance.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/glass.dart';
import 'package:aret/app/map_with_panel.dart';
import 'package:aret/app/theme.dart';
import 'package:aret/features/map/aret_map.dart';
import 'package:aret/features/map/base_colors.dart';
import 'package:aret/features/map/explore.dart';
import 'package:aret/features/map/map_layers.dart';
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
        // Small phones in landscape: under the one breakpoint, so the bottom bar, not the rail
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
        if (tab == 'Pianifica' && !radar) {
          await tester.tap(find.text('Scegli sulla mappa'));
          await tester.pumpAndSettle();
        }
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
        }
      }
    }
    await tester.tap(find.text('Mappa'));
    await tester.pumpAndSettle();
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
    expect(scope.read(exploreProvider).place, isNull);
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
    await tester.ensureVisible(find.text('Opzioni percorso'));
    await tester.tap(find.text('Opzioni percorso'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Difficoltà'));
    await tester.pumpAndSettle();
    expect(find.text('Difficoltà'), findsOneWidget);
    final start = find.byType(TextField).first;
    await tester.ensureVisible(start);
    await tester.tap(start);
    tester.view.viewInsets = const FakeViewPadding(bottom: 230);
    await tester.pumpAndSettle();
    await tester.ensureVisible(start);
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
    expect(find.byType(DraggableScrollableSheet), findsNothing);
    expect(find.byType(TextField), findsNothing);
    expect(find.byType(AretMap), findsOneWidget);
    await waitFor(find.text('Inizia'));
    expect(find.text('Profilo e tappe'), findsOneWidget);
    await tester.ensureVisible(find.text('Meteo sul percorso'));
    await tester.tap(find.text('Meteo sul percorso'));
    await settle();
    expect(find.text('Meteo'), findsOneWidget);
    await tester.ensureVisible(find.text('Radar osservato'));
    await tester.tap(find.text('Radar osservato'));
    await settle();
    await settle();
    expect(find.byType(Slider), findsOneWidget);
    await tester.tap(find.text('Percorso'));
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
    await tester.tap(find.byTooltip('Livelli mappa'));
    await tester.pumpAndSettle();
    expect(find.text('Rilievo'), findsOneWidget);
    expect(find.text('Radar pioggia'), findsNothing);
  });
}

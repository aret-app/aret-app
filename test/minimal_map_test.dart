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
import 'package:aret/features/map/place_search_field.dart';
import 'package:aret/features/plan/planner.dart';
import 'package:aret/features/route/elevation_chart.dart';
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

/// No native MapLibre view in widget tests. Leaves its area empty to exercise
/// the production shell, overlays, safe areas and resizing independently.
class MapSurface extends MapLibrePlatform {
  @override
  Widget buildView(Object params, Object callback, Object? recognizers) => const SizedBox.expand();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

/// The layer buttons at the map's top right, top to bottom.
const _toggles = ['Rilievo', 'Percorsi', 'Radar meteo'];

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

  test('selected tab contrast on the glass and opaque footer', () {
    for (final palette in Palette.values) {
      for (final dark in [false, true]) {
        final c = colorsFor(palette, dark);
        for (final surface in [c.surface, Color.alphaBlend(c.glass, c.background)]) {
          final pill = Color.alphaBlend(c.action.withValues(alpha: .12), surface);
          final a = c.action.computeLuminance() + .05;
          final b = pill.computeLuminance() + .05;
          expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5), reason: '$palette dark=$dark');
        }
      }
    }
  });

  for (final palette in Palette.values) {
    for (final dark in [false, true]) {
      testWidgets('Shared control colours and contrast on $palette dark=$dark', (tester) async {
        final theme = dark ? darkTheme(palette) : lightTheme(palette);
        await tester.pumpWidget(
          MaterialApp(
            theme: theme,
            home: const Scaffold(body: SizedBox()),
          ),
        );
        final context = tester.element(find.byType(Scaffold));
        final colors = theme.colorScheme;
        final selected = theme.segmentedButtonTheme.style!;
        const on = {WidgetState.selected};
        const disabled = {WidgetState.disabled};
        void readable(Color ink, Color background) {
          final a = ink.computeLuminance() + .05;
          final b = background.computeLuminance() + .05;
          expect(a > b ? a / b : b / a, greaterThanOrEqualTo(4.5), reason: '$ink on $background');
        }

        expect(selected.backgroundColor!.resolve(on), colors.primaryContainer);
        expect(selected.foregroundColor!.resolve(on), colors.primary);
        expect(theme.chipTheme.selectedColor, colors.primaryContainer);
        expect(theme.popupMenuTheme.color, colors.surface);
        readable(colors.primary, colors.primaryContainer);
        if (palette == Palette.obsidian) {
          expect(colors.primaryFixed, const Color(0xffff891e));
          expect(colors.primaryContainer.r, closeTo(colors.primaryContainer.b, .025));
        } else {
          expect(colors.primaryFixed, colorsFor(palette, dark).action);
        }
        for (final style in [
          theme.filledButtonTheme.style!,
          Minimal.action(context, solid: true),
          activityAction(context),
        ]) {
          final fill = style.backgroundColor!.resolve({})!;
          final ink = style.foregroundColor!.resolve({})!;
          expect(fill, colors.primaryFixed);
          expect(ink, colors.onPrimaryFixed);
          readable(ink, fill);
          final off = style.backgroundColor!.resolve(disabled)!;
          final label = style.foregroundColor!.resolve(disabled)!;
          expect(off, colors.surfaceContainerHigh);
          expect(off, isNot(colors.primaryContainer));
          expect(label, isNot(colors.primary));
          readable(label, off);
        }
      });
    }
  }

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
      MapLibrePlatform.createInstance = MapSurface.new;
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
        expect(tester.getTopLeft(find.byType(TextField)).dy, greaterThan(47));
        final nav = tester.getRect(find.text('Profilo'));
        // The layers: three round buttons in a column on the map's right edge, under the search
        final search = tester.getRect(find.byType(PlaceSearchField));
        final toggles = [for (final t in _toggles) tester.getRect(find.byTooltip(t))];
        for (final (i, toggle) in toggles.indexed) {
          expect(toggle.size, const Size.square(44), reason: '${_toggles[i]} at $size');
          expect(toggle.right, closeTo(size.width - 11, 1), reason: '${_toggles[i]} at $size');
          expect(toggle.top, greaterThan(search.bottom), reason: '${_toggles[i]} at $size');
          if (i > 0) {
            expect(toggle.top - toggles[i - 1].bottom, 2);
          }
        }
        // No layers menu or radar pill at the bottom any more
        expect(find.byType(MenuAnchor), findsNothing);
        expect(find.text('Radar'), findsNothing);
        final record = tester.getRect(find.text('Registra').hitTestable());
        expect(find.widgetWithText(FilledButton, 'Registra'), findsNothing);
        if (size.width < wideLayout) expect(record.center.dx, closeTo(size.width / 2, 1));
        for (final other in toggles) {
          expect(record.overlaps(other), isFalse, reason: 'Registra over $other at $size');
        }
        expect(tester.widget<MapLibreMap>(find.byType(MapLibreMap)).attributionEnabled, isFalse);
        expect(find.textContaining('© OpenMapTiles'), findsOneWidget);
        if (size.width < wideLayout) {
          expect(record.center.dy, closeTo(nav.center.dy, 1));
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

  testWidgets('on phones every map and sheet runs under the floating glass bar', (tester) async {
    final create = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = create);
    final kratos = FakeKratos();
    kratos.api.routes['/api/weather/v1/radar'] = (_) => (
      status: 200,
      body: {
        ...fixture('radar_answer'),
        'data': {
          'attribution': 'Radar-DPC',
          'license': 'CC BY-SA',
          'url': 'https://radar.protezionecivile.it/',
        },
      },
    );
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
            area: PlaceArea(
              comune: 'Stazzema',
              province: 'Lucca',
              provinceCode: 'LU',
              region: 'Toscana',
            ),
            score: 1,
          ),
        );
    await tester.pumpAndSettle();
    // The sheet's subtitle says where the place is
    expect(find.text('Vetta · Stazzema (LU) · Toscana'), findsOneWidget);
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
        final bar = find.byKey(const ValueKey('navigation-footer'));
        final footer = tester.getRect(bar);
        // The map to the window's bottom edge, the bar a glass capsule floating over it
        final map = tester.getRect(find.byType(AretMap));
        final strip = find.byKey(const ValueKey('route-action'));
        final calculate = tab == 'Pianifica' && !radar;
        final base = calculate ? tester.getRect(strip) : map;
        expect(base.bottom, screen.height, reason: reason);
        if (calculate) {
          expect(map.bottom, base.top);
          expect(tester.getRect(find.text('Calcola percorso')).bottom, lessThan(footer.top));
        }
        final glass = tester.getRect(find.descendant(of: bar, matching: find.byType(Glass)));
        expect(glass.bottom, lessThan(screen.height), reason: reason);
        expect(base.contains(glass.topLeft) && base.contains(glass.bottomRight), isTrue);
        expect(find.ancestor(of: bar, matching: find.byType(Scaffold)), findsOneWidget);
        expect(
          tester
              .widget<Scaffold>(find.ancestor(of: bar, matching: find.byType(Scaffold)))
              .extendBody,
          isTrue,
          reason: reason,
        );
        if (!radar) {
          expect(sheet().bottom, map.bottom, reason: reason);
          // The sheet's content scrolls clear of the bar
          for (final text in ['Escursioni fino a qui', 'Aggiungi al piano']) {
            if (find.text(text).evaluate().isEmpty) continue;
            expect(find.text(text).hitTestable(), findsOneWidget, reason: '$reason, $text');
            expect(tester.getRect(find.text(text)).bottom, lessThanOrEqualTo(footer.top));
          }
        }
        expect(find.byTooltip('Radar meteo').hitTestable(), findsOneWidget, reason: reason);
        expect(tester.getRect(find.byTooltip('Radar meteo')).bottom, lessThan(footer.top));
        if (radar) {
          expect(find.byType(Slider).hitTestable(), findsOneWidget);
          expect(find.byType(DraggableScrollableSheet), findsNothing);
          expect(find.byKey(const ValueKey('place-sheet')), findsNothing);
          final card = tester.getRect(find.byType(RadarBar));
          expect(card.bottom, lessThan(footer.top));
          expect(tester.getRect(find.byTooltip('Radar meteo')).bottom, lessThan(card.top));
          expect(tester.getRect(find.textContaining('OpenMapTiles')).bottom, lessThan(card.top));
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
    expect(tester.getTopLeft(find.text('Radar meteo').last).dx, greaterThan(30));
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
      MapLibrePlatform.createInstance = MapSurface.new;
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
        // With little vertical space the three controls share a row.
        final controls = <Rect>[];
        for (final toggle in _toggles) {
          final button = tester.getRect(find.byTooltip(toggle));
          expect(button.right, lessThanOrEqualTo(map.right - 10), reason: reason);
          expect(controls.any((r) => r.overlaps(button)), isFalse);
          controls.add(button);
          if (reason == 'tour') expect(find.byTooltip(toggle).hitTestable(), findsOneWidget);
          expect(button.bottom, lessThan(map.top + map.height / 2), reason: '$reason, $toggle');
        }
        if (screen.width < wideLayout) {
          // To the window's bottom edge under the floating bar, or on Inizia's strip, which runs
          // under the bar with its button above it
          final action = find.byKey(const ValueKey('route-action'));
          final footer = tester.getRect(find.byKey(const ValueKey('navigation-footer')));
          if (action.evaluate().isEmpty) {
            expect(map.bottom, screen.height, reason: reason);
          } else {
            expect(map.bottom, tester.getRect(action).top, reason: reason);
            expect(tester.getRect(action).bottom, screen.height, reason: reason);
            final start = find.descendant(of: action, matching: find.byType(FilledButton));
            expect(tester.getRect(start).bottom, lessThanOrEqualTo(footer.top), reason: reason);
            expect(start.hitTestable(), findsOneWidget, reason: reason);
          }
          final sheet = tester.getRect(
            find
                .descendant(
                  of: find.byType(DraggableScrollableSheet),
                  matching: find.byType(Material),
                )
                .first,
          );
          expect(sheet.bottom, map.bottom, reason: reason);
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
      fullMap(find.text('Tappe e dettagli'), 'tour');
      // Repeat opens by ID, without the list. It must still be a route sheet.
      final id = scope.read(exploreProvider).tour!.requireValue.tour.id;
      await tester.runAsync(() => explore.openTourById(id));
      await settle();
      expect(find.byKey(const ValueKey('place-sheet')), findsNothing);
      fullMap(find.text('Tappe e dettagli'), 'tour');
      // The back link is a button for screen readers
      expect(
        tester.getSemantics(find.text('Escursione')),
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
  testWidgets('iOS floating glass leaves map controls and keyboard in Flutter', (tester) async {
    final original = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = original);
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockStreamHandler(
      const EventChannel('aret/reduceTransparency'),
      MockStreamHandler.inline(onListen: (_, events) => events.success(false)),
    );
    messenger.setMockMethodCallHandler(const MethodChannel('aret/controlGlass'), (_) async => true);
    messenger.setMockMethodCallHandler(SystemChannels.platform_views, (_) async => null);
    await pumpApp(tester, location: '/map', flavor: Flavor.prod, saved: {'ui.language': 'it'});
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    final surfaces = find.byType(ControlGlass);
    expect(surfaces, findsNWidgets(3));
    expect(find.descendant(of: surfaces, matching: find.byType(BackdropFilter)), findsNothing);
    final scope = ProviderScope.containerOf(tester.element(find.byType(AretApp)), listen: false);
    for (final mode in [ThemeMode.dark, ThemeMode.light]) {
      await scope.read(themeModeProvider.notifier).select(mode);
      await tester.pumpAndSettle();
      for (final view in tester.widgetList<UiKitView>(find.byType(UiKitView))) {
        expect(view.viewType, 'aret/controlGlass');
        expect((view.creationParams as Map)['dark'], mode == ThemeMode.dark);
      }
    }
    final routes = scope.read(mapLayersProvider).routes;
    await tester.tap(find.byTooltip('Percorsi'));
    await tester.pumpAndSettle();
    expect(scope.read(mapLayersProvider).routes, !routes);
    expect(find.bySemanticsLabel('La mia posizione').hitTestable(), findsOneWidget);
    await tester.tap(find.byType(TextField));
    await tester.pumpAndSettle();
    expect(tester.testTextInput.isVisible, isTrue);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      highContrast: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpAndSettle();
    expect(surfaces, findsNothing);
    expect(find.byType(UiKitView), findsNothing);
    expect(tester.widget<TextField>(find.byType(TextField)).focusNode!.hasFocus, isTrue);
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('the controls draw what they do: layer toggles, a quiet search hint', (tester) async {
    final create = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = create);
    final kratos = FakeKratos();
    kratos.api.routes['/api/weather/v1/radar'] = (_) => (
      status: 200,
      body: {
        ...fixture('radar_answer'),
        'data': {
          'attribution': 'Radar-DPC',
          'license': 'CC BY-SA',
          'url': 'https://radar.protezionecivile.it/',
        },
      },
    );
    await pumpApp(
      tester,
      location: '/map',
      flavor: Flavor.prod,
      kratos: kratos,
      saved: {'ui.language': 'it'},
    );
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    final scope = ProviderScope.containerOf(tester.element(find.byType(AretApp)));
    // The radar's frames come from the fake API, outside the test's clock
    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pumpAndSettle();
    }

    bool on(String toggle) => switch (toggle) {
      'Rilievo' => scope.read(mapLayersProvider).relief,
      'Percorsi' => scope.read(mapLayersProvider).routes,
      _ => scope.read(mapLayersProvider).radar,
    };
    // Each button switches its layer, and says so to screen readers, not only by colour
    for (final toggle in _toggles) {
      for (var i = 0; i < 2; i++) {
        final was = on(toggle);
        expect(
          tester.getSemantics(find.byTooltip(toggle)),
          isSemantics(isButton: true, isSelected: was, tooltip: toggle),
          reason: toggle,
        );
        await tester.tap(find.byTooltip(toggle));
        await settle();
        expect(on(toggle), !was, reason: toggle);
        // The radar's card shows while the radar is on
        if (toggle == 'Radar meteo') {
          expect(find.byType(RadarBar), !was ? findsOneWidget : findsNothing);
        }
      }
    }
    tester.view.physicalSize = const Size(320, 568);
    await tester.pumpAndSettle();
    final map = tester.element(find.byType(MapLibreMap));
    final layer = find.byTooltip('Radar meteo');
    final location = find.bySemanticsLabel('La mia posizione');
    final footer = tester.getTopLeft(find.byKey(const ValueKey('navigation-footer'))).dy;
    expect(footer - tester.getBottomLeft(location).dy, greaterThanOrEqualTo(24));
    expect(tester.getCenter(find.text('Fonti')).dy, closeTo(tester.getCenter(location).dy, 1));
    expect(tester.getBottomLeft(layer).dy, lessThan(tester.getTopLeft(location).dy));
    await tester.tap(layer);
    await settle();
    expect(tester.getBottomLeft(layer).dy, lessThan(tester.getTopLeft(location).dy));
    expect(
      tester.getBottomLeft(location).dy,
      lessThanOrEqualTo(tester.getTopLeft(find.byType(RadarBar)).dy - 12),
    );
    await tester.tap(layer);
    await settle();
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    final anchor = tester.getCenter(layer);
    final base = tester.getCenter(location).dy;
    await tester.tap(layer);
    await tester.pump();
    expect(tester.getCenter(location).dy, closeTo(base, 1));
    await tester.pump(const Duration(milliseconds: 130));
    final entering = tester.getCenter(location).dy;
    expect(find.text('Fonti').hitTestable(), findsOneWidget);
    await settle();
    final raised = tester.getCenter(location).dy;
    expect(entering, inExclusiveRange(raised, base));
    expect(tester.getCenter(layer), anchor);
    expect(find.text('Precipitazioni osservate'), findsOneWidget);
    expect(find.textContaining('Ultimo frame'), findsNothing);
    await tester.tap(find.byTooltip('Chiudi radar'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 105));
    expect(tester.getCenter(location).dy, inExclusiveRange(raised, base));
    expect(find.text('Fonti').hitTestable(), findsOneWidget);
    await tester.pumpAndSettle();
    expect(tester.element(find.byType(MapLibreMap)), same(map));
    expect(tester.getCenter(location).dy, base);
    expect(tester.getCenter(layer), anchor);
    expect(on('Radar meteo'), isFalse, reason: "the card's X turns it off");
    expect(find.byType(RadarBar), findsNothing);
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpAndSettle();
    await tester.tap(layer);
    await tester.pump();
    expect(tester.getCenter(location).dy, lessThan(base));
    await settle();
    await tester.tap(find.text('Radar meteo'));
    await tester.pump();
    expect(find.byType(RadarBar), findsNothing);
    expect(tester.getCenter(location).dy, base);
    // A hint, not typed text: the secondary colour, regular weight
    final field = tester.widget<TextField>(find.byType(TextField));
    final hint = field.decoration!.hintStyle!;
    final colors = Theme.of(tester.element(find.byType(TextField))).colorScheme;
    expect(field.decoration!.hintText, 'Cerca una meta');
    expect(hint.color, colors.onSurfaceVariant);
    expect(hint.fontWeight, FontWeight.normal);
  });

  for (final scale in [1.0, 2.0]) {
    testWidgets('phone footer uses a single bottom inset on every tab at x$scale', (tester) async {
      final original = MapLibrePlatform.createInstance;
      MapLibrePlatform.createInstance = MapSurface.new;
      addTearDown(() => MapLibrePlatform.createInstance = original);
      // Ahem's square glyphs wrap even at 1x, unlike the shipped font.
      await tester.runAsync(
        () => (FontLoader('Inter')..addFont(rootBundle.load('assets/fonts/Inter.ttf'))).load(),
      );
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      await pumpApp(tester, location: '/map', flavor: Flavor.prod, saved: {'ui.language': 'it'});
      tester.view.physicalSize = const Size(390, 844);
      await tester.pumpAndSettle();
      final footer = find.byKey(const ValueKey('navigation-footer'));
      final height = tester.getSize(footer).height;
      final capsule = find.descendant(of: footer, matching: find.byType(Glass));
      final frame = tester.getRect(capsule);
      expect(frame.left, greaterThanOrEqualTo(8));
      expect(frame.left, 390 - frame.right);
      expect(frame.bottom, 844 - 8);
      if (scale == 1) expect(frame.height, 72);
      final blur = find.descendant(of: capsule, matching: find.byType(BackdropFilter));
      expect(blur, findsOneWidget);
      tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
        highContrast: true,
      );
      addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
      await tester.pumpAndSettle();
      expect(blur, findsNothing);
      expect(tester.getRect(capsule), frame);
      tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
      await tester.pumpAndSettle();
      for (final label in ['Pianifica', 'Attività', 'Profilo', 'Mappa']) {
        final tab = find.descendant(of: footer, matching: find.text(label));
        await tester.tap(tab);
        await tester.pumpAndSettle();
        expect(tester.getSize(footer).height, closeTo(height - 8 + 34, 0.1));
        final target = tester.getRect(find.ancestor(of: tab, matching: find.byType(InkWell)).first);
        expect(tester.getRect(capsule).bottom, 844 - 34);
        expect(target.width, greaterThanOrEqualTo(44));
        expect(target.height, greaterThanOrEqualTo(44));
        expect(target.bottom, lessThanOrEqualTo(844 - 34));
        expect(tester.getSemantics(tab), isSemantics(isSelected: true, isButton: true));
        expect(tester.widget<Text>(tab).style!.fontSize, 12);
        if (label != 'Mappa') {
          final role = label == 'Pianifica' ? Minimal.panelTitle : Minimal.pageTitle;
          expect(
            find.byWidgetPredicate((w) => w is Text && w.data == label && w.style == role),
            findsOneWidget,
          );
        }
      }
    });
  }
  testWidgets('iOS without native tabs cancels a hold and respects reduced motion', (tester) async {
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('aret/reduceTransparency'),
      MockStreamHandler.inline(onListen: (_, events) => events.success(false)),
    );
    await pumpApp(tester, location: '/me', flavor: Flavor.prod, saved: {'ui.language': 'it'});
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    final lens = find.byType(RawMagnifier);
    final tab = find.text('Pianifica');
    final button = tester.widget<InkWell>(
      find.ancestor(of: tab, matching: find.byType(InkWell)).first,
    );
    expect(button.highlightColor, Colors.transparent);
    expect(button.splashFactory, NoSplash.splashFactory);
    final finger = await tester.startGesture(tester.getCenter(tab));
    await tester.pump(const Duration(milliseconds: 150));
    await tester.pump(const Duration(milliseconds: 300));
    expect(lens, findsNothing);
    await finger.cancel();
    await tester.pumpAndSettle();
    expect(
      tester.getSemantics(find.text('Profilo').last),
      isSemantics(isSelected: true, isButton: true),
    );
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await tester.pumpAndSettle();
    expect(lens, findsNothing);
    expect(
      tester.getSemantics(find.text('Registra')),
      isSemantics(isButton: true, isEnabled: false),
    );
  }, variant: TargetPlatformVariant.only(TargetPlatform.iOS));

  testWidgets('planner with text x2 and keyboard fits a small window', (tester) async {
    final original = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = original);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await pumpApp(tester, location: '/plan', flavor: Flavor.prod, saved: {'ui.language': 'it'});
    tester.view.physicalSize = const Size(320, 568);
    tester.view.padding = const FakeViewPadding(top: 40, bottom: 24);
    await tester.pumpAndSettle();
    void checkGap() {
      final panel = find
          .descendant(of: find.byType(DraggableScrollableSheet), matching: find.byType(Material))
          .first;
      final gps = tester.getRect(
        find.ancestor(of: find.byIcon(Icons.my_location), matching: find.byType(Glass)),
      );
      expect(tester.getTopLeft(panel).dy - gps.bottom, inInclusiveRange(12, 16.5));
      expect(
        tester.getRect(find.widgetWithText(TextButton, 'Fonti')).right,
        lessThanOrEqualTo(gps.left),
      );
    }

    checkGap();
    final controller = tester
        .widget<DraggableScrollableSheet>(find.byType(DraggableScrollableSheet))
        .controller!;
    final initial = controller.size;
    for (final extent in [0.0, initial / 2, initial, 1.0]) {
      controller.jumpTo(extent);
      await tester.pump();
      checkGap();
    }
    controller.jumpTo(initial);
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
    await tester.dragUntilVisible(find.text('Difficoltà massima'), sheet, const Offset(0, -100));
    await tester.pumpAndSettle();
    expect(find.text('Difficoltà massima').hitTestable(), findsOneWidget);
    await tester.tap(find.text('Difficoltà massima'));
    await tester.pumpAndSettle();
    expect(find.byType(Dialog), findsNothing);
    final footer = find.byKey(const ValueKey('navigation-footer'));

    await tester.ensureVisible(find.text('T5'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text('T5')).bottom, lessThanOrEqualTo(tester.getRect(footer).top));
    await tester.tap(find.text('T5'));
    await tester.pumpAndSettle();
    expect(find.text('T5'), findsNothing);
    expect(find.text('Fino a T5'), findsOneWidget);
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
    MapLibrePlatform.createInstance = MapSurface.new;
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
    api['/api/weather/v1/radar'] = (_) => (
      status: 200,
      body: {
        ...fixture('radar_answer'),
        'data': {
          'attribution': 'Radar-DPC',
          'license': 'CC BY-SA',
          'url': 'https://radar.protezionecivile.it/',
        },
      },
    );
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
    // The tour opens under its back and close controls.
    expect(find.byType(DraggableScrollableSheet), findsOneWidget);
    expect(find.text('Escursione').hitTestable(), findsOneWidget);
    final action = find.byKey(const ValueKey('route-action'));
    final fixed = tester.getRect(action);
    expect(tester.getRect(find.byType(AretMap)).bottom, fixed.top);
    // The strip runs under the floating bar, Inizia above it
    expect(fixed.bottom, 662);
    final footer = tester.getRect(find.byKey(const ValueKey('navigation-footer')));
    await waitFor(find.text('Inizia'));
    expect(tester.getRect(find.text('Inizia')).bottom, lessThanOrEqualTo(footer.top));
    expect(find.text('Inizia').hitTestable(), findsOneWidget);
    expect(find.text('Tappe e dettagli'), findsOneWidget);
    await tester.tap(find.text('Registra'));
    await settle();
    expect(find.text('Cambia'), findsOneWidget);
    expect(find.text('Avvia'), findsOneWidget);
    expect(find.text('Registrazione libera'), findsNothing);
    await tester.tap(find.byTooltip('Dettagli sentiero'));
    await settle();
    expect(find.byType(ElevationChart), findsOneWidget);
    await tester.ensureVisible(find.text('Torna a Registra'));
    await tester.tap(find.text('Torna a Registra'));
    await settle();
    await tester.tap(find.text('Cambia'));
    await settle();
    await tester.tap(find.byTooltip('Indietro'));
    await settle();
    expect(find.text('Segui un itinerario'), findsOneWidget);
    await tester.tap(find.text('Mappa'));
    await settle();
    expect(find.text('Inizia'), findsOneWidget);
    final sheet = find.descendant(
      of: find.byType(DraggableScrollableSheet),
      matching: find.byType(Scrollable),
    );
    await tester.dragUntilVisible(find.text('Meteo sul percorso'), sheet, const Offset(0, -100));
    await settle();
    expect(tester.getRect(action), fixed);
    final controller = tester
        .widget<DraggableScrollableSheet>(find.byType(DraggableScrollableSheet))
        .controller!;
    controller.jumpTo(1);
    await settle();
    expect(
      tester.getRect(find.textContaining('OpenMapTiles').first).top,
      greaterThan(tester.getRect(find.text('Escursione')).bottom),
    );
    await tester.ensureVisible(find.text('Meteo sul percorso'));
    await settle();
    final beforeRadar = controller.size;
    final originalMap = tester.element(find.byType(AretMap));
    await tester.tap(find.text('Meteo sul percorso'));
    await settle();
    expect(find.text('Meteo sul percorso'), findsOneWidget);
    await tester.ensureVisible(find.text('Radar osservato'));
    await tester.tap(find.text('Radar osservato'));
    await settle();
    await settle();
    expect(find.byType(DraggableScrollableSheet), findsNothing);
    expect(action, findsNothing);
    await tester.tap(find.text('Torna all’escursione'));
    await settle();
    expect(tester.getRect(action), fixed);
    expect(controller.isAttached, isTrue);
    expect(controller.size, closeTo(beforeRadar, .001));
    expect(tester.element(find.byType(AretMap)), same(originalMap));
    expect(find.byType(Slider), findsNothing);
    await settle();
    await tester.tap(find.text('Escursione'));
    await settle();
    expect(find.textContaining('Foce del Piglionico'), findsWidgets);
    await tester.tap(find.byTooltip('Chiudi'));
    await settle();
    expect(find.byType(DraggableScrollableSheet), findsNothing);
    await tester.pump(const Duration(milliseconds: 200));
  });

  testWidgets('Recording card floats above navigation in every palette and both themes', (
    tester,
  ) async {
    final original = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = original);
    const channel = MethodChannel('app.aret/free_recording');
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'locationAccess' => 'pending',
        'list' => <Object>[],
        _ => {'recording': false, 'points': 0},
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await pumpApp(
      tester,
      location: '/map',
      flavor: Flavor.prod,
      canRecord: true,
      saved: {'ui.language': 'it'},
    );
    tester.view.physicalSize = const Size(390, 844);
    tester.view.padding = const FakeViewPadding(top: 47, bottom: 34);
    await tester.pumpAndSettle();
    final scope = ProviderScope.containerOf(tester.element(find.byType(AretApp)), listen: false);
    await tester.tap(find.text('Registra'));
    await tester.pumpAndSettle();
    final footer = find.byKey(const ValueKey('navigation-footer'));
    final start = find.text('Avvia registrazione');
    for (final palette in Palette.values) {
      await scope.read(paletteProvider.notifier).select(palette);
      for (final mode in [ThemeMode.dark, ThemeMode.light]) {
        await scope.read(themeModeProvider.notifier).select(mode);
        await tester.pumpAndSettle();
        expect(tester.getRect(find.byType(AretMap)).bottom, 844);
        expect(tester.getRect(start).bottom, lessThan(tester.getRect(footer).top));
        expect(start.hitTestable(), findsOneWidget);
        expect(find.text('Salvataggio sul dispositivo'), findsOneWidget);
        expect(find.ancestor(of: start, matching: find.byType(BackdropFilter)), findsNothing);
        expect(
          find.byWidgetPredicate(
            (w) => w is Text && w.data == 'Registra' && w.style == Minimal.panelTitle,
          ),
          findsOneWidget,
        );
      }
    }
    await tester.tap(find.text('Segui un itinerario'));
    await tester.pumpAndSettle();
    expect(find.text('Scegli un itinerario'), findsOneWidget);
    await tester.tap(find.byTooltip('Indietro'));
    await tester.pumpAndSettle();
    expect(start, findsOneWidget);
  });

  testWidgets('Record reopens the same session after browsing and switching branches', (
    tester,
  ) async {
    final original = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = original);
    const channel = MethodChannel('app.aret/free_recording');
    final messenger = tester.binding.defaultBinaryMessenger;
    var starts = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'locationAccess') return 'permission';
      if (call.method == 'list' || call.method == 'points') return <Object>[];
      if (call.method == 'start') starts++;
      return {'recording': true, 'id': 'active', 'points': 0};
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    await pumpApp(
      tester,
      location: '/map',
      flavor: Flavor.prod,
      canRecord: true,
      saved: {'ui.language': 'it'},
    );
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(find.text('Termina'), findsOneWidget);
    await tester.tap(find.text('Mappa'));
    await tester.pumpAndSettle();
    expect(find.text('Cerca una meta'), findsOneWidget);
    await tester.tap(find.text('Profilo'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Registra'));
    await tester.pumpAndSettle();
    expect(find.text('Termina'), findsOneWidget);
    expect(find.text('Avvia registrazione'), findsNothing);
    expect(starts, 0);
  });

  testWidgets('Registra makes room for radar; Attività and a hike show no weather', (tester) async {
    final create = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = MapSurface.new;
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
      (call) async => call.method == 'locationAccess'
          ? 'pending'
          : call.method == 'list'
          ? <Object>[]
          : {'recording': false, 'points': 0},
    );
    addTearDown(() => messenger.setMockMethodCallHandler(recorder, null));
    final kratos = FakeKratos();
    kratos.api.routes.addAll({
      '/api/weather/v1/radar': (_) => (
        status: 200,
        body: {
          ...fixture('radar_answer'),
          'data': {
            'attribution': 'Radar-DPC',
            'license': 'CC BY-SA',
            'url': 'https://radar.protezionecivile.it/',
          },
        },
      ),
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
    expect(find.widgetWithText(FilledButton, 'Registra'), findsNothing);
    expect(find.byType(RadarBar), findsOneWidget);

    final record = find.descendant(
      of: find.byKey(const ValueKey('navigation-footer')),
      matching: find.text('Registra'),
    );
    final hold = await tester.startGesture(tester.getCenter(record));
    await tester.pump(const Duration(milliseconds: 500));
    await hold.moveBy(const Offset(100, -80));
    await hold.up();
    await tester.pumpAndSettle();
    expect(find.byType(RadarBar), findsOneWidget);
    await tester.tap(record);
    await tester.tap(record);
    await tester.pumpAndSettle();
    expect(find.text('Registrazione libera'), findsOneWidget);
    expect(find.byType(RadarBar), findsNothing);
    expect(tester.getSemantics(record), isSemantics(isSelected: true, isButton: true));
    tester.view.physicalSize = const Size(320, 568);
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Avvia registrazione'));
    await tester.pumpAndSettle();
    expect(find.text('Avvia registrazione').hitTestable(), findsOneWidget);
    expect(find.bySemanticsLabel('La mia posizione').hitTestable(), findsOneWidget);
    tester.view.physicalSize = const Size(390, 844);
    tester.platformDispatcher.clearTextScaleFactorTestValue();
    await tester.pumpAndSettle();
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
    // A past hike's map only shows: no layers or compass over it, its credits still there
    for (final button in ['Rilievo', 'Percorsi', 'Nord in alto']) {
      expect(find.byTooltip(button), findsNothing, reason: button);
    }
    expect(tester.widget<MapLibreMap>(find.byType(MapLibreMap)).scrollGesturesEnabled, isFalse);
    expect(find.text('Fonti'), findsOneWidget);
    expect(find.byTooltip('Radar meteo'), findsNothing);
    final open = find.text('Apri mappa');
    await tester.ensureVisible(open);
    await tester.pumpAndSettle();
    final offset = tester.getTopLeft(open);
    await tester.tap(open);
    await tester.pumpAndSettle();
    expect(find.text('Percorso registrato'), findsOneWidget);
    expect(find.byKey(const ValueKey('navigation-footer')), findsNothing);
    final history = tester.widget<MapLibreMap>(find.byType(MapLibreMap));
    expect(history.scrollGesturesEnabled, isTrue);
    expect(history.zoomGesturesEnabled, isTrue);
    expect(history.myLocationEnabled, isFalse);
    expect(find.text('Fonti'), findsOneWidget);
    final chart = find.byType(ElevationChart);
    expect(tester.widget<ElevationChart>(chart).samples.last.ele, 1100);
    await tester.drag(chart, const Offset(85, 0));
    await tester.pumpAndSettle();
    await tester.tap(find.byIcon(Icons.fit_screen));
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(tester.getTopLeft(open), offset);
    expect(find.text('Dislivello e quota'), findsOneWidget);
  });
}

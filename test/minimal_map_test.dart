import 'dart:convert';

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/app.dart';
import 'package:aret/app/appearance.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/map_with_panel.dart';
import 'package:aret/app/theme.dart';
import 'package:aret/features/map/aret_map.dart';
import 'package:aret/features/map/base_colors.dart';
import 'package:aret/features/map/explore.dart';
import 'package:aret/features/map/map_layers.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import 'app_test.dart' show pumpApp;
import 'support/fake_api.dart';
import 'support/fake_kratos.dart';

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
        expect(layer['source'], anyOf(isNull, 'aret'));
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
      await pumpApp(tester, location: '/map', flavor: Flavor.prod, saved: {'ui.language': 'it'});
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
        for (final label in ['Mappa', 'Pianifica', 'Attività', 'Profilo']) {
          expect(find.text(label), findsOneWidget);
        }
        // The navigation switches at wideLayout, as the panels do (MapWithPanel)
        final nav = tester.getRect(find.text('Profilo'));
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
    Rect sheet() => tester.getRect(
      find
          .descendant(of: find.byType(DraggableScrollableSheet), matching: find.byType(Material))
          .first,
    );
    for (final radar in [false, true]) {
      if (radar) {
        await tester.runAsync(() => scope.read(mapLayersProvider.notifier).setRadar(true));
      }
      for (final tab in ['Mappa', 'Pianifica', 'Attività']) {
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
        }
      }
    }
    await scope.read(mapLayersProvider.notifier).setRadar(false);
  });
}

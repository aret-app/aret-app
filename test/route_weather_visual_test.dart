import 'dart:io';
import 'dart:ui' as ui;

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/appearance.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/app/theme.dart';
import 'package:aret/features/weather/rain_along_the_way.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'route_rain_test.dart' show pickWeatherDay;
import 'support/fake_api.dart';
import 'support/weather_trip.dart';

void main() {
  for (final palette in Palette.values) {
    for (final brightness in Brightness.values) {
      testWidgets('Italian route weather · ${palette.name} · ${brightness.name}', (t) async {
        t.platformDispatcher.platformBrightnessTestValue = brightness;
        addTearDown(t.platformDispatcher.clearPlatformBrightnessTestValue);
        addTearDown(t.view.reset);

        await t.runAsync(() async {
          for (final (name, path) in [
            ('Inter', 'assets/fonts/Inter.ttf'),
            ('MaterialIcons', 'fonts/MaterialIcons-Regular.otf'),
          ]) {
            await (FontLoader(name)..addFont(rootBundle.load(path))).load();
          }
        });
        t.view.physicalSize = const Size(410, 900);
        t.view.devicePixelRatio = 1;
        final route = shortTrip();
        final now = DateTime.utc(2026, 12, 25, 7);
        final body = daysFixture(today: now)
          ..['fetched_at'] = now.toIso8601String()
          ..['data'] = {
            'attribution': 'Weather data by Open-Meteo.com',
            'license': 'CC BY 4.0',
            'url': 'https://open-meteo.com',
          };
        sampleTrip(body, firstUtc: 8, count: 9);
        final days = body['days'] as List;
        for (final item in days) {
          (item as Map)['alerts_checked'] = true;
        }
        final windy = days[3] as Map;
        for (final d in windy['departures'] as List) {
          ((d['places'] as List).last as Map)['gusts_kmh'] = 72;
        }
        (days.last as Map)['alerts_checked'] = false;
        final alert = days[2] as Map;
        alert['alerts'] = [
          {
            'date': alert['date'],
            'zone': 'Serchio-Garfagnana-Lima',
            'level': 'yellow',
            'storms': 'yellow',
            'distance_m': 0,
          },
        ];
        final api = FakeApi({
          '/api/weather/v1/route': (_) => (status: 200, body: fixture('route_rain_answer')),
          '/api/weather/v1/route/days': (_) => (status: 200, body: body),
        });
        final key = GlobalKey();
        await t.pumpWidget(
          ProviderScope(
            overrides: [
              weatherNowProvider.overrideWithValue(() => now),
              dioProvider.overrideWithValue(api.dio()),
              appConfigProvider.overrideWithValue(
                const AppConfig(
                  flavor: Flavor.dev,
                  apiBaseUrl: AppConfig.production,
                  weatherAdvice: true,
                ),
              ),
            ],
            child: RepaintBoundary(
              key: key,
              child: MaterialApp(
                debugShowCheckedModeBanner: false,
                theme: lightTheme(palette),
                darkTheme: darkTheme(palette),
                locale: const Locale('it'),
                supportedLocales: const [Locale('it')],
                localizationsDelegates: GlobalMaterialLocalizations.delegates,
                home: Scaffold(
                  body: SingleChildScrollView(child: RainAlongTheWay(route: route)),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
        await t.pumpAndSettle();
        await t.tap(find.text('Meteo sul percorso'));
        await t.pumpAndSettle();
        await t.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
        await t.pumpAndSettle();
        // Optional review artefacts only. Never write screenshots into source control.
        Future<void> save(String name) async {
          await t.pumpAndSettle();
          if (!const bool.fromEnvironment('WEATHER_SCREENSHOTS') ||
              palette != Palette.obsidian ||
              brightness != Brightness.dark) {
            return;
          }
          final boundary = key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
          await t.runAsync(() async {
            final img = await boundary.toImage(pixelRatio: 1);
            final bytes = await img.toByteData(format: ui.ImageByteFormat.png);
            final directory = Directory('build/weather')..createSync(recursive: true);
            File('${directory.path}/$name.png').writeAsBytesSync(bytes!.buffer.asUint8List());
            img.dispose();
          });
        }

        // Relative luminance is unchanged by a luminance-preserving grayscale conversion.
        void checkStatus(String title, IconData icon) {
          final label = find.text(title);
          final fg = t.widget<Text>(label).style!.color!;
          final card = find.ancestor(of: label, matching: find.byType(Container)).first;
          final bg = (t.widget<Container>(card).decoration! as BoxDecoration).color!;
          expect(find.descendant(of: card, matching: find.byIcon(icon)), findsOneWidget);
          final a = fg.computeLuminance() + .05;
          final b = bg.computeLuminance() + .05;
          expect(
            a > b ? a / b : b / a,
            greaterThanOrEqualTo(4.5),
            reason: '$title $palette $brightness',
          );
        }

        final answer = RouteDaysAnswer.fromJson(body);
        await pickWeatherDay(t, answer.days[1]);
        expect(find.text('SUGGERIMENTO ARET'), findsOneWidget);
        expect(find.textContaining('Rientro stimato'), findsOneWidget);
        expect(find.textContaining('Allerta gialla'), findsNothing);
        expect(find.text('Cielo limpido'), findsOneWidget);
        checkStatus('Condizioni meteo favorevoli', Icons.check_circle_outline);
        await save('meteo');
        final details = find.text('Dettagli meteo');
        await t.ensureVisible(details);
        await t.pumpAndSettle();
        await t.tap(details);
        await t.pumpAndSettle();
        expect(find.text('Ritorno'), findsOneWidget);
        expect(find.text('Punto più alto'), findsWidgets);
        await t.ensureVisible(find.text('Tutti i punti'));
        await t.tap(find.text('Tutti i punti'));
        await t.pumpAndSettle();
        expect(find.text('Probabilità %'), findsOneWidget);
        Navigator.of(t.element(find.text('Ritorno'))).pop();
        await t.pumpAndSettle();
        await t.ensureVisible(find.byKey(const ValueKey('weather-date')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const ValueKey('weather-date')));
        await save('giorni');
        for (final d in answer.days) {
          expect(find.byKey(ValueKey(d.date)), findsOneWidget);
        }
        await t.tap(find.byKey(ValueKey(answer.days[2].date)));
        await save('allerta');
        expect(find.textContaining('Allerta gialla'), findsOneWidget);
        expect(find.text('Escursione sconsigliata'), findsOneWidget);
        expect(find.textContaining('Rientro stimato'), findsNothing);
        expect(
          t.getTopLeft(find.textContaining('Allerta gialla')).dy,
          lessThan(t.getTopLeft(find.text('Escursione sconsigliata')).dy),
        );
        await pickWeatherDay(t, answer.days[3]);
        expect(find.text('Escursione sconsigliata'), findsOneWidget);
        expect(find.textContaining('Raffiche 72 km/h al rientro'), findsOneWidget);
        checkStatus('Escursione sconsigliata', Icons.dangerous_outlined);
        await save('raffiche');
        final compare = find.text('Confronta orari');
        await t.ensureVisible(compare);
        await t.pumpAndSettle();
        await t.tap(compare);
        await t.pumpAndSettle();
        expect(find.text('Confronto orari'), findsOneWidget);
        expect(find.textContaining(' → '), findsNothing);
        await t.tap(find.text('Tutti gli orari'));
        await t.pumpAndSettle();
        expect(find.textContaining(' → '), findsNWidgets(answer.days[3].departures.length));
        expect(find.byIcon(Icons.wind_power_outlined), findsWidgets);
        expect(Theme.of(t.element(find.text('Confronto orari'))).brightness, brightness);
        await save('confronto');
        Navigator.of(t.element(find.text('Confronto orari'))).pop();
        await t.pumpAndSettle();
        await pickWeatherDay(t, answer.days.last);
        expect(find.text('Da valutare'), findsOneWidget);
        expect(find.textContaining('Bollettino non verificato'), findsOneWidget);
        expect(find.text('Cielo limpido'), findsOneWidget);
        checkStatus('Da valutare', Icons.warning_amber_outlined);
        await save('incompleto');
        await t.pumpWidget(const SizedBox());
      });
    }
  }
}

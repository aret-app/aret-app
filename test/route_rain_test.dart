import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/recording/position.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:aret/features/weather/hike_exposure.dart' show italianDate;
import 'package:aret/features/weather/rain_along_the_way.dart';
import 'package:aret/features/weather/route_rain.dart';
import 'package:aret/features/weather/time_format.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng;
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';

/// Words that would tell the hiker it will stay dry.
const _dryWords = [
  'dry',
  'no rain',
  'sunny',
  'asciutt',
  'niente pioggia',
  'nessuna pioggia prevista',
  'bel tempo',
  'sereno',
  'sole',
];

void expectNoDryWords(List<String> lines) {
  final text = lines.join(' ').toLowerCase();
  for (final word in _dryWords) {
    expect(text, isNot(contains(word)), reason: word);
  }
}

/// Opens the weather page and lets the fake API answer the next days' request.
Future<void> openPage(WidgetTester tester) async {
  await tester.tap(find.text('Weather on route'));
  for (var i = 0; i < 3; i++) {
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
  }
  await tester.pumpAndSettle();
}

/// Selects a day in the sheet, including when large text requires scrolling.
Future<void> pickWeatherDay(WidgetTester tester, RouteDay day) async {
  final selector = find.byKey(const ValueKey('weather-date'));
  await tester.ensureVisible(selector);
  await tester.tap(selector);
  await tester.pumpAndSettle();
  final row = find.byKey(ValueKey(day.date));
  await tester.ensureVisible(row);
  await tester.pumpAndSettle();
  await tester.tap(row);
  await tester.pumpAndSettle();
}

/// Open the secondary comparison without changing the reference departure.
Future<void> openDepartures(WidgetTester tester) async {
  final details = find.text('Details and departure times');
  await tester.ensureVisible(details);
  await tester.tap(details);
  await tester.pumpAndSettle();
  expect(find.textContaining(' → '), findsNothing);
  await tester.tap(find.text('All departures'));
  await tester.pumpAndSettle();
}

const _tourId = 'node/3140315349~way/299132725';

/// Today's departures from the first with a storm on, moved to start within the hour (times of
/// their passages too): the page's reference departure has a storm and a rain onset whenever the
/// test runs.
void _stormyToday(Map<String, Object?> json, DateTime now) {
  final today = (json['days']! as List).first as Map;
  final departures = (today['departures']! as List).sublist(12);
  final first = DateTime.parse((departures.first as Map)['start']! as String);
  final shift = now.add(const Duration(minutes: 30)).difference(first);
  Object? move(Object? value) => switch (value) {
    final Map<String, Object?> map => {for (final e in map.entries) e.key: move(e.value)},
    final List<Object?> list => [for (final item in list) move(item)],
    final String text when RegExp(r'^\d{4}-\d{2}-\d{2}T').hasMatch(text) => DateTime.parse(
      text,
    ).add(shift).toUtc().toIso8601String(),
    _ => value,
  };
  today['departures'] = move(departures);
}

/// A forecast for one grid cell: [hours] hours from the one holding [from], with the chance
/// [pct] gives for each (by index) and a storm where [storm] says.
ForecastAnswer cell(
  double lon,
  double lat,
  DateTime from, {
  int hours = 24,
  num Function(int hour)? pct,
  bool Function(int hour)? storm,
  bool stale = false,
}) {
  final hour = DateTime.utc(from.year, from.month, from.day, from.hour);
  // As weather-svc: an hour's values cover the hour before its time
  final first = hour == from ? hour : hour.add(const Duration(hours: 1));
  return ForecastAnswer(
    lon: lon,
    lat: lat,
    hours: [
      for (var i = 0; i < hours; i++)
        ForecastHour(
          time: first.add(Duration(hours: i)),
          precipitationMm: 0,
          probabilityPct: pct?.call(i) ?? 10,
          storm: storm?.call(i) ?? false,
        ),
    ],
    status: stale ? ForecastStatus.stale : ForecastStatus.ok,
    fetchedAt: DateTime.utc(2026, 12, 2, 6),
    stale: stale,
    data: const Credit(
      attribution: 'Weather data by Open-Meteo.com',
      license: 'CC BY 4.0',
      url: 'https://open-meteo.com',
    ),
  );
}

class _Walking extends FreeRecorder {
  @override
  RecordingState build() => (
    recording: true,
    points: 0,
    error: null,
    id: 'r1',
    route: (kind: 'tour', ref: _tourId),
    title: null,
    end: null,
  );
}

void main() {
  final route = RouteView.fromTour(TourDetailAnswer.fromJson(fixture('tour_detail_answer')).tour);
  final server = RouteRainAnswer.fromJson(fixture('route_rain_answer'));
  RouteRainAnswer with_(Map<String, Object?> changes) =>
      RouteRainAnswer.fromJson({...server.toJson(), ...changes});
  const real = {
    'attribution': 'Weather data by Open-Meteo.com',
    'license': 'CC BY 4.0',
    'url': 'https://open-meteo.com',
  };
  const alert = {
    'date': '2026-12-02',
    'zone': 'Serchio-Garfagnana-Lima',
    'level': 'orange',
    'storms': 'orange',
    'landslides': 'yellow',
    'distance_m': 0,
  };

  test('the rain request carries the route, now, the CAI pace and the card\'s numbers', () {
    final body = rainRequest(route, DateTime.utc(2026, 12, 2, 10)).toJson();
    final points = body['points']! as List;
    expect(points, hasLength(route.samples.length));
    expect(points.first, [
      closeTo(route.positions.first.longitude, 1e-6),
      closeTo(route.positions.first.latitude, 1e-6),
      closeTo(route.samples.first.ele, 0.05),
    ]);
    expect(body['start'], '2026-12-02T10:00:00.000Z');
    expect(body['pace'], 1);
    expect(body['walking_min'], 330);
    expect(body['length_m'], 7974);
  });

  group('the summary', () {
    test('rain likely before a storm risk: both, rain first, with time and km', () {
      final lines = rainSummary(server);
      expect(lines[0], 'Rain likely from ${clock(server.rainLikelyFrom!.arrival)}, at km 3.5');
      expect(lines[1], 'Storm risk from ${clock(server.stormRiskFrom!.arrival)}, at km 6.0');
      final italian = rainSummary(server, italian: true);
      expect(
        italian[0],
        'Pioggia probabile dalle ${clock(server.rainLikelyFrom!.arrival)}, al km 3,5',
      );
      expect(
        italian[1],
        'Rischio temporali dalle ${clock(server.stormRiskFrom!.arrival)}, al km 6,0',
      );
      expectNoDryWords([...lines, ...italian]);
    });

    test('a storm risk not later than the rain comes first, alone', () {
      final storm = with_({'storm_risk_from': server.rainLikelyFrom!.toJson()});
      final lines = rainSummary(storm, italian: true);
      final overview = rainSummary(server, italian: true, compact: true);
      expect(overview.where((s) => s.startsWith('Rischio temporali')), hasLength(1));
      expect(overview.where((s) => s.startsWith('Pioggia probabile')), hasLength(1));
      expect(lines.first, startsWith('Rischio temporali dalle'));
      expect(lines.where((line) => line.startsWith('Pioggia probabile')), isEmpty);
      expect(lines.where((line) => line.startsWith('Rischio temporali')), hasLength(1));
    });

    test('neither: none likely until the end, with the forecast\'s time', () {
      final calm = with_({'rain_likely_from': null, 'storm_risk_from': null, 'data': real});
      final at = clock(calm.fetchedAt!);
      expect(rainSummary(calm), ['No likely rain forecast until the end (forecast of $at)']);
      expect(rainSummary(calm, italian: true), [
        'Nessuna pioggia probabile prevista fino all’arrivo (previsione delle $at)',
      ]);
      expect(rainSummary(calm, italian: true, compact: true), ['Pioggia non probabile']);
      expectNoDryWords(rainSummary(calm));
    });

    test('past the forecast: only the part covered, and says the end is not', () {
      final beyond = with_({
        'rain_likely_from': null,
        'storm_risk_from': null,
        'beyond_forecast': true,
      });
      final lines = rainSummary(beyond, italian: true);
      expect(lines.first, contains('nel tratto coperto dalla previsione'));
      expect(lines, contains('L’ultimo tratto del percorso non è coperto dalla previsione'));
      expect(rainSummary(beyond), contains('The last part of the route is past the forecast'));
      expectNoDryWords([...lines, ...rainSummary(beyond)]);
    });

    test('unavailable: the placeholder, nothing that reads as no rain', () {
      for (final change in [
        {'status': 'unavailable', 'reason': 'budget'},
        {
          'samples': [
            for (final s in server.samples)
              {...s.toJson(), 'probability_pct': null, 'precipitation_mm': null},
          ],
        },
      ]) {
        final none = with_({
          ...change,
          'rain_likely_from': null,
          'storm_risk_from': null,
          'data': real,
        });
        expect(rainSummary(none), ['Weather unavailable right now · try again later']);
        expect(rainSummary(none, italian: true), [
          'Meteo non disponibile al momento · riprova più tardi',
        ]);
        expectNoDryWords([...rainSummary(none), ...rainSummary(none, italian: true)]);
      }
    });

    test('outdated without rain: the outdated line with its time, never "none likely"', () {
      final old = with_({
        'status': 'stale',
        'stale': true,
        'rain_likely_from': null,
        'storm_risk_from': null,
        'data': real,
      });
      final at = clock(old.fetchedAt!);
      expect(rainSummary(old), ['Outdated forecast · updated at $at']);
      expect(rainSummary(old, italian: true), ['Previsione non aggiornata · aggiornata alle $at']);
      expectNoDryWords([...rainSummary(old), ...rainSummary(old, italian: true)]);
      expect(rainSummary(old).join(), isNot(contains('No likely rain')));
    });

    test('outdated, demo and alerts each get a short line', () {
      final answer = with_({
        'stale': true,
        'alerts': [alert],
        'alerts_checked': true,
      });
      final at = clock(answer.fetchedAt!);
      expect(
        rainSummary(answer),
        containsAll(['DEMO DATA, not real weather', 'Outdated forecast · updated at $at']),
      );
      expect(
        rainSummary(answer, italian: true),
        containsAll([
          'DEMO: dati meteo simulati',
          'Previsione non aggiornata · aggiornata alle $at',
          'Allerta arancione (temporali, frane) – Serchio-Garfagnana-Lima, mer 2 dic',
        ]),
      );
      expect(
        rainSummary(answer),
        contains('Orange alert (storms, landslides) – Serchio-Garfagnana-Lima, Wed 2 Dec'),
      );
      expect(rainSummary(with_({'data': real})), isNot(contains('DEMO DATA, not real weather')));
    });
  });

  test('the part left starts at the route point nearest the hiker', () {
    expect(nearestPoint(route, route.positions[20]), 20);
    final near = LatLng(route.positions[40].latitude + 0.00005, route.positions[40].longitude);
    expect(nearestPoint(route, near), 40);
    final samples = route.samples;
    expect(
      remainingShare(route, 20),
      closeTo((samples.last.distance - samples[20].distance) / samples.last.distance, 1e-9),
    );
    expect(remainingShare(route, 0), 1);
  });

  test('a distance along the route becomes a point between two samples', () {
    final samples = route.samples;
    final perCard = route.lengthM / (samples.last.distance - samples.first.distance);
    final half = (samples[3].distance + samples[4].distance) / 2;
    final at = whereOnRoute(route, half * perCard)!;
    final a = route.positions[3];
    final b = route.positions[4];
    expect(at.latitude, closeTo((a.latitude + b.latitude) / 2, 1e-9));
    expect(at.longitude, closeTo((a.longitude + b.longitude) / 2, 1e-9));
    // Counted from where the part left starts
    expect(whereOnRoute(route, 0, from: 10), route.positions[10]);
    expect(whereOnRoute(route, 1e9), route.positions.last);
    expect(forecastPlaces(route), [route.positions.first, route.positions.last]);
    // With weather-svc's cells: exactly their centres, so every point has its own cell
    expect(forecastPlaces(route, server), [
      const LatLng(44.0055, 10.3569),
      const LatLng(44.0685, 10.3687),
    ]);
  });

  group('worked out on the phone', () {
    final start = DateTime.utc(2026, 12, 2, 10);
    final here = route.positions.first;

    test('as weather-svc: DIN arrivals to the card\'s time, chance from 50 %, storms', () {
      // 11:00–12:00 has rain likely, 12:00–13:00 a storm
      final cells = [
        cell(
          here.longitude,
          here.latitude,
          start,
          pct: (h) => h == 2 ? 80 : 10,
          storm: (h) => h == 3,
        ),
      ];
      final answer = localRouteRain(
        route: route,
        from: 0,
        start: start,
        cells: cells,
        first: with_({
          'alerts': [alert],
          'alerts_checked': true,
        }),
      );
      expect(answer.durationMin, 330);
      expect(answer.samples.first.arrival, start);
      expect(answer.samples.last.arrival.difference(start).inMinutes, inInclusiveRange(329, 330));
      expect(answer.samples.last.distanceM, 7974);
      expect(answer.samples[1].distanceM, 500);
      final rain = answer.rainLikelyFrom!;
      expect(rain.arrival.isAfter(DateTime.utc(2026, 12, 2, 11)), isTrue);
      expect(rain.arrival.isAfter(DateTime.utc(2026, 12, 2, 12)), isFalse);
      final storm = answer.stormRiskFrom!;
      expect(storm.arrival.isAfter(DateTime.utc(2026, 12, 2, 12)), isTrue);
      expect(storm.arrival.isAfter(DateTime.utc(2026, 12, 2, 13)), isFalse);
      expect(answer.beyondForecast, isFalse);
      expect(answer.alerts.single.zone, 'Serchio-Garfagnana-Lima');
      expect(answer.data.attribution, 'Weather data by Open-Meteo.com');
      expect(answer.alertsData.attribution, server.alertsData.attribution);
    });

    test('the part left: from the nearest point, its share of the card\'s time', () {
      final from = nearestPoint(route, route.positions[80]);
      final share = remainingShare(route, from);
      final answer = localRouteRain(
        route: route,
        from: from,
        start: start,
        cells: [cell(here.longitude, here.latitude, start)],
        first: server,
      );
      expect(answer.durationMin, (330 * share / 5).round() * 5);
      expect(answer.samples.last.distanceM, (7974 * share).round());
      expect(answer.samples.last.arrival.difference(start).inMinutes, closeTo(330 * share, 1));
      expect(answer.rainLikelyFrom, isNull);
      expect(rainSummary(answer).first, startsWith('No likely rain forecast until the end'));
    });

    test('arrivals past the cached hours have no values and say so', () {
      final answer = localRouteRain(
        route: route,
        from: 0,
        start: start,
        cells: [cell(here.longitude, here.latitude, start, hours: 3)],
        first: server,
      );
      expect(answer.beyondForecast, isTrue);
      expect(answer.samples.last.probabilityPct, isNull);
    });
  });

  test('forecast cells: once, then after 3 hours or when the walk outlasts them', () async {
    final now = DateTime.utc(2026, 12, 2, 10);
    var calls = 0;
    var fail = false;
    final cache = ForecastCache((place) async {
      calls++;
      if (fail) throw Exception('no signal');
      // Two places in the same grid cell
      return cell(10.35, place.latitude > 44.5 ? 44.7 : 44.1, now);
    });
    final places = [const LatLng(44.05, 10.3), const LatLng(44.06, 10.3), const LatLng(44.8, 10.3)];
    final until = now.add(const Duration(hours: 6));
    expect(await cache.forPlaces(places, now: now, until: until), hasLength(2));
    expect(calls, 3);
    await cache.forPlaces(places, now: now.add(const Duration(hours: 2)), until: until);
    expect(calls, 3, reason: 'cached');
    await cache.forPlaces(places, now: now, until: now.add(const Duration(hours: 30)));
    expect(calls, 6, reason: 'the walk ends after the last hour');
    fail = true;
    final kept = await cache.forPlaces(
      places,
      now: now.add(const Duration(hours: 3)),
      until: until,
    );
    expect(calls, 9, reason: '3 hours old');
    expect(kept, hasLength(2), reason: 'without signal the cells stay');
  });

  test('the map marks: rain and storm where the answer says', () {
    final marks = weatherMarks(route, server, italian: true);
    expect([for (final m in marks) (m.storm, m.label)], [(false, 'pioggia'), (true, 'temporale')]);
    expect(marks.first.at, whereOnRoute(route, 3500));
  });

  Future<FakeApi> panel(
    WidgetTester tester, {
    DateTime? now,
    bool walking = false,
    bool production = false,
    bool? advice,
    List<List<WeatherMark>>? marks,
    Map<String, Object?> change = const {},
    int? days,
    void Function(Map<String, Object?> json)? daysChange,
  }) async {
    Map<String, Object?> daysBody() {
      if (days != null && days != 200) return {'title': 'Unavailable', 'status': days};
      final json = daysFixture(
        today: now == null ? null : DateTime.parse('${italianDate(now)}T00:00:00Z'),
      )..['data'] = real;
      for (final day in json['days']! as List) {
        (day as Map<String, Object?>)['alerts_checked'] = true;
      }
      json['fetched_at'] = (now ?? DateTime.now()).toUtc().toIso8601String();
      daysChange?.call(json);
      return json;
    }

    final api = FakeApi({
      '/api/weather/v1/route': (_) => (
        status: 200,
        body: {
          ...fixture('route_rain_answer'),
          if (now != null) 'fetched_at': now.toIso8601String(),
          'alerts': [alert],
          'alerts_checked': true,
          ...change,
        },
      ),
      '/api/weather/v1/route/days': (_) => (status: days ?? 200, body: daysBody()),
      '/api/weather/v1/forecast': (request) => (
        status: 200,
        body: cell(10.35, 44.1, DateTime.now().toUtc(), pct: (h) => h == 1 ? 90 : 10).toJson(),
      ),
    });
    final container = ProviderContainer(
      overrides: [
        if (now != null) weatherNowProvider.overrideWithValue(() => now),
        dioProvider.overrideWithValue(api.dio()),
        appConfigProvider.overrideWithValue(
          AppConfig(
            flavor: production ? Flavor.prod : Flavor.dev,
            apiBaseUrl: production ? AppConfig.localStack : AppConfig.production,
            weatherAdvice: advice ?? !production,
          ),
        ),
        if (walking) recordingProvider.overrideWith(_Walking.new),
      ],
    );
    addTearDown(container.dispose);
    if (walking) container.read(userPositionProvider.notifier).update(route.positions[40]);
    tester.view.physicalSize = const Size(900, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: RainAlongTheWay(
                route: route,
                recordingRoute: (kind: 'tour', ref: _tourId),
                onMarks: marks?.add,
              ),
            ),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pump();
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    return api;
  }

  testWidgets('the panel: one status line, short lines, details and credits on the weather page', (
    tester,
  ) async {
    // CI run 51861151412: still 25 December UTC, already 26 December in Italy.
    final now = DateTime.utc(2026, 12, 25, 23, 0, 53);
    expect(italianDate(now), '2026-12-26');
    final marks = <List<WeatherMark>>[];
    final api = await panel(
      tester,
      now: now,
      marks: marks,
      change: {
        'alerts': [
          {...alert, 'date': italianDate(now)},
        ],
      },
      daysChange: (json) {
        _stormyToday(json, now);
        final today = RouteDaysAnswer.fromJson(json).days.first;
        expect(today.date, '2026-12-26');
        expect(italianDate(today.departures.first.start), today.date);
      },
    );
    expect(api.requests.single.uri.path, '/api/weather/v1/route');
    expect(jsonBody(api.requests.single)['pace'], 1);
    // The status line in full, with time and km, in the warning colour and with its icon
    final rain = find.textContaining('Rain likely from');
    expect(rain, findsOneWidget);
    expect(
      tester.widget<Text>(rain).style?.color,
      Theme.of(tester.element(rain)).colorScheme.error,
    );
    expect(find.byIcon(Icons.umbrella_outlined), findsOneWidget);
    expect(find.textContaining('Storm risk from'), findsOneWidget);
    expect(find.text('DEMO DATA, not real weather'), findsOneWidget);
    expect(find.textContaining('Orange alert · storms · landslides'), findsOneWidget);
    // Slim: no credits or arrivals in the panel
    expect(find.textContaining('Protezione Civile'), findsNothing);
    expect(marks.last, hasLength(2));

    await openPage(tester);
    expect(find.text('Weather on route'), findsOneWidget);
    // Each thing once on the page, without opening anything: the rain and storm lines, the alert
    expect(find.textContaining('Rain likely from'), findsOneWidget);
    expect(find.textContaining('Storm risk from'), findsOneWidget);
    expect(find.textContaining('Serchio-Garfagnana-Lima'), findsOneWidget);
    // Both answers were fetched at the same instant, even with samples open.
    expect(find.text('Rain if leaving now'), findsOneWidget);
    await tester.ensureVisible(find.text('Rain if leaving now'));
    await tester.tap(find.text('Rain if leaving now'));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('All points'));
    await tester.tap(find.text('All points'));
    await tester.pumpAndSettle();
    expect(find.text('Fetched ${dayAndClock(now)}'), findsOneWidget);
    expect(find.textContaining('Updated at'), findsNothing);
    expect(find.textContaining('mm/h'), findsWidgets);
    await tester.ensureVisible(find.text('Sources and limits'));
    await tester.tap(find.text('Sources and limits'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Weather data by Open-Meteo.com'), findsOneWidget);
    // The credit, and the alert's source
    expect(find.textContaining('Protezione Civile'), findsWidgets);
    expect(find.textContaining('CAI pace'), findsOneWidget);
    expect(find.textContaining('does not rule out rain'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('production drops demo data and map marks', (tester) async {
    final marks = <List<WeatherMark>>[];
    await panel(tester, production: true, marks: marks);
    expect(marks.last, isEmpty);
    expect(find.textContaining('DEMO'), findsNothing);
    expect(find.text(weatherUnavailable()), findsOneWidget);
  });
  testWidgets('missing probabilities do not become zero in the route page', (tester) async {
    await panel(
      tester,
      daysChange: (json) {
        for (final d in ((json['days']! as List)[1] as Map)['departures'] as List) {
          (d as Map)['max_probability_pct'] = null;
          for (final p in d['places'] as List) {
            (p as Map)['probability_pct'] = null;
          }
        }
      },
    );
    await openPage(tester);
    await pickWeatherDay(tester, RouteDaysAnswer.fromJson(daysFixture()).days[1]);
    expect(find.text('Favourable weather conditions'), findsNothing);
    expect(find.textContaining('Estimated return'), findsNothing);
    expect(find.textContaining('Indicative window'), findsNothing);
    await openDepartures(tester);
    final points = find.text('Point forecasts');
    await tester.ensureVisible(points);
    await tester.pumpAndSettle();
    await tester.tap(points);
    await tester.pumpAndSettle();
    expect(find.text('—'), findsWidgets);
    expect(find.text('0%'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('a storm first: its line in full on the card, no rain line', (tester) async {
    final server = RouteRainAnswer.fromJson(fixture('route_rain_answer'));
    await panel(tester, change: {'storm_risk_from': server.rainLikelyFrom!.toJson()});
    final storm = find.textContaining('Storm risk from');
    expect(storm, findsOneWidget);
    expect(tester.widget<Text>(storm).data, endsWith(', at km 3.5'));
    expect(find.byIcon(Icons.thunderstorm_outlined), findsOneWidget);
    expect(find.textContaining('Rain likely'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('walking: the part left every 15 minutes, on the phone, no route request', (
    tester,
  ) async {
    final marks = <List<WeatherMark>>[];
    final api = await panel(tester, walking: true, marks: marks);
    final paths = [for (final r in api.requests) r.uri.path];
    // One answer from the server (with the alerts), then the forecast of the route's places
    expect(paths.where((p) => p == '/api/weather/v1/route'), hasLength(1));
    expect(paths.where((p) => p == '/api/weather/v1/forecast'), hasLength(2));
    // The local answer: rain likely in the next hour but one, the server's alerts kept
    expect(find.textContaining('Rain likely from'), findsOneWidget);
    expect(find.textContaining('Storm risk'), findsNothing);
    expect(find.textContaining('Orange alert'), findsOneWidget);
    expect(marks.last.single.storm, isFalse);
    final before = api.requests.length;
    final updates = marks.length;
    for (var i = 0; i < 4; i++) {
      await tester.pump(refreshEvery);
      await tester.pump();
    }
    expect(api.requests.length, before, reason: 'an hour of walking, no server call');
    expect(marks.length, updates + 4, reason: 'worked out again every 15 minutes');

    await tester.tap(find.text('Weather on route'));
    await tester.pumpAndSettle();
    expect(find.text('Weather on route'), findsOneWidget);
    await tester.ensureVisible(find.text('Data, sources and limits'));
    await tester.tap(find.text('Data, sources and limits'));
    await tester.pumpAndSettle();
    expect(find.textContaining('for the rest of the route from its point nearest'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  /// Every text on screen, for the wording rules.
  List<String> texts(WidgetTester tester) => [
    for (final t in tester.widgetList<Text>(find.byType(Text))) t.data ?? '',
  ];

  testWidgets('the Meteo page: one request for five days, departures and conditions', (
    tester,
  ) async {
    final api = await panel(tester);
    Iterable<String> days() =>
        api.requests.map((r) => r.uri.path).where((p) => p == '/api/weather/v1/route/days');
    expect(days(), isEmpty, reason: 'asked only when the page opens');
    await openPage(tester);
    expect(days(), hasLength(1), reason: 'one request instead of one per departure');
    expect(api.requests.where((r) => r.uri.path == '/api/weather/v1/route'), hasLength(1));
    expect(jsonBody(api.requests.last)['walking_min'], 330);

    final tomorrow = RouteDaysAnswer.fromJson(daysFixture()).days[1];
    await pickWeatherDay(tester, tomorrow);
    expect(find.textContaining(' → '), findsNothing);
    expect(find.textContaining('Estimated return'), findsNothing);
    expect(find.textContaining('Sampled points only'), findsOneWidget);
    expect(find.textContaining('alert'), findsNothing);
    final reference = tester.widget<Text>(find.textContaining('Starting at ')).data!;
    final first = tomorrow.departures.first;
    await openDepartures(tester);
    if (reference != 'Starting at ${clock(first.start)}') {
      final row = find.text('${clock(first.start)} → ${clock(first.end)}');
      await tester.ensureVisible(row);
      await tester.pumpAndSettle();
      await tester.tap(row);
      await tester.pumpAndSettle();
    }
    final points = find.text('Point forecasts');
    await tester.ensureVisible(points);
    await tester.pumpAndSettle();
    await tester.tap(points);
    await tester.pumpAndSettle();

    expect(find.text('${clock(first.start)} → ${clock(first.end)}'), findsOneWidget);
    expect(find.textContaining(' → '), findsNWidgets(31));
    // The conditions at the start, the high point and the return of the first departure
    expect(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('High point')),
      findsOneWidget,
    );
    expect(find.textContaining('1853 m'), findsOneWidget);
    final high = first.places[1];
    expect(find.text('${high.temperatureC!.round()} °C'), findsWidgets);
    expect(find.textContaining('0 °C at 2600 m'), findsWidgets);
    expect(find.textContaining('gusts'), findsWidgets);
    // Another departure: its own numbers
    final later = tomorrow.departures[8];
    await tester.ensureVisible(find.text('${clock(later.start)} → ${clock(later.end)}'));
    await tester.tap(find.text('${clock(later.start)} → ${clock(later.end)}'));
    await tester.pumpAndSettle();
    expect(find.textContaining('starting at ${clock(later.start)}'), findsOneWidget);
    Navigator.of(tester.element(find.text('Compare departures'))).pop();
    await tester.pumpAndSettle();
    expect(find.text(reference), findsOneWidget);
    expectNoDryWords(texts(tester));
    Navigator.of(tester.element(find.text('Sources and limits'))).pop();
    await tester.pumpAndSettle();
    await openPage(tester);
    expect(days(), hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('day-specific bulletin takes priority and only shows the provided date', (
    tester,
  ) async {
    await panel(
      tester,
      daysChange: (json) {
        final days = json['days'] as List;
        final second = days[1] as Map;
        second['alerts'] = [
          {...alert, 'date': second['date']},
        ];
        (days.last as Map)['alerts_checked'] = false;
        // A missing bulletin cannot cancel a measured veto.
        for (final d in (days.last as Map)['departures'] as List) {
          ((d['places'] as List).last as Map)['gusts_kmh'] = 72;
        }
      },
    );
    await openPage(tester);
    final days = RouteDaysAnswer.fromJson(daysFixture()).days;
    await pickWeatherDay(tester, days[1]);
    expect(find.textContaining('Orange alert'), findsOneWidget);
    expect(find.textContaining(day(DateTime.parse(days[1].date))), findsWidgets);
    expect(find.textContaining('Bulletin ›'), findsNothing);
    expect(find.textContaining('Protezione Civile'), findsWidgets);
    expect(find.text('Hike not recommended'), findsOneWidget);
    expect(find.textContaining('Estimated return'), findsNothing);
    await pickWeatherDay(tester, days.last);
    expect(find.textContaining('Orange alert'), findsNothing);
    expect(find.textContaining('Bulletin not verified'), findsOneWidget);
    expect(find.text('Hike not recommended'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('outdated days never show a suggested start', (tester) async {
    await panel(tester, daysChange: (json) => json['stale'] = true);
    await openPage(tester);
    await pickWeatherDay(tester, RouteDaysAnswer.fromJson(daysFixture()).days[1]);
    expect(find.text('Outdated forecast'), findsOneWidget);
    expect(find.text('Needs assessment'), findsOneWidget);
    expect(find.textContaining('Estimated return'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no forecast for the next days: the placeholder, the credits still there', (
    tester,
  ) async {
    await panel(tester, days: 503);
    await openPage(tester);
    expect(find.text('Daily alerts unavailable'), findsOneWidget);
    expect(find.text('Weather unavailable right now · try again later'), findsOneWidget);
    expect(find.textContaining('Estimated return'), findsNothing);
    expect(find.textContaining('Protezione Civile'), findsWidgets);
    expectNoDryWords(texts(tester));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('the card: unavailable or no answer shows the placeholder; outdated its time', (
    tester,
  ) async {
    await panel(tester, change: {'status': 'unavailable', 'reason': 'provider', 'data': real});
    expect(find.text('Weather unavailable right now · try again later'), findsOneWidget);
    expect(find.byIcon(Icons.cloud_off_outlined), findsOneWidget);
    expectNoDryWords(texts(tester));
    await tester.pumpWidget(const SizedBox());

    await panel(
      tester,
      change: {
        'status': 'stale',
        'stale': true,
        'rain_likely_from': null,
        'storm_risk_from': null,
        'data': real,
      },
    );
    expect(find.textContaining('Outdated forecast · updated at'), findsOneWidget);
    expect(find.textContaining('No likely rain'), findsNothing);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('no answer at all (no signal): the placeholder on the card', (tester) async {
    final api = FakeApi({});
    final container = ProviderContainer(overrides: [dioProvider.overrideWithValue(api.dio())]);
    addTearDown(container.dispose);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(child: RainAlongTheWay(route: route)),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    expect(find.text('Weather unavailable right now · try again later'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('departures without a whole forecast say so, never a bare low chance', (
    tester,
  ) async {
    await panel(
      tester,
      daysChange: (json) {
        for (final day in json['days']! as List) {
          final departures = (day as Map<String, Object?>)['departures']! as List;
          for (final (i, d) in departures.indexed) {
            final departure = d as Map<String, Object?>;
            departure['rain_likely_from'] = null;
            departure['storm_risk_from'] = null;
            if (i == 0) departure['covered'] = false;
            if (i == 2) {
              departure['status'] = 'unavailable';
              departure['reason'] = 'beyond_horizon';
              departure['max_probability_pct'] = null;
            }
          }
        }
      },
    );
    await openPage(tester);
    final answer = RouteDaysAnswer.fromJson(daysFixture());
    await pickWeatherDay(tester, answer.days[1]);
    await openDepartures(tester);
    expect(find.textContaining('Partial forecast'), findsOneWidget);
    expect(find.text('— · No forecast'), findsOneWidget);
    expectNoDryWords(texts(tester));
    await tester.pumpWidget(const SizedBox());
  });
}

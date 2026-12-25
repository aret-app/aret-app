/// Rain along the way: one line on the route card (when rain is likely or a storm is a risk, and
/// where), the Protezione Civile alerts, and a separate weather page. While the hiker walks the
/// route it is worked out again every 15 minutes, on the phone, for the part left.
///
/// Wording is a safety rule: "rain likely", "storm risk", with the forecast's time; never anything
/// that promises it will stay dry.
library;

import 'dart:async';
import 'dart:math' show max, min;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng;
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/language.dart';
import '../../app/minimal.dart';
import '../../app/providers.dart';
import '../recording/free_recording.dart';
import '../recording/position.dart';
import '../route/format.dart';
import '../route/route_view.dart';
import 'exposure.dart';
import 'route_rain.dart';
import 'time_format.dart';

part 'route_forecast.dart';

/// How often the rain along the way is worked out again while walking.
const refreshEvery = Duration(minutes: 15);

/// Whether the answer is the backend's made-up demo weather (`WEATHER_DEMO`).
bool isDemo(Credit credit) => credit.attribution.startsWith('DEMO');

/// A spot on the route drawn on the map: where rain becomes likely or a storm is a risk.
typedef WeatherMark = ({LatLng at, bool storm, String label});

/// The storm comes first when it is not later than the rain.
bool _stormFirst(RouteRainAnswer answer) {
  final storm = answer.stormRiskFrom;
  final rain = answer.rainLikelyFrom;
  return storm != null && (rain == null || storm.distanceM <= rain.distanceM);
}

String _rainLine(RouteMoment moment, bool italian) => italian
    ? 'Pioggia probabile dalle ${clock(moment.arrival)}, al km ${_km(moment.distanceM, italian)}'
    : 'Rain likely from ${clock(moment.arrival)}, at km ${_km(moment.distanceM, italian)}';

String _stormLine(RouteMoment moment, bool italian) => italian
    ? 'Rischio temporali dalle ${clock(moment.arrival)}, al km ${_km(moment.distanceM, italian)}'
    : 'Storm risk from ${clock(moment.arrival)}, at km ${_km(moment.distanceM, italian)}';

String _km(num metres, bool italian) => km(metres, italian: italian).split(' ').first;

/// The placeholder when there is no forecast (weather-svc's `unavailable`, an error, no data):
/// never a line that could read as "no rain".
String weatherUnavailable({bool italian = false}) => italian
    ? 'Meteo non disponibile al momento · riprova più tardi'
    : 'Weather unavailable right now · try again later';

/// The line for an outdated forecast, with the time it was fetched.
String staleLine(DateTime? fetchedAt, {bool italian = false}) => switch (fetchedAt) {
  final at? =>
    italian
        ? 'Previsione non aggiornata · aggiornata alle ${clock(at)}'
        : 'Outdated forecast · updated at ${clock(at)}',
  null => italian ? 'Previsione non aggiornata' : 'Outdated forecast',
};

/// No sample has a forecast, or weather-svc says so.
bool _unavailable(RouteRainAnswer answer) =>
    isUnavailable(answer.status) || answer.samples.every((s) => s.probabilityPct == null);

/// The forecast has a chance for every point of the route.
bool _complete(RouteRainAnswer answer) =>
    answer.samples.isNotEmpty &&
    !answer.beyondForecast &&
    answer.samples.every((sample) => sample.probabilityPct != null);

String _level(AlertLevel level, bool italian) => switch (level) {
  AlertLevelKnown(value: AlertLevelValue.yellow) => italian ? 'gialla' : 'yellow',
  AlertLevelKnown(value: AlertLevelValue.orange) => italian ? 'arancione' : 'orange',
  AlertLevelKnown(value: AlertLevelValue.red) => italian ? 'rossa' : 'red',
  AlertLevelUnknown(:final rawValue) => rawValue,
};

/// The hazards an alert names, each with its level.
List<(String, AlertLevel)> _hazards(RouteAlert alert, bool italian) => [
  if (alert.storms case final level?) (italian ? 'temporali' : 'storms', level),
  if (alert.floods case final level?) (italian ? 'alluvioni' : 'floods', level),
  if (alert.landslides case final level?) (italian ? 'frane' : 'landslides', level),
];

String _alertDay(RouteAlert alert, bool italian) => switch (DateTime.tryParse(alert.date)) {
  final date? => day(date, italian: italian),
  null => alert.date,
};

/// One alert in one short line: level, hazards, zone, day.
String alertLine(RouteAlert alert, {bool italian = false}) {
  final hazards = _hazards(alert, italian).map((h) => h.$1).join(', ');
  final level = _level(alert.level, italian);
  final head = italian ? 'Allerta $level' : '${level[0].toUpperCase()}${level.substring(1)} alert';
  return '$head${hazards.isEmpty ? '' : ' ($hazards)'} – ${alert.zone}, '
      '${_alertDay(alert, italian)}';
}

/// How far an alert's zone is from the route, if it is not on it.
String? _alertAway(RouteAlert alert, bool italian) => alert.distanceM == 0
    ? null
    : italian
    ? 'a ${km(alert.distanceM, italian: true)} dal percorso'
    : '${km(alert.distanceM)} from the route';

/// What the panel says: the status line first (the storm risk or likely rain that comes first,
/// else that none is forecast, with the forecast's time; the placeholder without data; the
/// outdated line, never a "none likely", for old data), then a later storm risk, demo data, what
/// the forecast doesn't cover, an outdated forecast and one line per alert.
List<String> rainSummary(
  RouteRainAnswer answer, {
  bool italian = false,
  bool includeAlerts = true,
  bool includeDemo = true,
  bool compact = false,
}) {
  final rain = answer.rainLikelyFrom;
  final storm = answer.stormRiskFrom;
  final forecast = answer.fetchedAt == null ? '' : clock(answer.fetchedAt!);
  final complete = _complete(answer);
  final unavailable = _unavailable(answer);
  final staleFirst = !unavailable && answer.stale && rain == null && storm == null;
  return [
    if (unavailable)
      weatherUnavailable(italian: italian)
    else if (_stormFirst(answer))
      _stormLine(storm!, italian)
    else if (rain != null)
      _rainLine(rain, italian)
    else if (staleFirst)
      staleLine(answer.fetchedAt, italian: italian)
    else if (compact)
      italian
          ? 'Pioggia non probabile${complete ? "" : " nel tratto coperto"}'
          : 'Rain unlikely${complete ? "" : " on the covered section"}'
    else if (complete)
      italian
          ? 'Nessuna pioggia probabile prevista fino all’arrivo (previsione delle $forecast)'
          : 'No likely rain forecast until the end (forecast of $forecast)'
    else
      italian
          ? 'Nessuna pioggia probabile prevista nel tratto coperto dalla previsione '
                '(previsione delle $forecast)'
          : 'No likely rain forecast on the part the forecast covers (forecast of $forecast)',
    if (compact &&
        !unavailable &&
        rain != null &&
        storm != null &&
        storm.distanceM < rain.distanceM)
      _rainLine(rain, italian),
    // A storm after the rain still gets its line: it is the bigger risk
    if (!unavailable && storm != null && !_stormFirst(answer)) _stormLine(storm, italian),
    if (includeDemo && isDemo(answer.data))
      italian ? 'DEMO: dati meteo simulati' : 'DEMO DATA, not real weather',
    if (!unavailable && answer.beyondForecast)
      italian
          ? 'L’ultimo tratto del percorso non è coperto dalla previsione'
          : 'The last part of the route is past the forecast'
    else if (!unavailable && !complete)
      italian ? 'Previsione mancante per parte del percorso' : 'No forecast for part of the route',
    if (answer.stale && !unavailable && !staleFirst) staleLine(answer.fetchedAt, italian: italian),
    if (includeAlerts)
      for (final alert in answer.alerts) alertLine(alert, italian: italian),
  ];
}

/// The spots to draw on the map for [answer], whose distances count from profile sample [from].
List<WeatherMark> weatherMarks(
  RouteView route,
  RouteRainAnswer answer, {
  int from = 0,
  bool italian = false,
}) => [
  if (answer.rainLikelyFrom case final rain?)
    if (whereOnRoute(route, rain.distanceM, from: from) case final at?)
      (at: at, storm: false, label: italian ? 'pioggia' : 'rain'),
  if (answer.stormRiskFrom case final storm?)
    if (whereOnRoute(route, storm.distanceM, from: from) case final at?)
      (at: at, storm: true, label: italian ? 'temporale' : 'storm'),
];

/// The rain along [route] from now, at the standard CAI pace: asked to the server when it opens,
/// then, while a recording of [recordingRoute] runs, worked out on the phone every [refreshEvery]
/// for the part left. [onMarks] gets the spots to draw on the map (none after an error; the
/// screen clears them when the route closes).
class RainAlongTheWay extends ConsumerStatefulWidget {
  const RainAlongTheWay({
    super.key,
    required this.route,
    this.recordingRoute,
    this.onMarks,
    this.onRadar,
  });

  final RouteView route;

  /// Shows the observed radar on the map; offered on the weather page when set.
  final VoidCallback? onRadar;

  /// The route as recordings name it: a recording of it updates the panel.
  final RecordingRoute? recordingRoute;
  final ValueChanged<List<WeatherMark>>? onMarks;

  @override
  ConsumerState<RainAlongTheWay> createState() => _RainAlongTheWayState();
}

class _RainAlongTheWayState extends ConsumerState<RainAlongTheWay> {
  late final _planning = PlanningSession(
    widget.route,
    (request, token) =>
        ref.read(aretApiProvider).weather.routeDays(body: request, cancelToken: token),
  );
  List<RouteAlert> _additionalAlerts = const [];
  final _revision = ValueNotifier(0);
  AsyncValue<RouteRainAnswer> _answer = const AsyncLoading();

  /// The server's answer: its alerts stay with the updates.
  RouteRainAnswer? _first;
  late Future<void> _loading;

  /// Whether [_answer] was worked out on the phone, for the part left.
  bool _local = false;
  DateTime? _updated;
  Timer? _timer;
  late final _cache = ForecastCache(
    (place) =>
        ref.read(aretApiProvider).weather.forecast(lat: place.latitude, lon: place.longitude),
  );

  @override
  void initState() {
    super.initState();
    _loading = _load();
    _follow(_walkingHere(ref.read(recordingProvider)));
  }

  @override
  void dispose() {
    _timer?.cancel();
    _planning.cancel();
    _revision.dispose();
    super.dispose();
  }

  /// A recording of this route runs; a free one (no route, issue #38) never counts.
  bool _walkingHere(RecordingState status) =>
      status.recording && status.route != null && status.route == widget.recordingRoute;

  /// Asks the server for the whole route, setting off now.
  Future<void> _load() async {
    final now = DateTime.now();
    final answer = await AsyncValue.guard(
      () => ref.read(aretApiProvider).weather.routeRain(body: rainRequest(widget.route, now)),
    );
    if (!mounted) return;
    final result = answer.value;
    if (result != null &&
        (isDemo(result.data) || isDemo(result.alertsData)) &&
        !ref.read(appConfigProvider).isDev) {
      _show(
        AsyncError(StateError('Forecast unavailable'), StackTrace.current),
        from: 0,
        at: now,
        local: false,
      );
      return;
    }
    _show(answer, from: 0, at: now, local: false);
    _first = answer.value;
  }

  /// Updates every [refreshEvery] while [walking], and once now; stops otherwise.
  void _follow(bool walking) {
    _timer?.cancel();
    if (walking) _planning.dismiss();
    _timer = walking ? Timer.periodic(refreshEvery, (_) => _update()) : null;
    if (walking) unawaited(_update());
  }

  /// The part left, from the route's point nearest to the hiker, worked out on the phone.
  Future<void> _update() async {
    await _loading;
    // Only after the server could not be reached: the alerts come with its answer
    if (_first == null) await (_loading = _load());
    final first = _first;
    if (!mounted || first == null) return;
    final position = ref.read(userPositionProvider);
    final from = position == null ? 0 : nearestPoint(widget.route, position);
    final now = DateTime.now();
    final share = remainingShare(widget.route, from);
    final cells = await _cache.forPlaces(
      forecastPlaces(widget.route, first),
      now: now,
      until: now.add(Duration(minutes: (widget.route.durationMin * share).ceil())),
    );
    if (!mounted || cells.isEmpty || _timer == null) return;
    final answer = localRouteRain(
      route: widget.route,
      from: from,
      start: now,
      cells: cells,
      first: first,
    );
    if (cells.any((cell) => isDemo(cell.data)) && !ref.read(appConfigProvider).isDev) return;
    _show(AsyncData(answer), from: from, at: now, local: true);
  }

  void _show(
    AsyncValue<RouteRainAnswer> answer, {
    required int from,
    required DateTime at,
    required bool local,
  }) {
    setState(() {
      _answer = answer;
      _updated = at;
      _local = local;
    });
    _revision.value++;
    final value = answer.value;
    widget.onMarks?.call(
      value == null
          ? const []
          : weatherMarks(widget.route, value, from: from, italian: context.italian),
    );
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(recordingProvider.select(_walkingHere), (_, walking) => _follow(walking));
    final value = _answer.value;
    final italian = context.italian;
    final lines = value == null
        ? <String>[]
        : rainSummary(value, italian: italian, includeAlerts: false, compact: true);
    final theme = Theme.of(context);
    final warning =
        value != null &&
        !_unavailable(value) &&
        (value.rainLikelyFrom != null || value.stormRiskFrom != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final alert in [...?value?.alerts, ..._additionalAlerts]) _Alert(alert: alert),
        if (value != null) ...[
          if (!value.alertsChecked)
            Text(
              context.words('Incomplete alert coverage', 'Copertura allerte incompleta'),
              style: Minimal.note(context),
            ),
        ],
        Container(
          decoration: _panel(context),
          padding: const EdgeInsets.symmetric(horizontal: 10),
          child: _Link(
            icon: value == null || _unavailable(value)
                ? Icons.cloud_off_outlined
                : _stormFirst(value)
                ? Icons.thunderstorm_outlined
                : value.rainLikelyFrom != null
                ? Icons.umbrella_outlined
                : Icons.cloud_outlined,
            title: context.words('Weather on route', 'Meteo sul percorso'),
            summary: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                if (value == null)
                  Text(
                    _answer.isLoading
                        ? context.words('Loading…', 'Caricamento…')
                        : weatherUnavailable(italian: italian),
                    style: Minimal.note(context),
                  ),
                for (final line in lines)
                  Text(
                    line,
                    style: warning
                        ? Minimal.label.copyWith(color: theme.colorScheme.error)
                        : Minimal.note(context),
                  ),
              ],
            ),
            onTap: () async {
              final walking = _walkingHere(ref.read(recordingProvider));
              final days = walking ? null : _planning.load();
              // Today's alerts found for other departures join the card's
              unawaited(
                days?.then((answer) {
                  final today = answer.days.firstOrNull?.alerts ?? const <RouteAlert>[];
                  if (!mounted || today.isEmpty) return;
                  setState(
                    () => _additionalAlerts = today
                        .where(
                          (a) => !(_answer.value?.alerts ?? []).any(
                            (b) => alertLine(a) == alertLine(b),
                          ),
                        )
                        .toList(),
                  );
                }, onError: (Object _) {}),
              );
              final radar = await Navigator.of(context).push<bool>(
                MaterialPageRoute(
                  builder: (_) => ValueListenableBuilder(
                    valueListenable: _revision,
                    builder: (context, _, _) => _WeatherPage(
                      route: widget.route,
                      days: days,
                      walking: walking,
                      answer: _answer,
                      updated: _updated,
                      remaining: _local,
                      hasRadar: widget.onRadar != null,
                    ),
                  ),
                ),
              );
              _planning.dismiss();
              if (mounted && radar == true) widget.onRadar?.call();
            },
          ),
        ),
      ],
    );
  }
}

class _Link extends StatelessWidget {
  const _Link({required this.title, required this.onTap, this.trailing, this.icon, this.summary});
  final Widget? summary;
  final IconData? icon;
  final String title;
  final String? trailing;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 48),
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            if (icon != null) ...[
              Icon(icon, color: Theme.of(context).colorScheme.primary),
              const SizedBox(width: 10),
            ],
            Expanded(
              flex: 3,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(title, style: Minimal.label),
                  ?summary,
                ],
              ),
            ),
            if (trailing case final text?)
              Expanded(
                flex: 2,
                child: Text(text, style: Minimal.note(context, 11), textAlign: TextAlign.end),
              ),
            Icon(Icons.chevron_right, size: 16, color: Theme.of(context).colorScheme.primary),
          ],
        ),
      ),
    ),
  );
}

class _Alert extends StatelessWidget {
  const _Alert({required this.alert, this.bulletin});
  final Credit? bulletin;
  final RouteAlert alert;
  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final it = context.italian;
    final level = _level(alert.level, it);
    final head = it ? 'Allerta $level' : '${level[0].toUpperCase()}${level.substring(1)} alert';
    // Alert severity is independent of the selected UI palette.
    final (color, background) = switch (alert.level) {
      AlertLevelKnown(value: AlertLevelValue.red) =>
        dark
            ? (const Color(0xffffb4ab), const Color(0xff4a1816))
            : (const Color(0xff8c1510), const Color(0xffffe8e4)),
      AlertLevelKnown(value: AlertLevelValue.orange) =>
        dark
            ? (const Color(0xffffd3a0), const Color(0xff412d19))
            : (const Color(0xff7c3d00), const Color(0xfffff0d9)),
      AlertLevelKnown(value: AlertLevelValue.yellow) =>
        dark
            ? (const Color(0xffffe898), const Color(0xff3d3411))
            : (const Color(0xff675000), const Color(0xfffff6c6)),
      AlertLevelUnknown() => (
        Theme.of(context).colorScheme.onSurface,
        Theme.of(context).colorScheme.surface,
      ),
    };
    final url = Uri.tryParse(bulletin?.url ?? '');
    final full = bulletin != null;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(full ? 16 : 10),
        color: background,
        border: Border.all(color: color.withValues(alpha: .5)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(Icons.warning_amber_outlined, color: color, size: 20),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  [
                    head,
                    ..._hazards(alert, it).map(
                      (e) => full && e.$2 != alert.level ? '${e.$1} (${_level(e.$2, it)})' : e.$1,
                    ),
                  ].join(' · '),
                  style: Minimal.label.copyWith(color: color, fontSize: full ? 16 : 11),
                ),
              ),
            ],
          ),
          Text(
            [alert.zone, _alertDay(alert, it), ?_alertAway(alert, it)].join(' · '),
            style: Minimal.note(context, full ? 13 : 10).copyWith(color: color),
          ),
          if (full)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('Protezione Civile', style: Minimal.note(context).copyWith(color: color)),
                if (url != null && url.scheme == 'https')
                  TextButton(
                    onPressed: () => launchUrl(url, webOnlyWindowName: '_blank'),
                    child: Text(
                      context.words('Bulletin ›', 'Bollettino ›'),
                      style: Minimal.label.copyWith(color: color),
                    ),
                  ),
              ],
            ),
        ],
      ),
    );
  }
}

class _WeatherPage extends StatelessWidget {
  final RouteView route;

  /// The next days' departures; null while walking (the page is about the part left).
  final Future<RouteDaysAnswer>? days;
  final bool walking;
  const _WeatherPage({
    required this.route,
    required this.days,
    required this.walking,
    required this.answer,
    required this.updated,
    required this.remaining,
    required this.hasRadar,
  });
  final AsyncValue<RouteRainAnswer> answer;
  final DateTime? updated;
  final bool remaining, hasRadar;

  @override
  Widget build(BuildContext context) {
    final value = answer.value;
    final it = context.italian;
    final samples = value?.samples;
    final points = samples == null || samples.isEmpty
        ? null
        : {samples.first, samples[samples.length ~/ 2], samples.last};
    final planning = !walking && !remaining && days != null;
    final shape = switch (route.shape) {
      'loop' => context.words('loop', 'anello'),
      'one way' => context.words('one way', 'sola andata'),
      // The planner's own name for a route back to its start: a loop or an out and back
      'round trip' => context.words('round trip', 'andata e ritorno'),
      _ => context.words('out and back', 'andata e ritorno'),
    };
    return MinimalPage(
      top: 0,
      children: [
        Semantics(
          button: true,
          child: InkWell(
            onTap: () => Navigator.pop(context),
            child: Container(
              alignment: Alignment.centerLeft,
              constraints: const BoxConstraints(minHeight: 48),
              child: Row(
                children: [
                  Icon(Icons.arrow_back, color: Theme.of(context).colorScheme.primary),
                  const SizedBox(width: 10),
                  Flexible(child: Text(context.words('Hike', 'Escursione'), style: Minimal.label)),
                ],
              ),
            ),
          ),
        ),

        Text(
          context.words('Weather on route', 'Meteo sul percorso'),
          style: Minimal.title.copyWith(fontSize: 26, letterSpacing: -1),
        ),
        Text(
          '${km(route.lengthM, italian: it)} · ${hoursMinutes(route.durationMin)} · $shape',
          style: Minimal.note(context, 14),
        ),
        const SizedBox(height: 6),
        if (planning)
          _NextDays(route: route, days: days!, current: value, updated: updated)
        else if (value != null) ...[
          Container(
            margin: const EdgeInsets.symmetric(vertical: 10),
            padding: const EdgeInsets.all(14),
            decoration: _panel(context),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Icon(
                      value.stormRiskFrom != null
                          ? Icons.thunderstorm_outlined
                          : Icons.water_drop_outlined,
                      size: 34,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          for (final (i, line) in rainSummary(
                            value,
                            italian: it,
                            includeAlerts: false,
                            includeDemo: false,
                          ).indexed)
                            Text(line, style: i == 0 ? Minimal.heading : Minimal.label),
                        ],
                      ),
                    ),
                  ],
                ),
                const Divider(),
                Wrap(
                  alignment: WrapAlignment.spaceBetween,
                  spacing: 10,
                  children: [
                    if (value.fetchedAt case final fetched?)
                      Text(
                        context.words(
                          'Forecast of ${dayAndClock(fetched)}',
                          'Previsione del ${dayAndClock(fetched, italian: true)}',
                        ),
                        style: Minimal.note(context, 11),
                      ),
                    if (updated != null)
                      Text(
                        context.words('Data at ${clock(updated!)}', 'Dati alle ${clock(updated!)}'),
                        style: Minimal.note(context, 11),
                      ),
                  ],
                ),
              ],
            ),
          ),
          if (isDemo(value.data))
            Text(
              context.words('DEMO DATA, not real weather', 'DEMO: dati meteo simulati'),
              style: Minimal.label,
            ),
          // Once on the page, in full: what the missing alerts mean
          if (!value.alertsChecked)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Text(
                context.words(
                  'Alerts are not known yet for every day of the hike: no alert here says nothing.',
                  'Le allerte non sono ancora note per tutti i giorni dell’escursione: l’assenza '
                      'di allerte qui non dice nulla.',
                ),
                style: Minimal.label.copyWith(color: Theme.of(context).colorScheme.error),
              ),
            ),
          for (final alert in value.alerts) _Alert(alert: alert, bulletin: value.alertsData),
          const SizedBox(height: 10),
          Text(context.words('Along the route', 'Lungo l’itinerario'), style: Minimal.heading),
          const SizedBox(height: 8),
          if (points != null) ...[
            Container(
              padding: const EdgeInsets.all(12),
              decoration: _panel(context),
              child: LayoutBuilder(
                builder: (context, box) {
                  final stacked = box.maxWidth < MediaQuery.textScalerOf(context).scale(295);
                  final cells = [
                    for (final p in points)
                      Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Column(
                          children: [
                            Text(
                              p == points.first
                                  ? (remaining
                                        ? context.words('Now', 'Adesso')
                                        : context.words('Start', 'Partenza'))
                                  : p == points.last
                                  ? (route.shape == 'one way'
                                        ? context.words('Finish', 'Arrivo')
                                        : context.words('Return', 'Rientro'))
                                  : context.words('On route', 'In cammino'),
                              style: Minimal.label,
                            ),
                            Text(
                              '${clock(p.arrival)} · ${km(p.distanceM, italian: it)}',
                              style: Minimal.note(context),
                            ),
                            const SizedBox(height: 5),
                            Icon(
                              p.storm ? Icons.thunderstorm_outlined : Icons.water_drop_outlined,
                              color: Theme.of(context).colorScheme.primary,
                            ),
                            Text(
                              p.probabilityPct == null ? '—' : '${p.probabilityPct!.round()}%',
                              style: Minimal.number,
                            ),
                            if (p.precipitationMm case final mm?)
                              Text(
                                '${mm.toStringAsFixed(1).replaceAll('.', it ? ',' : '.')} mm',
                                style: Minimal.note(context),
                              ),
                            if (p.storm)
                              Text(
                                context.words('Storm risk', 'Rischio temporali'),
                                style: Minimal.label,
                                textAlign: TextAlign.center,
                              ),
                          ],
                        ),
                      ),
                  ];
                  return stacked
                      ? Column(children: cells)
                      : Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [for (final cell in cells) Expanded(child: cell)],
                        );
                },
              ),
            ),
            const SizedBox(height: 6),
            Text(
              context.words(
                'Rain at estimated passage, setting off now. Even 0% does not rule out rain.',
                'Pioggia al passaggio stimato, partendo ora. Anche lo 0% non esclude pioggia.',
              ),
              style: Minimal.note(context),
            ),
          ],
        ] else if (answer.hasError) ...[
          _Placeholder(text: weatherUnavailable(italian: it)),
          Text(describeApiError(answer.error!, italian: it), style: Minimal.note(context)),
        ] else
          const LinearProgressIndicator(),
        Minimal.rule,
        if (hasRadar)
          _Link(
            icon: Icons.radar,
            title: context.words('Observed radar', 'Radar osservato'),
            trailing: context.words('Open map', 'Apri mappa'),
            onTap: () => Navigator.pop(context, true),
          ),
        // The credits stay reachable even without an answer
        if (!planning)
          Disclosure(
            title: context.words('Data, sources and limits', 'Dati, fonti e limiti'),
            child: value != null
                ? RainDetails(answer: value, updated: updated!, remaining: remaining)
                : const _Credits(),
          ),
      ],
    );
  }
}

/// Expanded details on the weather page: the update time, the pace, what a low chance means, the
/// alerts' coverage and the credits. The arrivals, the rain and storm lines and the alerts
/// themselves are on the page above, once. [remaining]: the answer is for the part left, from the
/// hiker.
class RainDetails extends StatelessWidget {
  const RainDetails({
    super.key,
    required this.answer,
    required this.updated,
    this.remaining = false,
  });

  final RouteRainAnswer answer;
  final DateTime updated;
  final bool remaining;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final small = theme.textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.words('Rain along the way', 'Pioggia lungo il percorso'),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        if (answer.stale)
          Text(
            context.words(
              'Outdated: the forecast is more than 3 hours old and could not be updated.',
              'Previsione non aggiornata: ha più di 3 ore e non è stato possibile aggiornarla.',
            ),
            style: TextStyle(color: theme.colorScheme.error),
          ),
        Text(
          remaining
              ? context.words(
                  'Updated at ${clock(updated)}, for the rest of the route from its point '
                      'nearest to you.',
                  'Aggiornato alle ${clock(updated)}, per il tratto rimanente dal punto del '
                      'percorso più vicino a te.',
                )
              : context.words('Updated at ${clock(updated)}', 'Aggiornato alle ${clock(updated)}'),
        ),
        const SizedBox(height: 8),
        Text(
          context.words(
            'Arrivals at the standard CAI pace (DIN 33466 times, as on the route card), '
                'setting off now: ${hoursMinutes(answer.durationMin)} of walking. Your pace '
                'may differ. While you record this route, it is worked out again every 15 '
                'minutes for the part left.',
            'Arrivi al passo standard CAI (tempi DIN 33466, come nella scheda del percorso), '
                'partendo ora: ${hoursMinutes(answer.durationMin)} di cammino. Il tuo passo può '
                'essere diverso. Mentre registri questo percorso, il calcolo si ripete ogni 15 '
                'minuti per il tratto rimanente.',
          ),
          style: small,
        ),
        const SizedBox(height: 8),
        Text(
          context.words(
            'A chance under $likelyPct % does not rule out rain: summer storms form within '
                'minutes.',
            'Una probabilità sotto il $likelyPct % non esclude la pioggia: i temporali estivi '
                'si formano in pochi minuti.',
          ),
          style: small,
        ),
        if (answer.alertsChecked && answer.alerts.isEmpty) ...[
          const SizedBox(height: 12),
          Text(
            context.words('Protezione Civile alerts', 'Allerte della Protezione Civile'),
            style: theme.textTheme.titleSmall,
          ),
          Text(
            context.words(
              'No yellow or higher alert on the zones of the route: that does not mean the '
                  'weather is safe.',
              'Nessuna allerta gialla o superiore sulle zone del percorso: non significa che '
                  'il tempo sia sicuro.',
            ),
          ),
        ],
        const SizedBox(height: 8),
        Text(
          context.words(
            'Forecast for cells about 7 km across, each place at most 5 km from its cell\'s '
                'centre. Temperatures at the start, high point and end are moved to their '
                'elevation (0.65 °C per 100 m); wind, cloud and rain are the cell\'s: ridges and '
                'summits can be much worse.',
            'Previsione per celle di circa 7 km, ogni luogo a non più di 5 km dal centro della '
                'sua cella. Le temperature di partenza, punto più alto e arrivo sono riportate '
                'alla loro quota (0,65 °C ogni 100 m); vento, nuvole e pioggia sono della cella: '
                'su creste e vette possono essere molto peggiori.',
          ),
          style: small,
        ),
        const SizedBox(height: 12),
        _CreditLinks(sources: [answer.data, answer.alertsData]),
      ],
    );
  }
}

/// The weather sources' credits as links.
class _CreditLinks extends StatelessWidget {
  const _CreditLinks({required this.sources});
  final List<Credit> sources;
  @override
  Widget build(BuildContext context) {
    final small = Theme.of(context).textTheme.bodySmall;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final source in sources)
          TextButton.icon(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: EdgeInsets.zero),
            onPressed: () async {
              final uri = Uri.tryParse(source.url);
              if (uri != null && uri.scheme == 'https') {
                await launchUrl(uri, webOnlyWindowName: '_blank');
              }
            },
            icon: const Icon(Icons.open_in_new, size: 16),
            label: Text('${source.attribution} (${source.license})', style: small),
          ),
      ],
    );
  }
}

/// The credits when no answer came: the sources the page would show.
class _Credits extends StatelessWidget {
  const _Credits();
  @override
  Widget build(BuildContext context) => const _CreditLinks(
    sources: [
      Credit(
        attribution: 'Weather data by Open-Meteo.com',
        license: 'CC BY 4.0',
        url: 'https://open-meteo.com/',
      ),
      Credit(
        attribution: 'Bollettino di criticità nazionale, Dipartimento della Protezione Civile',
        license: 'CC BY 4.0',
        url: 'https://github.com/pcm-dpc/DPC-Bollettini-Criticita-Idrogeologica-Idraulica',
      ),
    ],
  );
}

/// "No forecast": a short line with its icon, never read as "no rain".
class _Placeholder extends StatelessWidget {
  const _Placeholder({required this.text});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Icon(Icons.cloud_off_outlined, size: 20, color: Theme.of(context).colorScheme.primary),
        const SizedBox(width: 8),
        Expanded(child: Text(text, style: Minimal.label)),
      ],
    ),
  );
}

BoxDecoration _panel(BuildContext context) {
  final scheme = Theme.of(context).colorScheme;
  return BoxDecoration(
    color: scheme.surfaceContainerLow,
    borderRadius: BorderRadius.circular(18),
    border: Border.all(color: scheme.outlineVariant),
  );
}

String _number(num value, bool italian, [int digits = 0]) {
  final text = value.toStringAsFixed(digits);
  return italian ? text.replaceAll('.', ',') : text;
}

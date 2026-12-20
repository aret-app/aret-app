/// Rain along the way: one line on the route card (when rain is likely or a storm is a risk, and
/// where), the Protezione Civile alerts, and a separate weather page. While the hiker walks the
/// route it is worked out again every 15 minutes, on the phone, for the part left.
///
/// Wording is a safety rule: "rain likely", "storm risk", with the forecast's time; never anything
/// that promises it will stay dry.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng;
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/language.dart';
import '../../app/minimal.dart';
import '../../app/providers.dart';
import '../recording/free_recording.dart';
import '../recording/position.dart';
import '../route/format.dart';
import '../route/route_view.dart';
import 'route_rain.dart';
import 'time_format.dart';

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

/// One alert in full: day, zone, its level and each hazard's, how far from the route.
String _alertDetail(RouteAlert alert, bool italian) {
  final hazards = [
    for (final (name, level) in _hazards(alert, italian)) '; $name ${_level(level, italian)}',
  ].join();
  final away = alert.distanceM == 0
      ? ''
      : italian
      ? ' (a ${km(alert.distanceM, italian: true)} dal percorso)'
      : ' (${km(alert.distanceM)} from the route)';
  return '${_alertDay(alert, italian)}: ${alert.zone}, ${italian ? 'allerta' : 'alert'} '
      '${_level(alert.level, italian)}$hazards$away';
}

/// What the panel says: the status line first (the storm risk or likely rain that comes first,
/// else that none is forecast, with the forecast's time), then a later storm risk, demo data, what
/// the forecast doesn't cover, an outdated forecast and one line per alert.
List<String> rainSummary(
  RouteRainAnswer answer, {
  bool italian = false,
  bool includeAlerts = true,
  bool includeDemo = true,
}) {
  final rain = answer.rainLikelyFrom;
  final storm = answer.stormRiskFrom;
  final forecast = clock(answer.fetchedAt);
  final complete = _complete(answer);
  return [
    if (_stormFirst(answer))
      _stormLine(storm!, italian)
    else if (rain != null)
      _rainLine(rain, italian)
    else if (answer.samples.every((s) => s.probabilityPct == null))
      italian ? 'Previsione non disponibile' : 'Forecast unavailable'
    else if (complete)
      italian
          ? 'Nessuna pioggia probabile prevista fino all’arrivo (previsione delle $forecast)'
          : 'No likely rain forecast until the end (forecast of $forecast)'
    else
      italian
          ? 'Nessuna pioggia probabile prevista nel tratto coperto dalla previsione '
                '(previsione delle $forecast)'
          : 'No likely rain forecast on the part the forecast covers (forecast of $forecast)',
    // A storm after the rain still gets its line: it is the bigger risk
    if (storm != null && !_stormFirst(answer)) _stormLine(storm, italian),
    if (includeDemo && isDemo(answer.data))
      italian ? 'DEMO: dati meteo simulati' : 'DEMO DATA, not real weather',
    if (answer.beyondForecast)
      italian
          ? 'L’ultimo tratto del percorso non è coperto dalla previsione'
          : 'The last part of the route is past the forecast'
    else if (!complete && answer.samples.any((s) => s.probabilityPct != null))
      italian ? 'Previsione mancante per parte del percorso' : 'No forecast for part of the route',
    if (answer.stale) italian ? 'Previsione non aggiornata' : 'Outdated forecast',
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
  final VoidCallback? onRadar;

  /// The route as recordings name it: a recording of it updates the panel.
  final RecordingRoute? recordingRoute;
  final ValueChanged<List<WeatherMark>>? onMarks;

  @override
  ConsumerState<RainAlongTheWay> createState() => _RainAlongTheWayState();
}

class _RainAlongTheWayState extends ConsumerState<RainAlongTheWay> {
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
    _show(answer, from: 0, at: now, local: false);
    _first = answer.value;
  }

  /// Updates every [refreshEvery] while [walking], and once now; stops otherwise.
  void _follow(bool walking) {
    _timer?.cancel();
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
      forecastPlaces(widget.route),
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
        : rainSummary(value, italian: italian, includeAlerts: false);
    final missing = value != null && value.samples.every((s) => s.probabilityPct == null);
    final status = value == null
        ? _answer.isLoading
              ? context.words('Loading…', 'Caricamento…')
              : context.words('Unavailable', 'Non disponibile')
        : missing
        ? context.words('No forecast', 'Previsione assente')
        : _stormFirst(value)
        ? context.words('Storm risk', 'Rischio temporali')
        : value.rainLikelyFrom != null
        ? context.words('Rain likely', 'Pioggia probabile')
        : context.words('Forecast', 'Previsione');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (value != null) ...[
          for (final alert in value.alerts) _Alert(alert: alert),
          if (!value.alertsChecked)
            Text(
              context.words('Incomplete alert coverage', 'Copertura allerte incompleta'),
              style: Minimal.note(context),
            ),
          for (final line in lines.skip(1)) Text(line, style: Minimal.note(context)),
        ],
        Minimal.rule,
        _Link(
          title: context.words('Weather on route', 'Meteo sul percorso'),
          trailing: status,
          onTap: () async {
            final radar = await Navigator.of(context).push<bool>(
              MaterialPageRoute(
                builder: (_) => ValueListenableBuilder(
                  valueListenable: _revision,
                  builder: (context, _, _) => _WeatherPage(
                    title: widget.route.title,
                    answer: _answer,
                    updated: _updated,
                    remaining: _local,
                    hasRadar: widget.onRadar != null,
                  ),
                ),
              ),
            );
            if (mounted && radar == true) widget.onRadar?.call();
          },
        ),
      ],
    );
  }
}

class _Link extends StatelessWidget {
  const _Link({required this.title, required this.trailing, required this.onTap});
  final String title, trailing;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    child: InkWell(
      onTap: onTap,
      child: Container(
        constraints: const BoxConstraints(minHeight: 46),
        padding: const EdgeInsets.symmetric(vertical: 8),
        child: Row(
          children: [
            Expanded(flex: 3, child: Text(title, style: Minimal.label)),
            Expanded(
              flex: 2,
              child: Text(trailing, style: Minimal.note(context, 11), textAlign: TextAlign.end),
            ),
            Icon(Icons.chevron_right, size: 16, color: Theme.of(context).colorScheme.primary),
          ],
        ),
      ),
    ),
  );
}

class _Alert extends StatelessWidget {
  const _Alert({required this.alert});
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
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 10),
      decoration: BoxDecoration(borderRadius: BorderRadius.circular(10), color: background),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            ['⚠ $head', ..._hazards(alert, it).map((e) => e.$1)].join(' · '),
            style: Minimal.label.copyWith(color: color, fontSize: 11),
          ),
          Text(
            '${alert.zone} · ${_alertDay(alert, it)}',
            style: Minimal.note(context, 10).copyWith(color: color),
          ),
        ],
      ),
    );
  }
}

class _WeatherPage extends StatelessWidget {
  const _WeatherPage({
    required this.title,
    required this.answer,
    required this.updated,
    required this.remaining,
    required this.hasRadar,
  });
  final String title;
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
    return MinimalPage(
      children: [
        InkWell(
          onTap: () => Navigator.pop(context),
          child: Container(
            alignment: Alignment.centerLeft,
            constraints: const BoxConstraints(minHeight: 44),
            child: Text(
              context.words('↙  Route', '↙  Percorso'),
              style: Minimal.note(context).copyWith(fontWeight: FontWeight.bold),
            ),
          ),
        ),
        Text(title, style: Minimal.note(context).copyWith(fontWeight: FontWeight.bold)),
        const SizedBox(height: 8),
        Text(context.words('Weather', 'Meteo'), style: Minimal.title),
        const SizedBox(height: 6),
        if (value != null) ...[
          Text(
            context.words(
              'Forecast of ${dayAndClock(value.fetchedAt)}',
              'Previsione del ${dayAndClock(value.fetchedAt, italian: true)}',
            ),
            style: Minimal.note(context),
          ),
          const SizedBox(height: 12),
          if (isDemo(value.data))
            Text(
              context.words('DEMO DATA, not real weather', 'DEMO: dati meteo simulati'),
              style: Minimal.label,
            ),
          if (!value.alertsChecked)
            Text(
              context.words('Incomplete alert coverage', 'Copertura allerte incompleta'),
              style: Minimal.label,
            ),
          for (final alert in value.alerts) _Alert(alert: alert),
          const SizedBox(height: 10),
          Text(context.words('Weather on route', 'Meteo sul percorso'), style: Minimal.heading),
          const SizedBox(height: 8),
          if (points != null)
            MetricStrip(
              items: [
                for (final p in points)
                  (
                    p.probabilityPct == null ? '—' : '${p.probabilityPct!.round()}%',
                    '${clock(p.arrival)} · ${km(p.distanceM, italian: it)}',
                  ),
              ],
            ),
          if (points != null)
            Text(
              context.words(
                'Chance of rain at estimated arrival',
                'Probabilità di pioggia all’arrivo stimato',
              ),
              style: Minimal.note(context, 11),
            ),
          Container(
            margin: const EdgeInsets.symmetric(vertical: 14),
            padding: const EdgeInsets.only(left: 9),
            decoration: BoxDecoration(
              border: Border(
                left: BorderSide(width: 2, color: Theme.of(context).colorScheme.primary),
              ),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final line in rainSummary(
                  value,
                  italian: it,
                  includeAlerts: false,
                  includeDemo: false,
                ))
                  Text(line, style: Minimal.note(context)),
              ],
            ),
          ),
        ] else if (answer.hasError)
          Text(describeApiError(answer.error!, italian: it))
        else
          const LinearProgressIndicator(),
        Minimal.rule,
        if (hasRadar)
          _Link(
            title: context.words('Observed radar', 'Radar osservato'),
            trailing: context.words('Open map', 'Apri mappa'),
            onTap: () => Navigator.pop(context, true),
          ),
        if (value != null)
          Disclosure(
            title: context.words('Data and limits', 'Dati e limiti'),
            child: RainDetails(answer: value, updated: updated!, remaining: remaining),
          ),
      ],
    );
  }
}

/// Expanded details: forecast and update times, the pace, arrivals at a few points, the
/// alerts and the credits. [remaining]: the answer is for the part left, from the hiker.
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
    final italian = context.italian;
    final small = theme.textTheme.bodySmall;
    final samples = answer.samples;
    // Start, a quarter, half way, three quarters, the end
    final points = {
      for (var i = 0; i <= 4 && samples.isNotEmpty; i++)
        samples[(i * (samples.length - 1) / 4).round()],
    };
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
              'Outdated: the forecast is more than 12 hours old.',
              'Previsione non aggiornata: ha più di 12 ore.',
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
          context.words('Arrival and chance of rain', 'Arrivo e probabilità di pioggia'),
          style: theme.textTheme.titleSmall,
        ),
        for (final sample in points)
          Text(
            [
              'km ${_km(sample.distanceM, italian)}',
              clock(sample.arrival),
              if (sample.probabilityPct case final pct?)
                '${pct.round()} %'
              else
                context.words('no forecast', 'nessuna previsione'),
              if (sample.storm) context.words('storm risk', 'rischio temporali'),
            ].join(' · '),
          ),
        if (answer.rainLikelyFrom case final rain?) Text(_rainLine(rain, italian)),
        if (answer.stormRiskFrom case final storm?) Text(_stormLine(storm, italian)),
        const SizedBox(height: 4),
        Text(
          context.words(
            'A chance under $likelyPct % does not rule out rain: summer storms form within '
                'minutes.',
            'Una probabilità sotto il $likelyPct % non esclude la pioggia: i temporali estivi '
                'si formano in pochi minuti.',
          ),
          style: small,
        ),
        const SizedBox(height: 12),
        Text(
          context.words('Protezione Civile alerts', 'Allerte della Protezione Civile'),
          style: theme.textTheme.titleSmall,
        ),
        for (final alert in answer.alerts) Text(_alertDetail(alert, italian)),
        if (!answer.alertsChecked)
          Text(
            context.words(
              'Alerts are not known yet for every day of the hike: no alert here says nothing.',
              'Le allerte non sono ancora note per tutti i giorni dell’escursione: l’assenza '
                  'di allerte qui non dice nulla.',
            ),
            style: TextStyle(color: theme.colorScheme.error),
          )
        else if (answer.alerts.isEmpty)
          Text(
            context.words(
              'No yellow or higher alert on the zones of the route: that does not mean the '
                  'weather is safe.',
              'Nessuna allerta gialla o superiore sulle zone del percorso: non significa che '
                  'il tempo sia sicuro.',
            ),
          ),
        const SizedBox(height: 12),
        Text('${answer.data.attribution} (${answer.data.license})', style: small),
        Text('${answer.alertsData.attribution} (${answer.alertsData.license})', style: small),
      ],
    );
  }
}

part of 'rain_along_the_way.dart';

enum _Sky {
  unknown(Icons.help_outline, 'Not available', 'Non disponibile'),
  clear(Icons.wb_sunny_outlined, 'Clear', 'Cielo limpido'),
  scattered(Icons.cloud_queue, 'Partly cloudy', 'Poco nuvoloso'),
  cloudy(Icons.cloud_outlined, 'Cloudy', 'Nuvole'),
  fog(Icons.foggy, 'Fog', 'Nebbia'),
  rain(Icons.umbrella_outlined, 'Rain', 'Pioggia'),
  snow(Icons.ac_unit, 'Snow', 'Nevica'),
  storm(Icons.thunderstorm_outlined, 'Storm risk', 'Rischio temporali');

  const _Sky(this.icon, this.en, this.it);
  final IconData icon;
  final String en, it;

  static _Sky at(RoutePlace p) => p.storm
      ? storm
      : switch (p.weatherCode) {
          0 => clear,
          1 || 2 => scattered,
          3 => cloudy,
          45 || 48 => fog,
          51 || 53 || 55 || 56 || 57 || 61 || 63 || 65 || 66 || 67 || 80 || 81 || 82 => rain,
          71 || 73 || 75 || 77 || 85 || 86 => snow,
          95 || 96 || 99 => storm,
          _ => unknown,
        };
  Widget symbol(BuildContext context, {bool label = false}) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Icon(
      icon,
      size: 25,
      semanticLabel: label ? context.words(en, it) : null,
      color: this == snow
          ? Theme.of(context).colorScheme.onSurface
          : this == clear
          ? (dark ? const Color(0xffffd477) : const Color(0xff865700))
          : (dark ? const Color(0xffb5cfe9) : const Color(0xff355976)),
    );
  }
}

/// The clock the route weather plans from; tests override it to fix the time of day.
final weatherNowProvider = Provider<DateTime Function()>((ref) => DateTime.now);

/// The day the page opens on: the first, usually today, with a departure still after [now].
RouteDay? openingDay(List<RouteDay> days, DateTime now) =>
    days.where((d) => d.departures.any((x) => x.start.isAfter(now))).firstOrNull ??
    days.firstOrNull;

/// The sunset at [route]'s start on [departure]'s Italian day, and how long after it the walk ends
/// (negative: before). Null without a start or a sunset there.
({DateTime sunset, Duration late})? returnLight(RouteView route, RouteDeparture departure) {
  final start = route.positions.firstOrNull;
  final sun = start == null
      ? null
      : daylight(italianDate(departure.start), start.latitude, start.longitude);
  return sun == null ? null : (sunset: sun.set, late: departure.end.difference(sun.set));
}

/// `Return 19:30 · sunset 16:52 · 2 h 38 after sunset`: times only, the gap in the warning colour.
class _ReturnLight extends StatelessWidget {
  const _ReturnLight(this.route, this.departure);
  final RouteView route;
  final RouteDeparture departure;

  @override
  Widget build(BuildContext context) {
    final light = returnLight(route, departure);
    if (light == null) return const SizedBox.shrink();
    final late = light.late.inMinutes;
    return Text(
      [
        context.words('Return ${clock(departure.end)}', 'Rientro ${clock(departure.end)}'),
        context.words('sunset ${clock(light.sunset)}', 'tramonto ${clock(light.sunset)}'),
        if (late < 0)
          context.words('${hoursMinutes(-late)} left', 'margine ${hoursMinutes(-late)}'),
        if (late > 0)
          context.words(
            '${hoursMinutes(late)} after sunset',
            '${hoursMinutes(late)} dopo il tramonto',
          ),
      ].join(' · '),
      style: late > 0
          ? Minimal.label.copyWith(color: Theme.of(context).colorScheme.error)
          : Minimal.note(context),
    );
  }
}

String _date(BuildContext context, RouteDay item, DateTime now, {bool short = false}) {
  final date = DateTime.tryParse(item.date);
  if (date == null) return item.date;
  final it = context.italian;
  final today = item.date == italianDate(now);
  final weekday = it
      ? ['Lunedì', 'Martedì', 'Mercoledì', 'Giovedì', 'Venerdì', 'Sabato', 'Domenica']
      : ['Monday', 'Tuesday', 'Wednesday', 'Thursday', 'Friday', 'Saturday', 'Sunday'];
  final month = it
      ? [
          'gennaio',
          'febbraio',
          'marzo',
          'aprile',
          'maggio',
          'giugno',
          'luglio',
          'agosto',
          'settembre',
          'ottobre',
          'novembre',
          'dicembre',
        ]
      : [
          'January',
          'February',
          'March',
          'April',
          'May',
          'June',
          'July',
          'August',
          'September',
          'October',
          'November',
          'December',
        ];
  final name = today ? context.words('Today', 'Oggi') : weekday[date.weekday - 1];
  if (short) return '${today ? name : name.substring(0, 3)}\n${dayMonth(date, italian: it)}';
  return '$name, ${date.day} ${month[date.month - 1]}';
}

Future<T?> _sheet<T>(BuildContext context, String title, Widget child) => showModalBottomSheet<T>(
  context: context,
  useSafeArea: true,
  isScrollControlled: true,
  showDragHandle: true,
  backgroundColor: Theme.of(context).colorScheme.surfaceContainerLow,
  builder: (context) => SafeArea(
    top: false,
    child: SingleChildScrollView(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: Minimal.title.copyWith(fontSize: 24, letterSpacing: -.7)),
              ),
              CloseButton(onPressed: () => Navigator.pop(context)),
            ],
          ),
          child,
        ],
      ),
    ),
  ),
);

class _DayRow extends StatelessWidget {
  const _DayRow(this.item, this.selected, this.outdatedForecast, this.now);
  final bool outdatedForecast;
  final RouteDay item;
  final bool selected;
  final DateTime now;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final left = item.departures.where((d) => d.start.isAfter(now));
    final starts = left.where((d) => !isUnavailable(d.status));
    final places = starts.expand((d) => d.places);
    final temperatures = places.map((p) => p.temperatureC).nonNulls;
    final chances = starts.map((d) => d.maxProbabilityPct).nonNulls;
    final rainy = starts.any(
      (d) =>
          d.rainLikelyFrom != null ||
          d.maxProbabilityPct != null && d.maxProbabilityPct! >= likelyPct,
    );
    final sky = starts.any((d) => d.stormRiskFrom != null)
        ? _Sky.storm
        : places
              .map(_Sky.at)
              .fold(rainy ? _Sky.rain : _Sky.unknown, (a, b) => a.index > b.index ? a : b);
    final partial = left.any(
      (d) => !d.covered || isUnavailable(d.status) || missingPassage(d) != null,
    );
    final temp = temperatures.isEmpty
        ? '—'
        : '${temperatures.reduce(min).round()}° / ${temperatures.reduce(max).round()}°';
    final chance = chances.isEmpty ? '—' : '${chances.reduce(max).round()}%';
    final status = left.isEmpty
        ? context.words('No departures left', 'Nessuna partenza rimasta')
        : starts.isEmpty
        ? context.words('No forecast', 'Senza previsione')
        : outdatedForecast || left.any((d) => d.status == ForecastStatus.stale)
        ? context.words('Outdated', 'Non aggiornata')
        : partial
        ? context.words('Partial', 'Parziale')
        : null;
    return Semantics(
      selected: selected,
      label: [
        _date(context, item, now),
        context.words(sky.en, sky.it),
        context.words('Min / max $temp', 'Minima / massima $temp'),
        context.words('Precipitation $chance', 'Precipitazioni $chance'),
        ?status,
      ].join(', '),
      excludeSemantics: true,
      onTap: () => Navigator.pop(context, item),
      button: true,
      child: InkWell(
        key: ValueKey(item.date),
        onTap: () => Navigator.pop(context, item),
        child: Container(
          constraints: const BoxConstraints(minHeight: 64),
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: selected
              ? BoxDecoration(
                  borderRadius: BorderRadius.circular(15),
                  border: Border.all(color: colors.primary),
                  color: colors.primary.withValues(alpha: .12),
                )
              : null,
          child: LayoutBuilder(
            builder: (context, box) {
              final date = Text(
                _date(context, item, now, short: true),
                style: Minimal.label.copyWith(fontSize: 14),
              );
              final data = [
                sky.symbol(context, label: true),
                Text(temp, style: Minimal.label),
                const Icon(Icons.water_drop_outlined, size: 16),
                Text(chance, style: Minimal.note(context, 13)),
              ];
              final narrow = box.maxWidth < MediaQuery.textScalerOf(context).scale(280);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Expanded(child: date),
                      if (!narrow)
                        Expanded(
                          flex: 3,
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                            children: data,
                          ),
                        ),
                      Icon(
                        selected ? Icons.check : Icons.chevron_right,
                        size: 19,
                        color: selected ? colors.primary : colors.onSurfaceVariant,
                      ),
                    ],
                  ),
                  if (narrow)
                    Wrap(spacing: 8, crossAxisAlignment: WrapCrossAlignment.center, children: data),
                  if (status != null) Text(status, style: Minimal.note(context)),
                ],
              );
            },
          ),
        ),
      ),
    );
  }
}

class _NextDays extends ConsumerStatefulWidget {
  const _NextDays({
    required this.route,
    required this.days,
    required this.current,
    required this.updated,
  });
  final RouteView route;
  final Future<RouteDaysAnswer> days;
  final RouteRainAnswer? current;

  /// When [current] was worked out.
  final DateTime? updated;
  @override
  ConsumerState<_NextDays> createState() => _NextDaysState();
}

class _NextDaysState extends ConsumerState<_NextDays> {
  RouteDay? _selected;
  late final Timer _expiry;
  (RouteDaysAnswer, RouteDay, RouteRainAnswer?, int)? _compared;
  Comparison? _comparison;

  /// The experimental suggestion, worked out again only for a new answer, day or minute.
  Comparison _compare(RouteDaysAnswer answer, RouteDay day, List<RouteAlert> extra, DateTime now) {
    final key = (answer, day, widget.current, now.millisecondsSinceEpoch ~/ 60000);
    if (key != _compared || _comparison == null) {
      _compared = key;
      _comparison = compareDay(widget.route, answer, day, now, extraAlerts: extra);
    }
    return _comparison!;
  }

  @override
  void initState() {
    super.initState();
    _expiry = Timer.periodic(const Duration(seconds: 30), (_) => setState(() {}));
  }

  @override
  void dispose() {
    _expiry.cancel();
    super.dispose();
  }

  Future<void> _pick(RouteDaysAnswer answer, RouteDay selected) async {
    final now = ref.read(weatherNowProvider)();
    final choice = await _sheet<RouteDay>(
      context,
      context.words('Choose a day', 'Scegli il giorno'),
      Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.words(
              'Route samples · min/max temperature and peak precipitation chance',
              'Passaggi sul percorso · min/max e probabilità massima di precipitazioni',
            ),
            style: Minimal.note(context),
          ),
          const SizedBox(height: 12),
          for (final item in answer.days) ...[
            _DayRow(item, item == selected, outdated(answer, now), now),
            Minimal.rule,
          ],
          const SizedBox(height: 16),
          Text(
            context.words(
              'Forecasts change. Official alerts may be unavailable for later dates.',
              'Le previsioni cambiano. Le allerte ufficiali possono non essere disponibili per '
                  'date lontane.',
            ),
            style: Minimal.note(context),
          ),
        ],
      ),
    );
    if (mounted && choice != null) setState(() => _selected = choice);
  }

  @override
  Widget build(BuildContext context) => FutureBuilder(
    future: widget.days,
    builder: (context, snapshot) {
      final answer = snapshot.data;
      final it = context.italian;
      final colors = Theme.of(context).colorScheme;
      final current = widget.current;
      if (snapshot.connectionState == ConnectionState.waiting) {
        return const LinearProgressIndicator();
      }
      if (answer == null || answer.days.isEmpty) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            if (current != null)
              for (final alert in current.alerts)
                _Alert(alert: alert, bulletin: current.alertsData),
            _Placeholder(text: weatherUnavailable(italian: it)),
            Text(context.words('Daily alerts unavailable', 'Allerte giornaliere non disponibili')),
            if (current != null && !_unavailable(current)) _Now(current, widget.updated),
            if (snapshot.hasError)
              Text(describeApiError(snapshot.error!, italian: it), style: Minimal.note(context)),
            const _Credits(),
          ],
        );
      }
      final now = ref.watch(weatherNowProvider)();
      final selected = _selected ?? openingDay(answer.days, now)!;
      final starts = selected.departures.where((d) => d.start.isAfter(now)).toList()
        ..sort((a, b) => a.start.compareTo(b.start));
      final extra =
          current?.alerts.where(
            (a) =>
                a.date == selected.date &&
                !selected.alerts.any((b) => alertLine(a) == alertLine(b)),
          ) ??
          [];
      final alerts = [...selected.alerts.where((a) => a.date == selected.date), ...extra];
      // Experimental, and only a suggestion: never computed or shown without the build switch
      final config = ref.watch(appConfigProvider);
      final comparison = config.isDev && config.weatherAdvice
          ? _compare(answer, selected, extra.toList(), now)
          : null;
      final best = comparison?.displayed;
      final reference =
          (best == null
              ? null
              : starts.where((d) => d.start.isAtSameMomentAs(best.start)).firstOrNull) ??
          comparison?.assessments
              .where(
                (a) => !a.blocked && a.departure.covered && a.departure.status == ForecastStatus.ok,
              )
              .firstOrNull
              ?.departure ??
          starts
              .where((d) => d.covered && d.status == ForecastStatus.ok && missingPassage(d) == null)
              .firstOrNull ??
          starts.where((d) => !isUnavailable(d.status)).firstOrNull ??
          starts.firstOrNull;
      final old = outdated(answer, now);
      final demo = isDemo(answer.data) || isDemo(answer.alertsData);
      final none = isUnavailable(answer.status);
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const SizedBox(height: 6),
          Row(
            children: [
              Expanded(child: Text(_date(context, selected, now), style: Minimal.heading)),
              IconButton(
                key: const ValueKey('weather-date'),
                tooltip: context.words('Choose a day', 'Scegli il giorno'),
                onPressed: () => _pick(answer, selected),
                icon: const Icon(Icons.calendar_today_outlined, size: 19),
              ),
            ],
          ),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              spacing: 6,
              children: [
                for (final d in answer.days)
                  Semantics(
                    selected: d == selected,
                    child: Builder(
                      builder: (context) {
                        final button = TextButton(
                          style: TextButton.styleFrom(
                            minimumSize: const Size(44, 44),
                            padding: const EdgeInsets.symmetric(horizontal: 8),
                            foregroundColor: colors.onSurface,
                          ),
                          onPressed: () => setState(() => _selected = d),
                          child: Text(
                            _date(context, d, now, short: true).split('\n').last,
                            style: Minimal.label,
                          ),
                        );
                        return d == selected ? Glass(control: true, child: button) : button;
                      },
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 10),
          if (demo)
            Text(
              context.words('DEMO DATA, not real weather', 'DEMO: dati meteo simulati'),
              style: Minimal.label,
            ),
          for (final a in alerts) _Alert(alert: a, bulletin: answer.alertsData),
          if (old || reference?.status == ForecastStatus.stale)
            Text(
              context.words('Outdated forecast', 'Previsione non aggiornata'),
              style: Minimal.label.copyWith(color: colors.error),
            ),
          if (none || reference != null && isUnavailable(reference.status))
            _Placeholder(text: weatherUnavailable(italian: it)),

          if (!none && reference != null && !isUnavailable(reference.status)) ...[
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 6,
              children: [
                Text(context.words('Along the route', 'Lungo il percorso'), style: Minimal.heading),
                Text(
                  context.words(
                    'Starting at ${clock(reference.start)}',
                    'Stima con partenza ${clock(reference.start)}',
                  ),
                  style: Minimal.note(context, 11),
                ),
              ],
            ),
            const SizedBox(height: 7),
            if (!reference.covered || missingPassage(reference) != null)
              Text(context.words('Partial forecast', 'Previsione parziale'), style: Minimal.label),
            for (final line in [
              if (reference.stormRiskFrom case final storm?) _stormLine(storm, it),
              if (reference.rainLikelyFrom case final rain?) _rainLine(rain, it),
            ])
              Text(line, style: Minimal.label.copyWith(color: colors.error)),
            _ReturnLight(widget.route, reference),
            const SizedBox(height: 7),
            _Conditions(reference),
          ] else if (reference == null && !none)
            Text(
              context.words(
                'No departures left for this day',
                'Nessuna partenza rimasta per il giorno scelto',
              ),
            ),
          if (comparison != null) _Advice(widget.route, comparison, answer.fetchedAt),
          const SizedBox(height: 10),
          if (starts.isNotEmpty && !none)
            Glass(
              control: true,
              child: TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 48),
                  foregroundColor: colors.onSurface,
                ),
                onPressed: () => _sheet<void>(
                  context,
                  context.words('Compare departures', 'Confronto orari'),
                  _Manual(
                    starts,
                    reference!,
                    widget.route,
                    comparison ?? const Comparison(Outlook.incomplete),
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.calendar_today_outlined, size: 18, color: colors.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        context.words('Details and departure times', 'Confronta orari'),
                        style: Minimal.label,
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
              ),
            ),
          const SizedBox(height: 8),
          if (reference != null && !none && !isUnavailable(reference.status))
            Glass(
              control: true,
              child: TextButton(
                style: TextButton.styleFrom(
                  minimumSize: const Size(44, 48),
                  foregroundColor: colors.onSurface,
                ),
                onPressed: () => _sheet<void>(
                  context,
                  context.words('Weather details', 'Dettagli meteo'),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(dayAndClock(reference.start, italian: it), style: Minimal.heading),
                      _Overview(reference, widget.route),
                      _ProbabilityPanel(reference),
                    ],
                  ),
                ),
                child: Row(
                  children: [
                    Icon(Icons.show_chart, size: 20, color: colors.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        context.words('Weather details', 'Dettagli meteo'),
                        style: Minimal.label,
                      ),
                    ),
                    const Icon(Icons.chevron_right),
                  ],
                ),
              ),
            ),
          if (current != null && selected.date == italianDate(now) && !_unavailable(current))
            Disclosure(
              title: context.words('Rain if leaving now', 'Pioggia partendo ora'),
              child: _Now(current, widget.updated, dailyAcquisition: answer.fetchedAt),
            ),
          Minimal.rule,
          // No bulletin for the day yet: a quiet note, never read as "no alerts" (product owner)
          if (comparison == null && (!selected.alertsChecked || isDemo(answer.alertsData)))
            Text(
              context.words(
                'Alerts not yet available for this day',
                'Allerte non ancora disponibili per questo giorno',
              ),
              style: Minimal.note(context, 11),
            ),
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                answer.fetchedAt == null
                    ? context.words('Acquisition time unknown', 'Ora di acquisizione ignota')
                    : context.words(
                        'Fetched ${dayAndClock(answer.fetchedAt!)}',
                        'Meteo acquisito ${dayAndClock(answer.fetchedAt!, italian: true)}',
                      ),
                style: Minimal.note(context, 11),
              ),
              TextButton.icon(
                icon: const Icon(Icons.info_outline, size: 15),
                label: Text(
                  context.words('Sources and limits', 'Fonti e limiti'),
                  style: Minimal.note(context),
                ),
                onPressed: () => _sheet<void>(
                  context,
                  context.words('Sources and limits', 'Fonti e limiti'),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(widget.route.title, style: Minimal.heading),
                      Text(
                        context.words(
                          'Device time (${now.timeZoneName}). Days follow Italian time. CAI pace. '
                              'Even 0% does not rule out rain.',
                          'Ora del dispositivo (${now.timeZoneName}). Giorni in ora italiana. '
                              'Passo CAI. Anche lo 0% non esclude pioggia.',
                        ),
                      ),
                      Text(
                        context.words(
                          'Estimates for 7 km grid cells. Only temperature is adjusted for '
                              'elevation. Wind on ridges can be much stronger.',
                          'Stime per celle di 7 km. Solo la temperatura è corretta per la quota. '
                              'Sulle creste il vento può essere molto più forte.',
                        ),
                      ),
                      if (answer.forecastUntil case final until?)
                        Text(
                          context.words(
                            'Horizon · ${dayAndClock(until)}',
                            'Orizzonte · ${dayAndClock(until, italian: true)}',
                          ),
                        ),
                      _CreditLinks(sources: [answer.data, answer.alertsData]),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ],
      );
    },
  );
}

String _gapLabel(BuildContext c, Gap gap) => switch (gap) {
  Gap.bulletin => c.words('Bulletin not verified', 'Bollettino non verificato'),
  Gap.stale => c.words('Forecast older than 3 hours', 'Previsione oltre le 3 ore'),
  Gap.demo => c.words('Simulated data', 'Dati simulati'),
  Gap.route => c.words('Incomplete route or return profile', 'Profilo o rientro incompleto'),
  Gap.horizon => c.words('Return beyond forecast coverage', 'Rientro oltre la previsione'),
  Gap.missing => c.words('Incomplete forecast', 'Previsione incompleta'),
  Gap.inconsistent => c.words('Inconsistent forecast data', 'Dati meteo incoerenti'),
  Gap.overnight => c.words(
    'Overnight coverage not verified',
    'Copertura dopo mezzanotte non verificata',
  ),
  Gap.start => c.words('Missing start data', 'Dati mancanti alla partenza'),
  Gap.summit => c.words('Missing high point data', 'Dati mancanti in quota'),
  Gap.finish => c.words('Missing return data', 'Dati mancanti al rientro'),
  Gap.stretches => c.words(
    'Partial coverage between forecast points',
    'Copertura parziale tra i punti meteo',
  ),
  Gap.timing => c.words(
    'Passage or departure times do not match',
    'Orari di passaggio o partenza incoerenti',
  ),
  Gap.light => c.words('Daylight unknown', 'Luce diurna non valutabile'),
  Gap.margin => c.words(
    'Too few starts with a delay and stop allowance',
    'Pochi orari con margine per ritardo e soste',
  ),
};

String _factorLabel(BuildContext c, Factor f) => switch (f) {
  Factor.storm => c.words('Storm risk', 'Rischio temporali'),
  Factor.alert => c.words('Official alert', 'Allerta ufficiale'),
  Factor.freezingRain => c.words('Freezing precipitation', 'Precipitazioni gelate'),
  Factor.snowIce => c.words('Snow and possible frost', 'Neve e possibile gelo'),
  Factor.frost => c.words('Possible frost', 'Possibile gelo'),
  Factor.gust => c.words('Wind gusts', 'Raffiche'),
  Factor.wind => c.words('Sustained wind', 'Vento medio'),
  Factor.windCold => c.words('Wind chill', 'Freddo da vento'),
  Factor.heat => c.words('Heat', 'Caldo'),
  Factor.cold => c.words('Cold', 'Freddo'),
  Factor.fog => c.words('Fog', 'Nebbia'),
  Factor.visibility => c.words('Reduced visibility', 'Visibilità ridotta'),
  Factor.navigation => c.words(
    'Low visibility on demanding terrain',
    'Visibilità ridotta su terreno impegnativo',
  ),
  Factor.snow => c.words('Snowfall', 'Nevicate'),
  Factor.wetTerrain => c.words(
    'Precipitation and demanding terrain',
    'Precipitazioni e terreno impegnativo',
  ),
  Factor.intensity => c.words('Precipitation intensity', 'Intensità delle precipitazioni'),
  Factor.rain => c.words('Rain risk', 'Rischio pioggia'),
  Factor.freezingLevel => c.words('Freezing level near route', 'Zero termico vicino al percorso'),
  Factor.cloud => c.words('Extensive cloud', 'Nuvolosità estesa'),
  Factor.darkness => c.words('Outside daylight hours', 'Percorso fuori dalle ore di luce'),
  Factor.daylightMargin => c.words('Little daylight left', 'Poca luce al rientro'),
  Factor.sustained => c.words(
    'Temperature stress on a long hike',
    'Stress termico su percorso lungo',
  ),
  Factor.workload => c.words(
    'Long hike or large elevation change',
    'Durata o dislivello importanti',
  ),
  Factor.specialist => c.words('Specialist terrain', 'Terreno specialistico'),
};

/// [value] of [factor] with its unit, as the engine records it.
String? _value(BuildContext c, Factor factor, num value) => switch (factor) {
  Factor.rain || Factor.cloud => '${value.round()}%',
  Factor.intensity => '${_number(value, c.italian, 1)} mm/h',
  Factor.snow => '${_number(value, c.italian, 1)} cm/h',
  Factor.wind || Factor.gust => '${value.round()} km/h',
  Factor.heat || Factor.cold || Factor.windCold => '${value.round()} °C',
  Factor.visibility || Factor.freezingLevel => metresText(value),
  Factor.daylightMargin => '${value.round()} min',
  _ => null,
};

/// `Wind gusts 50 km/h at the high point 13:20`: the factor, its value, where and when.
String _reason(BuildContext c, Finding f) => [
  _factorLabel(c, f.factor),
  if (f.value case final value?) ?_value(c, f.factor, value),
  if (f.place == PlaceKind.start)
    c.words('at start', 'alla partenza')
  else if (f.place == PlaceKind.highPoint)
    c.words('at the high point', 'in quota')
  else if (f.place == PlaceKind.end)
    c.words('on return', 'al rientro')
  else if (f.metres case final metres?)
    km(metres, italian: c.italian),
  if (f.at case final at?) clock(at),
].join(' ');

String _band(BuildContext c, Attention level) => switch (level) {
  Attention.veto => c.words('Critical', 'Critico'),
  Attention.elevated => c.words('High attention', 'Attenzione alta'),
  Attention.watch => c.words('Attention', 'Attenzione'),
  Attention.observed => c.words('Observed', 'Rilevato'),
};

class _Method extends StatelessWidget {
  const _Method(this.route, this.result, this.fetched);
  final RouteView route;
  final Comparison result;
  final DateTime? fetched;
  @override
  Widget build(BuildContext context) {
    final best = result.displayed;
    final age = fetched == null ? null : DateTime.now().difference(fetched!).inMinutes;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 6),
        Text(
          context.words(
            'Only a suggestion: judge conditions on site',
            'Solo un suggerimento: valuta tu le condizioni sul posto',
          ),
          style: Minimal.note(context),
        ),
        Text(
          [
            '↑ ${route.ascentM.round()} m',
            '↓ ${route.descentM.round()} m',
            ?route.difficulty,
            hoursMinutes(route.durationMin),
          ].join(' · '),
          style: Minimal.heading,
        ),
        Text(
          context.words('Experimental assessment', 'Valutazione sperimentale'),
          style: Minimal.label,
        ),
        Text('ARET ${WeatherPolicy.version}', style: Minimal.label),
        if (result.indicative != null)
          Text(
            context.words(
              'Only reported points are compared. Conditions between them remain unknown.',
              'Confrontiamo solo i punti rilevati. Le condizioni tra un punto e l’altro restano sconosciute.',
            ),
          ),
        if (result.preference case final preference?) Text(_preference(context, preference)),
        if (age != null && age >= 0)
          Text(context.words('Forecast fetched $age min ago', 'Previsione acquisita $age min fa')),
        for (final gap in result.gaps) Text(_gapLabel(context, gap), style: Minimal.label),
        if (best != null) ...[
          Text(
            context.words(
              '${result.count} windows · peak ${best.probability!.round()}% · '
                  '${_number(best.mm!, false, 1)} mm',
              '${result.count} fasce · massimi ${best.probability!.round()}% · '
                  '${_number(best.mm!, true, 1)} mm',
            ),
          ),
          Text(
            context.words(
              'With stops, return by ${clock(best.scenarios.last.departure.end)} · '
                  '${best.lightLeft!.inMinutes} min to sunset',
              'Con le soste, rientro entro le ${clock(best.scenarios.last.departure.end)} · '
                  '${best.lightLeft!.inMinutes} min al tramonto',
            ),
          ),
          if (result.tradeoffs.isNotEmpty)
            Text(
              context.words('Lower elsewhere: ', 'Valori meno avversi in altre fasce: ') +
                  result.tradeoffs.map((f) => _factorLabel(context, f)).join(', '),
            ),
        ],
        for (final f in result.reasons)
          Text('${_band(context, f.level)} · ${_scenarioReason(context, f)}'),
        const Divider(),
        Text(
          context.words(
            'Standard CAI pace. Each window checks a 30 min delay and another 30 min for stops '
                'using the next available forecasts. Local sunrise and sunset ignore terrain '
                'shadows.',
            'Passo standard CAI. Ogni fascia considera 30 min di ritardo e altri 30 min per soste '
                'con le previsioni successive. Alba e tramonto locali non tengono conto dei '
                'rilievi.',
          ),
        ),
        Text(
          context.words(
            'Critical factors exclude the window. We compare higher attention levels first, then '
                'affected hours, precipitation and daylight left. Thresholds await specialist '
                'review.',
            'I fattori critici escludono la fascia. Confrontiamo prima i livelli di attenzione '
                'più alti, poi le ore interessate, le precipitazioni e la luce residua. Soglie in '
                'attesa di revisione specialistica.',
          ),
        ),
        Text(
          context.words(
            'Rain peaks cover the forecast samples. Other factors apply only at the reported '
                'passages. They cannot establish terrain conditions or personal ability. Check '
                'official bulletins and conditions on site.',
            'I massimi di pioggia riguardano i campioni coperti. Gli altri fattori valgono solo '
                'ai passaggi indicati. Non valutiamo agibilità o capacità personali. Verifica '
                'bollettini ufficiali e condizioni sul posto.',
          ),
        ),
        Text(
          context.words(
            'For snow, glaciers, mountaineering or via ferrata, consult local specialist and '
                'avalanche bulletins. Ice and avalanches cannot be ruled out.',
            'Per neve, ghiacciai, alpinismo o ferrate consulta i bollettini specialistici locali '
                'e il bollettino valanghe. Ghiaccio e valanghe non si possono escludere.',
          ),
        ),
      ],
    );
  }
}

String _preference(BuildContext c, Preference value) => switch (value) {
  Preference.only => c.words(
    'Only comparable window left',
    'Unica fascia rimasta dopo le esclusioni',
  ),
  Preference.factors => c.words(
    'Fewer factors at the higher attention level',
    'Meno fattori al livello di attenzione più alto',
  ),
  Preference.duration => c.words('Less overlap with adverse hours', 'Meno tempo nelle ore avverse'),
  Preference.probability => c.words(
    'Lower peak rain chance',
    'Probabilità massima di pioggia inferiore',
  ),
  Preference.amount => c.words('Lower peak precipitation', 'Picco di precipitazioni inferiore'),
  Preference.daylight => c.words('More daylight left', 'Più luce al rientro'),
  Preference.earlier => c.words('Earlier of equivalent windows', 'Prima fra fasce equivalenti'),
};

String _scenarioReason(BuildContext c, Finding f) {
  if (f.factor == Factor.alert) return _factorLabel(c, f.factor);
  final start = clock(f.departure);
  return '${c.words("Start", "Partenza")} $start · ${_reason(c, f)}';
}

class _Advice extends StatelessWidget {
  const _Advice(this.route, this.result, this.fetched);
  final RouteView route;
  final Comparison result;
  final DateTime? fetched;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final dark = colors.brightness == Brightness.dark;
    final adverse = result.outlook == Outlook.adverse;
    final window = result.displayed;
    final gaps = result.gaps;
    final trusted = !gaps.contains(Gap.demo) && !gaps.contains(Gap.stale);
    final factors = trusted
        ? result.reasons.where((f) => f.level.index >= Attention.elevated.index).take(2)
        : const <Finding>[];
    final favourable = result.best != null && factors.isEmpty;
    final tint = adverse
        ? colors.error
        : favourable
        ? (dark ? const Color(0xffb6d5c6) : const Color(0xff275e46))
        : (dark ? const Color(0xffffca75) : const Color(0xff805000));
    final heading = adverse
        ? context.words('Hike not recommended', 'Escursione sconsigliata')
        : favourable
        ? context.words('Favourable weather conditions', 'Condizioni meteo favorevoli')
        : context.words('Needs assessment', 'Da valutare');
    final limits = [
      if (result.indicative != null)
        context.words('Lower exposure at sampled points', 'Minore esposizione nei punti rilevati')
      else if (gaps.contains(Gap.stretches))
        context.words('Sampled points only', 'Solo punti campionati'),
      if (gaps.contains(Gap.bulletin))
        context.words('Bulletin not verified', 'Bollettino non verificato'),
      if (window == null && !adverse)
        for (final gap in gaps.where((g) => g != Gap.stretches && g != Gap.bulletin).take(1))
          _gapLabel(context, gap),
    ];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(13, 2, 10, 11),
      decoration: _panel(context).copyWith(
        color: Color.alphaBlend(tint.withValues(alpha: .07), colors.surfaceContainerLow),
        border: Border.all(color: tint.withValues(alpha: .32)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(
                adverse
                    ? Icons.dangerous_outlined
                    : favourable
                    ? Icons.check_circle_outline
                    : Icons.warning_amber_outlined,
                size: 19,
                color: tint,
              ),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  context.words('ARET SUGGESTION', 'SUGGERIMENTO ARET'),
                  style: Minimal.label.copyWith(color: tint, fontSize: 11),
                ),
              ),
              TextButton(
                style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 6)),
                onPressed: () => _sheet<void>(
                  context,
                  context.words('Why?', 'Perché?'),
                  _Method(route, result, fetched),
                ),
                child: Text(context.words('Why?  ›', 'Perché?  ›')),
              ),
            ],
          ),
          Text(heading, style: Minimal.heading.copyWith(fontSize: 17, color: tint)),
          if (window == null && !adverse)
            Text(
              context.words('No comparable window', 'Nessuna fascia valutabile'),
              style: Minimal.note(context),
            ),
          if (window != null) ...[
            const SizedBox(height: 4),
            Text(
              [
                if (result.indicative != null)
                  context.words('Indicative window', 'Fascia indicativa')
                else
                  context.words('Lower exposure', 'Fascia meno esposta'),
                '${clock(window.start)}–${clock(window.start.add(delayMargin))}',
              ].join(' · '),
              style: Minimal.label,
            ),
            if (result.best != null)
              Text(
                context.words(
                  'Estimated return ${clock(window.scenarios.first.departure.end)}–${clock(window.end)}',
                  'Rientro stimato ${clock(window.scenarios.first.departure.end)}–${clock(window.end)}',
                ),
                style: Minimal.note(context, 13),
              ),
          ],
          if (window?.lightLeft case final margin? when !margin.isNegative)
            Text(
              context.words(
                'Daylight margin ${hoursMinutes(margin.inMinutes)}',
                'Margine di luce ${hoursMinutes(margin.inMinutes)}',
              ),
              style: Minimal.note(context, 13),
            ),
          if (limits.isNotEmpty) Text(limits.join(' · '), style: Minimal.note(context, 13)),
          for (final f in factors) _Reason(_symbol(f.factor), _scenarioReason(context, f)),
        ],
      ),
    );
  }
}

String _highest(BuildContext c, RouteView route) {
  final h = route.highest;
  final peak =
      h != null &&
      h.position.length >= 2 &&
      route.placesPassed.any(
        (p) =>
            p.kind == 'peak' &&
            p.position.length >= 2 &&
            p.position[0] == h.position[0] &&
            p.position[1] == h.position[1] &&
            p.distanceM == h.distanceM,
      );
  return peak ? c.words('Summit', 'Vetta') : c.words('High point', 'Punto più alto');
}

class _Conditions extends StatelessWidget {
  const _Conditions(this.d);
  final RouteDeparture d;
  @override
  Widget build(BuildContext context) {
    final places = d.places;
    final sky = places
        .map(_Sky.at)
        .fold(
          d.stormRiskFrom != null ? _Sky.storm : _Sky.unknown,
          (a, b) => a.index > b.index ? a : b,
        );
    final temps = places.map((p) => p.temperatureC).nonNulls;
    final winds = places.map((p) => p.windKmh).nonNulls;
    final gusts = places.map((p) => p.gustsKmh).nonNulls;
    final vis = places.map((p) => p.visibilityM).nonNulls;
    final wind = [
      if (winds.isNotEmpty) '${winds.reduce(max).round()}',
      if (gusts.isNotEmpty) '${gusts.reduce(max).round()}',
    ].join(' / ');
    final items = [
      (
        Icons.water_drop_outlined,
        d.maxProbabilityPct == null ? '—' : '${d.maxProbabilityPct!.round()}%',
        context.words('Rain', 'Pioggia'),
      ),
      (
        Icons.air,
        wind.isEmpty ? '—' : '$wind km/h',
        gusts.isEmpty
            ? context.words('Wind', 'Vento')
            : winds.isEmpty
            ? context.words('Gusts', 'Raffiche')
            : context.words('Wind / gusts', 'Vento / raffiche'),
      ),
      (
        Icons.visibility_outlined,
        vis.isEmpty ? '—' : '${_number(vis.reduce(min) / 1000, context.italian, 1)} km',
        context.words('Visibility', 'Visibilità'),
      ),
    ];
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 12),
          child: Row(
            children: [
              sky.symbol(context),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      context.words(sky.en, sky.it),
                      style: Minimal.heading.copyWith(fontSize: 21),
                    ),
                    if (temps.isNotEmpty)
                      Text(
                        '${{temps.reduce(min).round(), temps.reduce(max).round()}.join(" – ")} °C · ${context.words("Sampled points", "Punti campionati")}',
                        style: Minimal.note(context, 13),
                      ),
                  ],
                ),
              ),
            ],
          ),
        ),
        LayoutBuilder(
          builder: (context, box) {
            final small = box.maxWidth < MediaQuery.textScalerOf(context).scale(300);
            return Wrap(
              runSpacing: 8,
              children: [
                for (final (icon, value, label) in items)
                  SizedBox(
                    width: small ? box.maxWidth : box.maxWidth / 3,
                    child: Flex(
                      direction: small ? Axis.horizontal : Axis.vertical,
                      mainAxisSize: MainAxisSize.min,
                      spacing: 4,
                      children: [
                        Icon(
                          icon,
                          size: 20,
                          color: icon == Icons.water_drop_outlined
                              ? (Theme.of(context).brightness == Brightness.dark
                                    ? const Color(0xff9ad4ff)
                                    : const Color(0xff175684))
                              : null,
                        ),
                        if (small) ...[
                          Expanded(child: Text(label, style: Minimal.note(context))),
                          Flexible(child: Text(value, style: Minimal.label)),
                        ] else ...[
                          Text(value, style: Minimal.label, textAlign: TextAlign.center),
                          Text(label, style: Minimal.note(context), textAlign: TextAlign.center),
                        ],
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 14),
      ],
    );
  }
}

class _ProbabilityPanel extends StatelessWidget {
  const _ProbabilityPanel(this.d);
  final RouteDeparture d;
  @override
  Widget build(BuildContext context) {
    final points = [
      for (final p in d.places)
        RouteSample(
          distanceM: p.distanceM,
          arrival: p.arrival,
          probabilityPct: p.probabilityPct,
          precipitationMm: p.precipitationMm,
          storm: p.storm,
        ),
    ]..sort((a, b) => a.distanceM.compareTo(b.distanceM));
    if (points.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 12),
        Text(
          context.words('Rain probability (%)', 'Probabilità di pioggia (%)'),
          style: Minimal.heading,
        ),
        CustomPaint(
          size: const Size(double.infinity, 60),
          painter: _Probability(points, Theme.of(context).colorScheme.primary),
        ),
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          children: [
            for (final p in points)
              Text(
                '${clock(p.arrival)} · ${p.probabilityPct == null ? '—' : '${p.probabilityPct!.round()}%'}',
                style: Minimal.note(context),
              ),
          ],
        ),
        _Samples(points),
      ],
    );
  }
}

class _Samples extends StatelessWidget {
  const _Samples(this.points);
  final List<RouteSample> points;
  @override
  Widget build(BuildContext context) {
    final it = context.italian;
    return Disclosure(
      title: context.words('All points', 'Tutti i punti'),
      child: SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: Table(
          defaultColumnWidth: const IntrinsicColumnWidth(),
          children: [
            for (final cells in [
              [
                context.words('Time', 'Ora'),
                'km',
                context.words('Chance %', 'Probabilità %'),
                'mm/h',
              ],
              for (final p in points)
                [
                  clock(p.arrival),
                  _km(p.distanceM, it),
                  p.probabilityPct == null ? '—' : '${p.probabilityPct!.round()}%',
                  p.precipitationMm == null ? '—' : _number(p.precipitationMm!, it, 1),
                  if (p.storm) context.words('Storm risk', 'Rischio temporali'),
                ],
            ])
              TableRow(
                children: [
                  for (final (index, v) in cells.take(4).indexed)
                    Padding(
                      padding: const EdgeInsets.fromLTRB(0, 6, 12, 6),
                      child: Text(
                        index == 0 && cells.length > 4 ? '$v · ${cells.last}' : v,
                        style: Minimal.label,
                      ),
                    ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

class _Overview extends StatelessWidget {
  const _Overview(this.d, this.route);
  final RouteDeparture d;
  final RouteView route;
  @override
  Widget build(BuildContext context) {
    final it = context.italian;
    final points = d.places;
    final high = points.where((p) => p.place == PlaceKind.highPoint).firstOrNull;
    final visibility = points.map((p) => p.visibilityM).nonNulls;
    final snow = points.map((p) => p.snowfallCm).nonNulls;
    final sampled = context.words('Sampled points', 'Punti disponibili');
    final altitude = _highest(context, route);
    final stats = <(IconData, String, String, String)>[
      if (d.maxProbabilityPct case final pct?)
        (
          Icons.water_drop_outlined,
          context.words('Precipitation', 'Precipitazioni'),
          '${pct.round()}%',
          [
            context.words('Max', 'Max'),
            if (d.maxPrecipitationMm case final mm?) '${_number(mm, it, 1)} mm/h',
          ].join(' · '),
        ),
      if (visibility.isNotEmpty)
        (
          Icons.visibility_outlined,
          context.words('Min. visibility', 'Visibilità min.'),
          visibility.reduce(min) < 1000
              ? metresText(visibility.reduce(min))
              : '${_number(visibility.reduce(min) / 1000, it, 1)} km',
          sampled,
        ),
      if (snow.isNotEmpty)
        (
          Icons.ac_unit,
          context.words('Peak snowfall', 'Neve max.'),
          '${_number(snow.reduce(max), it, 1)} cm/h',
          sampled,
        ),
      if (high?.freezingLevelM case final level?)
        (
          Icons.thermostat,
          context.words('Freezing level', 'Zero termico'),
          metresText(level),
          [
            altitude,
            if (high?.cloudCoverPct case final cloud?)
              context.words('cloud ${cloud.round()}%', 'nuvole ${cloud.round()}%'),
          ].join(' · '),
        ),
      if (high?.freezingLevelM == null && high?.cloudCoverPct != null)
        (
          Icons.cloud_outlined,
          context.words('Cloud cover', 'Nuvolosità'),
          '${high!.cloudCoverPct!.round()}%',
          altitude,
        ),
      if (d.maxProbabilityPct == null && d.maxPrecipitationMm != null)
        (
          Icons.umbrella_outlined,
          context.words('Peak precipitation', 'Precipitazioni max.'),
          '${_number(d.maxPrecipitationMm!, it, 1)} mm',
          context.words('In one hour', 'In un’ora'),
        ),
    ];
    Widget point(RoutePlace p) {
      final sky = _Sky.at(p);
      final name = switch (p.place) {
        PlaceKind.start => context.words('Start', 'Partenza'),
        PlaceKind.highPoint => altitude,
        PlaceKind.end =>
          route.shape == 'one way'
              ? context.words('Finish', 'Arrivo')
              : context.words('Return', 'Ritorno'),
        _ => context.words('On route', 'Sul percorso'),
      };
      final wind = [
        if (p.windKmh != null) '${p.windKmh!.round()}',
        if (p.gustsKmh != null) '${p.gustsKmh!.round()}',
      ].join(' / ');
      final units = p.windKmh == null
          ? context.words('gusts km/h', 'raffiche km/h')
          : p.gustsKmh == null
          ? context.words('wind km/h', 'vento km/h')
          : context.words('wind / gusts km/h', 'vento / raffiche km/h');
      Widget pair(String top, String bottom, {bool label = false}) => Column(
        crossAxisAlignment: label ? CrossAxisAlignment.start : CrossAxisAlignment.end,
        children: [
          Text(
            top,
            style: label
                ? Minimal.label
                : Minimal.number.copyWith(fontSize: 16, letterSpacing: -.4),
          ),
          Text(
            bottom,
            style: Minimal.note(context, 11),
            textAlign: label ? TextAlign.start : TextAlign.end,
          ),
        ],
      );
      final where = pair(
        name,
        '${clock(p.arrival)} · ${km(p.distanceM, italian: it)}',
        label: true,
      );
      final temp = pair(
        p.temperatureC == null ? '—' : '${p.temperatureC!.round()}°',
        context.words(sky.en, sky.it),
      );
      final air = pair(
        wind.isEmpty ? '—' : wind,
        [
          units,
          if (p.visibilityM case final v?)
            '${context.words("Visibility", "Visibilità")} ${_number(v / 1000, it, 1)} km',
        ].join(' · '),
      );
      return MergeSemantics(
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 11),
          child: LayoutBuilder(
            builder: (context, box) {
              if (box.maxWidth < MediaQuery.textScalerOf(context).scale(296)) {
                return Wrap(
                  spacing: 12,
                  runSpacing: 6,
                  children: [sky.symbol(context), where, temp, air],
                );
              }
              return Row(
                children: [
                  sky.symbol(context),
                  const SizedBox(width: 10),
                  Expanded(flex: 4, child: where),
                  Expanded(flex: 3, child: temp),
                  Expanded(flex: 5, child: air),
                ],
              );
            },
          ),
        ),
      );
    }

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (points.isNotEmpty)
          Container(
            decoration: _panel(context),
            padding: const EdgeInsets.symmetric(horizontal: 10),
            child: Column(
              children: [
                for (final (i, p) in points.indexed) ...[if (i > 0) Minimal.rule, point(p)],
              ],
            ),
          ),
        const SizedBox(height: 9),
        LayoutBuilder(
          builder: (context, box) {
            final width = box.maxWidth < MediaQuery.textScalerOf(context).scale(300)
                ? box.maxWidth
                : (box.maxWidth - 10) / 2;
            return Wrap(
              spacing: 10,
              runSpacing: 8,
              children: [
                for (final (icon, label, value, note) in stats)
                  Container(
                    width: width,
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
                    decoration: _panel(context).copyWith(borderRadius: BorderRadius.circular(14)),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            Icon(
                              icon,
                              size: 15,
                              color: Theme.of(context).colorScheme.onSurfaceVariant,
                            ),
                            const SizedBox(width: 4),
                            Expanded(child: Text(label, style: Minimal.note(context, 11))),
                          ],
                        ),
                        Text(value, style: Minimal.number.copyWith(letterSpacing: -.5)),
                        Text(note, style: Minimal.note(context, 10)),
                      ],
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _Manual extends StatefulWidget {
  const _Manual(this.starts, this.reference, this.route, this.result);
  final Comparison result;
  final List<RouteDeparture> starts;
  final RouteDeparture reference;
  final RouteView route;
  @override
  State<_Manual> createState() => _ManualState();
}

IconData _symbol(Factor factor) => switch (factor) {
  Factor.gust => Icons.wind_power_outlined,
  Factor.wind || Factor.windCold => Icons.air,
  Factor.darkness || Factor.daylightMargin => Icons.wb_twilight,
  Factor.storm => Icons.thunderstorm_outlined,
  Factor.visibility => Icons.visibility_outlined,
  Factor.fog => Icons.foggy,
  Factor.snowIce || Factor.snow || Factor.frost => Icons.ac_unit,
  Factor.cold || Factor.heat || Factor.freezingLevel => Icons.thermostat,
  Factor.cloud => Icons.cloud_outlined,
  Factor.rain ||
  Factor.intensity ||
  Factor.freezingRain ||
  Factor.wetTerrain => Icons.water_drop_outlined,
  _ => Icons.warning_amber_outlined,
};

class _Reason extends StatelessWidget {
  const _Reason(this.icon, this.label);
  final IconData icon;
  final String label;
  @override
  Widget build(BuildContext context) => Row(
    children: [
      Icon(icon, size: 19),
      const SizedBox(width: 8),
      Expanded(child: Text(label, style: Minimal.label)),
    ],
  );
}

/// Only adjacent departures with the same displayed assessment share a heading.
typedef _Summary = ({String status, String reason, IconData icon, bool blocked, bool favourable});

_Summary _summary(BuildContext c, RouteDeparture d, Comparison result) {
  final a = result.assessments.where((a) => a.departure == d).firstOrNull;
  final window = result.windows.where((w) => w.start.isAtSameMomentAs(d.start)).firstOrNull;

  final none = isUnavailable(d.status);
  final partial = !d.covered || missingPassage(d) != null;
  final stale = d.status == ForecastStatus.stale;
  final storm = d.stormRiskFrom != null || d.places.any((p) => _Sky.at(p) == _Sky.storm);
  final rain =
      d.rainLikelyFrom != null || d.maxProbabilityPct != null && d.maxProbabilityPct! >= likelyPct;
  final findings = (window?.worst.values ?? a?.findings)?.where(
    (f) => f.level != Attention.observed,
  );
  final primary = findings?.fold<Finding?>(
    null,
    (best, f) => best == null || f.level.index > best.level.index ? f : best,
  );
  final blocked = !none && (window?.blocked ?? a?.blocked ?? false);
  final sky = d.places.map(_Sky.at).where((s) => s != _Sky.unknown).firstOrNull;
  final favourable =
      !none &&
      a != null &&
      result.best != null &&
      window?.eligible == true &&
      !partial &&
      !stale &&
      (primary == null || primary.level.index < Attention.elevated.index);
  final status = none
      ? c.words('— · No forecast', '— · Senza previsione')
      : blocked
      ? c.words('Hike not recommended', 'Escursione sconsigliata')
      : a == null
      ? ''
      : !favourable
      ? c.words('Needs assessment', 'Da valutare')
      : c.words('Favourable weather conditions', 'Condizioni meteo favorevoli');
  final reason = [
    if (!none) ...[
      if (primary != null)
        [
          _factorLabel(c, primary.factor),
          if (primary.value case final v?) ?_value(c, primary.factor, v),
        ].join(' ')
      else if (storm)
        c.words('Storm risk', 'Rischio temporali')
      else if (rain)
        c.words('Rain likely', 'Pioggia probabile')
      else if (sky != null)
        c.words(sky.en, sky.it),
      if (primary == null && !storm && d.maxProbabilityPct != null)
        c.words(
          'Rain ${d.maxProbabilityPct!.round()}%',
          'Pioggia ${d.maxProbabilityPct!.round()}%',
        ),
      if (partial) c.words('Partial forecast', 'Previsione parziale'),
      if (stale) c.words('Outdated', 'Non aggiornata'),
      if (a != null && window == null)
        _gapLabel(c, Gap.margin)
      else if (window != null && window.scenarios.any((a) => a.gaps.isNotEmpty))
        _gapLabel(c, window.scenarios.firstWhere((a) => a.gaps.isNotEmpty).gaps.first),
    ],
  ].join(' · ');
  return (
    status: status,
    reason: reason,
    blocked: blocked,
    favourable: favourable,
    icon: none
        ? Icons.cloud_off_outlined
        : primary != null
        ? _symbol(primary.factor)
        : storm
        ? _Sky.storm.icon
        : rain
        ? _Sky.rain.icon
        : sky?.icon ?? Icons.info_outline,
  );
}

class _ManualState extends State<_Manual> {
  late RouteDeparture? open = widget.reference;
  final expanded = <DateTime>{};
  bool all = false;
  @override
  Widget build(BuildContext context) {
    final groups = <(_Summary, List<RouteDeparture>)>[];
    for (final d in widget.starts) {
      final summary = _summary(context, d, widget.result);
      if (groups.isEmpty ||
          groups.last.$1 != summary ||
          d.start.difference(groups.last.$2.last.start) != delayMargin) {
        groups.add((summary, []));
      }
      groups.last.$2.add(d);
    }
    final colors = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          alignment: WrapAlignment.spaceBetween,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text(day(widget.starts.first.start, italian: context.italian), style: Minimal.label),
            TextButton(
              onPressed: () => setState(() {
                all = !all;
                expanded.clear();
              }),
              child: Text(
                all
                    ? context.words('Group times', 'Raggruppa')
                    : context.words('All departures', 'Tutti gli orari'),
              ),
            ),
          ],
        ),
        for (final (summary, starts) in groups)
          Container(
            margin: const EdgeInsets.only(top: 10),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: _panel(context)
                .copyWith(border: starts.contains(open) ? Border.all(color: colors.primary) : null),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Builder(
                  builder: (context) {
                    final first = starts.first.start;
                    final show = all != expanded.contains(first);
                    final tint = summary.blocked
                        ? colors.error
                        : summary.favourable
                        ? (colors.brightness == Brightness.dark
                              ? const Color(0xffb6d5c6)
                              : const Color(0xff275e46))
                        : colors.brightness == Brightness.dark
                        ? const Color(0xffffca75)
                        : const Color(0xff805000);
                    return Semantics(
                      button: true,
                      expanded: show,
                      child: InkWell(
                        onTap: () => setState(() {
                          if (!expanded.remove(first)) expanded.add(first);
                        }),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          child: Row(
                            children: [
                              Icon(
                                summary.status.isEmpty
                                    ? summary.icon
                                    : summary.blocked
                                    ? Icons.dangerous_outlined
                                    : summary.favourable
                                    ? Icons.check_circle_outline
                                    : Icons.warning_amber_outlined,
                                size: 23,
                                color: summary.status.isEmpty ? colors.onSurface : tint,
                              ),
                              const SizedBox(width: 10),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      starts.length == 1
                                          ? clock(first)
                                          : '${clock(first)} – ${clock(starts.last.start)}',
                                      style: Minimal.heading,
                                    ),
                                    if (summary.status.isNotEmpty)
                                      Text(
                                        summary.status,
                                        style: Minimal.label.copyWith(color: tint),
                                      ),
                                    if (summary.reason.isNotEmpty)
                                      Text(summary.reason, style: Minimal.note(context, 13)),
                                  ],
                                ),
                              ),
                              Icon(show ? Icons.expand_less : Icons.expand_more),
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
                if (all != expanded.contains(starts.first.start))
                  for (final d in starts) ...[
                    Semantics(
                      button: true,
                      expanded: open == d,
                      child: InkWell(
                        onTap: () => setState(() => open = open == d ? null : d),
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(minHeight: 48),
                          child: Row(
                            children: [
                              Expanded(
                                child: Text(
                                  '${clock(d.start)} → ${clock(d.end)}',
                                  style: Minimal.heading,
                                ),
                              ),
                              Icon(open == d ? Icons.expand_less : Icons.expand_more),
                            ],
                          ),
                        ),
                      ),
                    ),
                    if (open == d)
                      _details(context, d)
                    else if ((returnLight(widget.route, d)?.late.inMinutes ?? 0) > 0)
                      _ReturnLight(widget.route, d),
                  ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _details(BuildContext context, RouteDeparture selected) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _ReturnLight(widget.route, selected),
      Text(
        context.words(
          'Passage times starting at ${clock(selected.start)} · CAI pace',
          'Passaggi con partenza ${clock(selected.start)} · passo CAI',
        ),
        style: Minimal.label,
      ),
      for (final assessment in widget.result.assessments.where((a) => a.departure == selected))
        _Evidence(assessment, widget.result.legs),
      if (!selected.covered || isUnavailable(selected.status) || missingPassage(selected) != null)
        Text(context.words('Incomplete coverage', 'Copertura incompleta'), style: Minimal.label),
      if (selected.stormRiskFrom case final storm?) Text(_stormLine(storm, context.italian)),
      if (selected.rainLikelyFrom case final rain?) Text(_rainLine(rain, context.italian)),
      if (!isUnavailable(selected.status) && selected.places.isNotEmpty)
        Disclosure(
          key: ValueKey(selected.start),
          title: context.words('Point forecasts', 'Previsioni per punto'),
          child: _Places(route: widget.route, departure: selected),
        ),
    ],
  );
}

/// `wind 12 · gusts 40 km/h`.
String _windLine(BuildContext context, num wind, num? gusts) {
  final parts = [
    context.words('wind ${wind.round()}', 'vento ${wind.round()}'),
    if (gusts != null) context.words('gusts ${gusts.round()}', 'raffiche ${gusts.round()}'),
  ];
  return '${parts.join(' · ')} km/h';
}

/// The conditions at the start, the high point and the end for one departure.
class _Places extends StatelessWidget {
  const _Places({required this.route, required this.departure});
  final RouteView route;
  final RouteDeparture departure;
  @override
  Widget build(BuildContext context) {
    final it = context.italian;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final p in departure.places) ...[
          Minimal.rule,
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 8,
            children: [
              _Sky.at(p).symbol(context, label: true),
              Text(
                p.place == PlaceKind.start
                    ? context.words('Start', 'Partenza')
                    : p.place == PlaceKind.highPoint
                    ? _highest(context, route)
                    : route.shape == 'one way'
                    ? context.words('Finish', 'Arrivo')
                    : context.words('Return', 'Ritorno'),
                style: Minimal.label,
              ),
              Text(
                [
                  clock(p.arrival),
                  km(p.distanceM, italian: it),
                  if (p.elevationM case final m?) '${m.round()} m',
                ].join(' · '),
                style: Minimal.note(context),
              ),
            ],
          ),
          Wrap(
            crossAxisAlignment: WrapCrossAlignment.center,
            spacing: 10,
            children: [
              if (p.temperatureC case final t?) Text('${_number(t, it)} °C', style: Minimal.label),
              Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    Icons.water_drop_outlined,
                    size: 16,
                    semanticLabel: context.words(
                      'Precipitation probability',
                      'Probabilità di precipitazioni',
                    ),
                  ),
                  Text(
                    p.probabilityPct == null ? '—' : '${p.probabilityPct!.round()}%',
                    style: Minimal.label,
                  ),
                ],
              ),
              if (p.precipitationMm case final mm?)
                Text('${_number(mm, it, 1)} mm/h', style: Minimal.note(context)),
              if (p.storm)
                Text(context.words('Storm risk', 'Rischio temporali'), style: Minimal.label),
            ],
          ),
          if (p.windKmh case final wind?)
            _Reason(Icons.air, _windLine(context, wind, p.gustsKmh))
          else if (p.gustsKmh case final gust?)
            _Reason(
              _symbol(Factor.gust),
              '${_factorLabel(context, Factor.gust)} ${gust.round()} km/h',
            ),
          Text(
            [
              if (p.freezingLevelM case final zero?)
                context.words('0 °C at ${zero.round()} m', '0 °C a ${zero.round()} m'),
              if (p.cloudCoverPct case final cloud?)
                context.words('cloud ${cloud.round()}%', 'nuvole ${cloud.round()}%'),
              if (p.visibilityM case final v?)
                context.words(
                  'visibility ${_number(v / 1000, it, v < 1000 ? 1 : 0)} km',
                  'visibilità ${_number(v / 1000, it, v < 1000 ? 1 : 0)} km',
                ),
            ].join(' · '),
            style: Minimal.note(context),
          ),
          const SizedBox(height: 8),
        ],
      ],
    );
  }
}

/// The x axis follows route distance. Missing observations break the line.
class _Probability extends CustomPainter {
  const _Probability(this.samples, this.color);
  final List<RouteSample> samples;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color
      ..strokeWidth = 2;
    final distance = samples.last.distanceM - samples.first.distanceM;
    Offset? last;
    for (final sample in samples) {
      final pct = sample.probabilityPct;
      if (pct == null) {
        last = null;
        continue;
      }
      final x = distance == 0 ? 0.5 : (sample.distanceM - samples.first.distanceM) / distance;
      final at = Offset(4 + (size.width - 8) * x, 4 + (size.height - 8) * (1 - pct / 100));
      if (last != null && at.dx > last.dx) {
        canvas.drawPath(
          Path()
            ..moveTo(last.dx, last.dy)
            ..lineTo(at.dx, at.dy)
            ..lineTo(at.dx, size.height)
            ..lineTo(last.dx, size.height)
            ..close(),
          Paint()..color = color.withValues(alpha: .13),
        );
        canvas.drawLine(last, at, paint);
      }
      canvas.drawCircle(at, 3, paint);
      last = at;
    }
  }

  @override
  bool shouldRepaint(_Probability old) => samples != old.samples || color != old.color;
}

class _Now extends StatelessWidget {
  const _Now(this.current, this.updated, {this.dailyAcquisition});
  final DateTime? dailyAcquisition;
  final RouteRainAnswer current;

  /// When [current] was worked out.
  final DateTime? updated;
  @override
  Widget build(BuildContext context) {
    final it = context.italian;
    final points = current.samples;
    String percent(RouteSample p) =>
        p.probabilityPct == null ? '—' : '${p.probabilityPct!.round()}%';
    return Container(
      decoration: _panel(context),
      padding: const EdgeInsets.all(12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.words('Rain if leaving now', 'Pioggia partendo ora'),
            style: Minimal.heading,
          ),
          if (points.isNotEmpty) ...[
            const SizedBox(height: 8),
            Semantics(
              label: context.words('Rain probability (%)', 'Probabilità di pioggia (%)'),
              child: CustomPaint(
                size: const Size(double.infinity, 60),
                painter: _Probability(points, Theme.of(context).colorScheme.primary),
              ),
            ),
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 8,
              children: [
                for (final index in {0, points.length ~/ 2, points.length - 1})
                  Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(percent(points[index]), style: Minimal.label),
                      Text(
                        '${clock(points[index].arrival)} · ${km(points[index].distanceM, italian: it)}',
                        style: Minimal.note(context, 11),
                      ),
                    ],
                  ),
              ],
            ),
            Text(
              context.words(
                'Arrival ${clock(points.last.arrival)}',
                'Arrivo ${clock(points.last.arrival)}',
              ),
              style: Minimal.label,
            ),
          ],
          if (current.rainLikelyFrom case final r?)
            _Reason(
              Icons.umbrella_outlined,
              '${context.words("Rain likely", "Pioggia probabile")} · ${clock(r.arrival)} · ${km(r.distanceM, italian: it)}',
            ),
          if (current.stormRiskFrom case final r?)
            _Reason(
              Icons.thunderstorm_outlined,
              '${context.words("Storm risk", "Rischio temporali")} · ${clock(r.arrival)} · ${km(r.distanceM, italian: it)}',
            ),
          if (!_complete(current))
            Text(context.words('Partial coverage', 'Copertura parziale'), style: Minimal.label),
          if (current.stale) Text(staleLine(current.fetchedAt, italian: it), style: Minimal.label),
          if (isDemo(current.data))
            Text(
              context.words('DEMO DATA, not real weather', 'DEMO: dati meteo simulati'),
              style: Minimal.note(context),
            ),
          if ((current.fetchedAt ?? updated) case final at?
              when current.fetchedAt == null || dailyAcquisition?.isAtSameMomentAs(at) != true)
            Text(
              context.words(
                current.fetchedAt == null
                    ? 'Calculated ${dayAndClock(at)}'
                    : 'Updated at ${dayAndClock(at)}',
                current.fetchedAt == null
                    ? 'Calcolo locale · ${dayAndClock(at, italian: true)}'
                    : 'Meteo acquisito ${dayAndClock(at, italian: true)}',
              ),
              style: Minimal.note(context),
            ),
          _Samples(points),
          _CreditLinks(sources: [current.data]),
        ],
      ),
    );
  }
}

class _Evidence extends StatelessWidget {
  const _Evidence(this.assessment, this.legs);
  final Assessment assessment;
  final List<Leg> legs;
  @override
  Widget build(BuildContext context) {
    final seen = <Factor>{};
    final findings = assessment.findings.where((f) => f.level != Attention.observed).toList()
      ..sort((a, b) => b.level.index.compareTo(a.level.index));

    final passages = assessment.passages(legs).where((p) => p.worst != null);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final gap in assessment.gaps)
          Text(_gapLabel(context, gap), style: Minimal.note(context)),
        for (final f in findings.where((f) => seen.add(f.factor)).take(3))
          Text('${_band(context, f.level)} · ${_reason(context, f)}', style: Minimal.label),
        Disclosure(
          title: context.words('Sampled sections', 'Tratti campionati'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.words(
                  '${assessment.affectedMinutes} min of walking overlap hours with warnings at '
                      'sampled points. Actual exposure duration is unknown.',
                  '${assessment.affectedMinutes} min di cammino ricadono in ore con criticità ai '
                      'punti campionati. Durata effettiva di esposizione ignota.',
                ),
              ),
              for (final (from, to) in assessment.uncovered)
                Text(
                  '${km(from, italian: context.italian)}–${km(to, italian: context.italian)} · '
                  '${_gapLabel(context, Gap.stretches)}',
                  style: Minimal.note(context),
                ),
              for (final p in passages)
                Text(
                  [
                    '${clock(p.enter)}–${clock(p.leave)}',
                    km(p.leg.to, italian: context.italian),
                    '${p.leg.gradePct.round()}%',
                    ?p.leg.difficulty,
                    _band(context, p.worst!),
                  ].join(' · '),
                  style: Minimal.note(context),
                ),
            ],
          ),
        ),
      ],
    );
  }
}

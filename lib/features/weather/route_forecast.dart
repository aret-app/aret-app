part of 'rain_along_the_way.dart';

enum _Sky {
  unknown(Icons.help_outline, 'Unknown', 'N/D'),
  clear(Icons.wb_sunny_outlined, 'Clear', 'Cielo limpido'),
  scattered(Icons.cloud_queue, 'Partly cloudy', 'Poco nuvoloso'),
  cloudy(Icons.cloud_outlined, 'Cloudy', 'Nuvole'),
  fog(Icons.foggy, 'Fog', 'Nebbia'),
  rain(Icons.umbrella_outlined, 'Rain', 'Pioggia'),
  snow(Icons.ac_unit, 'Snow', 'Neve'),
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
      color: this == clear
          ? (dark ? const Color(0xffffd477) : const Color(0xff865700))
          : (dark ? const Color(0xffb5cfe9) : const Color(0xff355976)),
    );
  }
}

String _date(BuildContext context, RouteDay item, {bool short = false}) {
  final date = DateTime.tryParse(item.date);
  if (date == null) return item.date;
  final it = context.italian;
  final today = item.date == italianDate(DateTime.now());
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
  const _DayRow(this.item, this.selected, this.outdatedForecast);
  final bool outdatedForecast;
  final RouteDay item;
  final bool selected;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final starts = item.departures.where((d) => !isUnavailable(d.status));
    final places = starts.expand((d) => d.places);
    final temperatures = places.map((p) => p.temperatureC).nonNulls;
    final chances = starts.map((d) => d.maxProbabilityPct).nonNulls;
    final sky = starts.any((d) => d.stormRiskFrom != null)
        ? _Sky.storm
        : places.map(_Sky.at).fold(_Sky.unknown, (a, b) => a.index > b.index ? a : b);
    final partial = item.departures.any(
      (d) => !d.covered || isUnavailable(d.status) || missingPassage(d) != null,
    );
    final temp = temperatures.isEmpty
        ? '—'
        : '${temperatures.reduce(min).round()}° / ${temperatures.reduce(max).round()}°';
    final chance = chances.isEmpty ? '—' : '${chances.reduce(max).round()}%';
    final status = starts.isEmpty
        ? context.words('No forecast', 'Senza previsione')
        : outdatedForecast || item.departures.any((d) => d.status == ForecastStatus.stale)
        ? context.words('Outdated', 'Non aggiornata')
        : partial
        ? context.words('Partial', 'Parziale')
        : null;
    return Semantics(
      selected: selected,
      label: [
        _date(context, item),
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
                _date(context, item, short: true),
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

class _NextDays extends StatefulWidget {
  const _NextDays({required this.route, required this.days, required this.current});
  final RouteView route;
  final Future<RouteDaysAnswer> days;
  final RouteRainAnswer? current;
  @override
  State<_NextDays> createState() => _NextDaysState();
}

class _NextDaysState extends State<_NextDays> {
  RouteDay? _selected;
  late final Timer _expiry;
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
            _DayRow(item, item == selected, outdated(answer, DateTime.now())),
            Minimal.rule,
          ],
          const SizedBox(height: 16),
          Text(
            context.words(
              'Forecasts change. Official alerts may be unavailable for later dates.',
              'Le previsioni cambiano. Le allerte ufficiali possono non essere disponibili per date lontane.',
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
            if (current != null && !_unavailable(current)) _Now(current),
            if (snapshot.hasError)
              Text(describeApiError(snapshot.error!, italian: it), style: Minimal.note(context)),
            const _Credits(),
          ],
        );
      }
      final now = DateTime.now();
      final selected = _selected ?? answer.days.first;
      final starts = selected.departures.where((d) => d.start.isAfter(now)).toList();
      final extra =
          current?.alerts.where(
            (a) =>
                a.date == selected.date &&
                !selected.alerts.any((b) => alertLine(a) == alertLine(b)),
          ) ??
          [];
      final alerts = [...selected.alerts, ...extra];
      final comparison = extra.isEmpty
          ? compareDay(widget.route, answer, selected, now)
          : Comparison(Outlook.adverse, alerts: alerts);
      final best = comparison.best;
      final reference =
          (best == null
              ? null
              : starts.where((d) => d.start.isAtSameMomentAs(best.start)).firstOrNull) ??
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
          Semantics(
            button: true,
            child: InkWell(
              key: const ValueKey('weather-date'),
              onTap: () => _pick(answer, selected),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                constraints: const BoxConstraints(minHeight: 48),
                decoration: _panel(context).copyWith(borderRadius: BorderRadius.circular(14)),
                child: Row(
                  children: [
                    Icon(Icons.calendar_today_outlined, color: colors.primary, size: 19),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _date(context, selected),
                        style: Minimal.label.copyWith(fontSize: 15),
                      ),
                    ),
                    const Icon(Icons.expand_more, size: 19),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 10),
          if (demo)
            Text(
              context.words('DEMO DATA, not real weather', 'DEMO: dati meteo simulati'),
              style: Minimal.label,
            ),
          for (final a in alerts) _Alert(alert: a, bulletin: answer.alertsData),
          if (!selected.alertsChecked || isDemo(answer.alertsData))
            Text(
              context.words(
                'Civil Protection alerts unavailable for this day',
                'Allerte Protezione Civile non disponibili per questo giorno',
              ),
              style: Minimal.label.copyWith(color: colors.error),
            ),
          if (old || reference?.status == ForecastStatus.stale)
            Text(
              context.words('Outdated forecast', 'Previsione non aggiornata'),
              style: Minimal.label.copyWith(color: colors.error),
            ),
          if (none || reference != null && isUnavailable(reference.status))
            _Placeholder(text: weatherUnavailable(italian: it)),
          _Advice(widget.route, comparison, selected),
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
            _Overview(reference, widget.route),
          ] else if (reference == null && !none)
            Text(
              context.words(
                'No departures left for this day',
                'Nessuna partenza rimasta per il giorno scelto',
              ),
            ),
          if (current != null && selected.date == italianDate(now) && !_unavailable(current))
            _Now(current),
          if (starts.isNotEmpty && !none)
            TextButton(
              onPressed: () => _sheet<void>(
                context,
                context.words('Compare departures', 'Confronto orari'),
                _Manual(starts, reference!, widget.route),
              ),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      context.words('Details and departure times', 'Dettagli e confronto orari'),
                      style: Minimal.label,
                    ),
                  ),
                  const Icon(Icons.chevron_right),
                ],
              ),
            ),
          Minimal.rule,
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
                          'Device time (${now.timeZoneName}). Days follow Italian time. CAI pace. Even 0% does not rule out rain.',
                          'Ora del dispositivo (${now.timeZoneName}). Giorni in ora italiana. Passo CAI. Anche lo 0% non esclude pioggia.',
                        ),
                      ),
                      Text(
                        context.words(
                          'Estimates for 7 km grid cells. Only temperature is adjusted for elevation. Wind on ridges can be much stronger.',
                          'Stime per celle di 7 km. Solo la temperatura è corretta per la quota. Sulle creste il vento può essere molto più forte.',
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

class _Advice extends StatelessWidget {
  const _Advice(this.route, this.result, this.item);
  final RouteView route;
  final Comparison result;
  final RouteDay item;

  @override
  Widget build(BuildContext context) {
    final best = result.best;
    final colors = Theme.of(context).colorScheme;
    final dark = Theme.of(context).brightness == Brightness.dark;
    final adverse = result.outlook == Outlook.adverse;
    final tint = adverse
        ? (dark ? const Color(0xfff1b58d) : const Color(0xff883e10))
        : best != null
        ? (dark ? const Color(0xffb6d5c6) : const Color(0xff275e46))
        : colors.onSurfaceVariant;
    final reason = [
      if (result.alerts.isNotEmpty) context.words('Official alert', 'Allerta ufficiale'),
      if (result.storms) context.words('Storm risk', 'Rischio temporali'),
      if (result.rain) context.words('Rain likely', 'Pioggia probabile'),
    ].join(' · ');
    final heading = switch (result.outlook) {
      Outlook.compared => '${clock(best!.start)}–${clock(best.start.add(delayMargin))}',
      Outlook.adverse => context.words('No favourable window', 'Nessuna fascia favorevole'),
      _ => context.words('Insufficient data', 'Dati insufficienti'),
    };
    final start = best?.start.add(Duration(minutes: route.durationMin));
    final gap = item.departures.map(missingPassage).nonNulls.firstOrNull;
    final detail = start != null
        ? context.words(
            'Estimated return ${clock(start)}–${clock(start.add(delayMargin))}',
            'Rientro stimato tra le ${clock(start)} e le ${clock(start.add(delayMargin))}.',
          )
        : adverse
        ? reason
        : route.shape == 'one way'
        ? context.words('Return not covered', 'Rientro non coperto')
        : result.outlook == Outlook.tooLate
        ? context.words('Too few departures left', 'Non restano abbastanza partenze')
        : !item.alertsChecked
        ? context.words('Bulletin not verified', 'Bollettino non verificato')
        : gap == PlaceKind.end
        ? context.words('Missing return forecast', 'Manca la previsione per il rientro')
        : gap == PlaceKind.highPoint
        ? context.words('Missing high point forecast', 'Manca la previsione in quota')
        : gap == PlaceKind.start
        ? context.words('Missing start forecast', 'Manca la previsione alla partenza')
        : item.departures.any((d) => italianDate(d.end) != item.date)
        ? context.words(
            'Overnight coverage not verified',
            'Copertura dopo mezzanotte non verificata',
          )
        : context.words(
            'Full, current coverage required through return',
            'Serve copertura aggiornata fino al rientro',
          );
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(13, 11, 10, 0),
      decoration: _panel(context).copyWith(
        color: Color.alphaBlend(tint.withValues(alpha: .09), colors.surfaceContainerLow),
        border: Border.all(color: tint.withValues(alpha: .36)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Icon(adverse ? Icons.warning_amber_outlined : Icons.schedule, size: 18, color: tint),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  [
                    context.words('ARET ADVICE', 'CONSIGLIO ARET'),
                    if (best != null) context.words('LOWER EXPOSURE', 'FASCIA MENO ESPOSTA'),
                  ].join(' · '),
                  style: Minimal.label.copyWith(color: tint, fontSize: 11),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(
            heading,
            style: Minimal.title.copyWith(fontSize: best == null ? 21 : 26, letterSpacing: -.6),
          ),
          const SizedBox(height: 3),
          Text(detail, style: Minimal.note(context, 13)),
          const SizedBox(height: 7),
          Minimal.rule,
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                context.words('Rain and storms only', 'Solo pioggia e temporali'),
                style: Minimal.label,
              ),
              TextButton(
                onPressed: () => _sheet<void>(
                  context,
                  context.words('Comparison method', 'Metodo di confronto'),
                  Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        [
                          '↑ ${route.ascentM.round()} m',
                          '↓ ${route.descentM.round()} m',
                          ?route.difficulty,
                          hoursMinutes(route.durationMin),
                        ].join(' · '),
                        style: Minimal.heading,
                      ),
                      if (best != null)
                        Text(
                          context.words(
                            '${result.count} windows · peak ${best.probability.round()}% · ${_number(best.mm, false, 1)} mm',
                            '${result.count} fasce · massimi ${best.probability.round()}% · ${_number(best.mm, true, 1)} mm',
                          ),
                        ),
                      Text(
                        context.words(
                          'CAI pace, starts every 30 minutes from 06:00 to 14:00 Italian time. Each start is paired with the next for a 30 minute delay. We need two complete pairs, current forecasts and verified alerts.',
                          'Passo CAI, partenze ogni 30 minuti dalle 06:00 alle 14:00 italiane. Ogni partenza è valutata anche con 30 minuti di ritardo. Servono due coppie complete, previsioni aggiornate e allerte verificate.',
                        ),
                      ),
                      Text(
                        context.words(
                          'We exclude alerts, storms and likely rain (including peaks ≥ $likelyPct%). Lowest peak chance first, then mm, then earliest start.',
                          'Escludiamo allerte, temporali e pioggia probabile (anche picchi ≥ $likelyPct%). Prima la probabilità massima più bassa, poi i mm, poi l’orario più vicino.',
                        ),
                      ),
                      Text(
                        context.words(
                          'Wind, temperature, visibility, snow and terrain are excluded. Check bulletins and conditions on site. You or your guide decide.',
                          'Vento, temperatura, visibilità, neve e terreno sono esclusi. Consulta i bollettini e verifica sul posto. Decidi tu o la guida.',
                        ),
                      ),
                    ],
                  ),
                ),
                child: Text(context.words('Why?  ›', 'Perché?  ›')),
              ),
            ],
          ),
        ],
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
    final altitude = context.words('High point', 'In quota');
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
              : context.words('Return', 'Rientro'),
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
      final air = pair(wind.isEmpty ? '—' : wind, units);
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
  const _Manual(this.starts, this.reference, this.route);
  final List<RouteDeparture> starts;
  final RouteDeparture reference;
  final RouteView route;
  @override
  State<_Manual> createState() => _ManualState();
}

class _ManualState extends State<_Manual> {
  late RouteDeparture selected = widget.reference;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Text(
        context.words(
          'Passage times starting at ${clock(selected.start)} · CAI pace',
          'Passaggi con partenza ${clock(selected.start)} · passo CAI',
        ),
        style: Minimal.label,
      ),
      if (!selected.covered || isUnavailable(selected.status) || missingPassage(selected) != null)
        Text(context.words('Incomplete coverage', 'Copertura incompleta'), style: Minimal.label),
      if (selected.stormRiskFrom case final storm?) Text(_stormLine(storm, context.italian)),
      if (selected.rainLikelyFrom case final rain?) Text(_rainLine(rain, context.italian)),
      if (!isUnavailable(selected.status)) _Places(route: widget.route, departure: selected),
      for (final d in widget.starts)
        _DepartureRow(
          departure: d,
          selected: d == selected,
          onTap: () {
            setState(() => selected = d);
            Scrollable.of(context).position
                .animateTo(0, duration: const Duration(milliseconds: 220), curve: Curves.easeOut);
          },
        ),
    ],
  );
}

class _DepartureRow extends StatelessWidget {
  const _DepartureRow({required this.departure, required this.selected, required this.onTap});
  final RouteDeparture departure;
  final bool selected;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final d = departure;
    final scheme = Theme.of(context).colorScheme;
    final none = isUnavailable(d.status);
    final risk = d.stormRiskFrom != null || d.places.any((p) => _Sky.at(p) == _Sky.storm)
        ? context.words('Storm risk', 'Rischio temporali')
        : d.rainLikelyFrom != null || (d.maxProbabilityPct ?? 0) >= likelyPct
        ? context.words('Rain likely', 'Pioggia probabile')
        : null;
    final coverage = none
        ? context.words('No forecast', 'Senza previsione')
        : !d.covered || missingPassage(d) != null
        ? context.words('Partial forecast', 'Previsione parziale')
        : null;
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: onTap,
        child: Container(
          constraints: const BoxConstraints(minHeight: 48),
          padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
          color: selected ? scheme.primary.withValues(alpha: .10) : null,
          child: Row(
            children: [
              Expanded(
                flex: 3,
                child: Text('${clock(d.start)} → ${clock(d.end)}', style: Minimal.label),
              ),
              Icon(
                d.stormRiskFrom != null
                    ? Icons.thunderstorm_outlined
                    : none
                    ? Icons.cloud_off_outlined
                    : Icons.water_drop_outlined,
                size: 18,
                color: risk != null && !none ? scheme.error : scheme.primary,
              ),
              const SizedBox(width: 6),
              Expanded(
                flex: 4,
                child: Text(
                  [
                    switch (d.maxProbabilityPct) {
                      final pct? => '${pct.round()}%',
                      null => '—',
                    },
                    ?risk,
                    ?coverage,
                    if (d.status == ForecastStatus.stale)
                      context.words('Outdated', 'Non aggiornata'),
                  ].join(' · '),
                  style: Minimal.label.copyWith(color: risk != null && !none ? scheme.error : null),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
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
    final primary = Theme.of(context).colorScheme.primary;
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: _panel(context),
      child: LayoutBuilder(
        builder: (context, box) {
          final stacked = box.maxWidth < MediaQuery.textScalerOf(context).scale(295);
          final cells = [
            for (final p in departure.places)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 6),
                child: Column(
                  children: [
                    Text(
                      switch (p.place) {
                        PlaceKindKnown(value: PlaceKindValue.start) => context.words(
                          'Start',
                          'Partenza',
                        ),
                        PlaceKindKnown(value: PlaceKindValue.highPoint) => context.words(
                          'High point',
                          'Punto più alto',
                        ),
                        _ =>
                          route.shape == 'one way'
                              ? context.words('Finish', 'Arrivo')
                              : context.words('Return', 'Rientro'),
                      },
                      style: Minimal.label,
                      textAlign: TextAlign.center,
                    ),
                    Text(
                      [
                        clock(p.arrival),
                        km(p.distanceM, italian: it),
                        if (p.elevationM case final m?) '${m.round()} m',
                      ].join(' · '),
                      style: Minimal.note(context),
                      textAlign: TextAlign.center,
                    ),
                    const SizedBox(height: 5),
                    Icon(
                      p.storm ? Icons.thunderstorm_outlined : Icons.water_drop_outlined,
                      color: primary,
                    ),
                    Text(
                      p.probabilityPct == null ? '—' : '${p.probabilityPct!.round()}%',
                      style: Minimal.number,
                    ),
                    if (p.precipitationMm case final mm?)
                      Text('${_number(mm, it, 1)} mm', style: Minimal.note(context)),
                    if (p.storm)
                      Text(
                        context.words('Storm risk', 'Rischio temporali'),
                        style: Minimal.label,
                        textAlign: TextAlign.center,
                      ),
                    if (p.temperatureC case final t?)
                      Text('${_number(t, it)} °C', style: Minimal.label),
                    if (p.windKmh case final wind?)
                      Text(
                        _windLine(context, wind, p.gustsKmh),
                        style: Minimal.note(context),
                        textAlign: TextAlign.center,
                      ),
                    if (p.freezingLevelM case final zero?)
                      Text(
                        context.words('0 °C at ${zero.round()} m', '0 °C a ${zero.round()} m'),
                        style: Minimal.note(context),
                        textAlign: TextAlign.center,
                      ),
                    if (p.cloudCoverPct case final cloud?)
                      Text(
                        [
                          context.words('cloud ${cloud.round()}%', 'nuvole ${cloud.round()}%'),
                          if (p.visibilityM case final v?)
                            context.words(
                              'visibility ${_number(v / 1000, it, v < 1000 ? 1 : 0)} km',
                              'visibilità ${_number(v / 1000, it, v < 1000 ? 1 : 0)} km',
                            ),
                        ].join(' · '),
                        style: Minimal.note(context),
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
    );
  }
}

/// Preserve the separate setting-off-now forecast, also after the last scheduled start.
class _Now extends StatelessWidget {
  const _Now(this.current);
  final RouteRainAnswer current;
  @override
  Widget build(BuildContext context) {
    final it = context.italian;
    return Disclosure(
      title: context.words('Rain if leaving now', 'Pioggia partendo ora'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          for (final line in rainSummary(current, italian: it, includeAlerts: false))
            Text(line, style: Minimal.label),
          for (final p in current.samples)
            Text(
              [
                '${clock(p.arrival)} · ${km(p.distanceM, italian: it)}',
                p.probabilityPct == null ? '—' : '${p.probabilityPct!.round()}%',
                if (p.storm) context.words('Storm risk', 'Rischio temporali'),
              ].join(' · '),
              style: Minimal.note(context),
            ),
          _CreditLinks(sources: [current.data]),
        ],
      ),
    );
  }
}

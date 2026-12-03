/// Rain along the way (weather-svc `POST /v1/route`, ADR-0018): when the hiker reaches each point
/// at their pace, and the forecast there for that hour.
///
/// Wording is a safety rule: "chance of rain", "thunderstorm forecast", with the forecast's time;
/// never anything that promises dry weather.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/language.dart';
import '../../app/providers.dart';
import '../route/format.dart';
import '../route/route_view.dart';
import 'time_format.dart';

/// Rain counts as likely from this chance on (as weather-svc's `rain_likely_from`).
const likelyPct = 50;

/// The request for [route], setting off at [start] at [pace] × the DIN times. Sends the card's
/// time and length, so the arrivals agree with the card.
RouteRainRequest rainRequest(RouteView route, DateTime start, double pace) => RouteRainRequest(
  points: [
    for (final (i, sample) in route.samples.indexed)
      [
        _round(route.positions[i].longitude, 6),
        _round(route.positions[i].latitude, 6),
        _round(sample.ele, 1),
      ],
  ],
  start: start.toUtc(),
  pace: _round(pace, 2),
  walkingMin: route.durationMin,
  lengthM: route.lengthM,
);

double _round(double value, int decimals) {
  final factor = [1, 10, 100, 1000, 10000, 100000, 1000000][decimals];
  return (value * factor).round() / factor;
}

/// Whether the answer is the backend's made-up demo weather (`WEATHER_DEMO`).
bool isDemo(Credit credit) => credit.attribution.startsWith('DEMO');

/// The answer in short lines, data only.
List<String> rainSummary(RouteRainAnswer answer, {bool italian = false}) {
  String at(RouteMoment moment) =>
      'km ${km(moment.distanceM, italian: italian).split(' ').first}, ${clock(moment.arrival)}';
  final complete =
      answer.samples.isNotEmpty &&
      !answer.beyondForecast &&
      answer.samples.every((sample) => sample.probabilityPct != null);
  final fetched = dayAndClock(answer.fetchedAt, italian: italian);
  final duration = hoursMinutes(answer.durationMin);
  return [
    if (isDemo(answer.data)) italian ? 'DEMO: dati meteo simulati' : 'DEMO DATA, not real weather',
    italian ? '⏱ $duration a questo passo' : '⏱ $duration at this pace',
    if (answer.rainLikelyFrom case final likely?)
      italian
          ? 'Probabilità di pioggia ≥ $likelyPct % da ${at(likely)}'
          : 'Chance of rain ≥ $likelyPct % from ${at(likely)}'
    else if (complete)
      italian
          ? 'Probabilità di pioggia < $likelyPct % lungo il percorso'
          : 'Chance of rain < $likelyPct % all the way',
    if (!complete)
      italian
          ? 'Previsioni mancanti su parte o tutto il percorso'
          : 'Forecast missing for part or all of this route',
    if (answer.stormRiskFrom case final storm?)
      italian ? 'Rischio di temporale da ${at(storm)}' : 'Thunderstorm forecast from ${at(storm)}',
    if (answer.beyondForecast)
      italian ? 'L’arrivo supera l’orizzonte di previsione' : 'The end is past the forecast',
    if (italian)
      'Aggiornamento: $fetched${answer.stale ? ' (dati non aggiornati)' : ''}'
    else
      'Forecast fetched $fetched${answer.stale ? ' (outdated)' : ''}',
  ];
}

/// Start time, pace, and the forecast at each point when the hiker gets there.
class RainAlongTheWay extends ConsumerStatefulWidget {
  const RainAlongTheWay({super.key, required this.route});

  final RouteView route;

  @override
  ConsumerState<RainAlongTheWay> createState() => _RainAlongTheWayState();
}

class _RainAlongTheWayState extends ConsumerState<RainAlongTheWay> {
  late DateTime _start = nextFullHour(DateTime.now());
  double _pace = 1;
  AsyncValue<RouteRainAnswer>? _answer;
  int _request = 0;

  Future<void> _pickStart() async {
    final now = DateTime.now();
    final day = await showDatePicker(
      context: context,
      initialDate: _start,
      firstDate: DateTime(now.year, now.month, now.day),
      lastDate: now.add(const Duration(days: 2)),
    );
    if (day == null || !mounted) return;
    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(_start),
    );
    if (time == null) return;
    setState(() {
      _start = DateTime(day.year, day.month, day.day, time.hour, time.minute);
      _request++;
      _answer = null;
    });
  }

  Future<void> _check() async {
    final request = ++_request;
    setState(() => _answer = const AsyncLoading());
    final answer = await AsyncValue.guard(
      () => ref
          .read(aretApiProvider)
          .weather
          .routeRain(body: rainRequest(widget.route, _start, _pace)),
    );
    if (mounted && request == _request) setState(() => _answer = answer);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.words('Rain along the way', 'Pioggia lungo il percorso'),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            OutlinedButton.icon(
              onPressed: _pickStart,
              icon: const Icon(Icons.schedule),
              label: Text(
                context.words(
                  'Start ${dayAndClock(_start)}',
                  'Partenza ${dayAndClock(_start, italian: true)}',
                ),
              ),
            ),
            FilledButton(
              onPressed: _answer is AsyncLoading ? null : _check,
              child: Text(context.words('Check', 'Verifica')),
            ),
          ],
        ),
        Row(
          children: [
            Tooltip(
              message: context.words(
                'Your time against the DIN times: 1.2 = 20 % slower. '
                    'The app will compute it from your own tracks, on the device.',
                'Il tuo tempo rispetto al tempo DIN: 1,2 indica il 20% in più. Il calcolo dalle attività personali avverrà sul dispositivo.',
              ),
              child: Text(
                context.words(
                  'Pace ×${_pace.toStringAsFixed(2)}',
                  'Passo ×${_pace.toStringAsFixed(2).replaceAll('.', ',')}',
                ),
              ),
            ),
            Expanded(
              child: Slider(
                value: _pace,
                min: 0.5,
                max: 2,
                divisions: 30,
                label: '×${_pace.toStringAsFixed(2)}',
                onChanged: (pace) => setState(() {
                  _pace = pace;
                  _request++;
                  _answer = null;
                }),
              ),
            ),
          ],
        ),
        switch (_answer) {
          AsyncData(:final value) => _Result(answer: value),
          AsyncError(:final error) => Text(
            describeApiError(error, italian: context.italian),
            style: TextStyle(color: theme.colorScheme.error),
          ),
          AsyncLoading() => const LinearProgressIndicator(),
          null => const SizedBox.shrink(),
        },
        const SizedBox(height: 4),
        Text(
          context.words(
            'Hourly forecast at each point when you get there at this pace. A chance under '
                '$likelyPct % is not a promise of dry weather: summer storms form within minutes.',
            'Previsione oraria lungo il percorso, in base al passo e all’arrivo stimato. Una probabilità inferiore al $likelyPct % non garantisce tempo asciutto: i temporali estivi possono formarsi in pochi minuti.',
          ),
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// The summary, and one cell every 500 m: km and chance, shaded by the chance; storms outlined.
class _Result extends StatelessWidget {
  const _Result({required this.answer});

  final RouteRainAnswer answer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final line in rainSummary(answer, italian: context.italian))
          Text(
            line,
            style: line.startsWith('DEMO') || line.startsWith('Thunderstorm')
                ? TextStyle(color: theme.colorScheme.error, fontWeight: FontWeight.w600)
                : null,
          ),
        const SizedBox(height: 8),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(children: [for (final sample in answer.samples) _Cell(sample: sample)]),
        ),
        const SizedBox(height: 4),
        Text(
          '${answer.data.attribution} (${answer.data.license})',
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

class _Cell extends StatelessWidget {
  const _Cell({required this.sample});

  final RouteSample sample;

  @override
  Widget build(BuildContext context) {
    final chance = sample.probabilityPct?.toDouble();
    final background = chance == null
        ? Colors.grey.shade300
        : HSLColor.fromAHSL(1, 210, 0.8, 0.96 - chance / 100 * 0.45).toColor();
    final dark = chance != null && chance >= 60;
    final at = '${km(sample.distanceM, italian: context.italian)}, ${clock(sample.arrival)}';
    final mm = sample.precipitationMm;
    final rain = mm == null
        ? context.words('rainfall unavailable', 'precipitazione non disponibile')
        : context.words(
            '${mm.toStringAsFixed(1)} mm in the hour',
            '${mm.toStringAsFixed(1).replaceAll('.', ',')} mm nell’ora',
          );
    final probability = chance == null
        ? context.words('chance unavailable', 'probabilità non disponibile')
        : context.words('chance ${chance.round()} %', 'probabilità ${chance.round()} %');
    return Tooltip(
      message:
          '$at · $rain · $probability${sample.storm ? context.words(', thunderstorm', ', temporale') : ''}',
      child: Container(
        constraints: const BoxConstraints(minHeight: 48, minWidth: 48),
        margin: const EdgeInsets.only(right: 2),
        padding: const EdgeInsets.symmetric(vertical: 4),
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(4),
          border: sample.storm ? Border.all(color: const Color(0xFF7B1FA2), width: 2) : null,
        ),
        child: Column(
          children: [
            Text(
              (sample.distanceM / 1000).toStringAsFixed(1),
              style: TextStyle(fontSize: 11, color: dark ? Colors.white : Colors.black87),
            ),
            Text(
              chance == null ? '–' : '${chance.round()}%',
              style: TextStyle(fontSize: 11, color: dark ? Colors.white : Colors.black87),
            ),
          ],
        ),
      ),
    );
  }
}

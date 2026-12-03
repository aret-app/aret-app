/// The radar's time slider: play, pick a frame, see when it was taken and whose data it is.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/language.dart';
import 'radar.dart';
import 'time_format.dart';

/// Play or pause, a slider over the frames, the frame's time, the source's credit.
class RadarBar extends ConsumerWidget {
  const RadarBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(radarProvider);
    final radar = ref.read(radarProvider.notifier);
    final theme = Theme.of(context);
    final answer = state.answer;
    if (answer == null) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 12, 8),
        child: switch (answer) {
          AsyncData(:final value) when value.frames.isEmpty => Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              context.words(
                'No radar frames yet: the first arrives within 5 minutes.',
                'Nessuna immagine radar. La prima arriva entro 5 minuti.',
              ),
            ),
          ),
          AsyncData(:final value) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: state.playing
                        ? context.words('Pause', 'Pausa')
                        : context.words('Play', 'Riproduci'),
                    icon: Icon(state.playing ? Icons.pause : Icons.play_arrow),
                    onPressed: radar.togglePlay,
                  ),
                  Expanded(
                    child: Slider(
                      value: state.index.toDouble(),
                      max: (value.frames.length - 1).toDouble(),
                      divisions: value.frames.length > 1 ? value.frames.length - 1 : null,
                      onChanged: (index) => radar.show(index.round()),
                    ),
                  ),
                  Text(clock(value.frames[state.index].time), style: theme.textTheme.titleSmall),
                ],
              ),
              RainLegend(steps: value.legend),
              const SizedBox(height: 4),
              if (value.stale)
                Text(
                  context.words(
                    'Outdated: no new radar picture in the last 15 minutes.',
                    'Dati non aggiornati. Nessuna nuova immagine radar negli ultimi 15 minuti.',
                  ),
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              Text(
                context.words(
                  '${value.product}. One picture every 5 minutes, times when Aret fetched it '
                      '(the radar runs a few minutes behind). ${value.data.attribution} '
                      '(${value.data.license}).',
                  '${value.product}. Un’immagine ogni 5 minuti. Gli orari indicano quando ARET ha ricevuto le immagini; il radar ha alcuni minuti di ritardo. ${value.data.attribution} (${value.data.license}).',
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          AsyncError(:final error) => Padding(
            padding: const EdgeInsets.all(8),
            child: Text(
              '${context.words('Radar unavailable', 'Radar non disponibile')}: ${describeApiError(error, italian: context.italian)}',
            ),
          ),
          _ => const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator()),
        },
      ),
    );
  }
}

/// The radar's colours with the rain rate (mm/h) from which each applies, from the backend's answer.
class RainLegend extends StatelessWidget {
  const RainLegend({super.key, required this.steps});

  final List<LegendStep> steps;

  static Color _color(LegendStep step) =>
      Color(int.parse(step.color.substring(1), radix: 16))
          .withValues(alpha: step.opacity.toDouble());

  static String _rate(num mmH) => mmH == mmH.roundToDouble() ? '${mmH.round()}' : '$mmH';

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: Row(
        children: [
          for (final step in steps)
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Container(height: 8, color: _color(step)),
                  Text(_rate(step.fromMmH), style: style),
                ],
              ),
            ),
          Text(' mm/h', style: style),
        ],
      ),
    );
  }
}

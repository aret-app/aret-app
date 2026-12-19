/// The radar's bar at the bottom of the map: play, pick a frame, its time; details behind an (i).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/language.dart';
import '../map/map_layers.dart';
import 'radar.dart';
import 'time_format.dart';

/// A slim bar at the bottom of the map, like a weather app's timeline: play or pause, a slider over
/// the frames, the frame's time, and an (i) with the details (product, legend, credit).
class RadarBar extends ConsumerWidget {
  const RadarBar({super.key, this.minimal = false});
  final bool minimal;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(radarProvider);
    final radar = ref.read(radarProvider.notifier);
    final theme = Theme.of(context);
    final answer = state.answer;
    if (answer == null) return const SizedBox.shrink();
    final content = switch (answer) {
      AsyncData(:final value) when value.frames.isEmpty => _Line(
        leading: const Icon(Icons.radar),
        text: context.words(
          'Radar: the first picture arrives within 5 minutes.',
          'Radar: la prima immagine arriva entro 5 minuti.',
        ),
      ),
      AsyncData(:final value) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Row(
            children: [
              IconButton(
                color: minimal ? theme.colorScheme.primary : null,
                // One picture can't be animated; the radar adds one every 5 minutes
                tooltip: value.frames.length < 2
                    ? context.words(
                        'Only one picture so far: the next in 5 minutes.',
                        'Una sola immagine finora: la prossima tra 5 minuti.',
                      )
                    : state.playing
                    ? context.words('Pause', 'Pausa')
                    : context.words('Play', 'Riproduci'),
                icon: Icon(state.playing ? Icons.pause : Icons.play_arrow),
                onPressed: value.frames.length < 2 ? null : radar.togglePlay,
              ),
              Expanded(
                child: value.frames.length < 2
                    ? const SizedBox.shrink()
                    : Slider(
                        value: state.index.toDouble(),
                        max: (value.frames.length - 1).toDouble(),
                        divisions: value.frames.length - 1,
                        semanticFormatterCallback: (index) =>
                            dayAndClock(value.frames[index.round()].time, italian: context.italian),
                        onChangeStart: (_) => radar.show(state.index),
                        onChanged: (index) => radar.show(index.round()),
                      ),
              ),
              Text(
                clock(value.frames[state.index].time),
                style: minimal
                    ? const TextStyle(
                        fontWeight: FontWeight.bold,
                        fontSize: 14,
                        fontFeatures: [FontFeature.tabularFigures()],
                      )
                    : theme.textTheme.titleSmall,
              ),
              if (value.stale)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(
                    Icons.warning_amber,
                    semanticLabel: context.words('Outdated radar', 'Radar non aggiornato'),
                    size: 18,
                    color: theme.colorScheme.error,
                  ),
                ),
              if (!minimal)
                IconButton(
                  tooltip: context.words('About the radar', 'Informazioni sul radar'),
                  icon: const Icon(Icons.info_outline),
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    showDragHandle: true,
                    builder: (_) => _RadarInfo(answer: value),
                  ),
                ),
            ],
          ),
          _LegendStrip(steps: value.legend, minimal: minimal),
          if (minimal) _RadarFooter(answer: value),
        ],
      ),
      AsyncError(:final error) => _Line(
        leading: Icon(Icons.error_outline, color: theme.colorScheme.error),
        text:
            '${context.words('Radar unavailable', 'Radar non disponibile')}: '
            '${describeApiError(error, italian: context.italian)}',
      ),
      _ => const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
    };
    if (!minimal) {
      return Material(
        elevation: 3,
        color: theme.colorScheme.surface,
        borderRadius: BorderRadius.circular(16),
        clipBehavior: Clip.antiAlias,
        child: content,
      );
    }
    final scheme = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 5, 12, 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(23),
        color: scheme.surface,
        border: Border.all(color: scheme.outlineVariant),
        boxShadow: const [
          BoxShadow(color: Color(0x33000000), offset: Offset(0, 4), blurRadius: 20),
        ],
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text.rich(
                    TextSpan(
                      children: [
                        const TextSpan(
                          text: 'Radar',
                          style: TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                        ),
                        TextSpan(
                          text: context.words(' · observed', ' · osservato'),
                          style: TextStyle(fontSize: 10, color: scheme.onSurfaceVariant),
                        ),
                      ],
                    ),
                  ),
                ),
                IconButton(
                  tooltip: context.words('Close radar', 'Chiudi radar'),
                  icon: const Icon(Icons.close, size: 15),
                  onPressed: () => ref.read(mapLayersProvider.notifier).setRadar(false),
                ),
              ],
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 7,
                inactiveTrackColor: scheme.outlineVariant,
                activeTickMarkColor: Colors.transparent,
                inactiveTickMarkColor: Colors.transparent,
                thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
              ),
              child: content,
            ),
          ],
        ),
      ),
    );
  }
}

class _RadarFooter extends StatelessWidget {
  const _RadarFooter({required this.answer});
  final RadarAnswer answer;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    return Row(
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.words('Light     →     Heavy', 'Debole     →     Intensa'),
                style: TextStyle(fontSize: 10, color: colors.onSurfaceVariant),
              ),
              Text(
                '${answer.data.attribution} · ${context.words("latest frame", "ultimo frame")} ${clock(answer.frames.last.time)}',
                style: TextStyle(fontSize: 9, color: colors.onSurfaceVariant),
              ),
            ],
          ),
        ),
        TextButton(
          style: TextButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 4)),
          onPressed: () => showModalBottomSheet<void>(
            context: context,
            showDragHandle: true,
            builder: (_) => _RadarInfo(answer: answer),
          ),
          child: Text(
            context.words('Legend ›', 'Legenda ›'),
            style: const TextStyle(fontSize: 11, fontWeight: FontWeight.bold),
          ),
        ),
      ],
    );
  }
}

/// One short line in the bar.
class _Line extends StatelessWidget {
  const _Line({required this.leading, required this.text});

  final Widget leading;
  final String text;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    child: Row(
      children: [
        leading,
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
      ],
    ),
  );
}

/// The legend's colours as a thin strip along the bar's bottom; the rates are in the (i).
class _LegendStrip extends StatelessWidget {
  const _LegendStrip({required this.steps, required this.minimal});
  final bool minimal;

  final List<LegendStep> steps;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: minimal ? 8 : 4,
    child: Row(
      children: [
        for (final step in steps)
          Expanded(
            child: Container(
              margin: EdgeInsets.symmetric(horizontal: minimal ? 1 : 0),
              decoration: BoxDecoration(
                color: RainLegend.colorOf(step),
                borderRadius: BorderRadius.circular(minimal ? 2 : 0),
              ),
            ),
          ),
      ],
    ),
  );
}

/// The radar's details behind the (i): what it is, how fresh, the legend and the credit.
class _RadarInfo extends StatelessWidget {
  const _RadarInfo({required this.answer});

  final RadarAnswer answer;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(answer.product, style: theme.textTheme.titleMedium),
            const SizedBox(height: 8),
            Text(
              context.words(
                '${answer.frames.length} pictures, one every 5 minutes, over the last 2 hours. '
                    'Times are when Aret fetched them; the radar runs a few minutes behind.',
                '${answer.frames.length} immagini, una ogni 5 minuti, nelle ultime 2 ore. '
                    'Gli orari indicano quando ARET le ha ricevute; il radar ha alcuni minuti di '
                    'ritardo.',
              ),
            ),
            if (answer.stale) ...[
              const SizedBox(height: 8),
              Text(
                context.words(
                  'Outdated: no new radar picture in the last 15 minutes.',
                  'Dati non aggiornati. Nessuna nuova immagine radar negli ultimi 15 minuti.',
                ),
                style: TextStyle(color: theme.colorScheme.error),
              ),
            ],
            const SizedBox(height: 12),
            RainLegend(steps: answer.legend),
            const SizedBox(height: 12),
            Text(
              '${answer.data.attribution} (${answer.data.license})',
              style: theme.textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

/// The radar's colours with the rain rate (mm/h) from which each applies, from the backend's answer.
class RainLegend extends StatelessWidget {
  const RainLegend({super.key, required this.steps});

  final List<LegendStep> steps;

  /// A step's colour with its opacity.
  static Color colorOf(LegendStep step) =>
      Color(int.parse(step.color.substring(1), radix: 16))
          .withValues(alpha: step.opacity.toDouble());

  static String _rate(num mmH) => mmH == mmH.roundToDouble() ? '${mmH.round()}' : '$mmH';

  @override
  Widget build(BuildContext context) {
    final style = Theme.of(context).textTheme.labelSmall;
    return Padding(
      padding: const EdgeInsets.only(left: 8),
      child: LayoutBuilder(
        builder: (context, box) {
          // Keep decimal thresholds together when the text grows.
          if (box.maxWidth <
              MediaQuery.textScalerOf(context).scale(32 * steps.length.toDouble() + 48)) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(' mm/h', style: style),
                for (final (i, step) in steps.indexed)
                  Row(
                    children: [
                      Container(width: 32, height: 8, color: colorOf(step)),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          i + 1 < steps.length
                              ? '${_rate(step.fromMmH)} – < ${_rate(steps[i + 1].fromMmH)}'
                              : '≥ ${_rate(step.fromMmH)}',
                          style: style,
                        ),
                      ),
                    ],
                  ),
              ],
            );
          }
          return Row(
            children: [
              for (final step in steps)
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Container(height: 8, color: colorOf(step)),
                      Text(_rate(step.fromMmH), style: style),
                    ],
                  ),
                ),
              Text(' mm/h', style: style),
            ],
          );
        },
      ),
    );
  }
}

/// The radar's bar along the bottom of the map, above the system's gesture area.
class RadarBottomBar extends StatelessWidget {
  const RadarBottomBar({super.key, this.minimal = false});
  final bool minimal;

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Align(
      alignment: Alignment.bottomCenter,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: minimal
              ? ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * .48),
                  child: const SingleChildScrollView(child: RadarBar(minimal: true)),
                )
              : const RadarBar(),
        ),
      ),
    ),
  );
}

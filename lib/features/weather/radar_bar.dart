/// The radar at the bottom of the map: a button to open it, then a card to play it, pick a frame
/// and see its time; the details behind "Legend ›".
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/glass.dart';
import '../../app/language.dart';
import '../../app/map_with_panel.dart';
import '../map/layers_button.dart';
import '../map/map_layers.dart';
import 'radar.dart';
import 'time_format.dart';

/// The radar's card at the bottom of the map: its title and a close button, play or pause, a
/// slider over the frames and the frame's time, the legend's colours, and a footer with the credit,
/// the latest frame's time and "Legend ›" for the details (product, rates, licence).
class RadarBar extends ConsumerWidget {
  const RadarBar({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final state = ref.watch(radarProvider);
    final radar = ref.read(radarProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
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
                color: scheme.primary,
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
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  fontSize: 14,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
              if (value.stale)
                Padding(
                  padding: const EdgeInsets.only(left: 4),
                  child: Icon(
                    Icons.warning_amber,
                    semanticLabel: context.words('Outdated radar', 'Radar non aggiornato'),
                    size: 18,
                    color: scheme.error,
                  ),
                ),
            ],
          ),
          _LegendStrip(steps: value.legend),
          _RadarFooter(answer: value),
        ],
      ),
      AsyncError(:final error) => _Line(
        leading: Icon(Icons.error_outline, color: scheme.error),
        text:
            '${context.words('Radar unavailable', 'Radar non disponibile')}: '
            '${describeApiError(error, italian: context.italian)}',
      ),
      _ => const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
    };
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

/// The card's last line: the legend's ends, the credit and the latest frame's time, and "Legend ›"
/// opening the details.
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
                '${answer.data.attribution} · ${context.words('latest frame', 'ultimo frame')} '
                '${clock(answer.frames.last.time)}',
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

/// One short line in the card.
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

/// The legend's colours as a strip under the slider; the rates are behind "Legend ›".
class _LegendStrip extends StatelessWidget {
  const _LegendStrip({required this.steps});

  final List<LegendStep> steps;

  @override
  Widget build(BuildContext context) => SizedBox(
    height: 8,
    child: Row(
      children: [
        for (final step in steps)
          Expanded(
            child: Container(
              margin: const EdgeInsets.symmetric(horizontal: 1),
              decoration: BoxDecoration(
                color: RainLegend.colorOf(step),
                borderRadius: BorderRadius.circular(2),
              ),
            ),
          ),
      ],
    ),
  );
}

/// The radar's details behind "Legend ›": what it is, how fresh, the legend and the credit.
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

/// The radar's colours with the rain rate (mm/h) from which each applies, as the backend sends them.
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

/// The radar along the bottom of the visible map: its card while it is on, else a button to open
/// it. Every map screen shows it, so the radar looks the same everywhere. Switching it on folds a
/// phone's sheet down ([MakeRoom]): the radar is for looking at the map.
///
/// [centre] (the Map's Registra) sits centred along the bottom, beside the radar button, or above
/// it (and above the radar's card) when they would touch.
class RadarBottomBar extends ConsumerWidget {
  const RadarBottomBar({super.key, this.centre});

  final Widget? centre;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(radarProvider.select((radar) => radar.on), (_, on) {
      if (on) const MakeRoom().dispatch(context);
    });
    final centre = this.centre;
    if (!ref.watch(radarProvider.select((radar) => radar.on))) {
      if (centre == null) return const OpenRadar();
      return SafeArea(
        top: false,
        child: Align(
          alignment: Alignment.bottomCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 582),
            child: CustomMultiChildLayout(
              delegate: _CentreBeside(),
              children: [
                LayoutId(id: _CentreBeside.side, child: const _RadarButton()),
                LayoutId(id: _CentreBeside.centre, child: centre),
              ],
            ),
          ),
        ),
      );
    }
    return SafeArea(
      top: false,
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (centre != null) ...[centre, const SizedBox(height: 10)],
              // A place sheet can leave less than half of a short window.
              Flexible(
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    maxWidth: 560,
                    maxHeight: MediaQuery.sizeOf(context).height * .48,
                  ),
                  child: const SingleChildScrollView(child: RadarBar()),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// The radar button at the bottom right; the centre control centred along the same bottom line,
/// lifted above the button when the two would be closer than [_gap].
class _CentreBeside extends MultiChildLayoutDelegate {
  static const side = #side;
  static const centre = #centre;
  static const _gap = 8.0;

  @override
  void performLayout(Size size) {
    final loose = BoxConstraints.loose(size);
    final button = layoutChild(side, loose);
    final buttonAt = Offset(size.width - button.width, size.height - button.height);
    positionChild(side, buttonAt);
    final pill = layoutChild(centre, loose);
    final left = (size.width - pill.width) / 2;
    final beside = left + pill.width + _gap <= buttonAt.dx + _RadarButton.inset;
    // Bottoms in line with the button's, or above its top
    final bottom = beside ? size.height - _RadarButton.bottom : buttonAt.dy - _gap;
    positionChild(centre, Offset(left, bottom - pill.height));
  }

  @override
  bool shouldRelayout(_CentreBeside old) => false;
}

/// The always visible "Radar" button at the map's bottom right, turning the rain radar on (also in
/// the layers menu, whose button shares its glass).
class OpenRadar extends StatelessWidget {
  const OpenRadar({super.key});

  @override
  Widget build(BuildContext context) => SafeArea(
    top: false,
    child: Align(
      alignment: Alignment.bottomCenter,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 582),
        child: const Align(
          alignment: Alignment.bottomRight,
          heightFactor: 1,
          child: _RadarButton(),
        ),
      ),
    ),
  );
}

/// [OpenRadar]'s button, with its margins: the layers button, then "Radar", in one glass pill.
class _RadarButton extends ConsumerWidget {
  const _RadarButton();

  /// The margin at its sides...
  static const inset = 13.0;

  /// ...and below it.
  static const bottom = 14.0;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Padding(
    padding: const EdgeInsets.fromLTRB(inset, 0, inset, bottom),
    child: Glass(
      radius: 30,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          const LayersButton(glass: false),
          Semantics(
            button: true,
            child: InkWell(
              onTap: () => ref.read(mapLayersProvider.notifier).setRadar(true),
              child: Container(
                constraints: const BoxConstraints(minHeight: 44),
                padding: const EdgeInsets.only(left: 4, right: 14),
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.radar, size: 16),
                    SizedBox(width: 6),
                    Text(
                      'Radar',
                      style: TextStyle(fontSize: 12, letterSpacing: 0, fontWeight: FontWeight.w700),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

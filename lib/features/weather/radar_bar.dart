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
import '../../app/minimal.dart';
import '../map/layer_toggles.dart';
import '../map/map_layers.dart';
import '../map/map_sources.dart';
import 'radar.dart';
import 'time_format.dart';

/// The radar's card at the bottom of the map: its title and a close button, play or pause, a
/// slider over the frames and the frame's time, the legend's colours, and a footer with the credit,
/// the latest frame's time and "Legend ›" for the details (product, rates, licence).
class RadarBar extends ConsumerStatefulWidget {
  const RadarBar({super.key});
  @override
  ConsumerState<RadarBar> createState() => _RadarBarState();
}

class _RadarBarState extends ConsumerState<RadarBar> {
  // Playback stops and the provider clears immediately. Keep the final readout
  // only until this card has slid off screen.
  RadarState? _last;
  @override
  Widget build(BuildContext context) {
    final current = ref.watch(radarProvider);
    if (current.on) _last = current;
    final state = _last ?? current;
    final radar = ref.read(radarProvider.notifier);
    final scheme = Theme.of(context).colorScheme;
    final answer = state.answer;
    if (answer == null) return const SizedBox.shrink();
    final content = switch (answer) {
      AsyncData(:final value) when value.frames.isEmpty => _Line(
        leading: const Icon(Icons.radar),
        text: context.words(
          'No observations available yet.',
          'Nessuna osservazione ancora disponibile.',
        ),
      ),
      AsyncData(:final value) => Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (state.failure case final failure?) _Unavailable(error: failure, onRetry: radar.retry),
          Row(
            children: [
              Glass(
                control: true,
                child: IconButton(
                  color: scheme.onSurface,
                  // One picture can't be animated; the radar adds one every 5 minutes
                  tooltip: value.frames.length < 2
                      ? context.words(
                          'Only one observation available.',
                          'È disponibile una sola osservazione.',
                        )
                      : state.playing
                      ? context.words('Pause', 'Pausa')
                      : context.words('Play', 'Riproduci'),
                  icon: Icon(state.playing ? Icons.pause : Icons.play_arrow_outlined),
                  onPressed: value.frames.length < 2 ? null : radar.togglePlay,
                ),
              ),
              Expanded(
                child: value.frames.length < 2
                    ? const SizedBox.shrink()
                    // Along the frames' times: a missing frame leaves a gap, never filled
                    : Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Slider(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 21),
                            value: _minutes(value.frames, state.index),
                            max: _minutes(value.frames, value.frames.length - 1),
                            divisions: (_minutes(value.frames, value.frames.length - 1) / 5)
                                .round()
                                .clamp(1, 1 << 16),
                            semanticFormatterCallback: (minutes) => dayAndClock(
                              value.frames[_nearest(value.frames, minutes)].time,
                              italian: context.italian,
                            ),
                            onChangeStart: (_) => radar.show(state.index),
                            onChanged: (minutes) => radar.show(_nearest(value.frames, minutes)),
                          ),
                          Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                for (final frame in [value.frames.first, value.frames.last])
                                  Flexible(
                                    child: FittedBox(
                                      fit: BoxFit.scaleDown,
                                      child: Text(
                                        clock(frame.time),
                                        style: Minimal.note(context, 11),
                                      ),
                                    ),
                                  ),
                              ],
                            ),
                          ),
                        ],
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
          if (_hasGap(value))
            Text(
              context.words('Missing observations', 'Osservazioni mancanti'),
              style: Minimal.note(context),
            ),
          _RadarFooter(answer: value),
        ],
      ),
      AsyncError(:final error) => _Unavailable(error: error, onRetry: radar.retry),
      _ => const Padding(padding: EdgeInsets.all(12), child: LinearProgressIndicator()),
    };
    return Container(
      padding: const EdgeInsets.fromLTRB(12, 5, 12, 6),
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(23),
        color: scheme.surface,
        border: Border.all(color: scheme.outlineVariant),
      ),
      child: Material(
        type: MaterialType.transparency,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.words('Observed precipitation', 'Precipitazioni osservate'),
                    style: Minimal.note(context, 12),
                  ),
                ),
                if (state.frames.isNotEmpty)
                  Flexible(
                    child: Text(
                      clock(state.frames[state.index].time),
                      style: Minimal.heading.copyWith(
                        color: scheme.primary,
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                Glass(
                  control: true,
                  child: IconButton(
                    tooltip: context.words('Close radar', 'Chiudi radar'),
                    icon: const Icon(Icons.close, size: 15),
                    onPressed: () => ref.read(mapLayersProvider.notifier).setRadar(false),
                  ),
                ),
              ],
            ),
            SliderTheme(
              data: SliderTheme.of(context).copyWith(
                trackHeight: 3,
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

bool _hasGap(RadarAnswer answer) {
  final frames = answer.frames;
  for (var i = 1; i < frames.length; i++) {
    if (frames[i].time.difference(frames[i - 1].time) > const Duration(minutes: 5)) return true;
  }
  return false;
}

/// The thresholds and colours come from the same product as the map tiles.
class _RadarFooter extends StatelessWidget {
  const _RadarFooter({required this.answer});

  final RadarAnswer answer;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Text('mm/h', style: Minimal.note(context, 12)),
            const SizedBox(width: 8),
            Expanded(child: _LegendStrip(steps: answer.legend)),
          ],
        ),
        Row(
          children: [
            Expanded(child: Text(answer.data.attribution, style: Minimal.note(context, 11))),
            IconButton(
              onPressed: () => showModalBottomSheet<void>(
                context: context,
                showDragHandle: true,
                useSafeArea: true,
                isScrollControlled: true,
                builder: (_) => _RadarInfo(answer: answer),
              ),
              tooltip: context.words('Intensity and sources', 'Intensità e fonti'),
              icon: const Icon(Icons.info_outline, size: 18),
            ),
          ],
        ),
      ],
    );
  }
}

/// Minutes from the first frame to frame [index].
double _minutes(List<RadarFrame> frames, int index) =>
    frames[index].time.difference(frames.first.time).inMinutes.toDouble();

/// The frame nearest to [minutes] after the first.
int _nearest(List<RadarFrame> frames, double minutes) {
  var best = 0;
  for (var i = 1; i < frames.length; i++) {
    if ((_minutes(frames, i) - minutes).abs() < (_minutes(frames, best) - minutes).abs()) best = i;
  }
  return best;
}

/// The frame list could not be had: why, and "Retry". Frames already known stay shown under it.
class _Unavailable extends StatelessWidget {
  const _Unavailable({required this.error, required this.onRetry});

  final Object error;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => _Line(
    leading: Icon(Icons.error_outline, color: Theme.of(context).colorScheme.error),
    text:
        '${context.words('Radar unavailable', 'Radar non disponibile')} · '
        '${describeApiError(error, italian: context.italian)}',
    trailing: TextButton(onPressed: onRetry, child: Text(context.words('Retry', 'Riprova'))),
  );
}

/// One short line in the card.
class _Line extends StatelessWidget {
  const _Line({required this.leading, required this.text, this.trailing});

  final Widget leading;
  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    child: Row(
      children: [
        leading,
        const SizedBox(width: 8),
        Expanded(child: Text(text)),
        ?trailing,
      ],
    ),
  );
}

/// The legend's colours as a strip under the slider; the rates are behind "Legend ›".
class _LegendStrip extends StatelessWidget {
  const _LegendStrip({required this.steps});

  final List<LegendStep> steps;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) {
      final width = MediaQuery.textScalerOf(context).scale(32.0 * steps.length);
      return SingleChildScrollView(
        scrollDirection: Axis.horizontal,
        child: SizedBox(
          width: box.maxWidth < width ? width : box.maxWidth,
          child: Row(
            children: [
              for (final step in steps)
                Expanded(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Container(height: 9, color: RainLegend.colorOf(step)),
                      const SizedBox(height: 3),
                      Text(
                        RainLegend._rate(step.fromMmH).replaceAll('.', context.italian ? ',' : '.'),
                        style: Minimal.note(context, 11),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      );
    },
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
            Row(
              children: [
                Expanded(
                  child: Text(
                    context.words('Weather radar', 'Radar meteo'),
                    style: Minimal.title.copyWith(fontSize: 26, letterSpacing: -1),
                  ),
                ),
                const CloseButton(),
              ],
            ),
            Text(
              context.words('Observed rain, not a forecast.', 'Pioggia osservata, non prevista.'),
              style: Minimal.note(context, 14),
            ),
            const SizedBox(height: 14),
            if (_hasGap(answer))
              Text(context.words('Missing observations', 'Osservazioni mancanti')),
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
            Container(
              decoration: BoxDecoration(
                border: Border.all(color: theme.colorScheme.outlineVariant),
                borderRadius: BorderRadius.circular(16),
                color: theme.colorScheme.surfaceContainerLow,
              ),
              padding: const EdgeInsets.all(12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    context.words('Rain intensity', 'Intensità della pioggia'),
                    style: Minimal.heading,
                  ),
                  const SizedBox(height: 10),
                  RainLegend(steps: answer.legend),
                  const SizedBox(height: 8),
                  Text(
                    context.words('Light → Very heavy', 'Debole → Molto intensa'),
                    style: Minimal.note(context),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Text(
              context.words(
                'Times show when the radar observed. Images arrive a few minutes later.',
                'Orari di osservazione del radar. Le immagini arrivano alcuni minuti dopo.',
              ),
              style: Minimal.note(context),
            ),
            const SizedBox(height: 12),
            Text('Radar-DPC · Protezione Civile', style: Minimal.label),
            Text(answer.product, style: Minimal.note(context)),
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

/// A dedicated radar viewport over the same MapLibre instance.
class RadarFocus extends ConsumerStatefulWidget {
  const RadarFocus({
    super.key,
    this.title,
    this.credits = const MapSources(),
    this.toggles = const LayerToggles(),
  });
  final Widget credits;
  final Widget toggles;
  final String? title;

  @override
  ConsumerState<RadarFocus> createState() => _RadarFocusState();
}

class _RadarFocusState extends ConsumerState<RadarFocus> {
  DateTime? _selectedDay;

  void close() => ref.read(mapLayersProvider.notifier).setRadar(false);

  @override
  Widget build(BuildContext context) {
    // Only rebuild the glass header when playback crosses local midnight.
    final (active, time) = ref.watch(
      radarProvider.select(
        (r) => (
          r.on,
          r.frames.isEmpty ||
                  DateUtils.isSameDay(r.frames.first.time.toLocal(), r.frames.last.time.toLocal())
              ? null
              : DateUtils.dateOnly(r.frames[r.index].time.toLocal()),
        ),
      ),
    );
    if (active) _selectedDay = time;
    final selectedDay = _selectedDay;
    final progress = MapWithPanel.focusProgressOf(context);
    final still =
        MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context);
    final panel = _panel(context);
    return SafeArea(
      child: LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxWidth < MediaQuery.textScalerOf(context).scale(300);
          final frame = selectedDay == null
              ? null
              : Text(day(selectedDay, italian: context.italian), style: Minimal.note(context));
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(
                child: SingleChildScrollView(
                  hitTestBehavior: HitTestBehavior.deferToChild,
                  padding: const EdgeInsets.fromLTRB(11, 10, 11, 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      _header(context, progress, compact, frame),
                      const SizedBox(height: 10),
                      widget.toggles,
                    ],
                  ),
                ),
              ),
              widget.credits,
              SizeTransition(
                sizeFactor: progress,
                alignment: Alignment.topCenter,
                child: FadeTransition(
                  opacity: progress,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: box.maxHeight * (box.maxHeight < 560 ? .45 : .52),
                    ),
                    child: IgnorePointer(
                      ignoring: !active,
                      child: still
                          ? panel
                          : AnimatedSize(
                              duration: const Duration(milliseconds: 180),
                              alignment: Alignment.topCenter,
                              curve: Curves.easeOutCubic,
                              child: panel,
                            ),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }

  Widget _header(BuildContext context, Animation<double> progress, bool compact, Widget? frame) =>
      Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 560),
          child: Glass(
            control: true,
            child: ConstrainedBox(
              constraints: const BoxConstraints(minHeight: 45),
              child: FadeTransition(
                opacity: progress,
                child: TextButton(
                  style: TextButton.styleFrom(
                    minimumSize: const Size(44, 44),
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                    padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 4),
                  ),
                  onPressed: close,
                  child: Row(
                    spacing: 8,
                    children: [
                      const Icon(Icons.arrow_back, size: 18),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              context.words('Weather radar', 'Radar meteo'),
                              style: Minimal.label,
                            ),
                            if (compact && frame != null) frame,
                          ],
                        ),
                      ),
                      if (!compact && frame != null) Flexible(child: frame),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      );

  Widget _panel(BuildContext context) => Padding(
    padding: const EdgeInsets.only(top: 14),
    child: SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (widget.title case final title?)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 14),
              child: Material(
                color: Theme.of(context).colorScheme.surface,
                borderRadius: BorderRadius.circular(16),
                child: TextButton.icon(
                  onPressed: close,
                  icon: const Icon(Icons.arrow_back),
                  label: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: Minimal.label),
                      Text(
                        context.words('Back to hike', 'Torna all’escursione'),
                        style: Minimal.note(context),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          Center(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(10, 0, 10, 12),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 560),
                child: const RadarBar(),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

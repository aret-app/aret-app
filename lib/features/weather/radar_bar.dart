/// The radar's time slider: play, pick a frame, see when it was taken and whose data it is.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/api_errors.dart';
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
          AsyncData(:final value) when value.frames.isEmpty => const Padding(
            padding: EdgeInsets.all(8),
            child: Text('No radar frames yet: the first arrives within 5 minutes.'),
          ),
          AsyncData(:final value) => Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  IconButton(
                    tooltip: state.playing ? 'Pause' : 'Play',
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
              if (value.stale)
                Text(
                  'Outdated: no new radar picture in the last 15 minutes.',
                  style: TextStyle(color: theme.colorScheme.error),
                ),
              Text(
                '${value.product}. One picture every 5 minutes, times when Aret fetched it '
                '(the radar runs a few minutes behind). ${value.data.attribution} '
                '(${value.data.license}).',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          AsyncError(:final error) => Padding(
            padding: const EdgeInsets.all(8),
            child: Text('Radar unavailable: ${describeApiError(error)}'),
          ),
          _ => const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator()),
        },
      ),
    );
  }
}

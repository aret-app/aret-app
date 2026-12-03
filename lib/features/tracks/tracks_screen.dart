/// The tracks section: the hiker's hikes on Aret's server, on the map. Recording on the phone
/// comes after the background-location spike (ADR-0022) and will save here.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/language.dart';
import '../../app/map_with_panel.dart';
import '../account/account.dart';
import '../map/aret_map.dart';
import '../map/compass_button.dart';
import '../map/layers_button.dart';
import '../map/route_layers.dart';
import '../recording/free_recording.dart';
import '../recording/recording_widgets.dart';
import '../route/elevation_chart.dart';
import '../route/format.dart';
import '../route/steepness.dart';
import '../weather/radar.dart';
import '../weather/radar_bar.dart';
import '../weather/time_format.dart';
import 'tracks.dart';

/// The tracks section.
class TracksScreen extends ConsumerStatefulWidget {
  const TracksScreen({super.key});

  @override
  ConsumerState<TracksScreen> createState() => _TracksScreenState();
}

class _TracksScreenState extends ConsumerState<TracksScreen> {
  RouteLayers? _layers;
  final _bearing = ValueNotifier<double>(0);

  @override
  void dispose() {
    _bearing.dispose();
    super.dispose();
  }

  Future<void> _draw(TracksState state) async {
    final layers = _layers;
    if (layers == null) return;
    await layers.mark(null);
    final track = state.open?.value;
    if (track == null || track.points.length < 2) {
      await layers.showLines([]);
      return;
    }
    final line = trackLine(track);
    await layers.showLines([
      (lines: [line], color: routeColor),
    ]);
    await layers.fit(line);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(tracksProvider, (_, next) => _draw(next));
    final open = ref.watch(tracksProvider.select((s) => s.open?.value));
    return MapWithPanel(
      map: AretMap(
        bearing: _bearing,
        // Which way the hike went
        flow: open == null || open.points.length < 2 ? null : [trackLine(open)],
        onReady: (layers) {
          _layers = layers;
          _draw(ref.read(tracksProvider));
        },
      ),
      overlay: SafeArea(
        child: Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 420),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  const LayersButton(),
                  CompassButton(
                    bearing: _bearing,
                    onNorthUp: () => _layers?.map.animateCamera(CameraUpdate.bearingTo(0)),
                  ),
                  if (ref.watch(radarProvider.select((radar) => radar.on))) const RadarBar(),
                ],
              ),
            ),
          ),
        ),
      ),
      panel: TracksPanel(onMark: (spot) => _layers?.mark(spot)),
    );
  }
}

/// Signed out: why log in. Signed in: the list, or one track.
class TracksPanel extends ConsumerWidget {
  const TracksPanel({super.key, required this.onMark});

  /// A spot to mark on the map (from the chart), or null to clear it.
  final ValueChanged<LatLng?> onMark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final signedIn = ref.watch(accountProvider.select((a) => a.value != null));
    final canRecord = ref.watch(freeRecordingSupportedProvider);
    if (!signedIn) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          const LocalRecordingsPanel(),
          Text(context.words('Your tracks', 'Le tue attività'), style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            context.words(
              'Log in to see your saved hikes. GPS recording is not available yet.',
              'Accedi per vedere le tue escursioni salvate. La registrazione GPS non è ancora disponibile.',
            ),
          ),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: () => context.go('/me/login'),
            child: Text(context.words('Log in', 'Accedi')),
          ),
        ],
      );
    }
    final state = ref.watch(tracksProvider);
    final open = state.open;
    if (open != null) return _TrackDetailPanel(track: open, onMark: onMark);
    return _TracksList(canRecord: canRecord);
  }
}

class _TracksList extends ConsumerWidget {
  const _TracksList({required this.canRecord});

  final bool canRecord;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final state = ref.watch(tracksProvider);
    final tracks = ref.read(tracksProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const LocalRecordingsPanel(),
        Text(context.words('Your tracks', 'Le tue attività'), style: theme.textTheme.titleLarge),
        if (!canRecord)
          Text(
            context.words(
              'Recording hikes on the phone comes after testing GPS in the background.',
              'La registrazione sarà disponibile dopo le prove del GPS in background.',
            ),
            style: theme.textTheme.bodySmall,
          ),
        const SizedBox(height: 8),
        if (state.items.isEmpty && state.list is AsyncData)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(context.words('No tracks yet.', 'Nessuna attività.')),
                const SizedBox(height: 4),
                Text(
                  context.words(
                    'GPS recording is not available yet.',
                    'La registrazione GPS non è ancora disponibile.',
                  ),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ),
          ),
        for (final track in state.items)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.timeline),
            trailing: const Icon(Icons.chevron_right),
            title: Text(
              track.title.isEmpty
                  ? context.words('Untitled hike', 'Escursione senza titolo')
                  : track.title,
            ),
            subtitle: Text(_summary(track, italian: context.italian)),
            onTap: () => tracks.open(track.id),
          ),
        switch (state.list) {
          AsyncLoading() => const LinearProgressIndicator(),
          AsyncError(:final error) => Text(
            describeApiError(error, italian: context.italian),
            style: TextStyle(color: theme.colorScheme.error),
          ),
          _ when state.nextCursor != null => TextButton(
            onPressed: tracks.loadMore,
            child: Text(context.words('Load more', 'Carica altre attività')),
          ),
          _ => const SizedBox.shrink(),
        },
      ],
    );
  }

  static String _summary(TrackSummary track, {required bool italian}) => [
    dayAndClock(track.startedAt, italian: italian),
    km(track.distanceM, italian: italian),
    '↗ ${metresText(track.ascentM)}',
    hoursMinutes(track.endedAt.difference(track.startedAt).inMinutes),
  ].join(' · ');
}

class _TrackDetailPanel extends ConsumerWidget {
  const _TrackDetailPanel({required this.track, required this.onMark});

  final AsyncValue<TrackDetail> track;
  final ValueChanged<LatLng?> onMark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: ref.read(tracksProvider.notifier).close,
          icon: const Icon(Icons.arrow_back),
          label: Text(context.words('All tracks', 'Tutte le attività')),
        ),
        switch (track) {
          AsyncData(:final value) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                value.title.isEmpty
                    ? context.words('Untitled hike', 'Escursione senza titolo')
                    : value.title,
                style: theme.textTheme.titleLarge,
              ),
              Text(trackStats(value, italian: context.italian)),
              if (value.points.length >= 2) ...[
                const SizedBox(height: 12),
                ElevationChart(
                  samples: trackProfile(value),
                  onCursor: (distance) {
                    if (distance == null) return onMark(null);
                    final p = value.points[nearestSample(trackProfile(value), distance)];
                    onMark(LatLng(p.lat.toDouble(), p.lon.toDouble()));
                  },
                ),
                Text(
                  context.words(
                    'Elevation as recorded, coloured by steepness over ~250 m.',
                    'Quota registrata, con colori per classe di pendenza su circa 250 m.',
                  ),
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
          AsyncError(:final error) => Text(describeApiError(error, italian: context.italian)),
          _ => const LinearProgressIndicator(),
        },
      ],
    );
  }
}

/// A track's numbers: when, how long it was recorded, length, climb, descent, points.
String trackStats(TrackDetail track, {bool italian = false}) => [
  dayAndClock(track.startedAt, italian: italian),
  '${italian ? 'durata' : 'recorded'} ${hoursMinutes(track.endedAt.difference(track.startedAt).inMinutes)}',
  km(track.distanceM, italian: italian),
  '↗ ${metresText(track.ascentM)}',
  '↘ ${metresText(track.descentM)}',
  '${track.pointCount} ${italian ? 'punti' : 'points'}',
].join(' · ');

/// The tracks section: the hiker's hikes on Aret's server, on the map. Recording on the phone
/// comes after the background-location spike (ADR-0022) and will save here.
library;

import 'package:file_picker/file_picker.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/map_with_panel.dart';
import '../../app/save_file.dart';
import '../account/account.dart';
import '../map/aret_map.dart';
import '../map/compass_button.dart';
import '../map/layers_button.dart';
import '../map/route_layers.dart';
import '../route/elevation_chart.dart';
import '../route/format.dart';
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
    if (!signedIn) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('Your tracks', style: theme.textTheme.titleLarge),
          const SizedBox(height: 8),
          const Text(
            'Log in to keep your hikes on Aret\'s server: import GPX files now; recording on '
            'the phone comes next.',
          ),
          const SizedBox(height: 12),
          FilledButton(onPressed: () => context.go('/me/login'), child: const Text('Log in')),
        ],
      );
    }
    final state = ref.watch(tracksProvider);
    final open = state.open;
    if (open != null) return _TrackDetailPanel(track: open, onMark: onMark);
    return const _TracksList();
  }
}

class _TracksList extends ConsumerWidget {
  const _TracksList();

  Future<void> _import(BuildContext context, WidgetRef ref) async {
    final messenger = ScaffoldMessenger.of(context);
    final files = await FilePicker.pickFiles(
      type: FileType.custom,
      allowedExtensions: const ['gpx'],
    );
    if (files.isEmpty) return;
    final file = files.first;
    try {
      await ref.read(tracksProvider.notifier).importGpx(file.name, await file.readAsBytes());
    } on Exception catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(describeApiError(error))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final state = ref.watch(tracksProvider);
    final tracks = ref.read(tracksProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text('Your tracks', style: theme.textTheme.titleLarge)),
            FilledButton.tonalIcon(
              onPressed: () => _import(context, ref),
              icon: const Icon(Icons.upload_file),
              label: const Text('Import GPX'),
            ),
          ],
        ),
        Text(
          'Recording hikes on the phone comes after testing GPS in the background.',
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        if (state.items.isEmpty && state.list is AsyncData)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text('No tracks yet: import a GPX file of a hike.'),
          ),
        for (final track in state.items)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.timeline),
            title: Text(track.title.isEmpty ? 'Untitled hike' : track.title),
            subtitle: Text(_summary(track)),
            onTap: () => tracks.open(track.id),
          ),
        switch (state.list) {
          AsyncLoading() => const LinearProgressIndicator(),
          AsyncError(:final error) => Text(
            describeApiError(error),
            style: TextStyle(color: theme.colorScheme.error),
          ),
          _ when state.nextCursor != null => TextButton(
            onPressed: tracks.loadMore,
            child: const Text('Load more'),
          ),
          _ => const SizedBox.shrink(),
        },
      ],
    );
  }

  static String _summary(TrackSummary track) => [
    dayAndClock(track.startedAt),
    km(track.distanceM),
    '↗ ${metresText(track.ascentM)}',
    hoursMinutes(track.endedAt.difference(track.startedAt).inMinutes),
  ].join(' · ');
}

class _TrackDetailPanel extends ConsumerWidget {
  const _TrackDetailPanel({required this.track, required this.onMark});

  final AsyncValue<TrackDetail> track;
  final ValueChanged<LatLng?> onMark;

  Future<void> _export(BuildContext context, WidgetRef ref, TrackDetail track) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final bytes = await ref.read(tracksProvider.notifier).exportGpx(track.id);
      await saveFile(
        bytes,
        name: gpxFileName(track.title.isEmpty ? 'track ${track.id}' : track.title),
        mimeType: 'application/gpx+xml',
      );
    } on Exception catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(describeApiError(error))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: ref.read(tracksProvider.notifier).close,
          icon: const Icon(Icons.arrow_back),
          label: const Text('All tracks'),
        ),
        switch (track) {
          AsyncData(:final value) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      value.title.isEmpty ? 'Untitled hike' : value.title,
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _export(context, ref, value),
                    icon: const Icon(Icons.download),
                    label: const Text('GPX'),
                  ),
                ],
              ),
              Text(trackStats(value)),
              if (value.points.length >= 2) ...[
                const SizedBox(height: 12),
                ElevationChart(
                  samples: trackProfile(value),
                  onCursor: (distance) {
                    if (distance == null) return onMark(null);
                    final profile = trackProfile(value);
                    var best = 0;
                    for (var i = 1; i < profile.length; i++) {
                      if ((profile[i].distance - distance).abs() <
                          (profile[best].distance - distance).abs()) {
                        best = i;
                      }
                    }
                    final p = value.points[best];
                    onMark(LatLng(p.lat.toDouble(), p.lon.toDouble()));
                  },
                ),
                Text(
                  'Elevation as recorded, coloured by steepness over ~250 m.',
                  style: theme.textTheme.bodySmall,
                ),
              ],
            ],
          ),
          AsyncError(:final error) => Text(describeApiError(error)),
          _ => const LinearProgressIndicator(),
        },
      ],
    );
  }
}

/// A track's numbers: when, how long it was recorded, length, climb, descent, points.
String trackStats(TrackDetail track) => [
  dayAndClock(track.startedAt),
  'recorded ${hoursMinutes(track.endedAt.difference(track.startedAt).inMinutes)}',
  km(track.distanceM),
  '↗ ${metresText(track.ascentM)}',
  '↘ ${metresText(track.descentM)}',
  '${track.pointCount} points',
].join(' · ');

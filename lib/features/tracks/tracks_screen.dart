/// Attività: the hiker's hikes, newest first, from this phone and from the account; one hike's
/// trace on the map with its numbers. Past hikes: no weather here (no radar).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/api_errors.dart';
import '../../app/language.dart';
import '../../app/map_with_panel.dart';
import '../map/aret_map.dart';
import '../map/compass_button.dart';
import '../map/layers_button.dart';
import '../map/route_layers.dart';
import '../recording/free_recording.dart';
import '../recording/hike_stats.dart';
import '../recording/recording_widgets.dart';
import '../route/elevation_chart.dart';
import '../route/format.dart';
import '../route/steepness.dart';
import '../weather/time_format.dart';
import 'tracks.dart';

String _title(BuildContext context, String? title, DateTime started) =>
    title ?? freeRecordingTitle(started, italian: context.italian);

/// The list of hikes: the page itself on every screen, no map behind it.
class TracksScreen extends ConsumerWidget {
  const TracksScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final canRecord = ref.watch(freeRecordingSupportedProvider);
    final status = ref.watch(recordingProvider);
    final local = canRecord ? ref.watch(localRecordingsProvider) : null;
    final state = ref.watch(tracksProvider);
    final tracks = ref.read(tracksProvider.notifier);
    final running = status.recording ? status.id : null;
    // The running recording is at the top; the account may already have its first points
    final activities = [
      for (final a in mergeActivities(local?.value ?? const [], state.items))
        if (a.id != running) a,
    ];
    final loading = state.list is AsyncLoading || (local?.isLoading ?? false);
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          // The rows' ink: the page under them paints a solid colour
          child: Material(
            type: MaterialType.transparency,
            child: ListView(
              padding: const EdgeInsets.all(16),
              children: [
                Text(
                  context.words('Tracks', 'Attività'),
                  style: const TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.w700,
                    letterSpacing: -2,
                  ),
                ),
                const SizedBox(height: 8),
                if (running != null) _ActivityRow.running(id: running, title: status.title),
                for (final activity in activities) _ActivityRow(activity),
                if (running == null && activities.isEmpty && !loading)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          context.words('No hikes yet.', 'Nessuna attività.'),
                          style: theme.textTheme.titleMedium,
                        ),
                        const SizedBox(height: 4),
                        Text(
                          canRecord
                              ? context.words(
                                  'Tap Record on the map, or Start on a route.',
                                  'Tocca Registra sulla mappa, o Inizia su un percorso.',
                                )
                              : context.words(
                                  'Hikes recorded with the iPhone app appear here.',
                                  'Qui compaiono le escursioni registrate con l’app per iPhone.',
                                ),
                        ),
                      ],
                    ),
                  ),
                if (local case AsyncError())
                  Text(
                    context.words(
                      'Could not read the recordings on this phone.',
                      'Impossibile leggere le registrazioni su questo telefono.',
                    ),
                    style: TextStyle(color: theme.colorScheme.error),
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
            ),
          ),
        ),
      ),
    );
  }
}

/// One hike in the list: when, its title, distance, time and climb, and whether it is still going
/// or to be completed. A hike on this phone counts from its fixes; one only on the account, from
/// the account's summary.
class _ActivityRow extends ConsumerWidget {
  const _ActivityRow(Activity this.activity) : id = null, title = null;

  const _ActivityRow.running({required String this.id, this.title}) : activity = null;

  final Activity? activity;

  /// The running recording's id and title.
  final String? id;
  final String? title;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activity = this.activity;
    final id = this.id ?? activity!.id;
    final italian = context.italian;
    final fixes = activity == null || activity.local != null
        ? ref.watch(recordedFixesProvider(id))
        : const <RecordedFix>[];
    final remote = activity?.remote;
    final started = fixes.firstOrNull?.time ?? activity?.started ?? DateTime.now();
    final ({double distance, Duration time, double ascent})? numbers = fixes.isNotEmpty
        ? switch (HikeStats.of(fixes)) {
            final s => (distance: s.distanceM, time: s.total, ascent: s.ascentM),
          }
        : remote != null
        ? (
            distance: remote.distanceM.toDouble(),
            time: remote.endedAt.difference(remote.startedAt),
            ascent: remote.ascentM.toDouble(),
          )
        : null;
    final mark = activity == null
        ? context.words('In progress', 'In corso')
        : activity.toComplete
        ? context.words('To complete', 'Da completare')
        : null;
    final scheme = Theme.of(context).colorScheme;
    return ListTile(
      contentPadding: EdgeInsets.zero,
      title: Text(_title(context, activity?.title ?? title, started)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(dayAndClock(started, italian: italian)),
          if (numbers != null)
            Text(
              [
                km(numbers.distance, italian: italian),
                hoursMinutes(numbers.time.inMinutes),
                '↗ ${metresText(numbers.ascent)}',
              ].join(' · '),
            ),
          if (mark != null)
            Text(
              mark,
              style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600),
            ),
        ],
      ),
      trailing: const Icon(Icons.chevron_right),
      onTap: () => context.go('/tracks/$id'),
    );
  }
}

/// One hike: its trace on the map, fitted to it, and its numbers in the panel. The phone's copy
/// first (complete even before it syncs), else the account's.
class TrackDetailScreen extends ConsumerStatefulWidget {
  const TrackDetailScreen({super.key, required this.id});

  final String id;

  @override
  ConsumerState<TrackDetailScreen> createState() => _TrackDetailScreenState();
}

class _TrackDetailScreenState extends ConsumerState<TrackDetailScreen> {
  RouteLayers? _layers;
  final _bearing = ValueNotifier<double>(0);
  List<RecordedFix>? _drawn;
  bool _fitted = false;

  @override
  void dispose() {
    _bearing.dispose();
    super.dispose();
  }

  Future<void> _draw(List<RecordedFix> fixes) async {
    final layers = _layers;
    if (layers == null || identical(fixes, _drawn)) return;
    _drawn = fixes;
    final line = [for (final fix in fixes) fix.position];
    await layers.showLines([
      if (line.length >= 2) (lines: [line], color: routeColor),
    ]);
    if (line.isEmpty || _fitted || !mounted) return;
    _fitted = true;
    final size = MediaQuery.sizeOf(context);
    // On phones the sheet covers the bottom 42 % of the map (MapWithPanel)
    await layers.fit(line, bottom: size.width < wideLayout ? size.height * .42 + 40 : 40);
  }

  @override
  Widget build(BuildContext context) {
    final fixes = ref.watch(hikeFixesProvider(widget.id));
    if (fixes case AsyncData(:final value)) _draw(value);
    final line = [for (final fix in fixes.value ?? const <RecordedFix>[]) fix.position];
    return MapWithPanel(
      map: AretMap(
        bearing: _bearing,
        // Past hikes: no weather
        radar: false,
        // Which way the hike went
        flow: line.length < 2 ? null : [line],
        onReady: (layers) {
          _layers = layers;
          if (fixes.value case final value?) _draw(value);
        },
      ),
      overlay: SafeArea(
        child: Align(
          alignment: Alignment.topRight,
          child: Padding(
            padding: const EdgeInsets.all(12),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const LayersButton(radar: false),
                CompassButton(
                  bearing: _bearing,
                  onNorthUp: () => _layers?.map.animateCamera(CameraUpdate.bearingTo(0)),
                ),
              ],
            ),
          ),
        ),
      ),
      panel: TrackDetailPanel(id: widget.id, onMark: (spot) => _layers?.mark(spot)),
    );
  }
}

/// A hike's fixes: the phone's recording when it has one (the running one too), else the
/// account's track.
final hikeFixesProvider = Provider.autoDispose.family<AsyncValue<List<RecordedFix>>, String>((
  ref,
  id,
) {
  final status = ref.watch(recordingProvider);
  final local = ref.watch(freeRecordingSupportedProvider)
      ? ref.watch(localRecordingsProvider)
      : const AsyncData(<LocalRecording>[]);
  if ((status.recording && status.id == id) || (local.value?.any((r) => r.id == id) ?? false)) {
    final fixes = ref.watch(recordedFixesProvider(id));
    return fixes.isEmpty ? const AsyncLoading() : AsyncData(fixes);
  }
  if (local.isLoading) return const AsyncLoading();
  return ref.watch(trackDetailProvider(id)).whenData(trackFixes);
});

/// A hike's numbers beside or under its map: title and start, distance, total and moving time,
/// breaks, climb and descent, highest and lowest point, average and top speed, and the elevation
/// profile. On this phone also Resume (if stopped to finish later), GPX export and delete.
class TrackDetailPanel extends ConsumerWidget {
  const TrackDetailPanel({super.key, required this.id, required this.onMark});

  final String id;

  /// A spot to mark on the map (from the chart), or null to clear it.
  final ValueChanged<LatLng?> onMark;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final italian = context.italian;
    final status = ref.watch(recordingProvider);
    final local = ref.watch(freeRecordingSupportedProvider)
        ? ref.watch(localRecordingsProvider).value?.where((r) => r.id == id).firstOrNull
        : null;
    final running = status.recording && status.id == id;
    final fixes = ref.watch(hikeFixesProvider(id));
    // Only once the phone's list says the hike is not there: the same request as for its fixes
    final remote = local == null && !running && !fixes.isLoading
        ? ref.watch(trackDetailProvider(id)).value
        : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: () => context.go('/tracks'),
          icon: const Icon(Icons.arrow_back),
          label: Text(context.words('All activities', 'Tutte le attività')),
        ),
        switch (fixes) {
          AsyncData(:final value) when value.isEmpty => Text(
            context.words('No GPS points saved.', 'Nessun punto GPS salvato.'),
          ),
          AsyncData(:final value) => _Numbers(
            fixes: value,
            title: _title(
              context,
              running
                  ? status.title
                  : local?.title ?? ((remote?.title ?? '').isEmpty ? null : remote!.title),
              value.first.time,
            ),
            mark: running
                ? context.words('In progress', 'In corso')
                : !(local?.completed ?? remote?.completed ?? true)
                ? context.words('To complete', 'Da completare')
                : null,
            onMark: onMark,
          ),
          AsyncError(:final error) => Text(describeApiError(error, italian: italian)),
          _ => const LinearProgressIndicator(),
        },
        if (local != null) ...[
          const SizedBox(height: 12),
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              if (!local.completed) ResumeRecordingButton(id: id),
              OutlinedButton.icon(
                onPressed: () => exportRecordingGpx(context, id),
                icon: const Icon(Icons.file_download_outlined),
                label: Text(context.words('Export GPX', 'Esporta GPX')),
              ),
              OutlinedButton.icon(
                onPressed: () async {
                  if (await deleteRecordingAfterAsking(context, ref, id) && context.mounted) {
                    context.go('/tracks');
                  }
                },
                icon: const Icon(Icons.delete_outline),
                label: Text(context.words('Delete', 'Elimina')),
              ),
            ],
          ),
        ],
        if (running) ...[const SizedBox(height: 12), const StopRecordingButton()],
      ],
    );
  }
}

/// The numbers and the profile.
class _Numbers extends StatelessWidget {
  const _Numbers({
    required this.fixes,
    required this.title,
    required this.mark,
    required this.onMark,
  });

  final List<RecordedFix> fixes;
  final String title;
  final String? mark;
  final ValueChanged<LatLng?> onMark;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final italian = context.italian;
    final stats = HikeStats.of(fixes);
    String speed(double kmh) =>
        '${kmh.toStringAsFixed(1).replaceAll('.', italian ? ',' : '.')} '
        'km/h';
    final rows = <(String, String)>[
      (context.words('Distance', 'Distanza'), km(stats.distanceM, italian: italian)),
      (context.words('Total time', 'Tempo totale'), hoursMinutes(stats.total.inMinutes)),
      (context.words('Moving time', 'In movimento'), hoursMinutes(stats.moving.inMinutes)),
      (
        context.words('Breaks', 'Soste'),
        '${stats.breaks} · ${hoursMinutes(stats.breaksTime.inMinutes)}',
      ),
      (context.words('Ascent', 'Salita'), '↗ ${metresText(stats.ascentM)}'),
      (context.words('Descent', 'Discesa'), '↘ ${metresText(stats.descentM)}'),
      if (stats.highestM case final m?) (context.words('Highest', 'Quota massima'), metresText(m)),
      if (stats.lowestM case final m?) (context.words('Lowest', 'Quota minima'), metresText(m)),
      if (stats.averageKmh case final v?)
        (context.words('Average speed', 'Velocità media'), speed(v)),
      if (stats.maxKmh case final v?) (context.words('Top speed', 'Velocità massima'), speed(v)),
    ];
    final profile = hikeProfile(fixes);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleLarge),
        Text(dayAndClock(fixes.first.time, italian: italian)),
        if (mark case final mark?)
          Text(
            mark,
            style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w600),
          ),
        const SizedBox(height: 8),
        for (final (label, value) in rows)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 2),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Text(label, style: TextStyle(color: theme.colorScheme.onSurfaceVariant)),
                ),
                const SizedBox(width: 12),
                Flexible(
                  child: Text(
                    value,
                    textAlign: TextAlign.end,
                    style: const TextStyle(
                      fontWeight: FontWeight.w600,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
              ],
            ),
          ),
        // The profile needs a measured elevation and some ground covered
        if (stats.highestM != null && profile.last.distance > 0) ...[
          const SizedBox(height: 12),
          ElevationChart(
            samples: profile,
            onCursor: (distance) =>
                onMark(distance == null ? null : fixes[nearestSample(profile, distance)].position),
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
    );
  }
}

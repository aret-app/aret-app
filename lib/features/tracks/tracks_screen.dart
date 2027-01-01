/// Attività: the hiker's hikes, newest first, from this phone and from the account; one hike's
/// trace on the map with its numbers. Past hikes: no weather here (no radar).
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/api_errors.dart';
import '../../app/glass.dart';
import '../../app/language.dart';
import '../../app/map_with_panel.dart';
import '../../app/minimal.dart';
import '../../app/settings_store.dart';
import '../map/aret_map.dart';
import '../map/compass_button.dart';
import '../map/layer_toggles.dart';
import '../map/map_sources.dart';
import '../map/route_layers.dart';
import '../recording/breaks.dart';
import '../recording/free_recording.dart';
import '../recording/hike_stats.dart';
import '../recording/recording_widgets.dart';
import '../recording/sync_consent.dart';
import '../recording/track_sync.dart';
import '../route/elevation_chart.dart';
import '../route/format.dart';
import '../route/steepness.dart';
import '../weather/time_format.dart';
import 'repeat.dart';
import 'tracks.dart';

String _title(BuildContext context, String? title, DateTime started) =>
    title ?? freeRecordingTitle(started, italian: context.italian);

/// Deletes hike [id], named [name], once the hiker confirms, wherever it is: first from the
/// account ([onAccount], or anything of it this phone uploaded), then from this phone ([onPhone]).
/// Without signal the phone's copy goes now and the account's with the next sync. Never the
/// running recording. True when it is gone (from the account maybe still on its way).
Future<bool> _deleteAfterAsking(
  BuildContext context,
  String id, {
  required String name,
  required bool onPhone,
  required bool onAccount,
}) async {
  // The card or panel asking may be gone by the end (the list updates first)
  final container = ProviderScope.containerOf(context, listen: false);
  final messenger = ScaffoldMessenger.of(context);
  final italian = context.italian;
  bool running() {
    final status = container.read(recordingProvider);
    return status.recording && status.id == id;
  }

  if (running()) return false;
  final syncer = onPhone ? container.read(trackSyncProvider.notifier) : null;
  final account = onAccount || (syncer?.sentToAccount(id) ?? false);
  final where = !account
      ? context.words('from this iPhone', 'da questo iPhone')
      : onPhone
      ? context.words(
          'from this iPhone and from your account',
          'da questo iPhone e dal tuo account',
        )
      : context.words('from your account', 'dal tuo account');
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) {
      final colors = Theme.of(context).colorScheme;
      Widget action(bool delete) => TextButton(
        style: TextButton.styleFrom(
          minimumSize: const Size(44, 48),
          foregroundColor: delete ? colors.error : colors.onSurface,
          textStyle: Minimal.label.copyWith(
            fontSize: 15,
            fontWeight: delete ? FontWeight.w600 : FontWeight.w500,
          ),
          shape: const RoundedRectangleBorder(),
        ),
        onPressed: () => Navigator.pop(context, delete),
        child: Text(
          delete ? context.words('Delete', 'Elimina') : context.words('Cancel', 'Annulla'),
        ),
      );
      return Dialog(
        elevation: 0,
        backgroundColor: colors.surface,
        surfaceTintColor: Colors.transparent,
        insetPadding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        constraints: const BoxConstraints(maxWidth: 300),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        clipBehavior: Clip.antiAlias,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 16),
                child: Column(
                  children: [
                    Semantics(
                      header: true,
                      child: Text(
                        context.words('Delete activity?', 'Eliminare attività?'),
                        textAlign: TextAlign.center,
                        style: Minimal.heading,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(name, textAlign: TextAlign.center, style: Minimal.label),
                    const SizedBox(height: 4),
                    Text(
                      context.words('It will be removed $where.', 'Verrà rimossa $where.'),
                      textAlign: TextAlign.center,
                      style: Minimal.subtitle(context),
                    ),
                  ],
                ),
              ),
              Minimal.rule,
              LayoutBuilder(
                builder: (context, box) =>
                    box.maxWidth < MediaQuery.textScalerOf(context).scale(208)
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [action(false), Minimal.rule, action(true)],
                      )
                    : IntrinsicHeight(
                        child: Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: action(false)),
                            const VerticalDivider(width: 1, thickness: 1),
                            Expanded(child: action(true)),
                          ],
                        ),
                      ),
              ),
            ],
          ),
        ),
      );
    },
  );
  if (confirmed != true || running()) return false;
  final tracks = container.read(tracksProvider.notifier);
  try {
    if (account) {
      try {
        await tracks.delete(id);
      } on DioException catch (error) {
        final status = error.response?.statusCode;
        // No signal, a timeout, the server or the session: the account's copy goes later
        final later = status == null || status == 401 || status == 429 || status >= 500;
        if (syncer == null || !later) rethrow;
        await syncer.queueDelete(id);
        tracks.drop(id);
      }
    }
    if (syncer != null) {
      try {
        await deleteRecording(id);
        unawaited(container.read(sharedPreferencesProvider).remove(segmentKey(id)));
      } on Exception {
        messenger.showSnackBar(
          SnackBar(content: Text(italian ? 'Eliminazione non riuscita.' : 'Delete failed.')),
        );
        return false;
      }
      // A first batch may be on its way: the account gets the deletion too (404 if it never got it)
      if (!account && !syncer.localOnly(id) && container.read(syncTracksProvider) == true) {
        await syncer.queueDelete(id);
      } else {
        await syncer.forget(id);
      }
      container.invalidate(localRecordingsProvider);
    }
    return true;
  } on Exception catch (error) {
    messenger.showSnackBar(SnackBar(content: Text(describeApiError(error, italian: italian))));
    return false;
  }
}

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
    // Deleted on this phone, still to be deleted from the account (no signal): not shown again
    if (canRecord) ref.watch(trackSyncProvider);
    final deleting = {
      if (canRecord)
        for (final id in ref.read(trackSyncProvider.notifier).pendingDeletes) id.toLowerCase(),
    };
    // The running recording is at the top; the account may already have its first points
    final activities = mergeActivities(local?.value ?? const [], [
      for (final t in state.items)
        if (!deleting.contains(t.id.toLowerCase())) t,
    ], running: running);
    final loading = state.list is AsyncLoading || (local?.isLoading ?? false);
    return SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          // The rows' ink: the page under them paints a solid colour
          child: Material(
            type: MaterialType.transparency,
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
              children: [
                Text(context.words('Tracks', 'Attività'), style: Minimal.pageTitle),
                Minimal.subtitleGap,
                Text(
                  context.words('Your hikes', 'Le tue escursioni'),
                  style: Minimal.subtitle(context),
                ),
                const SizedBox(height: 14),
                if (running != null)
                  ActivityCard.running(id: running, title: status.title, route: status.route),
                for (final (i, activity) in activities.indexed) ...[
                  if (i == 0 ||
                      !DateUtils.isSameMonth(
                        activities[i - 1].started.toLocal(),
                        activity.started.toLocal(),
                      ))
                    Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: Text(
                        MaterialLocalizations.of(context)
                            .formatMonthYear(activity.started.toLocal())
                            .toUpperCase(),
                        style: Minimal.label.copyWith(
                          color: Theme.of(context).colorScheme.onSurfaceVariant,
                        ),
                      ),
                    ),
                  ActivityCard(activity, key: ValueKey(activity.id)),
                ],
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

/// What a hike followed, as a tag on its card: none for a free recording.
String? _followedLabel(BuildContext context, RecordingRoute? route) => switch (route?.kind) {
  'tour' => context.words('Tour', 'Escursione'),
  'route' => context.words('Trail', 'Sentiero'),
  'plan' => context.words('Plan', 'Piano'),
  _ => null,
};

/// One hike in the list, as a card the whole of which opens it: the shape of its trace, its title,
/// day and start time, its tags (still going or to be completed, what it followed or "Free"), and
/// its distance, total time and climb (moving time is in the detail). Numbers and data only. A hike on this phone counts from its fixes; one only on the account, from the account's
/// summary, its shape from the summary's simplified line (an empty frame without one). Every card has the same lines in the same
/// places, one line each, and "—" for a number it lacks. A stopped hike has its own delete button
/// in the corner, apart from the card's tap; the running one has none.
class ActivityCard extends ConsumerWidget {
  const ActivityCard(Activity this.activity, {super.key}) : id = null, title = null, route = null;

  /// The running recording [id], titled [title], following [route].
  const ActivityCard.running({super.key, required String this.id, this.title, this.route})
    : activity = null;

  final Activity? activity;

  /// The running recording's id, title and route.
  final String? id;
  final String? title;
  final RecordingRoute? route;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final activity = this.activity;
    final id = this.id ?? activity!.id;
    final italian = context.italian;
    final fixes = activity == null || activity.local != null
        ? ref.watch(recordedFixesProvider(id))
        : const <RecordedFix>[];
    final remote = activity?.remote;
    final started = activity?.started ?? fixes.firstOrNull?.time;
    // Total time on every card: the account's summary has no moving time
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
    final followed = _followedLabel(context, activity?.route ?? route);
    // Without fixes on this phone, the account's simplified line draws the same shape
    final preview = remote?.preview;
    final line = fixes.isNotEmpty || preview == null
        ? [for (final fix in fixes) fix.position]
        : [
            for (final p in preview)
              if (p.length >= 2) LatLng(p[1].toDouble(), p[0].toDouble()),
          ];
    final scheme = Theme.of(context).colorScheme;
    final saved = activity?.local;
    String? syncLabel;
    if (saved != null &&
        !saved.localOnly &&
        saved.completed &&
        saved.points > 0 &&
        ref.watch(syncTracksProvider) == true) {
      ref.watch(trackSyncProvider);
      final sync = ref.read(trackSyncProvider.notifier).savedStatus(saved.id, saved.points);
      syncLabel = sync.error != null
          ? context.words('Sync failed', 'Sincronizzazione non riuscita')
          : sync.synced && remote != null
          ? context.words('Synced', 'Sincronizzata')
          : !sync.synced
          ? context.words('Sync pending', 'Sincronizzazione in attesa')
          : null;
    }
    final drawable = line.length >= 2 && line.any((p) => p != line.first);
    final brief = numbers != null && (numbers.distance == 0 || numbers.time.inMinutes == 0);
    final name = started == null
        ? title ?? context.words('Recording', 'Registrazione')
        : _title(context, activity?.title ?? title, started);
    final deleteLabel = context.words('Delete “$name”', 'Elimina «$name»');
    // One size for every tag, so that every card's tag line is as tall
    final tags = [
      if (mark != null)
        TextSpan(
          text: mark,
          style: TextStyle(color: scheme.primary, fontWeight: FontWeight.w600),
        ),
      TextSpan(text: followed ?? context.words('Free', 'Libera')),
      if (saved?.points == 0)
        TextSpan(text: context.words('No GPS points saved', 'Nessun punto GPS salvato'))
      else if (brief && activity != null)
        TextSpan(text: context.words('Short recording', 'Registrazione breve')),
      if (syncLabel != null)
        TextSpan(text: syncLabel)
      else if (activity?.local != null && remote != null)
        TextSpan(text: context.words('On phone and account', 'Sul telefono e nell’account')),
    ];
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Material(
        color: scheme.surfaceContainerLow,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          side: BorderSide(color: scheme.outlineVariant),
          borderRadius: BorderRadius.circular(16),
        ),
        child: Stack(
          children: [
            // One button for screen readers: its texts and numbers make the label
            MergeSemantics(
              child: Semantics(
                button: true,
                child: InkWell(
                  onTap: () => context.go('/tracks/$id'),
                  // One layout for every hike: each line is there, one line high, on every card
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            // A picture of the numbers below: nothing for a screen reader to
                            // read. Without points, its empty frame keeps the cards alike.
                            ExcludeSemantics(
                              child: TraceShape(drawable ? line : const [], size: 68),
                            ),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    name,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Minimal.heading,
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    started == null ? '—' : dayAndClock(started, italian: italian),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Minimal.note(context),
                                  ),
                                  const SizedBox(height: 2),
                                  Text.rich(
                                    TextSpan(
                                      children: [
                                        for (final (i, tag) in tags.indexed) ...[
                                          if (i > 0) const TextSpan(text: ' · '),
                                          tag,
                                        ],
                                      ],
                                    ),
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: Minimal.note(context),
                                  ),
                                ],
                              ),
                            ),
                            // The delete button's corner, on the running hike's card too
                            const SizedBox(width: 36),
                          ],
                        ),
                        const SizedBox(height: 10),
                        MetricStrip(
                          framed: true,
                          compact: true,
                          center: true,
                          uniform: true,
                          items: [
                            (
                              numbers == null ? '—' : km(numbers.distance, italian: italian),
                              context.words('Distance', 'Distanza'),
                            ),
                            (
                              numbers == null
                                  ? '—'
                                  : numbers.time.inMinutes == 0
                                  ? '< 1 min'
                                  : hoursMinutes(numbers.time.inMinutes),
                              context.words('Time', 'Tempo'),
                            ),
                            (
                              numbers == null ? '—' : '↗ ${metresText(numbers.ascent)}',
                              context.words('Ascent', 'Salita'),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            if (activity != null)
              Positioned(
                top: 0,
                right: 0,
                // The same words as the label: a screen reader says them once
                child: Tooltip(
                  message: deleteLabel,
                  excludeFromSemantics: true,
                  child: IconButton(
                    color: scheme.error,
                    constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                    onPressed: () => _deleteAfterAsking(
                      context,
                      activity.id,
                      name: name,
                      onPhone: activity.local != null,
                      onAccount: activity.remote != null,
                    ),
                    icon: Icon(Icons.delete_outline, size: 20, semanticLabel: deleteLabel),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// A hike's trace as a small drawing in the theme's colours: its shape, north up, no map; a dot
/// where it started. An empty [line] draws the empty frame.
class TraceShape extends StatelessWidget {
  const TraceShape(this.line, {super.key, this.size = 56});

  /// The trace, in walking order.
  final List<LatLng> line;

  /// Width and height, in logical pixels.
  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return RepaintBoundary(
      child: CustomPaint(
        size: Size.square(size),
        painter: _TracePainter(
          line,
          scheme.primary,
          Color.alphaBlend(scheme.secondary.withValues(alpha: .12), scheme.surface),
        ),
      ),
    );
  }
}

class _TracePainter extends CustomPainter {
  _TracePainter(this.line, this.color, this.background);

  final List<LatLng> line;
  final Color color;
  final Color background;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRRect(
      RRect.fromRectAndRadius(Offset.zero & size, const Radius.circular(12)),
      Paint()..color = background,
    );
    if (line.isEmpty) return;
    // Degrees of longitude shrink with latitude; a few hundred points draw the shape at this size
    final across = math.cos(line.first.latitude * math.pi / 180);
    final step = (line.length / 300).ceil();
    final points = [
      for (var i = 0; i < line.length; i += step)
        Offset(line[i].longitude * across, -line[i].latitude),
      Offset(line.last.longitude * across, -line.last.latitude),
    ];
    final bounds = points
        .skip(1)
        .fold(
          Rect.fromPoints(points.first, points.first),
          (box, p) => box.expandToInclude(Rect.fromPoints(p, p)),
        );
    const margin = 8.0;
    final span = math.max(bounds.width, bounds.height);
    final scale = span == 0 ? 0.0 : (size.shortestSide - 2 * margin) / span;
    Offset place(Offset p) => size.center(Offset.zero) + (p - bounds.center) * scale;
    final path = Path()..moveTo(place(points.first).dx, place(points.first).dy);
    for (final p in points.skip(1)) {
      path.lineTo(place(p).dx, place(p).dy);
    }
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, pen);
    canvas.drawCircle(place(points.first), 3, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_TracePainter old) =>
      !identical(line, old.line) || color != old.color || background != old.background;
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

  /// The running recording's map, which moves as before; a past hike's shows its trace and stays.
  bool _live = false;

  /// The size of a past hike's map and how much of its bottom is covered, as last fitted.
  (Size, double)? _frame;

  /// Whether the map was last laid out for a phone: the other layout builds a new map.
  bool? _phone;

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
    // On the live map AretMap already draws the running recording.
    if (!_live) {
      await layers.showRecording(
        recordingLines(
          fixes,
          starts: ref.read(sharedPreferencesProvider).getStringList(segmentKey(widget.id)),
        ),
        const [],
      );
    }
    if (!_live) {
      if (mounted && line.length > 1) {
        await layers.showEndpoints(line.first, line.last, italian: context.italian);
      }
      return _fitTrace();
    }
    if (line.isEmpty || _fitted || !mounted) return;
    _fitted = true;
    await layers.fit(line);
  }

  /// A past hike's whole trace in the map's free part: clear of the credits and of anything
  /// covering the map's bottom, never where the hiker is now.
  Future<void> _fitTrace() async {
    final layers = _layers;
    final frame = _frame;
    final line = [for (final fix in _drawn ?? const <RecordedFix>[]) fix.position];
    if (layers == null || frame == null || line.isEmpty || !mounted) return;
    final (size, covered) = frame;
    // The credits take the bottom 60 px above what covers it, as on the other maps
    final margin = EdgeInsets.fromLTRB(24, 24, 24, covered + 60);
    if (size.height - margin.vertical < 48 || size.width - margin.horizontal < 48) return;
    await layers.fit(line, margin: margin);
  }

  Widget? _openMap(List<RecordedFix>? fixes) {
    if (fixes == null || !fixes.any((fix) => fix.position != fixes.first.position)) return null;
    return Semantics(
      button: true,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => Navigator.of(context, rootNavigator: true).push<void>(
          MaterialPageRoute(
            builder: (_) => _HistoryMap(fixes: fixes, id: widget.id),
          ),
        ),
        child: Align(
          alignment: Alignment.bottomRight,
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Glass(
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  spacing: 6,
                  children: [
                    const Icon(Icons.open_in_full, size: 16),
                    Flexible(
                      child: Text(context.words('Open map', 'Apri mappa'), style: Minimal.label),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final status = ref.watch(recordingProvider);
    _live = status.recording && status.id == widget.id;
    final fixes = ref.watch(hikeFixesProvider(widget.id));
    if (fixes case AsyncData(:final value)) _draw(value);
    final phone = MediaQuery.sizeOf(context).width < wideLayout;
    if (phone != _phone) {
      _phone = phone;
      _layers = null;
    }
    // Only the running recording's camera follows the chart's cursor
    void mark(LatLng? spot) => _layers?.mark(spot, follow: _live);
    final preview = MapWithPanel(
      credit: _live
          ? LiveMapCredits(layers: () => _layers, includeRadar: false)
          : const MapSources(includeRadar: false),
      // Refits a past hike when its map changes size (rotation, the wide layout) or gets covered
      map: LayoutBuilder(
        builder: (context, box) {
          final frame = (box.biggest, MediaQuery.paddingOf(context).bottom);
          if (!_live && frame != _frame) {
            _frame = frame;
            // Once MapLibre has the new size too
            WidgetsBinding.instance.addPostFrameCallback((_) => _fitTrace());
          }
          return AretMap(
            bearing: _bearing,
            // Past hikes: no weather
            radar: false,
            fixed: !_live,
            onReady: (layers) {
              _layers = layers;
              _drawn = null;
              _fitted = false;
              if (ref.read(hikeFixesProvider(widget.id)).value case final value?) _draw(value);
            },
          );
        },
      ),
      overlay: !_live
          ? _openMap(fixes.value)
          : SafeArea(
              child: Align(
                alignment: Alignment.topRight,
                child: SingleChildScrollView(
                  padding: const EdgeInsets.fromLTRB(11, 10, 11, 8),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const LayerToggles(radar: false),
                      CompassButton(
                        bearing: _bearing,
                        onNorthUp: () => _layers?.map.animateCamera(CameraUpdate.bearingTo(0)),
                      ),
                    ],
                  ),
                ),
              ),
            ),
      panel: phone ? null : TrackDetailPanel(id: widget.id, onMark: mark),
    );
    if (!phone) return preview;
    return MinimalPage(
      children: [
        TrackDetailPanel(
          id: widget.id,
          onMark: mark,
          preview: ClipRRect(
            borderRadius: BorderRadius.circular(16),
            child: SizedBox(height: 218, child: preview),
          ),
        ),
      ],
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
  final saved = local.value?.where((r) => r.id == id).firstOrNull;
  final running = status.recording && status.id == id;
  if (running || saved != null) {
    if (!running && saved?.points == 0) {
      return const AsyncData([]);
    }
    final fixes = ref.watch(recordedFixesProvider(id));
    return fixes.isEmpty ? const AsyncLoading() : AsyncData(fixes);
  }
  if (local.isLoading) return const AsyncLoading();
  return ref.watch(trackDetailProvider(id)).whenData(trackFixes);
});

/// A hike's numbers beside or under its map: title (renamed from here) and start, distance, total
/// and moving time, breaks, climb and descent, highest and lowest point, average and top speed,
/// and the elevation profile; Ripeti to walk it again. On this phone also Resume (if stopped to
/// finish later), GPX export and delete.
class TrackDetailPanel extends ConsumerWidget {
  const TrackDetailPanel({super.key, required this.id, required this.onMark, this.preview});
  final Widget? preview;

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
    final route = running ? status.route : local?.route ?? followed(remote?.route);
    final trace = [for (final fix in fixes.value ?? const <RecordedFix>[]) fix.position];

    final repeat = !running && canRepeat(route, trace)
        ? _RepeatButton(route: route, trace: trace)
        : null;
    final export = !running && local != null
        ? FilledButton.icon(
            style: activityAction(context, neutral: true),
            onPressed: () => exportRecordingGpx(context, id),
            icon: const Icon(Icons.file_download_outlined),
            label: Text(context.words('Export GPX', 'Esporta GPX')),
          )
        : null;
    // On the phone (sent to the account by the silent upload, if allowed), else on the account
    Future<void> rename(String current) async {
      final name = await askHikeName(context, current);
      if (name == null || name == current || !context.mounted) return;
      if (running || local != null) return renameRecordingAndTell(context, ref, id, name);
      if (remote == null) return;
      try {
        await ref.read(tracksProvider.notifier).rename(id, name, completed: remote.completed);
        ref.invalidate(trackDetailProvider(id));
      } on Exception catch (error) {
        if (!context.mounted) return;
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(describeApiError(error, italian: context.italian))));
      }
    }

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
            preview: preview,
            onExport: local == null || running ? null : () => exportRecordingGpx(context, id),
            fixes: value,
            title: _title(
              context,
              running
                  ? status.title
                  : local?.title ?? ((remote?.title ?? '').isEmpty ? null : remote!.title),
              value.first.time,
            ),
            origin: running || (local == null && remote == null)
                ? null
                : local == null
                ? context.words('Account', 'Account')
                : ref.watch(trackSyncProvider.notifier).sentToAccount(id)
                ? context.words('Device and account', 'Dispositivo e account')
                : context.words('On this device', 'Su questo dispositivo'),
            mark: running
                ? context.words('In progress', 'In corso')
                : !(local?.completed ?? remote?.completed ?? true)
                ? context.words('To complete', 'Da completare')
                : null,
            onMark: onMark,
            onRename: rename,
          ),
          AsyncError(:final error) => Text(describeApiError(error, italian: italian)),
          _ => const LinearProgressIndicator(),
        },
        if (!running && (local != null || remote != null)) ...[
          const SizedBox(height: 12),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [
              if (local != null && !local.completed) ResumeRecordingButton(id: id),
              if (repeat != null && export != null)
                ActivityActions(first: repeat, second: export)
              else ...[
                ?repeat,
                ?export,
              ],
              FilledButton.tonalIcon(
                style: FilledButton.styleFrom(
                  minimumSize: const Size(48, 48),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                  backgroundColor: Theme.of(context).colorScheme.error.withValues(alpha: .12),
                  foregroundColor: Theme.of(context).colorScheme.error,
                ),
                onPressed: () async {
                  final router = GoRouter.maybeOf(context);
                  if (await _deleteAfterAsking(
                    context,
                    id,
                    name: local != null
                        ? _title(context, local.title, local.started)
                        : _title(
                            context,
                            remote!.title.isEmpty ? null : remote.title,
                            remote.startedAt,
                          ),
                    onPhone: local != null,
                    onAccount: remote != null,
                  )) {
                    router?.go('/tracks');
                  }
                },
                icon: const Icon(Icons.delete_outline),
                label: Text(context.words('Delete', 'Elimina attività')),
              ),
            ],
          ),
        ],
        if (running) ...[const SizedBox(height: 12), const StopRecordingButton()],
      ],
    );
  }
}

/// Ripeti: the hike as the next one (see `repeat.dart`); off while its tour or route loads.
class _RepeatButton extends ConsumerStatefulWidget {
  const _RepeatButton({required this.route, required this.trace});

  final RecordingRoute? route;
  final List<LatLng> trace;

  @override
  ConsumerState<_RepeatButton> createState() => _RepeatButtonState();
}

class _RepeatButtonState extends ConsumerState<_RepeatButton> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton.icon(
      style: Minimal.action(context),
      onPressed: _busy
          ? null
          : () async {
              setState(() => _busy = true);
              await repeatHike(context, ref, route: widget.route, trace: widget.trace);
              if (mounted) setState(() => _busy = false);
            },
      icon: const Icon(Icons.replay),
      label: Text(context.words('Repeat', 'Ripeti percorso')),
    ),
  );
}

/// The numbers and the profile.
class _Numbers extends StatelessWidget {
  const _Numbers({
    required this.fixes,
    required this.title,
    required this.mark,
    required this.onMark,
    required this.origin,
    required this.onRename,
    required this.preview,
    required this.onExport,
  });

  final Widget? preview;
  final VoidCallback? onExport;
  final List<RecordedFix> fixes;
  final String title;
  final String? origin;
  final String? mark;
  final ValueChanged<LatLng?> onMark;

  /// Asks for a new name, starting from the current [title].
  final ValueChanged<String> onRename;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final italian = context.italian;
    final stats = HikeStats.of(fixes);
    String speed(double kmh) =>
        '${kmh.toStringAsFixed(1).replaceAll('.', italian ? ',' : '.')} '
        'km/h';
    final primary = [
      (km(stats.distanceM, italian: italian), context.words('Distance', 'Distanza')),
      ('↗ ${metresText(stats.ascentM)}', context.words('Ascent', 'Salita')),
      (hoursMinutes(stats.total.inMinutes), context.words('Total time', 'Tempo totale')),
    ];
    final time = [
      (context.words('Moving time', 'In movimento'), hoursMinutes(stats.moving.inMinutes)),
      (
        context.words('Breaks', 'Soste'),
        '${stats.breaks} · ${hoursMinutes(stats.breaksTime.inMinutes)}',
      ),
    ];
    final altitude = [
      (context.words('Elevation gain', 'Dislivello positivo'), metresText(stats.ascentM)),
      (context.words('Descent', 'Discesa'), '↘ ${metresText(stats.descentM)}'),
      if (stats.highestM case final m?) (context.words('Highest', 'Quota massima'), metresText(m)),
      if (stats.lowestM case final m?) (context.words('Lowest', 'Quota minima'), metresText(m)),
    ];
    final speeds = [
      if (stats.averageKmh case final v?)
        (context.words('Average speed', 'Velocità media'), speed(v)),
      if (stats.maxKmh case final v?) (context.words('Top speed', 'Velocità massima'), speed(v)),
    ];
    final profile = _Profile.of(fixes);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Text(title, style: Minimal.title.copyWith(fontSize: 26, letterSpacing: -1)),
            ),
            _ActivityMenu(onRename: () => onRename(title), onExport: onExport),
          ],
        ),
        Row(
          spacing: 8,
          children: [
            const Icon(Icons.calendar_today_outlined, size: 16),
            Expanded(
              child: Text(
                [dayAndClock(fixes.first.time, italian: italian), ?origin].join(' · '),
                style: Minimal.note(context),
              ),
            ),
          ],
        ),
        if (mark case final mark?)
          Text(
            mark,
            style: TextStyle(color: theme.colorScheme.primary, fontWeight: FontWeight.w600),
          ),
        const SizedBox(height: 8),
        if (preview != null && fixes.any((f) => f.position != fixes.first.position)) ...[
          preview!,
          const SizedBox(height: 10),
        ] else if (!fixes.any((f) => f.position != fixes.first.position))
          Text(
            context.words('Not enough points for a trace', 'Punti insufficienti per la traccia'),
            style: Minimal.note(context),
          ),
        MetricStrip(
          framed: true,
          center: true,
          items: primary,
          icons: const [Icons.route_outlined, Icons.landscape_outlined, Icons.timer_outlined],
        ),
        if (profile != null) ...[
          const SizedBox(height: 16),
          Text(context.words('Elevation', 'Altimetria'), style: Minimal.heading),
          profile.chart(onMark),
          Text(
            context.words('Elevation as recorded.', 'Quota registrata.'),
            style: theme.textTheme.bodySmall,
          ),
        ],
        const SizedBox(height: 20),
        Text(context.words('Statistics', 'Statistiche'), style: Minimal.heading),
        for (final (icon, title, rows) in [
          (Icons.schedule, context.words('Time', 'Tempo'), time),
          (
            Icons.landscape_outlined,
            context.words('Elevation and altitude', 'Dislivello e quota'),
            altitude,
          ),
          if (speeds.isNotEmpty) (Icons.speed, context.words('Speed', 'Velocità'), speeds),
        ]) ...[
          const Divider(height: 24),
          Row(
            spacing: 8,
            children: [
              Icon(icon, size: 18, color: theme.colorScheme.primary),
              Expanded(child: Text(title, style: Minimal.label)),
            ],
          ),
          for (final (label, value) in rows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  Expanded(child: Text(label, style: Minimal.note(context))),
                  Flexible(
                    child: Text(value, style: Minimal.label, textAlign: TextAlign.end),
                  ),
                ],
              ),
            ),
        ],
      ],
    );
  }
}

/// Keep each measured sample paired with its original GPS fix across gaps in elevation.
class _Profile {
  const _Profile(this.samples, this.positions);
  final List<Sample> samples;
  final List<LatLng> positions;

  static _Profile? of(List<RecordedFix> fixes) {
    final allSamples = hikeProfile(fixes);
    final samples = <Sample>[];
    final positions = <LatLng>[];
    for (final (i, fix) in fixes.indexed) {
      if (fix.elevation == null) continue;
      samples.add(allSamples[i]);
      positions.add(fix.position);
    }
    if (samples.length < 2 || samples.last.distance <= samples.first.distance) return null;
    return _Profile(samples, positions);
  }

  ElevationChart chart(ValueChanged<LatLng?> onMark) => ElevationChart(
    height: 126,
    samples: samples,
    onCursor: (distance) =>
        onMark(distance == null ? null : positions[nearestSample(samples, distance)]),
  );
}

/// A snapshot of the saved track. No live location, follow mode or recording controls.
class _HistoryMap extends ConsumerStatefulWidget {
  const _HistoryMap({required this.id, required this.fixes});
  final String id;
  final List<RecordedFix> fixes;
  @override
  ConsumerState<_HistoryMap> createState() => _HistoryMapState();
}

class _HistoryMapState extends ConsumerState<_HistoryMap> {
  RouteLayers? _layers;
  late final _profile = _Profile.of(widget.fixes);
  late final _paths = recordingLines(
    widget.fixes,
    starts: ref.read(sharedPreferencesProvider).getStringList(segmentKey(widget.id)),
  );
  late final _line = [for (final fix in widget.fixes) fix.position];
  EdgeInsets _margin = EdgeInsets.zero;

  void _fit() => _layers?.fit(_line, margin: _margin);

  Future<void> _ready(RouteLayers layers) async {
    final italian = context.italian;
    await layers.showRecording(_paths, const []);
    if (!mounted) return;
    await layers.showEndpoints(_line.first, _line.last, italian: italian);
    if (!mounted) return;
    _layers = layers;
    _fit();
  }

  @override
  Widget build(BuildContext context) {
    final safe = MediaQuery.paddingOf(context);
    return Scaffold(
      body: LayoutBuilder(
        builder: (context, box) {
          final compact = box.maxHeight - safe.vertical < 500;
          final bottom =
              safe.bottom +
              (_paths.isEmpty && !compact ? 64 : 0) +
              76 +
              (_profile == null
                  ? 0
                  : compact
                  ? 100
                  : 178);
          final margin = EdgeInsets.fromLTRB(
            safe.left + 28,
            safe.top + 78,
            safe.right + 66,
            bottom,
          );
          if (margin != _margin) {
            _margin = margin;
            if (_layers != null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (mounted) _fit();
              });
            }
          }
          return Stack(
            fit: StackFit.expand,
            children: [
              MediaQuery(
                data: MediaQuery.of(context).copyWith(padding: safe.copyWith(bottom: bottom - 60)),
                child: AretMap(fixed: true, exploreHistory: true, radar: false, onReady: _ready),
              ),
              SafeArea(
                child: Padding(
                  padding: const EdgeInsets.all(10),
                  child: Column(
                    children: [
                      Glass(
                        child: Row(
                          children: [
                            const BackButton(),
                            Expanded(
                              child: Text(
                                context.words('Recorded route', 'Percorso registrato'),
                                style: Minimal.label,
                                textAlign: TextAlign.center,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                            IconButton(
                              tooltip: context.words('Fit track', 'Inquadra traccia'),
                              onPressed: _fit,
                              icon: const Icon(Icons.fit_screen),
                            ),
                          ],
                        ),
                      ),
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerRight,
                          child: SingleChildScrollView(
                            child: Glass(
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  IconButton(
                                    tooltip: context.words('Zoom in', 'Ingrandisci'),
                                    onPressed: () =>
                                        _layers?.map.animateCamera(CameraUpdate.zoomIn()),
                                    icon: const Icon(Icons.add),
                                  ),
                                  IconButton(
                                    tooltip: context.words('Zoom out', 'Riduci'),
                                    onPressed: () =>
                                        _layers?.map.animateCamera(CameraUpdate.zoomOut()),
                                    icon: const Icon(Icons.remove),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        ),
                      ),
                      if (_paths.isEmpty && !compact)
                        Glass(
                          child: Padding(
                            padding: const EdgeInsets.all(8),
                            child: Text(
                              context.words(
                                'No continuous GPS segment. Showing endpoints only.',
                                'Nessun tratto GPS continuo. Solo partenza e arrivo.',
                              ),
                              style: Minimal.note(context),
                            ),
                          ),
                        ),
                      const MapSources(includeRadar: false),
                      if (_profile case final profile?)
                        Glass(
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (!compact)
                                  Text(
                                    context.words('Elevation', 'Altimetria'),
                                    style: Minimal.label,
                                  ),
                                SizedBox(
                                  height: compact ? 80 : 126,
                                  child: profile.chart((spot) => _layers?.mark(spot, follow: true)),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

enum _ActivityAction { rename, export }

/// A modal menu at the trailing edge of the detail header. The barrier consumes
/// outside taps so dismissing the menu cannot also open the underlying map.
class _ActivityMenu extends ConsumerWidget {
  const _ActivityMenu({required this.onRename, required this.onExport});
  final VoidCallback onRename;
  final VoidCallback? onExport;

  Future<void> _open(BuildContext context) async {
    final button = context.findRenderObject()! as RenderBox;
    final overlay =
        Navigator.of(context, rootNavigator: true).overlay!.context.findRenderObject()!
            as RenderBox;
    final reduced = MediaQuery.disableAnimationsOf(context);
    final action = await showGeneralDialog<_ActivityAction>(
      context: context,
      barrierDismissible: true,
      barrierLabel: MaterialLocalizations.of(context).modalBarrierDismissLabel,
      barrierColor: Colors.transparent,
      transitionDuration: reduced ? Duration.zero : const Duration(milliseconds: 160),
      transitionBuilder: (_, animation, _, child) => FadeTransition(
        opacity: animation.drive(CurveTween(curve: Curves.easeOut)),
        child: child,
      ),
      pageBuilder: (context, animation, _) {
        final safe = MediaQuery.paddingOf(context) + const EdgeInsets.all(8);
        return LayoutBuilder(
          builder: (context, box) {
            // Re-evaluate the menu origin if the safe area or screen size changes.
            if (!button.attached) return const SizedBox.shrink();
            final anchor = button.localToGlobal(Offset.zero, ancestor: overlay) & button.size;
            final below = box.maxHeight - safe.bottom - anchor.bottom;
            final above = anchor.top - safe.top;
            final rows = onExport == null ? 1.0 : 2.0;
            final flip =
                below < MediaQuery.textScalerOf(context).scale(44 * rows + 9) && above > below;
            final right = math.max(safe.right, box.maxWidth - anchor.right);
            final scale = animation
                .drive(CurveTween(curve: Curves.easeOutCubic))
                .drive(Tween(begin: .95, end: 1.0));
            return Stack(
              children: [
                Positioned(
                  right: right,
                  top: flip ? null : anchor.bottom,
                  bottom: flip ? box.maxHeight - anchor.top : null,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxWidth: math.max(0, box.maxWidth - right - safe.left),
                      maxHeight: math.max(0, flip ? above : below),
                    ),
                    child: ScaleTransition(
                      alignment: flip ? Alignment.bottomRight : Alignment.topRight,
                      scale: scale,
                      child: Consumer(
                        builder: (context, ref, _) =>
                            _surface(context, useControlGlass(context, ref)),
                      ),
                    ),
                  ),
                ),
              ],
            );
          },
        );
      },
    );
    if (!context.mounted) return;
    switch (action) {
      case _ActivityAction.rename:
        onRename();
      case _ActivityAction.export:
        onExport?.call();
      case null:
        break;
    }
  }

  Widget _surface(BuildContext context, bool native) {
    final colors = Theme.of(context).colorScheme;
    final contrast = MediaQuery.highContrastOf(context);
    Widget item(_ActivityAction value, IconData icon, String label) => TextButton(
      onPressed: () => Navigator.of(context).pop(value),
      style: TextButton.styleFrom(
        foregroundColor: colors.onSurface,
        minimumSize: const Size(0, 44),
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      ),
      child: Row(
        spacing: 10,
        children: [
          Icon(icon, size: 18),
          Flexible(
            child: Text(
              label,
              style: Minimal.label.copyWith(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        ],
      ),
    );
    final menu = Material(
      color: native ? Colors.transparent : colors.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
        side: native
            ? BorderSide.none
            : BorderSide(
                color: contrast ? colors.onSurface : colors.outlineVariant,
                width: contrast ? 1.5 : .5,
              ),
      ),
      clipBehavior: Clip.antiAlias,
      child: SingleChildScrollView(
        padding: const EdgeInsets.all(4),
        child: IntrinsicWidth(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              item(
                _ActivityAction.rename,
                Icons.edit_outlined,
                context.words('Rename', 'Rinomina'),
              ),
              if (onExport != null) ...[
                const Padding(padding: EdgeInsets.symmetric(horizontal: 12), child: Minimal.rule),
                item(
                  _ActivityAction.export,
                  Icons.file_download_outlined,
                  context.words('Export GPX', 'Esporta GPX'),
                ),
              ],
            ],
          ),
        ),
      ),
    );
    return native ? ControlGlass(radius: 16, child: menu) : menu;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final button = IconButton(
      tooltip: context.words('Manage activity', 'Gestisci attività'),
      icon: const Icon(Icons.more_horiz),
      onPressed: () => _open(context),
    );
    return useControlGlass(context, ref) ? ControlGlass(radius: 24, child: button) : button;
  }
}

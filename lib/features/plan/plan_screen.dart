/// Plan your own route (ADR-0006): a start, points to pass and a destination, from the place
/// search or picked on the map, over every path, track and road.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/language.dart';
import '../../app/map_with_panel.dart';
import '../../app/save_file.dart';
import '../map/aret_map.dart';
import '../map/compass_button.dart';
import '../map/layers_button.dart';
import '../map/place_search_field.dart';
import '../map/route_layers.dart';
import '../recording/free_recording.dart';
import '../recording/recording_widgets.dart';
import '../route/credit.dart';
import '../route/format.dart';
import '../route/grades.dart';
import '../route/route_card.dart';
import '../route/route_view.dart';
import '../weather/radar_bar.dart';
import '../weather/rain_along_the_way.dart';
import 'planner.dart';

/// How a planned route is kept with its recording: by [planRef] of the points asked for, so
/// Resume offers only this plan's unfinished recording.
RecordingRoute planRecording(PlannedRoute route) => (kind: 'plan', ref: planRef(route.points));

/// A short id for a plan, the same for the same [points] (`[lon, lat]`, rounded to ~1 m): 12 hex
/// digits from two polynomial hashes modulo primes below 2^31, exact on the web too.
String planRef(List<List<num>> points) {
  var a = 0;
  var b = 0;
  for (final point in points) {
    for (final degrees in point.take(2)) {
      final value = (degrees * 1e5).round();
      a = (a * 1000003 + value) % 2147483647;
      b = (b * 999983 + value) % 2147483629;
    }
  }
  String hex(int hash) => (hash % 0x1000000).toRadixString(16).padLeft(6, '0');
  return hex(a) + hex(b);
}

/// The plan section.
class PlanScreen extends ConsumerStatefulWidget {
  const PlanScreen({super.key});

  @override
  ConsumerState<PlanScreen> createState() => _PlanScreenState();
}

class _PlanScreenState extends ConsumerState<PlanScreen> {
  RouteLayers? _layers;
  final _bearing = ValueNotifier<double>(0);

  @override
  void dispose() {
    _bearing.dispose();
    super.dispose();
  }

  bool _picking = false;

  Future<void> _draw(PlannerState state) async {
    final layers = _layers;
    if (layers == null) return;
    await layers.mark(null);
    await layers.showPlanPoints([for (final p in state.points) p.position]);
    final route = state.route?.value?.route;
    if (route == null) {
      await layers.showLines([]);
      await layers.showPlaces([]);
      await layers.showWeather(const []);
      if (state.points.length == 1) {
        await layers.map.animateCamera(
          CameraUpdate.newLatLngZoom(state.points.single.position, 13),
        );
      }
      return;
    }
    final view = RouteView.fromPlan(route, title: state.title);
    await layers.showLines([(lines: view.lines, color: routeColor)]);
    await layers.showPlaces([
      for (final p in view.placesPassed) LatLng(p.position[1].toDouble(), p.position[0].toDouble()),
    ]);
    await layers.fit(view.lines.expand((line) => line));
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(plannerProvider, (_, next) => _draw(next));
    final planned = ref.watch(plannerProvider);
    return MapWithPanel(
      map: AretMap(
        bearing: _bearing,
        // Which way the planned route goes
        flow: switch (planned.route?.value?.route) {
          final route? => RouteView.fromPlan(route, title: planned.title).lines,
          null => null,
        },
        recordingRoute: switch (planned.route?.value) {
          final value? => planRecording(value.route),
          null => null,
        },
        onReady: (layers) {
          _layers = layers;
          _draw(ref.read(plannerProvider));
        },
        onTap: (_, at) {
          if (_picking) ref.read(plannerProvider.notifier).add(PlanPoint.picked(at));
        },
      ),
      // Relief, routes and the rain radar, as on the map section
      bottom: const RadarBottomBar(),
      overlay: Stack(
        children: [
          SafeArea(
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
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
      panel: _PlannerPanel(
        picking: _picking,
        onPicking: (on) => setState(() => _picking = on),
        onMark: (spot) => _layers?.mark(spot),
        onWeather: (marks) => _layers?.showWeather(marks),
      ),
    );
  }
}

class _PlannerPanel extends ConsumerWidget {
  const _PlannerPanel({
    required this.picking,
    required this.onPicking,
    required this.onMark,
    required this.onWeather,
  });

  final bool picking;
  final ValueChanged<bool> onPicking;
  final ValueChanged<LatLng?> onMark;
  final ValueChanged<List<WeatherMark>> onWeather;

  Future<void> _gpx(BuildContext context, WidgetRef ref, String title) async {
    final italian = context.italian;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final bytes = await ref.read(plannerProvider.notifier).gpx();
      await saveFile(bytes, name: gpxFileName(title), mimeType: 'application/gpx+xml');
    } on Exception catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(describeApiError(error, italian: italian))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final state = ref.watch(plannerProvider);
    final planner = ref.read(plannerProvider.notifier);
    final points = state.points;
    final title = state.displayTitle(italian: context.italian);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Keep failures visible even when the map sheet is collapsed.
        if (state.route case AsyncError(:final error))
          Semantics(
            liveRegion: true,
            child: Text(
              describeApiError(error, italian: context.italian),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        Row(
          children: [
            Expanded(
              child: Text(
                context.words('Plan your own route', 'Pianifica un percorso'),
                style: theme.textTheme.titleLarge,
              ),
            ),
            if (points.isNotEmpty)
              TextButton(
                onPressed: planner.clear,
                child: Text(context.words('Start again', 'Ricomincia')),
              ),
          ],
        ),
        const SizedBox(height: 8),
        if (!state.canPlan) ...[
          Text(
            points.isEmpty
                ? context.words(
                    'Add a start and a destination: search a place or pick on the map.',
                    'Aggiungi partenza e arrivo. Cerca un luogo o sceglilo sulla mappa.',
                  )
                : context.words('Add one more point.', 'Aggiungi un altro punto.'),
          ),
          const SizedBox(height: 8),
        ],
        PlaceSearchField(
          hint: points.isEmpty
              ? context.words('Search for a start', 'Cerca la partenza')
              : points.length == 1
              ? context.words('Search for a destination', 'Cerca l’arrivo')
              : context.words('Add a place', 'Aggiungi una località'),
          clearOnSelect: true,
          onSelected: (place) => planner.add(
            PlanPoint(
              place.name ?? place.id,
              LatLng(place.position[1].toDouble(), place.position[0].toDouble()),
              kind: place.kind,
            ),
          ),
        ),
        const SizedBox(height: 8),
        FilterChip(
          avatar: const Icon(Icons.touch_app, size: 18),
          label: Text(switch ((picking, ref.watch(plannerProvider).full)) {
            (true, true) => context.words(
              '$maxPlanPoints points at most: remove one to add another',
              'Al massimo $maxPlanPoints punti: togline uno per aggiungerne un altro',
            ),
            (true, false) => context.words(
              'Tap the map to add points',
              'Tocca la mappa per aggiungere punti',
            ),
            _ => context.words('Pick on the map', 'Scegli sulla mappa'),
          }),
          selected: picking,
          onSelected: onPicking,
        ),
        if (points.isNotEmpty)
          ReorderableListView(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            buildDefaultDragHandles: false,
            onReorderItem: planner.move,
            children: [
              for (final (i, point) in points.indexed)
                ListTile(
                  key: ValueKey('$i ${point.name}'),
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    radius: 13,
                    backgroundColor: theme.colorScheme.onSurface,
                    child: Text(
                      i == 0 ? 'S' : '$i',
                      style: TextStyle(color: theme.colorScheme.surface, fontSize: 12),
                    ),
                  ),
                  title: Text(point.displayName(italian: context.italian)),
                  subtitle: Text(switch (i) {
                    0 => context.words('start', 'partenza'),
                    _ when i == points.length - 1 =>
                      state.roundTrip
                          ? context.words('turning point', 'giro di boa')
                          : context.words('destination', 'arrivo'),
                    _ => context.words('via', 'tappa'),
                  }),
                  trailing: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      IconButton(
                        tooltip: context.words('Remove', 'Rimuovi'),
                        icon: const Icon(Icons.close),
                        onPressed: () => planner.remove(i),
                      ),
                      ReorderableDragStartListener(
                        index: i,
                        child: const SizedBox.square(dimension: 48, child: Icon(Icons.drag_handle)),
                      ),
                    ],
                  ),
                ),
            ],
          ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(context.words('Back to the start', 'Ritorna alla partenza')),
          subtitle: Text(
            context.words(
              'By another way where there is one',
              'Da un altro sentiero, se disponibile',
            ),
          ),
          value: state.roundTrip,
          onChanged: planner.setRoundTrip,
        ),
        DropdownButtonFormField<int?>(
          // Long labels (large text, narrow phones) end in "…" instead of overflowing
          isExpanded: true,
          initialValue: state.maxSac,
          decoration: InputDecoration(labelText: context.words('Difficulty', 'Difficoltà')),
          items: [
            for (final (maxSac, label) in sacLimits)
              DropdownMenuItem(
                value: maxSac,
                child: Text(
                  context.words(label, maxSac == null ? 'Qualsiasi difficoltà' : 'Fino a T$maxSac'),
                  overflow: TextOverflow.ellipsis,
                ),
              ),
          ],
          onChanged: planner.setMaxSac,
        ),
        const SizedBox(height: 8),
        Text(
          context.words(
            'Any path may be used unless you choose to avoid harder ones; the route always shows '
                'the hardest grade on it.',
            'Puoi usare tutti i sentieri oppure escludere quelli più difficili. Il percorso indica sempre il grado più alto.',
          ),
          style: theme.textTheme.bodySmall,
        ),
        const SizedBox(height: 12),
        if (state.canPlan)
          switch (state.route) {
            AsyncData(:final value) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                RouteCard(
                  route: RouteView.fromPlan(value.route, title: title),
                  credit: routeCredit(value.data, italian: context.italian),
                  onMark: onMark,
                  onGpx: () => _gpx(context, ref, title),
                  action: StartRecordingButton(
                    lines: RouteView.fromPlan(value.route, title: title).lines,
                    route: planRecording(value.route),
                    title: title,
                    loop: state.roundTrip,
                  ),
                  weather: RainAlongTheWay(
                    // A new route starts a new check
                    key: ValueKey(Object.hashAll(value.route.points.expand((p) => p))),
                    route: RouteView.fromPlan(value.route, title: title),
                    recordingRoute: planRecording(value.route),
                    onMarks: onWeather,
                  ),
                ),
              ],
            ),
            AsyncLoading() => const LinearProgressIndicator(),
            _ => const SizedBox.shrink(),
          },
      ],
    );
  }
}

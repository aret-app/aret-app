/// Plan your own route: a start, points to pass and a destination, from the place
/// search or picked on the map, over every path, track and road.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/language.dart';
import '../../app/map_with_panel.dart';
import '../../app/minimal.dart';
import '../../app/save_file.dart';
import '../map/aret_map.dart';
import '../map/compass_button.dart';
import '../map/layer_toggles.dart';
import '../map/map_layers.dart';
import '../map/map_sources.dart';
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

/// How a planned route is kept with its recording: by [planRef] of the points asked for, or of
/// the walked [trace] it follows (Ripeti: two loops from one car park share their ends), so Resume
/// offers only this plan's unfinished recording.
RecordingRoute planRecording(PlannedRoute route, {List<LatLng>? trace}) => (
  kind: 'plan',
  ref: planRef(switch (trace) {
    final trace? => [
      for (final p in trace) [p.longitude, p.latitude],
    ],
    null => route.points,
  }),
);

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
  /// Set once the map's style has loaded; until then there is no fit button to tap in vain.
  RouteLayers? _layers;
  final _bearing = ValueNotifier<double>(0);

  @override
  void dispose() {
    _bearing.dispose();
    super.dispose();
  }

  /// Taps on the map add points.
  bool _picking = false;

  /// A destination chosen before any start: added right after the start.
  PlanPoint? _destination;

  void _setPicking(bool on) {
    FocusManager.instance.primaryFocus?.unfocus();
    setState(() => _picking = on);
  }

  Future<void> _add(PlanPoint point) async {
    final planner = ref.read(plannerProvider.notifier);
    final pending = _destination;
    if (pending != null) setState(() => _destination = null);
    await planner.add(point);
    if (pending != null && mounted) await planner.add(pending);
  }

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
    ref.listen(plannerProvider, (_, next) {
      _draw(next);
      // If the start came from another section, discard the unconfirmed field.
      if (next.points.isNotEmpty) _destination = null;
    });
    final planned = ref.watch(plannerProvider);
    final route = planned.route?.asData?.value.route;
    final planTitle = planned.displayTitle(italian: context.italian);
    final planner = ref.read(plannerProvider.notifier);
    final radar = ref.watch(mapLayersProvider.select((s) => s.radar));
    // What the fourth button frames: the planned route, or the points picked so far
    final path = route != null
        ? RouteView.fromPlan(route, title: planTitle).lines.expand((line) => line).toList()
        : [
            if (planned.points.length > 1)
              for (final p in planned.points) p.position,
          ];
    final fit = switch (_layers) {
      final layers? when path.isNotEmpty => () => layers.fit(path),
      _ => null,
    };
    return PopScope(
      // Back first ends picking on the map
      canPop: !radar && !_picking,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          if (radar) {
            ref.read(mapLayersProvider.notifier).setRadar(false);
          } else {
            _setPicking(false);
          }
        }
      },
      child: MapWithPanel(
        focusOverlay: radar ? RadarFocus(title: route == null ? null : planTitle) : null,
        action: planned.canPlan && route != null && ref.watch(freeRecordingSupportedProvider)
            ? StartRecordingButton(
                plannedM: route.lengthM,
                minutes: route.durationMin,
                lines: RouteView.fromPlan(route, title: planTitle).lines,
                route: planRecording(route, trace: planned.trace),
                loop: planned.roundTrip,
              )
            : null,
        profile: planned.route?.value != null,
        credit: const MapSources(),
        // Room for one button in the corner
        controls: 10 + 44 + 8,
        map: AretMap(
          bearing: _bearing,
          // Which way the planned route goes
          flow: switch (planned.route?.value?.route) {
            final route? => RouteView.fromPlan(route, title: planned.title).lines,
            null => null,
          },
          recordingRoute: switch (planned.route?.value) {
            final value? => planRecording(value.route, trace: planned.trace),
            null => null,
          },
          onReady: (layers) {
            if (!mounted) return;
            setState(() => _layers = layers);
            _draw(ref.read(plannerProvider));
          },
          onTap: (_, at) {
            if (!radar && _picking) _add(PlanPoint.picked(at));
          },
        ),
        // The layers on the map's right edge, as on the map section: a row when the panel would
        // cover their column, one menu button when the row has no room either
        overlay: SafeArea(
          child: LayoutBuilder(
            builder: (context, bounds) => Align(
              alignment: Alignment.topRight,
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(11, 10, 11, 8),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    LayerToggles(
                      onFit: fit,
                      layout: switch (LayerToggles(onFit: fit).extent) {
                        final extent when bounds.maxHeight >= 10 + extent + 8 =>
                          TogglesLayout.column,
                        final extent
                            when bounds.maxWidth - 22 >= extent && bounds.maxHeight >= 10 + 44 =>
                          TogglesLayout.row,
                        _ => TogglesLayout.collapsed,
                      },
                    ),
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
        panel: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            // First, so a failure shows even with the sheet folded down
            if (planned.route case AsyncError(:final error)) ...[
              _failure(context, error),
              const SizedBox(height: 6),
            ],
            Text(context.words('Plan', 'Pianifica'), style: Minimal.title),
            const SizedBox(height: 6),
            Text(
              planned.trace != null
                  ? context.words(
                      'Route from your hike. Change the points to plan another way.',
                      'Percorso dalla tua escursione. Cambia i punti per pianificarne un altro.',
                    )
                  : context.words('Choose a start and destination.', 'Scegli partenza e arrivo.'),
              style: Minimal.note(context),
            ),
            const SizedBox(height: 16),
            _editor(context, planner, planned),
          ],
        ),
      ),
    );
  }

  Widget _failure(BuildContext context, Object error) => Semantics(
    liveRegion: true,
    child: Text(
      describeApiError(error, italian: context.italian),
      style: TextStyle(color: Theme.of(context).colorScheme.error),
    ),
  );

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

  Widget _points(BuildContext context, Planner planner, PlannerState state) {
    final points = state.points;
    if (points.isEmpty) return const SizedBox.shrink();
    return ReorderableListView(
      shrinkWrap: true,
      primary: false,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      onReorderItem: planner.move,
      children: [
        for (final (i, point) in points.indexed)
          Container(
            key: ValueKey('$i ${point.name}'),
            margin: const EdgeInsets.only(bottom: 7),
            padding: const EdgeInsets.only(left: 12),
            decoration: BoxDecoration(
              color: Theme.of(context).colorScheme.surface,
              border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    [
                      if (i == 0)
                        context.words('Start', 'Partenza')
                      else if (i != points.length - 1)
                        context.words('Via', 'Tappa')
                      else if (state.roundTrip)
                        context.words('Turning point', 'Giro di boa')
                      else
                        context.words('Destination', 'Arrivo'),
                      point.displayName(italian: context.italian),
                    ].join(' · '),
                    style: Minimal.note(context),
                  ),
                ),
                IconButton(
                  tooltip: context.words('Remove', 'Rimuovi'),
                  onPressed: () => planner.remove(i),
                  icon: const Icon(Icons.close, size: 16),
                ),
                if (points.length > 1)
                  ReorderableDragStartListener(
                    index: i,
                    child: SizedBox.square(
                      dimension: 44,
                      child: Icon(
                        Icons.drag_handle,
                        size: 18,
                        semanticLabel: context.words('Reorder', 'Riordina'),
                      ),
                    ),
                  ),
              ],
            ),
          ),
      ],
    );
  }

  Widget _editor(BuildContext context, Planner planner, PlannerState state) {
    final theme = Theme.of(context);
    final points = state.points;
    final title = state.displayTitle(italian: context.italian);
    Widget field(String hint, {bool end = false}) => PlaceSearchField(
      key: ValueKey(hint),
      planner: true,
      near: () => _layers?.map.cameraPosition?.target,
      hint: hint,
      clearOnSelect: true,
      onSelected: (place) {
        final point = PlanPoint(
          place.name ?? place.id,
          LatLng(place.position[1].toDouble(), place.position[0].toDouble()),
          kind: place.kind,
        );
        if (end && points.isEmpty) {
          setState(() => _destination = point);
        } else {
          _add(point);
        }
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _points(context, planner, state),
        if (points.isEmpty) ...[
          field(context.words('Search for a start', 'Cerca la partenza')),
          const SizedBox(height: 7),
        ],
        if (_destination case final end?)
          Row(
            children: [
              Expanded(child: Text(end.displayName(italian: context.italian))),
              IconButton(
                tooltip: context.words('Remove', 'Rimuovi'),
                onPressed: () => setState(() => _destination = null),
                icon: const Icon(Icons.close),
              ),
            ],
          )
        else if (points.length < 2)
          field(context.words('Search for a destination', 'Cerca l’arrivo'), end: true)
        else if (!state.full)
          field(context.words('Add a place', 'Aggiungi una località')),
        const SizedBox(height: 4),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(context.words('Pick on the map', 'Scegli sulla mappa')),
          subtitle: Text(
            state.full
                ? context.words(
                    '$maxPlanPoints points at most: remove one to add another',
                    'Al massimo $maxPlanPoints punti: togline uno per aggiungerne un altro',
                  )
                : context.words('Tap the map to add points', 'Tocca la mappa per aggiungere punti'),
          ),
          value: _picking,
          onChanged: _setPicking,
        ),
        Disclosure(
          title: context.words('Route options', 'Opzioni percorso'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (points.isNotEmpty)
                TextButton(
                  onPressed: planner.clear,
                  child: Text(context.words('Start again', 'Ricomincia')),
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
              _DifficultyPicker(value: state.maxSac, onChanged: planner.setMaxSac),
              const SizedBox(height: 8),
              Text(
                context.words(
                  'Any path may be used unless you choose to avoid harder ones; the route always shows '
                      'the hardest grade on it.',
                  'Puoi usare tutti i sentieri oppure escludere quelli più difficili. Il percorso '
                      'indica sempre il grado più alto.',
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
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
                  subtitle: state.trace != null
                      ? context.words('Route from your hike', 'Percorso dalla tua escursione')
                      : state.roundTrip
                      ? context.words('Round trip', 'Andata e ritorno')
                      : context.words('One way', 'Sola andata'),
                  onMark: (spot) => _layers?.mark(spot, follow: true),
                  onGpx: () => _gpx(context, ref, title),
                  weather: RainAlongTheWay(
                    // A new route starts a new check (two traces may share their ends)
                    key: ValueKey(
                      Object.hash(
                        Object.hashAll(value.route.points.expand((p) => p)),
                        value.route.lengthM,
                        value.route.durationMin,
                        Object.hashAll(value.route.profile.samples.expand((p) => p)),
                      ),
                    ),
                    route: RouteView.fromPlan(value.route, title: title),
                    recordingRoute: planRecording(value.route, trace: state.trace),
                    onMarks: (marks) => _layers?.showWeather(marks),
                    onRadar: () {
                      if (!ref.read(mapLayersProvider).radar) {
                        ref.read(mapLayersProvider.notifier).setRadar(true);
                      }
                    },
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

class _DifficultyPicker extends StatelessWidget {
  const _DifficultyPicker({required this.value, required this.onChanged});

  final int? value;
  final ValueChanged<int?> onChanged;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final title = context.words('Maximum difficulty', 'Difficoltà massima');
    final any = context.words('Any difficulty', 'Qualsiasi difficoltà');
    return Material(
      color: colors.surface,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: colors.outlineVariant),
        borderRadius: BorderRadius.circular(16),
      ),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: () => showDialog<void>(
          context: context,
          // Keep the dialog inside the planner branch, above the phone footer.
          useRootNavigator: false,
          builder: (panel) => Dialog(
            insetPadding: const EdgeInsets.all(16),
            backgroundColor: colors.surface,
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(22)),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: SingleChildScrollView(
                padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      children: [
                        const SizedBox(width: 8),
                        Expanded(
                          child: Semantics(
                            header: true,
                            child: Text(title, style: Minimal.heading),
                          ),
                        ),
                        IconButton(
                          tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
                          onPressed: () => Navigator.pop(panel),
                          icon: const Icon(Icons.close, size: 19),
                        ),
                      ],
                    ),
                    for (final (limit, _) in sacLimits) ...[
                      if (limit != null) Minimal.rule,
                      _option(panel, limit, any),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          child: Row(
            children: [
              Icon(Icons.landscape_outlined, size: 21, color: colors.primary),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(title, style: Minimal.note(context)),
                    Text(
                      value == null ? any : context.words('Up to T$value', 'Fino a T$value'),
                      style: Minimal.label.copyWith(fontSize: 15),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.expand_more, size: 20),
            ],
          ),
        ),
      ),
    );
  }

  Widget _option(BuildContext panel, int? limit, String any) {
    final colors = Theme.of(panel).colorScheme;
    return Semantics(
      button: true,
      selected: limit == value,
      child: Material(
        borderRadius: BorderRadius.circular(12),
        color: limit == value ? colors.primaryContainer : Colors.transparent,
        child: InkWell(
          borderRadius: BorderRadius.circular(12),
          onTap: () {
            Navigator.pop(panel);
            if (limit != value) onChanged(limit);
          },
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 52),
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
              child: Row(
                children: [
                  if (limit != null) ...[
                    Text('T$limit', style: Minimal.label.copyWith(color: colors.primary)),
                    const SizedBox(width: 14),
                  ],
                  Expanded(
                    child: Text(
                      limit == null
                          ? any
                          : gradeDescription('T$limit', italian: panel.italian).split(', ').last,
                      style: Minimal.label.copyWith(fontSize: 14, fontWeight: FontWeight.w500),
                    ),
                  ),
                  if (limit == value) Icon(Icons.check, size: 20, color: colors.primary),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

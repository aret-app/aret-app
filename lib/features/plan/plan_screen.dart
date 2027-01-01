/// Plan your own route: a start, points to pass and a destination, from the place
/// search or picked on the map, over every path, track and road.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/glass.dart';
import '../../app/language.dart';
import '../../app/map_with_panel.dart';
import '../../app/minimal.dart';
import '../map/aret_map.dart';
import '../map/compass_button.dart';
import '../map/layer_toggles.dart';
import '../map/map_layers.dart';
import '../map/map_sources.dart';
import '../map/place_search_field.dart';
import '../map/route_layers.dart';
import '../recording/free_recording.dart';
import '../recording/position.dart';
import '../recording/recording_widgets.dart';
import '../route/credit.dart';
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
  bool _initialCamera = true;

  void _centerOnce() {
    final layers = _layers;
    if (!_initialCamera || layers == null) return;
    final plan = ref.read(plannerProvider);
    if (_destination != null ||
        plan.points.isNotEmpty ||
        plan.route != null ||
        plan.trace != null ||
        ref.read(mapLayersProvider).radar ||
        ref.read(recordingProvider).recording ||
        ref.read(pausedHikeProvider) != null) {
      _initialCamera = false;
      return;
    }
    final camera = initialGpsCamera(ref);
    if (camera == null) return;
    _initialCamera = false;
    layers.map.animateCamera(camera);
  }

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

  void _add(PlanPoint point) {
    final state = ref.read(plannerProvider);
    if (state.full) return;
    final pending = _destination;
    if (pending != null) setState(() => _destination = null);
    ref.read(plannerProvider.notifier).stage([...state.points, point, ?pending]);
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
    ref.listen(userPositionProvider, (_, _) => _centerOnce());
    ref.listen(plannerProvider, (_, next) {
      if (next.points.isNotEmpty || next.route != null || next.trace != null) {
        _initialCamera = false;
      }
      _draw(next);
      // If the start came from another section, discard the unconfirmed field.
      if (next.points.isNotEmpty) _destination = null;
    });
    final planned = ref.watch(plannerProvider);
    final route = planned.route?.asData?.value.route;
    final live =
        ref.watch(recordingProvider.select((s) => s.recording)) ||
        ref.watch(pausedHikeProvider) != null;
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
    final valid =
        planned.canPlan &&
        planned.route is! AsyncLoading &&
        (planned.trace != null ||
            [
              for (var i = 1; i < planned.points.length; i++)
                planned.points[i].position != planned.points[i - 1].position,
            ].every((different) => different));
    final calculate = FilledButton(
      style: Minimal.action(context, solid: true),
      onPressed: valid
          ? () {
              _setPicking(false);
              planner.calculate();
            }
          : null,
      child: Text(context.words('Calculate route', 'Calcola percorso')),
    );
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
        focusOverlay: radar
            ? RadarFocus(
                credits: LiveMapCredits(layers: () => _layers),
                title: route == null ? null : planTitle,
              )
            : null,
        action: live
            ? const RecordButton()
            : route == null
            ? calculate
            : planned.canPlan && ref.watch(freeRecordingSupportedProvider)
            ? StartRecordingButton(
                plannedM: route.lengthM,
                minutes: route.durationMin,
                lines: RouteView.fromPlan(route, title: planTitle).lines,
                route: planRecording(route, trace: planned.trace),
                loop: planned.roundTrip,
              )
            : null,
        profile: planned.route?.value != null,
        bottom: !_picking || planned.full
            ? null
            : Align(
                alignment: Alignment.bottomCenter,
                child: IgnorePointer(
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 66, 8),
                    child: SingleChildScrollView(
                      child: Glass(
                        child: Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                          child: Text(
                            planned.points.isEmpty
                                ? context.words(
                                    'Tap the map to choose the start',
                                    'Tocca la mappa per scegliere la partenza',
                                  )
                                : planned.points.length == 1
                                ? planned.roundTrip
                                      ? context.words(
                                          'Tap the turning point',
                                          'Tocca il giro di boa',
                                        )
                                      : context.words(
                                          'Tap the map to choose the destination',
                                          'Tocca la mappa per scegliere l’arrivo',
                                        )
                                : context.words(
                                    'Tap to add a point',
                                    'Tocca per aggiungere un punto',
                                  ),
                            style: Minimal.label,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
        credit: LiveMapCredits(layers: () => _layers),
        creditGap: MediaQuery.sizeOf(context).width < wideLayout ? 13 : 0,
        // Room for one button in the corner
        controls: 10 + 44 + 8,
        map: AretMap(
          bearing: _bearing,
          onGesture: () => _initialCamera = false,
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
            _centerOnce();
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
            Text(context.words('Plan', 'Pianifica'), style: Minimal.panelTitle),
            Minimal.subtitleGap,
            Text(
              planned.trace != null
                  ? context.words(
                      'Route from your hike. Change the points to plan another way.',
                      'Percorso dalla tua escursione. Cambia i punti per pianificarne un altro.',
                    )
                  : context.words('Choose a start and destination.', 'Scegli partenza e arrivo.'),
              style: Minimal.subtitle(context),
            ),
            const SizedBox(height: 8),
            _editor(context, planner, planned),
            if (live && route == null) calculate,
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

  Widget _points(BuildContext context, Planner planner, PlannerState state) {
    final points = state.points;
    if (points.isEmpty) return const SizedBox.shrink();
    return ReorderableListView(
      shrinkWrap: true,
      primary: false,
      physics: const NeverScrollableScrollPhysics(),
      buildDefaultDragHandles: false,
      onReorderItem: (from, to) {
        final ordered = [...points];
        ordered.insert(to, ordered.removeAt(from));
        planner.stage(ordered);
      },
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
                Icon(
                  i == 0 ? Icons.radio_button_unchecked : Icons.place,
                  size: 18,
                  color: i == 0 ? null : Theme.of(context).colorScheme.primary,
                ),
                const SizedBox(width: 8),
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
                  onPressed: () => planner.stage([...points]..removeAt(i)),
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
    final points = state.points;
    final title = state.displayTitle(italian: context.italian);
    final start = context.words('Start', 'Partenza');
    final endLabel = state.roundTrip
        ? context.words('Turning point', 'Giro di boa')
        : context.words('Destination', 'Arrivo');
    final via = context.words('Add waypoint', 'Aggiungi tappa');
    final colors = Theme.of(context).colorScheme;
    Widget pointRow(Widget child, {bool first = false, bool waypoint = false}) => Row(
      children: [
        Icon(
          first
              ? Icons.radio_button_unchecked
              : waypoint
              ? Icons.add
              : Icons.place,
          size: 20,
          color: first ? colors.onSurface : colors.primary,
        ),
        const SizedBox(width: 10),
        Expanded(child: child),
      ],
    );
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
          _initialCamera = false;
          setState(() => _destination = point);
        } else if (points.length >= 2) {
          // A searched waypoint belongs before the destination already chosen.
          planner.stage([...points]..insert(points.length - 1, point));
        } else {
          _add(point);
        }
      },
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SegmentedButton<bool>(
          style: SegmentedButton.styleFrom(
            minimumSize: const Size(44, 44),
            textStyle: Minimal.label,
          ),
          showSelectedIcon: false,
          segments: [
            ButtonSegment(value: false, label: Text(context.words('Search', 'Cerca'))),
            ButtonSegment(value: true, label: Text(context.words('On map', 'Sulla mappa'))),
          ],
          selected: {_picking},
          onSelectionChanged: (v) => _setPicking(v.single),
        ),
        const SizedBox(height: 8),
        _points(context, planner, state),
        if (_picking) ...[
          for (final label in [
            if (points.isEmpty) start,
            if (points.length < 2 && _destination == null) endLabel,
          ])
            pointRow(
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: Text(
                  '$label · ${context.words("Not selected", "Da selezionare")}',
                  style: Minimal.note(context),
                ),
              ),
              first: label == start,
            ),
          if (points.isNotEmpty)
            OutlinedButton.icon(
              onPressed: () => planner.stage([...points]..removeLast()),
              icon: const Icon(Icons.undo),
              label: Text(context.words('Undo last point', 'Annulla ultimo punto')),
            ),
        ] else if (points.isEmpty) ...[
          pointRow(field(context.words('Search for a start', 'Cerca la partenza')), first: true),
          const SizedBox(height: 7),
        ],
        if (_destination case final end?)
          Row(
            children: [
              Expanded(child: Text('$endLabel · ${end.displayName(italian: context.italian)}')),
              IconButton(
                tooltip: context.words('Remove', 'Rimuovi'),
                onPressed: () => setState(() => _destination = null),
                icon: const Icon(Icons.close),
              ),
            ],
          )
        else if (!_picking && points.length < 2)
          pointRow(
            field(
              state.roundTrip
                  ? endLabel
                  : context.words('Search for a destination', 'Cerca l’arrivo'),
              end: true,
            ),
          )
        else if (!_picking && !state.full)
          pointRow(field(via), waypoint: true),
        if (state.full)
          Text(context.words('Maximum $maxPlanPoints points', 'Massimo $maxPlanPoints punti')),
        const SizedBox(height: 4),
        Disclosure(
          icon: Icons.tune,
          title: context.words('Route options', 'Opzioni percorso'),
          subtitle: [
            state.roundTrip
                ? context.words('Round trip', 'Andata e ritorno')
                : context.words('One way', 'Solo andata'),
            state.maxSac == null
                ? context.words('Any difficulty', 'Qualsiasi difficoltà')
                : 'T${state.maxSac}',
          ].join(' · '),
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
                onChanged: (v) => planner.stage(points, roundTrip: v),
              ),
              _DifficultyPicker(
                value: state.maxSac,
                onChanged: (v) => planner.stage(points, maxSac: () => v),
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

class _DifficultyPicker extends StatefulWidget {
  const _DifficultyPicker({required this.value, required this.onChanged});

  final int? value;
  final ValueChanged<int?> onChanged;

  @override
  State<_DifficultyPicker> createState() => _DifficultyPickerState();
}

class _DifficultyPickerState extends State<_DifficultyPicker> {
  bool _open = false;
  static const _headerHeight = 72.0;
  double _rowHeight = 50;

  void _toggle() {
    if (!_open) {
      // Share the visible sheet between the choices. Larger text can still wrap and scroll.
      final height = Scrollable.of(context).position.viewportDimension;
      _rowHeight = ((height - _headerHeight) / sacLimits.length).clamp(46.0, 60.0);
    }
    setState(() => _open = !_open);
    // Reveal the choices in the planner's own scroll view, including when the row
    // starts near the footer. On selection keep the collapsed row in view.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      Scrollable.ensureVisible(
        context,
        alignment: _open ? 0 : .5,
        duration: MediaQuery.disableAnimationsOf(context)
            ? Duration.zero
            : const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final value = widget.value;
    final any = context.words('Any difficulty', 'Qualsiasi difficoltà');
    final title = context.words('Maximum difficulty', 'Difficoltà massima');
    return Column(
      key: const ValueKey('difficulty-picker'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!_open) Minimal.rule,
        Semantics(
          button: true,
          expanded: _open,
          child: InkWell(
            onTap: _toggle,
            child: ConstrainedBox(
              constraints: BoxConstraints(minHeight: _open ? _headerHeight : 60),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(title, style: Minimal.heading),
                        if (_open)
                          Text(
                            context.words(
                              'Easier grades are included.',
                              'Sono inclusi anche i livelli più facili.',
                            ),
                            style: Minimal.note(context, 13),
                          )
                        else
                          Text(
                            value == null ? any : context.words('Up to T$value', 'Fino a T$value'),
                            style: Minimal.note(context, 14).copyWith(color: colors.primary),
                          ),
                      ],
                    ),
                  ),
                  AnimatedRotation(
                    turns: _open ? .5 : 0,
                    duration: const Duration(milliseconds: 180),
                    child: Icon(Icons.expand_more, color: colors.primary),
                  ),
                ],
              ),
            ),
          ),
        ),
        if (_open)
          for (final (limit, _) in sacLimits) _option(context, limit, any),
      ],
    );
  }

  Widget _option(BuildContext context, int? limit, String any) {
    final selected = limit == widget.value;
    final colors = Theme.of(context).colorScheme;
    // The SAC code already has its own column.
    final name = limit == null
        ? any
        : gradeDescription('T$limit', italian: context.italian).replaceFirst('SAC T$limit, ', '');
    final label = name[0].toUpperCase() + name.substring(1);
    return Semantics(
      button: true,
      selected: selected,
      child: InkWell(
        onTap: () {
          _toggle();
          if (!selected) widget.onChanged(limit);
        },
        child: Container(
          constraints: BoxConstraints(minHeight: _rowHeight),
          padding: const EdgeInsets.symmetric(vertical: 8),
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: colors.outlineVariant, width: .5)),
          ),
          child: Row(
            children: [
              if (limit != null) ...[
                Text(
                  'T$limit',
                  style: Minimal.label.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: selected ? colors.primary : colors.onSurfaceVariant,
                  ),
                ),
                const SizedBox(width: 14),
              ],
              Expanded(
                child: Text(
                  label,
                  style: Minimal.label.copyWith(
                    fontSize: 15,
                    fontWeight: selected ? FontWeight.w600 : FontWeight.w400,
                    color: selected ? colors.primary : colors.onSurface,
                  ),
                ),
              ),
              if (selected) Icon(Icons.check, size: 20, color: colors.primary),
            ],
          ),
        ),
      ),
    );
  }
}

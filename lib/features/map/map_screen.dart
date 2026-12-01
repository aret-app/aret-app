/// The map: find a place, see the tours to it from car parks and villages, open one.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/map_with_panel.dart';
import '../../app/providers.dart';
import '../../app/save_file.dart';
import '../plan/planner.dart';
import '../route/credit.dart';
import '../route/format.dart';
import '../route/route_card.dart';
import '../route/route_view.dart';
import '../weather/radar.dart';
import '../weather/radar_bar.dart';
import '../weather/rain_along_the_way.dart';
import 'aret_map.dart';
import 'explore.dart';
import 'layers_button.dart';
import 'map_layers.dart';
import 'place_icons.dart';
import 'place_search_field.dart';
import 'route_flow.dart';
import 'route_layers.dart';

/// The map section.
class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  RouteLayers? _layers;

  LatLng _at(List<num> position) => LatLng(position[1].toDouble(), position[0].toDouble());

  /// Draws what the state shows: tours in their colours, or one tour with its places.
  Future<void> _draw(ExploreState state) async {
    // Opening or closing the panel resizes the map in the same frame: move the camera only once
    // the map has its new size, or the move lands somewhere else
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    final layers = _layers;
    if (layers == null) return;
    final place = state.place;
    // The place itself is a plain dot; numbers are for places along a route
    await layers.mark(state.tour == null && place != null ? _at(place.position) : null);
    final tour = state.tour?.value?.tour;
    final tours = state.tours?.value?.tours;
    if (tour != null) {
      final route = RouteView.fromTour(tour);
      await layers.showLines([(lines: route.lines, color: routeColor)]);
      await layers.showPlaces([for (final p in route.placesPassed) _at(p.position)]);
      await layers.fit(route.lines.expand((line) => line));
    } else if (tours != null) {
      await layers.showLines([
        for (final (i, t) in tours.indexed)
          (
            lines: [
              for (final line in t.geometry.coordinates) [for (final c in line) _at(c)],
            ],
            color: tourColors[i % tourColors.length],
          ),
      ]);
      await layers.showPlaces([]);
      await layers.fit([
        for (final t in tours)
          for (final line in t.geometry.coordinates)
            for (final c in line) _at(c),
      ]);
    } else {
      await layers.showLines([]);
      await layers.showPlaces([]);
      if (place != null) {
        await layers.map.animateCamera(CameraUpdate.newLatLngZoom(_at(place.position), 13));
      }
    }
  }

  /// Shows or hides the relief and the pre-built routes.
  Future<void> _applyLayers(MapLayers switches) async {
    final layers = _layers;
    if (layers == null) return;
    await layers.setVisible(RouteLayers.reliefLayers, switches.relief);
    await layers.setVisible(RouteLayers.routeLayers, switches.routes);
  }

  /// Loads new radar frames into the map, or shows another frame.
  Future<void> _applyRadar(RadarState? before, RadarState now) async {
    final layers = _layers;
    if (layers == null) return;
    final answer = now.answer?.value;
    if (answer == null) {
      if (before?.answer?.value != null) await layers.clearRadar();
      return;
    }
    if (before?.answer?.value != answer) {
      final base = ref.read(apiBaseUrlProvider);
      await layers.setRadarFrames(
        [for (final frame in answer.frames) '$base/api/weather/${frame.tiles}'],
        minZoom: answer.minZoom,
        maxZoom: answer.maxZoom,
        bounds: [for (final b in answer.bounds) b.toDouble()],
        attribution: '${answer.data.attribution} (${answer.data.license})',
      );
    }
    await layers.showRadarFrame(now.index);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(exploreProvider, (_, next) => _draw(next));
    ref.listen(mapLayersProvider, (_, next) => _applyLayers(next));
    ref.listen(radarProvider, _applyRadar);
    final state = ref.watch(exploreProvider);
    final radarOn = ref.watch(radarProvider.select((radar) => radar.on));
    return MapWithPanel(
      map: AretMap(
        // Which way the open tour goes
        flow: switch (state.tour?.value?.tour) {
          // An out-and-back's dots go there and back (A/R)
          final tour? => flowLines(
            RouteView.fromTour(tour).lines,
            outAndBack: tour.shape == TourShape.outAndBack,
          ),
          null => null,
        },
        onReady: (layers) async {
          _layers = layers;
          await _draw(ref.read(exploreProvider));
          await _applyLayers(ref.read(mapLayersProvider));
          await _applyRadar(null, ref.read(radarProvider));
        },
      ),
      overlay: SafeArea(
        child: Align(
          alignment: Alignment.topCenter,
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: PlaceSearchField(
                          onSelected: ref.read(exploreProvider.notifier).select,
                        ),
                      ),
                      const SizedBox(width: 8),
                      const LayersButton(),
                    ],
                  ),
                  if (radarOn) const RadarBar(),
                ],
              ),
            ),
          ),
        ),
      ),
      panel: state.place == null ? null : _panel(state),
    );
  }

  Widget _panel(ExploreState state) {
    final tour = state.tour;
    if (tour != null) return _TourPanel(tour: tour, onMark: (spot) => _layers?.mark(spot));
    final tours = state.tours;
    if (tours != null) return _ToursPanel(place: state.place!, tours: tours);
    return _PlacePanel(place: state.place!);
  }
}

/// A found place: what it is, and what to do with it.
class _PlacePanel extends ConsumerWidget {
  const _PlacePanel({required this.place});

  final PlaceHit place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final explore = ref.read(exploreProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(placeIcon(place.kind)),
            const SizedBox(width: 8),
            Expanded(child: Text(place.name ?? place.id, style: theme.textTheme.titleLarge)),
            IconButton(tooltip: 'Close', icon: const Icon(Icons.close), onPressed: explore.clear),
          ],
        ),
        Text([place.kind, if (place.ele != null) metresText(place.ele!)].join(' · ')),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: explore.loadTours,
              icon: const Icon(Icons.hiking),
              label: const Text('Tours to here'),
            ),
            OutlinedButton.icon(
              onPressed: () {
                ref
                    .read(plannerProvider.notifier)
                    .add(
                      PlanPoint(
                        place.name ?? place.id,
                        LatLng(place.position[1].toDouble(), place.position[0].toDouble()),
                      ),
                    );
                context.go('/plan');
              },
              icon: const Icon(Icons.add_location_alt),
              label: const Text('Add to plan'),
            ),
          ],
        ),
      ],
    );
  }
}

/// The tours to a place, each in its colour on the map.
class _ToursPanel extends ConsumerWidget {
  const _ToursPanel({required this.place, required this.tours});

  final PlaceHit place;
  final AsyncValue<ToursAnswer> tours;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final explore = ref.read(exploreProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            IconButton(
              tooltip: 'Back',
              icon: const Icon(Icons.arrow_back),
              onPressed: () => explore.select(place),
            ),
            Expanded(
              child: Text('Tours to ${place.name ?? place.id}', style: theme.textTheme.titleLarge),
            ),
          ],
        ),
        switch (tours) {
          AsyncData(:final value) when value.tours.isEmpty => const Padding(
            padding: EdgeInsets.all(8),
            child: Text('No tours from a car park or village reach this place.'),
          ),
          AsyncData(:final value) => Column(
            children: [
              for (final (i, tour) in value.tours.indexed)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: CircleAvatar(
                    radius: 14,
                    backgroundColor: _color(tourColors[i % tourColors.length]),
                    child: Text('${i + 1}', style: const TextStyle(color: Colors.white)),
                  ),
                  title: Text(tour.title),
                  subtitle: Text(
                    [
                      '⏱ ${hoursMinutes(tour.durationMin)}',
                      km(tour.lengthM),
                      '↗ ${metresText(tour.ascentM)}',
                      tour.difficulty,
                      if (tour.shape == TourShape.loop) 'loop' else 'out & back',
                    ].join(' · '),
                  ),
                  onTap: () => explore.openTour(tour),
                ),
              Text(
                '${value.data.attribution} (${value.data.license}) · times DIN 33466, no breaks',
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          AsyncError(:final error) => Text(describeApiError(error)),
          _ => const LinearProgressIndicator(),
        },
      ],
    );
  }

  static Color _color(String hex) => Color(int.parse('FF${hex.substring(1)}', radix: 16));
}

/// One tour's detail card.
class _TourPanel extends ConsumerWidget {
  const _TourPanel({required this.tour, required this.onMark});

  final AsyncValue<TourDetailAnswer> tour;
  final ValueChanged<LatLng?> onMark;

  Future<void> _gpx(BuildContext context, WidgetRef ref, TourDetailAnswer answer) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      final bytes = await ref
          .read(aretApiProvider)
          .tours
          .tourGpx(to: answer.place.id, from: answer.tour.start.id);
      await saveFile(bytes, name: gpxFileName(answer.tour.title), mimeType: 'application/gpx+xml');
    } on Exception catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(describeApiError(error))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextButton.icon(
          onPressed: ref.read(exploreProvider.notifier).closeTour,
          icon: const Icon(Icons.arrow_back),
          label: const Text('All tours'),
        ),
        switch (tour) {
          AsyncData(:final value) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              RouteCard(
                route: RouteView.fromTour(value.tour),
                credit: routeCredit(value.data),
                onMark: onMark,
                onGpx: () => _gpx(context, ref, value),
              ),
              const Divider(height: 32),
              RainAlongTheWay(key: ValueKey(value.tour.id), route: RouteView.fromTour(value.tour)),
            ],
          ),
          AsyncError(:final error) => Text(describeApiError(error)),
          _ => const LinearProgressIndicator(),
        },
      ],
    );
  }
}

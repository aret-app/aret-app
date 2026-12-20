/// The map: find a place, see the tours to it from car parks and villages, open one; tap a
/// pre-built route for its details.
library;

import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/language.dart';
import '../../app/map_with_panel.dart';
import '../../app/minimal.dart';
import '../../app/providers.dart';
import '../../app/save_file.dart';
import '../plan/planner.dart';
import '../recording/free_recording.dart';
import '../recording/recording_widgets.dart';
import '../route/backend_labels.dart';
import '../route/credit.dart';
import '../route/format.dart';
import '../route/route_card.dart';
import '../route/route_view.dart';
import '../weather/radar_bar.dart';
import '../weather/rain_along_the_way.dart';
import 'aret_map.dart';
import 'compass_button.dart';
import 'explore.dart';
import 'layers_button.dart';
import 'map_layers.dart';
import 'peak_tap.dart';
import 'place_icons.dart';
import 'place_search_field.dart';
import 'prebuilt_route.dart';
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
  final _mapKey = GlobalKey();
  bool _editing = false;
  bool _full = false;

  void _expand(bool full) {
    setState(() => _full = full);
    _draw(ref.read(exploreProvider));
  }

  final _bearing = ValueNotifier<double>(0);

  @override
  void dispose() {
    _bearing.dispose();
    super.dispose();
  }

  LatLng _at(List<num> position) => LatLng(position[1].toDouble(), position[0].toDouble());

  /// Draws what the state shows: tours in their colours, or one tour with its places.
  Future<void> _draw(ExploreState state) async {
    // Opening or closing the panel resizes the map in the same frame: move the camera only once
    // the map has its new size, or the move lands somewhere else
    await WidgetsBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(milliseconds: 100));
    if (!mounted || !identical(state, ref.read(exploreProvider))) return;
    final layers = _layers;
    if (layers == null) return;
    await layers.highlightPrebuiltRoute(state.route?.osmId);
    // A route chosen from a list may be off screen
    if (state.route?.start case (:final lon, :final lat)) {
      await layers.map.animateCamera(CameraUpdate.newLatLngZoom(LatLng(lat, lon), 13));
    }
    final place = state.place;
    // The place itself is a plain dot; numbers are for places along a route
    await layers.mark(state.tour == null && place != null ? _at(place.position) : null);
    final tour = state.tour?.value?.tour;
    final tours = state.tours?.value?.tours;
    // The rain panel draws its marks for an open tour; nothing else has them
    if (tour == null) await layers.showWeather(const []);
    if (tour != null) {
      final route = RouteView.fromTour(tour);
      await layers.showLines([(lines: route.lines, color: routeColor)]);
      await layers.showPlaces([for (final p in route.placesPassed) _at(p.position)]);
      await layers.fit(route.lines.expand((line) => line), preview: !_full);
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

  /// A tap on a peak shows it as a search would (then its tours); on a pre-built route, its details;
  /// beside them, closes the details. While tours are shown, their lines take the taps (as
  /// [RouteLayers.onRouteTapped]).
  Future<void> _tapped(Point<double> point) async {
    final layers = _layers;
    if (_editing) {
      FocusScope.of(context).unfocus();
      return;
    }
    if (layers == null || ref.read(exploreProvider).tours != null) return;
    final explore = ref.read(exploreProvider.notifier);
    if (await layers.peakAt(point) case final peak?) {
      await _openPeak(peak);
      return;
    }
    final route = await layers.prebuiltRouteAt(point);
    if (route != null) {
      explore.openRoute(route);
    } else if (ref.read(exploreProvider).route != null) {
      explore.clear();
    }
  }

  /// Finds the tapped [peak] in the place catalogue (by name, at the same spot) and selects it.
  Future<void> _openPeak(TappedPeak peak) async {
    try {
      final answer = await ref.read(aretApiProvider).places.searchPlaces(q: peak.name, limit: 10);
      if (!mounted || _editing) return;
      final hit = matchingPeak(answer.places, peak);
      if (hit != null) {
        ref.read(exploreProvider.notifier).select(hit);
        return;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            context.words(
              '${peak.name} is not in the route catalogue.',
              '${peak.name} non è nel catalogo dei percorsi.',
            ),
          ),
        ),
      );
    } on Exception catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context)
          .showSnackBar(SnackBar(content: Text(describeApiError(error, italian: context.italian))));
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(exploreProvider, (_, next) => _draw(next));
    final state = ref.watch(exploreProvider);
    listenToRecordingErrors(context, ref);
    final explore = ref.read(exploreProvider.notifier);
    final detail = state.tour;

    final map = AretMap(
      key: _mapKey,
      preview: detail != null && !_full,
      bearing: _bearing,
      // Which way the open tour goes
      flow: switch (state.tour?.value?.tour) {
        // An out-and-back's dots go there and back (A/R)
        final tour? => flowLines(
          RouteView.fromTour(tour).lines,
          outAndBack: tour.shape == TourShape.outAndBack,
        ),
        null => null,
      },
      recordingRoute: switch (state) {
        ExploreState(:final route?) => (kind: 'route', ref: '${route.osmId}'),
        ExploreState(tour: AsyncData(:final value)) => (kind: 'tour', ref: value.tour.id),
        _ => null,
      },
      onReady: (layers) async {
        _layers = layers;
        // Tapping a tour's line in the list opens it, as tapping its row does
        layers.onRouteTapped = (index) {
          final state = ref.read(exploreProvider);
          final tours = state.tours?.value?.tours;
          if (state.tour == null && tours != null && index < tours.length) {
            ref.read(exploreProvider.notifier).openTour(tours[index]);
          }
        };
        await _draw(ref.read(exploreProvider));
      },
      onTap: (point, _) => _tapped(point),
    );
    if (detail != null && !_full) {
      return PopScope(
        canPop: false,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) explore.closeTour();
        },
        child: _TourPanel(
          tour: detail,
          preview: MapPreview(
            map: map,
            label: context.words('Open map', 'Apri mappa'),
            onOpen: () => _expand(true),
          ),
          onRadar: () {
            _expand(true);
            if (!ref.read(mapLayersProvider).radar) {
              ref.read(mapLayersProvider.notifier).setRadar(true);
            }
          },
          onMark: (spot) => _layers?.mark(spot),
          onWeather: (marks) => _layers?.showWeather(marks),
        ),
      );
    }
    return PopScope(
      canPop: state.place == null && state.route == null && !_editing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_editing) {
          FocusScope.of(context).unfocus();
        } else if (detail != null) {
          _expand(false);
        } else if (state.tours != null) {
          explore.select(state.place!);
        } else {
          explore.clear();
        }
      },
      child: MapWithPanel(
        map: map,
        compact: state.place != null && state.tours == null,
        // Keep free recording on the bare map only, as in #49.
        bottom: _editing
            ? null
            : RadarBottomBar(
                centre: state.place == null && state.route == null && detail == null
                    ? const RecordButton()
                    : null,
              ),
        overlay: SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 582),
              child: SingleChildScrollView(
                hitTestBehavior: HitTestBehavior.deferToChild,
                padding: const EdgeInsets.fromLTRB(11, 10, 11, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (detail != null)
                      Align(
                        alignment: Alignment.centerLeft,
                        child: FilledButton.icon(
                          style: Minimal.action(context),
                          onPressed: () => _expand(false),
                          icon: const Icon(Icons.arrow_back, size: 16),
                          label: Text(context.words('Route', 'Percorso')),
                        ),
                      )
                    else
                      PlaceSearchField(
                        onEditing: (active) {
                          if (!mounted) return;
                          setState(() => _editing = active);
                          if (active) explore.clear();
                        },
                        floating: true,
                        hint: context.words('Search for a destination', 'Cerca una meta'),
                        onSelected: ref.read(exploreProvider.notifier).select,
                      ),
                    if (!_editing) ...[
                      const SizedBox(height: 12),
                      const LayersButton(),
                      CompassButton(
                        bearing: _bearing,
                        onNorthUp: () => _layers?.map.animateCamera(CameraUpdate.bearingTo(0)),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
        panel: _editing || detail != null
            ? null
            : switch (state) {
                ExploreState(:final route?) => _PrebuiltRoutePanel(route: route),
                ExploreState(place: null) => null,
                ExploreState(:final tours?) => _ToursPanel(place: state.place!, tours: tours),
                _ => _PlacePanel(place: state.place!),
              },
      ),
    );
  }
}

/// The routes nearest to [place], for when no tour reaches it: how far each passes, and its figures.
class _NearbyRoutes extends ConsumerWidget {
  const _NearbyRoutes({required this.place});

  final PlaceHit place;

  /// Enough to choose from without a long list.
  static const _shown = 5;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return switch (ref.watch(nearbyRoutesProvider(place.id))) {
      AsyncData(:final value) when value.routes.isEmpty => Padding(
        padding: const EdgeInsets.all(8),
        child: Text(
          context.words('No marked routes within 10 km.', 'Nessun percorso segnato entro 10 km.'),
        ),
      ),
      AsyncData(:final value) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            context.words('Nearest routes', 'Percorsi più vicini'),
            style: theme.textTheme.titleMedium,
          ),
          for (final nearby in value.routes.take(_shown))
            ListTile(
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.route),
              title: Text(PrebuiltRoute.fromNearby(nearby).displayTitle(italian: context.italian)),
              subtitle: Text(
                [
                  context.words(
                    '${metresText(nearby.distanceM)} away',
                    'a ${metresText(nearby.distanceM)}',
                  ),
                  km(nearby.lengthM, italian: context.italian),
                  if (nearby.ascentM case final ascent?) '↗ ${metresText(ascent)}',
                  if (nearby.difficulty != 'unknown')
                    routeGradeLabel(nearby.difficulty, italian: context.italian),
                ].join(' · '),
              ),
              onTap: () =>
                  ref.read(exploreProvider.notifier).openRoute(PrebuiltRoute.fromNearby(nearby)),
            ),
        ],
      ),
      AsyncError(:final error) => Text(describeApiError(error, italian: context.italian)),
      _ => const Padding(padding: EdgeInsets.all(8), child: LinearProgressIndicator()),
    };
  }
}

/// A found place: what it is, and what to do with it.
class _PlacePanel extends ConsumerWidget {
  const _PlacePanel({required this.place});

  final PlaceHit place;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final explore = ref.read(exploreProvider.notifier);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(placeIcon(place.kind)),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                placeDisplayName(place.name ?? place.id, place.kind, italian: context.italian),
                style: Minimal.heading.copyWith(fontSize: 20),
              ),
            ),
            IconButton(
              tooltip: context.words('Close', 'Chiudi'),
              icon: const Icon(Icons.close),
              onPressed: explore.clear,
            ),
          ],
        ),
        Text(
          [
            placeKindLabel(place.kind, italian: context.italian),
            if (place.ele != null) metresText(place.ele!),
          ].join(' · '),
        ),
        const SizedBox(height: 12),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            FilledButton(
              style: Minimal.action(context),
              onPressed: explore.loadTours,
              child: Text(context.words('Tours to here', 'Escursioni fino a qui')),
            ),
            TextButton(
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
              child: Text(context.words('Add to plan', 'Aggiungi al piano')),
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
              tooltip: context.words('Back', 'Indietro'),
              icon: const Icon(Icons.arrow_back),
              onPressed: () => explore.select(place),
            ),
            Expanded(
              child: Text(
                context.words(
                  'Tours to ${place.name ?? place.id}',
                  'Escursioni verso ${place.name ?? place.id}',
                ),
                style: Minimal.heading,
              ),
            ),
            IconButton(
              tooltip: context.words('Close', 'Chiudi'),
              onPressed: explore.clear,
              icon: const Icon(Icons.close, size: 18),
            ),
          ],
        ),
        switch (tours) {
          AsyncData(:final value) when value.tours.isEmpty => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.all(8),
                child: Text(
                  context.words(
                    'No tours from a car park or village reach this place.',
                    'Nessuna escursione da parcheggi o paesi raggiunge questa località.',
                  ),
                ),
              ),
              _NearbyRoutes(place: place),
            ],
          ),
          AsyncData(:final value) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                context.words(
                  'Tap a tour on the map or in the list.',
                  'Seleziona un’escursione sulla mappa o nell’elenco.',
                ),
                style: theme.textTheme.bodySmall,
              ),
              for (final (i, tour) in value.tours.indexed)
                InkWell(
                  onTap: () => explore.openTour(tour),
                  child: Padding(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        Row(
                          children: [
                            CircleAvatar(
                              radius: 11,
                              backgroundColor: _color(tourColors[i % tourColors.length]),
                              child: Text(
                                '${i + 1}',
                                style: const TextStyle(color: Colors.white, fontSize: 11),
                              ),
                            ),
                            const SizedBox(width: 8),
                            Expanded(
                              child: Text(
                                placeDisplayName(
                                  tour.start.name,
                                  tour.start.kind.toJson(),
                                  italian: context.italian,
                                  compact: true,
                                ),
                                style: Minimal.heading,
                              ),
                            ),
                            Icon(Icons.chevron_right, size: 18, color: theme.colorScheme.primary),
                          ],
                        ),
                        const SizedBox(height: 6),
                        MetricStrip(
                          compact: true,
                          items: [
                            (hoursMinutes(tour.durationMin), context.words('Time', 'Tempo')),
                            (
                              km(tour.lengthM, italian: context.italian),
                              context.words('Distance', 'Distanza'),
                            ),
                            ('+${metresText(tour.ascentM)}', context.words('Ascent', 'Dislivello')),
                          ],
                        ),
                        const SizedBox(height: 4),
                        Text(
                          [
                            routeGradeLabel(tour.difficulty, italian: context.italian),
                            tour.shape == TourShape.loop
                                ? context.words('loop', 'anello')
                                : context.words('out & back', 'andata e ritorno'),
                          ].join(' · '),
                          style: Minimal.note(context),
                        ),
                      ],
                    ),
                  ),
                ),
              Text(
                context.words(
                  '${value.data.attribution} (${value.data.license}) · times DIN 33466, no breaks',
                  '${value.data.attribution} (${value.data.license}) · tempi DIN 33466, soste escluse',
                ),
                style: theme.textTheme.bodySmall,
              ),
            ],
          ),
          AsyncError(:final error) => Text(describeApiError(error, italian: context.italian)),
          _ => const LinearProgressIndicator(),
        },
      ],
    );
  }

  static Color _color(String hex) => Color(int.parse('FF${hex.substring(1)}', radix: 16));
}

/// One tour's detail card.
class _TourPanel extends ConsumerWidget {
  const _TourPanel({
    required this.tour,
    required this.onMark,
    required this.onWeather,
    required this.preview,
    required this.onRadar,
  });

  final AsyncValue<TourDetailAnswer> tour;
  final Widget preview;
  final VoidCallback onRadar;
  final ValueChanged<LatLng?> onMark;
  final ValueChanged<List<WeatherMark>> onWeather;

  Future<void> _gpx(BuildContext context, WidgetRef ref, TourDetailAnswer answer) async {
    final italian = context.italian;
    final messenger = ScaffoldMessenger.of(context);
    try {
      final bytes = await ref
          .read(aretApiProvider)
          .tours
          .tourGpx(to: answer.place.id, from: answer.tour.start.id);
      await saveFile(
        bytes,
        name: gpxFileName(_tourTitle(answer, italian: italian)),
        mimeType: 'application/gpx+xml',
      );
    } on Exception catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(describeApiError(error, italian: italian))));
    }
  }

  String _tourTitle(TourDetailAnswer answer, {required bool italian}) => catalogueTourTitle(
    title: answer.tour.title,
    destination: answer.place.name,
    start: answer.tour.start.name,
    startKind: answer.tour.start.kind.toJson(),
    italian: italian,
  );

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final explore = ref.read(exploreProvider.notifier);
    return MinimalPage(
      top: 0,
      children: [
        Row(
          children: [
            Expanded(
              child: InkWell(
                onTap: explore.closeTour,
                child: Container(
                  alignment: Alignment.centerLeft,
                  constraints: const BoxConstraints(minHeight: 44),
                  child: Text(
                    context.words('↙  Hike', '↙  Escursione'),
                    style: Minimal.note(context).copyWith(fontWeight: FontWeight.bold),
                  ),
                ),
              ),
            ),
            IconButton(
              tooltip: context.words('Close', 'Chiudi'),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                fixedSize: const Size.square(44),
              ),
              icon: const Icon(Icons.close, size: 17),
              onPressed: explore.clear,
            ),
          ],
        ),
        if (tour is! AsyncData<TourDetailAnswer>) preview,
        switch (tour) {
          AsyncData(:final value) => RouteCard(
            route: RouteView.fromTour(
              value.tour,
              displayTitle: value.place.name ?? value.tour.title,
            ),
            subtitle: [
              placeDisplayName(
                value.tour.start.name,
                value.tour.start.kind.toJson(),
                italian: context.italian,
                compact: true,
              ),
              value.tour.shape == TourShape.loop
                  ? context.words('loop', 'anello')
                  : context.words('out & back', 'andata e ritorno'),
            ].join(' · '),
            preview: preview,
            credit: routeCredit(value.data, italian: context.italian),
            onMark: onMark,
            onGpx: () => _gpx(context, ref, value),
            action: StartRecordingButton(
              lines: RouteView.fromTour(value.tour).lines,
              route: (kind: 'tour', ref: value.tour.id),
              title: _tourTitle(value, italian: context.italian),
              loop: true,
            ),
            weather: RainAlongTheWay(
              key: ValueKey(value.tour.id),
              route: RouteView.fromTour(
                value.tour,
                displayTitle: value.place.name ?? value.tour.title,
              ),
              recordingRoute: (kind: 'tour', ref: value.tour.id),
              onMarks: onWeather,
              onRadar: onRadar,
            ),
          ),
          AsyncError(:final error) => Text(describeApiError(error, italian: context.italian)),
          _ => const LinearProgressIndicator(),
        },
      ],
    );
  }
}

/// A pre-built route's details: numbers and data only, as the route tiles carry them.
class _PrebuiltRoutePanel extends ConsumerWidget {
  const _PrebuiltRoutePanel({required this.route});

  final PrebuiltRoute route;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final ascent = route.ascentM;
    final descent = route.descentM;
    final highest = route.eleMax;
    final up = route.durationMin;
    final down = route.durationReverseMin;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(Icons.signpost_outlined),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                route.displayTitle(italian: context.italian),
                style: theme.textTheme.titleLarge,
              ),
            ),
            if (route.name != null && route.ref != null) ...[
              Chip(label: Text(route.ref!), visualDensity: VisualDensity.compact),
              const SizedBox(width: 4),
            ],
            IconButton(
              tooltip: context.words('Close', 'Chiudi'),
              icon: const Icon(Icons.close),
              onPressed: ref.read(exploreProvider.notifier).clear,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Text(
          [
            km(route.lengthM, italian: context.italian),
            route.difficulty == 'unknown'
                ? context.words('difficulty unknown', 'difficoltà sconosciuta')
                : context.words('Difficulty: ', 'Difficoltà: ') +
                      routeGradeLabel(route.difficulty, italian: context.italian),
            ?route.displayNetworkScope(italian: context.italian),
          ].join(' · '),
        ),
        if (ascent != null && descent != null)
          Text(
            [
              '↗ ${metresText(ascent)}',
              '↘ ${metresText(descent)}',
              if (highest != null)
                context.words(
                  'highest ${metresText(highest)}',
                  'quota massima ${metresText(highest)}',
                ),
            ].join(' · '),
          ),
        // A route is drawn from its lower end: "up" starts in the valley
        if (up != null && down != null)
          Text(
            context.words(
              '⏱ ~${hoursMinutes(up)} up · ~${hoursMinutes(down)} down',
              '⏱ ~${hoursMinutes(up)} salita · ~${hoursMinutes(down)} discesa',
            ),
          ),
        if (!route.complete) ...[
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(Icons.warning_amber, size: 18, color: theme.colorScheme.error),
              const SizedBox(width: 6),
              Expanded(
                child: Text(
                  context.words(
                    'Incomplete in OpenStreetMap: shown in pieces, gaps are not joined.',
                    'Percorso incompleto in OpenStreetMap. I tratti mancanti sono mostrati separati.',
                  ),
                ),
              ),
            ],
          ),
        ],
        // Recording starts anywhere along the route: its geometry comes with its detail
        if (ref.watch(freeRecordingSupportedProvider))
          switch (ref.watch(routeDetailProvider(route.osmId))) {
            AsyncData(:final value) => Padding(
              padding: const EdgeInsets.only(top: 12),
              child: StartRecordingButton(
                lines: [
                  for (final line in value.route.geometry.coordinates)
                    [for (final c in line) LatLng(c[1].toDouble(), c[0].toDouble())],
                ],
                route: (kind: 'route', ref: '${route.osmId}'),
                title: route.displayTitle(italian: context.italian),
              ),
            ),
            _ => const SizedBox.shrink(),
          },
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => launchUrl(route.osmUrl, webOnlyWindowName: '_blank'),
          icon: const Icon(Icons.open_in_new),
          label: Text(context.words('View on OpenStreetMap', 'Apri in OpenStreetMap')),
        ),
        Text(
          [
            '© OpenStreetMap contributors (ODbL-1.0)',
            context.words(
              'elevation TINITALY/INGV, CC BY 4.0',
              'altimetria TINITALY/INGV, CC BY 4.0',
            ),
            if (up != null)
              context.words('times DIN 33466, no breaks', 'tempi DIN 33466, soste escluse'),
          ].join(' · '),
          style: theme.textTheme.bodySmall,
        ),
      ],
    );
  }
}

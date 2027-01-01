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
import '../../app/glass.dart';
import '../../app/language.dart';
import '../../app/map_with_panel.dart';
import '../../app/minimal.dart';
import '../../app/providers.dart';
import '../plan/planner.dart';
import '../recording/free_recording.dart';
import '../recording/position.dart';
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
import 'layer_toggles.dart';
import 'map_layers.dart';
import 'map_sources.dart';
import 'peak_tap.dart';
import 'place_icons.dart';
import 'place_search_field.dart';
import 'prebuilt_route.dart';
import 'route_flow.dart';
import 'route_layers.dart';

/// While a tour that doesn't reach the selected place is open: the place, its name and the tour's
/// closest point to it, so the place stays marked on the map. Null otherwise.
({LatLng place, String name, LatLng approach})? nearTourTarget(ExploreState state) {
  final place = state.place;
  final approach = state.tour?.value?.tour.approach;
  if (place == null || approach == null) return null;
  LatLng at(List<num> p) => LatLng(p[1].toDouble(), p[0].toDouble());
  return (place: at(place.position), name: place.name ?? '', approach: at(approach.position));
}

/// The map section.
class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  /// Set once the map's style has loaded; until then there is no fit button to tap in vain.
  RouteLayers? _layers;

  // Allow the first fresh fix and the style to arrive in either order. The
  // indexed branch stays mounted across tab changes.
  bool _initialCamera = true;
  bool _restored = false;

  void _centerOnce() {
    final layers = _layers;
    if (!_initialCamera || !_restored || layers == null) return;
    final state = ref.read(exploreProvider);
    if (state.place != null ||
        state.route != null ||
        state.tour != null ||
        ref.read(recordingProvider).recording ||
        ref.read(pausedHikeProvider) != null ||
        ref.read(mapLayersProvider).radar ||
        _editing) {
      _initialCamera = false;
      return;
    }
    final camera = initialGpsCamera(ref);
    if (camera == null) return;
    _initialCamera = false;
    layers.map.animateCamera(camera);
  }

  /// The search field has focus: the panel and the map controls make way for its results.
  bool _editing = false;

  final _bearing = ValueNotifier<double>(0);

  /// The search field or the back button at the top, measured after layout: what is left for the
  /// layer buttons.
  final _top = GlobalKey();
  // Reparent the existing platform views when the plain map opens radar.
  final _layerControls = GlobalKey();
  final _credits = GlobalKey();
  Size _topSize = const Size(0, 48);

  @override
  void dispose() {
    _bearing.dispose();
    super.dispose();
  }

  LatLng _at(List<num> position) => LatLng(position[1].toDouble(), position[0].toDouble());

  /// The path on the map, to frame: the open tour, the tours to a place or a pre-built route.
  List<LatLng> _path(ExploreState state) => [
    if (state.tour?.value?.tour case final tour?)
      ...RouteView.fromTour(tour).lines.expand((line) => line)
    else if (state.tours?.value?.tours case final tours?)
      for (final t in tours)
        for (final line in t.geometry.coordinates)
          for (final c in line) _at(c)
    else if (state.route case final route?)
      for (final line
          in ref.read(routeDetailProvider(route.osmId)).value?.route.geometry.coordinates ??
              const <List<List<num>>>[])
        for (final c in line) _at(c),
  ];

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
    // A tour that doesn't reach the place keeps the place, named, in view
    await layers.showTarget(nearTourTarget(state));
    final tour = state.tour?.value?.tour;
    final tours = state.tours?.value?.tours;
    // The rain panel draws its marks for an open tour; nothing else has them
    if (tour == null) await layers.showWeather(const []);
    if (tour != null) {
      final route = RouteView.fromTour(tour);
      await layers.showLines([(lines: route.lines, color: routeColor)]);
      await layers.showPlaces([for (final p in route.placesPassed) _at(p.position)]);
      await layers.fit(_path(state));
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
      await layers.fit(_path(state));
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
      FocusManager.instance.primaryFocus?.unfocus();
      return;
    }
    if (layers == null) return;
    final state = ref.read(exploreProvider);
    if (state.tours != null &&
        !(ref.read(recordFlowProvider) == RecordFlow.catalogue && state.tour?.value != null)) {
      return;
    }
    final explore = ref.read(exploreProvider.notifier);
    final flow = ref.read(recordFlowProvider);
    if (flow == RecordFlow.details) {
      ref.read(recordFlowProvider.notifier).summarize();
      return;
    }
    // Keep the recording choice on empty map taps. A second hit on the
    // selected trail opens its existing panel without replacing the route.
    if ((flow == RecordFlow.summary || flow == RecordFlow.prepare) &&
        ref.read(exploreProvider).route != null) {
      final hit = await layers.prebuiltRouteAt(point);
      if (!mounted || hit == null || ref.read(recordFlowProvider) != flow) return;
      if (hit.osmId == ref.read(exploreProvider).route?.osmId) {
        ref.read(recordFlowProvider.notifier).details();
      } else {
        explore.openRoute(hit);
        ref.read(recordFlowProvider.notifier).summarize();
      }
      return;
    }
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
      final hit = await findPeak(ref.read(aretApiProvider), peak);
      if (!mounted || _editing) return;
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
    ref.listen(userPositionProvider, (_, _) => _centerOnce());
    final flow = ref.watch(recordFlowProvider);
    final controller = ref.read(recordFlowProvider.notifier);
    ref.listen(recordingProvider.select((s) => s.recording), (_, _) {
      controller.close();
    });
    ref.listen(exploreProvider, (_, next) {
      _initialCamera = false;
      _draw(next);
      if (flow == RecordFlow.catalogue && (next.route != null || next.tour?.value != null)) {
        controller.summarize();
      }
    });
    final state = ref.watch(exploreProvider);
    listenToRecordingErrors(context, ref);
    final explore = ref.read(exploreProvider.notifier);
    final live =
        ref.watch(recordingProvider.select((s) => s.recording)) ||
        ref.watch(pausedHikeProvider) != null;
    final detail = state.tour;
    final radar = ref.watch(mapLayersProvider.select((s) => s.radar));
    final session = live && flow != RecordFlow.browse;
    final inspecting = flow == RecordFlow.details;
    final selected = flow == RecordFlow.prepare || flow == RecordFlow.summary || inspecting;
    final preparing = !live && (selected || flow == RecordFlow.free);
    final recordingHeader = session || preparing;
    final back = detail != null && !recordingHeader && flow != RecordFlow.catalogue;

    final tour = detail?.value?.tour;
    final route = state.route;
    // A pre-built route's line comes with its detail.
    final geometry = route == null ? null : ref.watch(routeDetailProvider(route.osmId));
    final path = _path(state);
    final RecordingChoice? choice = !selected
        ? null
        : tour != null
        ? (
            profiles: inspecting ? [tour.profile.samples] : const [],
            title: tour.title,
            length: tour.lengthM,
            ascent: tour.ascentM,
            minutes: tour.durationMin,
            start: StartRecordingButton(
              confirm: true,
              plannedM: tour.lengthM,
              minutes: tour.durationMin,
              lines: RouteView.fromTour(tour).lines,
              route: (kind: 'tour', ref: tour.id),
              loop: true,
            ),
          )
        : route == null
        ? null
        : (
            title: route.displayTitle(italian: context.italian),
            profiles: geometry?.value?.route.profiles ?? const [],
            length: route.lengthM,
            ascent: route.ascentM ?? geometry?.value?.route.ascentM,
            minutes: route.durationMin ?? geometry?.value?.route.durationMin,
            start: switch (geometry) {
              AsyncData(:final value) => _routeStart(route, value, confirm: true),
              AsyncError(:final error) => Text(describeApiError(error, italian: context.italian)),
              _ => const LinearProgressIndicator(),
            },
          );
    final panel =
        _editing ||
            preparing ||
            session ||
            (flow == RecordFlow.catalogue && (route != null || tour != null))
        ? null
        : switch (state) {
            ExploreState(:final route?) => _PrebuiltRoutePanel(route: route),
            ExploreState(place: null) => null,
            ExploreState(tour: final tour?) => _TourPanel(
              tour: tour,
              onMark: (spot) => _layers?.mark(spot, follow: true),
              onWeather: (marks) => _layers?.showWeather(marks),
            ),
            ExploreState(:final tours?) => ToursPanel(place: state.place!, tours: tours),
            _ => _PlacePanel(place: state.place!),
          };
    final choosing = flow == RecordFlow.catalogue && panel == null && !_editing;
    final plainMap = panel == null && !recordingHeader && !choosing;
    final size = MediaQuery.sizeOf(context);
    final gap = plainMap && size.width < wideLayout && size.height >= 480 ? 24.0 : 0.0;
    final credits = LiveMapCredits(key: plainMap ? _credits : null, layers: () => _layers);
    final toggleKey = plainMap ? _layerControls : null;
    final catalogue = Row(
      children: [
        IconButton(
          tooltip: context.words('Back', 'Indietro'),
          icon: const Icon(Icons.arrow_back_ios_new, size: 18),
          onPressed: controller.free,
        ),
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                context.words('Choose a route', 'Scegli un itinerario'),
                style: Minimal.heading,
                textAlign: TextAlign.center,
              ),
              Text(
                context.words('Tap a trail on the map', 'Tocca un sentiero sulla mappa'),
                style: Minimal.note(context),
                textAlign: TextAlign.center,
              ),
            ],
          ),
        ),
        IconButton(
          tooltip: context.words('Cancel', 'Annulla'),
          icon: const Icon(Icons.close, size: 18),
          onPressed: controller.close,
        ),
      ],
    );
    Widget preparation = choosing ? catalogue : RecordButton(choice: choice);
    if (!MediaQuery.disableAnimationsOf(context) && !MediaQuery.accessibleNavigationOf(context)) {
      preparation = AnimatedSize(
        duration: const Duration(milliseconds: 220),
        curve: Curves.easeOutCubic,
        alignment: Alignment.bottomCenter,
        child: preparation,
      );
    }
    return PopScope(
      canPop:
          flow == RecordFlow.closed &&
          !radar &&
          state.place == null &&
          state.route == null &&
          !_editing,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (radar) {
          ref.read(mapLayersProvider.notifier).setRadar(false);
          return;
        }
        if (inspecting) {
          controller.summarize();
          return;
        }
        if (flow != RecordFlow.closed) {
          controller.close();
          return;
        }
        if (_editing) {
          FocusManager.instance.primaryFocus?.unfocus();
        } else if (detail != null) {
          explore.closeTour();
        } else if (state.tours != null) {
          explore.select(state.place!);
        } else {
          explore.clear();
        }
      },
      child: MapWithPanel(
        creditGap: gap,
        focusOverlay: radar
            ? RadarFocus(
                // The radar card takes over the clearance as it slides in.
                credits: Builder(
                  builder: (context) => Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      credits,
                      SizeTransition(
                        sizeFactor: ReverseAnimation(MapWithPanel.focusProgressOf(context)),
                        child: SizedBox(height: gap),
                      ),
                    ],
                  ),
                ),
                toggles: LayerToggles(key: toggleKey),
                title: switch (detail?.value) {
                  final answer? => tourCardTitle(
                    answer.place.name ?? answer.tour.title,
                    reaches: answer.tour.approachM == null,
                    italian: context.italian,
                  ),
                  null => null,
                },
              )
            : null,
        recordingSheet: recordingHeader || choosing,
        action: recordingHeader || choosing || _editing && flow == RecordFlow.catalogue
            ? null
            : flow == RecordFlow.catalogue
            ? catalogue
            : !live &&
                  !_editing &&
                  detail is AsyncData<TourDetailAnswer> &&
                  ref.watch(freeRecordingSupportedProvider)
            ? StartRecordingButton(
                plannedM: detail.value.tour.lengthM,
                minutes: detail.value.tour.durationMin,
                lines: RouteView.fromTour(detail.value.tour).lines,
                route: (kind: 'tour', ref: detail.value.tour.id),
                loop: true,
              )
            : null,
        credit: credits,
        // Room for one button: the menu beside Escursione, else under the search field
        controls: back ? 10 + max(_topSize.height, 44) + 8 : 10 + _topSize.height + 10 + 44 + 8,
        map: AretMap(
          bearing: _bearing,
          onGesture: () => _initialCamera = false,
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
            if (!mounted) return;
            setState(() => _layers = layers);
            // Tapping a tour's line in the list opens it, as tapping its row does
            layers.onRouteTapped = (index) {
              final state = ref.read(exploreProvider);
              final tours = state.tours?.value?.tours;
              final mode = ref.read(recordFlowProvider);
              if (!ref.read(mapLayersProvider).radar &&
                  state.tour?.value != null &&
                  (mode == RecordFlow.summary || mode == RecordFlow.prepare)) {
                controller.details();
                return;
              }
              if (mode == RecordFlow.catalogue &&
                  state.tour?.value != null &&
                  !ref.read(mapLayersProvider).radar) {
                controller.summarize();
                return;
              }
              if (!ref.read(mapLayersProvider).radar &&
                  state.tour == null &&
                  tours != null &&
                  index < tours.length) {
                ref.read(exploreProvider.notifier).openTour(tours[index]);
              }
            };
            await ref.read(recordingProvider.notifier).initialStatus;
            if (!mounted || layers != _layers) return;
            _restored = true;
            _centerOnce();
            await _draw(ref.read(exploreProvider));
          },
          onTap: radar ? null : (point, _) => _tapped(point),
        ),
        profile: state.tour?.value != null,
        compact:
            recordingHeader ||
            choosing ||
            state.place != null && state.tours == null && detail == null,
        // The search bar centred at the top; under it, on the map's right edge, the layers
        overlay: SafeArea(
          child: LayoutBuilder(
            builder: (context, bounds) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final size = _top.currentContext?.size;
                if (mounted && size != null && size != _topSize) setState(() => _topSize = size);
              });
              final fit = switch (_layers) {
                final layers? when path.isNotEmpty => () => layers.fit(path),
                _ => null,
              };
              // From the top right corner, beside the back button where it fits, else under the top;
              // a row where the panel would cover the column, one menu button where the row has no
              // room either, beside the back button or under the top (product owner, 2026-12-24)
              final extent = LayerToggles(onFit: fit).extent;
              bool besideBack(double width) =>
                  back && bounds.maxWidth - 22 >= _topSize.width + 8 + width;
              // Under its top margin, and under the top unless beside the back button
              bool fits(double height, {required bool beside}) =>
                  bounds.maxHeight >= 10 + (beside ? 0 : _topSize.height + 10) + height;
              final layout =
                  (panel == null && !preparing && !session) ||
                      fits(extent + 8, beside: besideBack(44))
                  ? TogglesLayout.column
                  : besideBack(extent) ||
                        (bounds.maxWidth - 22 >= extent && fits(44, beside: false))
                  ? TogglesLayout.row
                  : TogglesLayout.collapsed;
              // The menu button stays beside the back button, which shortens its label if it must
              // (a small phone, large text): under it there is no room either
              final beside = layout == TogglesLayout.collapsed
                  ? back
                  : besideBack(layout == TogglesLayout.row ? extent : 44);
              final toggles = LayerToggles(key: toggleKey, onFit: fit, layout: layout);
              return SingleChildScrollView(
                hitTestBehavior: HitTestBehavior.deferToChild,
                padding: const EdgeInsets.fromLTRB(11, 10, 11, 8),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    if (back)
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Flexible(
                            child: Glass(
                              key: _top,
                              child: TextButton.icon(
                                style: TextButton.styleFrom(
                                  minimumSize: const Size(48, 48),
                                  foregroundColor: Theme.of(context).colorScheme.onSurface,
                                ),
                                onPressed: explore.closeTour,
                                icon: const Icon(Icons.arrow_back, size: 18),
                                label: Text(
                                  context.words('Hike', 'Escursione'),
                                  style: Minimal.label,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                ),
                              ),
                            ),
                          ),
                          if (beside) ...[const SizedBox(width: 8), toggles],
                        ],
                      )
                    else
                      Center(
                        child: ConstrainedBox(
                          key: _top,
                          constraints: const BoxConstraints(maxWidth: 560),
                          child: PlaceSearchField(
                            // Typing keeps the place or tour open: only choosing a result replaces it
                            onEditing: (active) {
                              if (mounted) setState(() => _editing = active);
                            },
                            floating: true,
                            near: () => _layers?.map.cameraPosition?.target,
                            // The overlay's padding off: the results scroll under the field
                            maxHeight: bounds.maxHeight - 18,
                            hint: context.words('Search for a destination', 'Cerca una meta'),
                            onSelected: (place) {
                              if (preparing) controller.choose();
                              if (session) controller.browse();
                              explore.select(place);
                            },
                          ),
                        ),
                      ),
                    if (!_editing) ...[
                      if (!beside) ...[const SizedBox(height: 10), toggles],
                      CompassButton(
                        bearing: _bearing,
                        onNorthUp: () => _layers?.map.animateCamera(CameraUpdate.bearingTo(0)),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ),
        panel: choosing || (preparing && !_editing)
            ? preparation
            : session && !_editing
            ? const RecordButton()
            : panel,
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
            ?placeAreaLabel(place.area),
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

/// The tours to a place, each in its colour on the map; if none reaches it, those coming closest
/// (each with how close), else the nearest routes.
class ToursPanel extends ConsumerWidget {
  /// The tours to [place].
  const ToursPanel({super.key, required this.place, required this.tours});

  /// The place selected.
  final PlaceHit place;

  /// The answer, once loaded.
  final AsyncValue<ToursAnswer> tours;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final explore = ref.read(exploreProvider.notifier);
    final closest = tours.value?.reaches == false;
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
                closest && tours.value!.tours.isNotEmpty
                    ? context.words('Closest tours', 'Escursioni più vicine')
                    : context.words(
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
                Semantics(
                  button: true,
                  child: InkWell(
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
                              (
                                '+${metresText(tour.ascentM)}',
                                context.words('Ascent', 'Dislivello'),
                              ),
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
                          if (tour.approachM case final metres?)
                            Text(
                              approachLabel(metres, place.kind, italian: context.italian),
                              style: Minimal.note(context),
                            ),
                        ],
                      ),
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
  const _TourPanel({required this.tour, required this.onMark, required this.onWeather});

  final AsyncValue<TourDetailAnswer> tour;
  final ValueChanged<LatLng?> onMark;
  final ValueChanged<List<WeatherMark>> onWeather;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        switch (tour) {
          AsyncData(:final value) => RouteCard(
            route: RouteView.fromTour(
              value.tour,
              displayTitle: tourCardTitle(
                value.place.name ?? value.tour.title,
                reaches: value.tour.approachM == null,
                italian: context.italian,
              ),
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
                  : context.words('out & back', 'A/R'),
              if (value.tour.approachM case final metres?)
                approachLabel(metres, value.place.kind, italian: context.italian),
            ].join(' · '),
            credit: routeCredit(value.data, italian: context.italian),
            onMark: onMark,
            weather: RainAlongTheWay(
              key: ValueKey(value.tour.id),
              route: RouteView.fromTour(
                value.tour,
                displayTitle: tourCardTitle(
                  value.place.name ?? value.tour.title,
                  reaches: value.tour.approachM == null,
                  italian: context.italian,
                ),
              ),
              recordingRoute: (kind: 'tour', ref: value.tour.id),
              onMarks: onWeather,
              // Keep the selected tour mounted while inspecting observations.
              onRadar: () {
                if (!ref.read(mapLayersProvider).radar) {
                  ref.read(mapLayersProvider.notifier).setRadar(true);
                }
              },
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
        if (ref.watch(freeRecordingSupportedProvider) &&
            !ref.watch(recordingProvider).recording &&
            ref.watch(pausedHikeProvider) == null)
          switch (ref.watch(routeDetailProvider(route.osmId))) {
            AsyncData(:final value) => Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _routeStart(route, value),
            ),
            _ => const SizedBox.shrink(),
          },
        const SizedBox(height: 8),
        TextButton.icon(
          onPressed: () => launchUrl(route.osmUrl, webOnlyWindowName: '_blank'),
          icon: const Icon(Icons.open_in_new),
          label: Text(context.words('View on OpenStreetMap', 'Apri in OpenStreetMap')),
        ),
        Disclosure(
          title: context.words('Data and sources', 'Dati e fonti'),
          icon: Icons.info_outline,
          child: Text(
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
        ),
      ],
    );
  }
}

StartRecordingButton _routeStart(
  PrebuiltRoute route,
  RouteDetailAnswer value, {
  bool confirm = false,
}) => StartRecordingButton(
  confirm: confirm,
  plannedM: route.lengthM,
  minutes: route.durationMin,
  lines: [
    for (final line in value.route.geometry.coordinates)
      [for (final c in line) LatLng(c[1].toDouble(), c[0].toDouble())],
  ],
  route: (kind: 'route', ref: '${route.osmId}'),
);

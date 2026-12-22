/// The map section's state: a place found, the tours to it, one tour's detail; or a pre-built route
/// tapped on the map.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/generated/aret_api.dart';
import '../../app/providers.dart';
import 'prebuilt_route.dart';

/// What the map section shows.
class ExploreState {
  const ExploreState({this.place, this.tours, this.tour, this.route});

  /// The place found by search, if any.
  final PlaceHit? place;

  /// The tours to [place], once asked for.
  final AsyncValue<ToursAnswer>? tours;

  /// One tour's detail, once opened.
  final AsyncValue<TourDetailAnswer>? tour;

  /// A pre-built route tapped on the map (with no place selected).
  final PrebuiltRoute? route;
}

/// The routes nearest to a place (by place id): shown when no tour reaches it.
final nearbyRoutesProvider = FutureProvider.autoDispose.family<RoutesNearAnswer, String>(
  (ref, placeId) => ref.read(aretApiProvider).routes.routesNear(near: placeId, radiusM: 10000),
);

/// One pre-built route's detail (by OpenStreetMap id), with its geometry.
final routeDetailProvider = FutureProvider.autoDispose.family<RouteDetailAnswer, int>(
  (ref, osmId) => ref.read(aretApiProvider).routes.routeDetail(osmId: osmId),
);

/// The map section's state.
final exploreProvider = NotifierProvider<Explore, ExploreState>(Explore.new);

/// Moves between a place, its tours and one tour; late answers to an earlier step are dropped.
class Explore extends Notifier<ExploreState> {
  @override
  ExploreState build() => const ExploreState();

  AretApi get _api => ref.read(aretApiProvider);

  /// Shows [place] (and forgets any tours).
  void select(PlaceHit place) => state = ExploreState(place: place);

  /// Shows a pre-built route's details (and forgets any place).
  void openRoute(PrebuiltRoute route) => state = ExploreState(route: route);

  /// Back to nothing selected.
  void clear() => state = const ExploreState();

  /// Loads the tours to the selected place; if none reaches it, those coming closest.
  Future<void> loadTours() async {
    final place = state.place;
    if (place == null) return;
    final pending = ExploreState(place: place, tours: const AsyncLoading());
    state = pending;
    final tours = await AsyncValue.guard(() => _api.tours.toursTo(to: place.id, closest: true));
    if (!identical(state, pending)) return;
    state = ExploreState(place: place, tours: tours);
  }

  /// Opens one tour's detail.
  Future<void> openTour(TourSummary tour) async {
    final place = state.place;
    final tours = state.tours;
    if (place == null || tours == null) return;
    final pending = ExploreState(place: place, tours: tours, tour: const AsyncLoading());
    state = pending;
    final detail = await AsyncValue.guard(
      () => _api.tours.tourDetail(to: place.id, from: tour.start.id),
    );
    if (!identical(state, pending)) return;
    state = ExploreState(place: place, tours: tours, tour: detail);
  }

  /// Opens tour [id] (`<place id>~<start id>`) with its place, as Ripeti does for a hike that
  /// followed it. Throws when the id is malformed or the detail can't be loaded.
  Future<void> openTourById(String id) async {
    if (id.split('~') case [final to, final from]) {
      final detail = await _api.tours.tourDetail(to: to, from: from);
      final place = detail.place;
      state = ExploreState(
        place: PlaceHit(
          id: place.id,
          kind: place.kind,
          type: '',
          name: place.name,
          ele: place.ele,
          position: place.position,
          score: 0,
        ),
        tour: AsyncData(detail),
      );
      return;
    }
    throw FormatException('not a tour id', id);
  }

  /// Opens pre-built route [osmId], as Ripeti does for a hike that followed it. Throws when its
  /// detail can't be loaded.
  Future<void> openRouteById(int osmId) async {
    final detail = await _api.routes.routeDetail(osmId: osmId);
    state = ExploreState(route: PrebuiltRoute.fromDetail(detail.route));
  }

  /// From a tour back to the list.
  void closeTour() => state = ExploreState(place: state.place, tours: state.tours);
}

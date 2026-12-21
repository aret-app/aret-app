/// The planner's state: points, round trip, difficulty limit, and the route (places-svc
/// `POST /v1/plan`, ADR-0006). Plans again after every change once there are two points.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../api/generated/aret_api.dart';
import '../../app/providers.dart';
import '../route/backend_labels.dart';

/// One point to pass: from the place search or picked on the map.
class PlanPoint {
  const PlanPoint(this.name, this.position, {this.kind});

  /// A point picked on the map, named by its coordinates.
  factory PlanPoint.picked(LatLng at) =>
      PlanPoint('${at.latitude.toStringAsFixed(4)} N, ${at.longitude.toStringAsFixed(4)} E', at);

  final String name;
  final String? kind;
  final LatLng position;

  String displayName({bool italian = false}) =>
      placeDisplayName(name, kind ?? '', italian: italian);
}

/// Most points in one plan (start, waypoints, destination), as the backend accepts (aret-backend
/// `plan.rs`, `MAX_POINTS`).
const maxPlanPoints = 8;

/// What the planner holds.
class PlannerState {
  const PlannerState({this.points = const [], this.roundTrip = false, this.maxSac, this.route});

  /// In walking order: the start, then the others; the last is the destination (or the turning
  /// point of a round trip).
  final List<PlanPoint> points;

  /// Back to the start by another way where there is one.
  final bool roundTrip;

  /// The hardest SAC grade allowed (1–5), or null for no limit (the default, ADR-0006).
  final int? maxSac;

  /// The planned route, once there are two points.
  final AsyncValue<PlanAnswer>? route;

  /// Ready to plan.
  bool get canPlan => points.length >= 2;

  /// No more points can be added ([maxPlanPoints]).
  bool get full => points.length >= maxPlanPoints;

  /// The request for these settings; coordinates to 6 decimals (~10 cm), as `LatLng` re-wraps
  /// longitudes with float noise.
  PlanRequest request() => PlanRequest(
    points: [
      for (final p in points) [_round6(p.position.longitude), _round6(p.position.latitude)],
    ],
    roundTrip: roundTrip,
    maxSac: maxSac,
  );

  /// `First → Last`, and `and back` for a round trip.
  String get title => displayTitle();

  String displayTitle({bool italian = false}) {
    if (points.isEmpty) return italian ? 'Percorso pianificato' : 'Planned route';
    final start = points.first.displayName(italian: italian);
    final end = points.last.displayName(italian: italian);
    return '$start → $end${roundTrip ? (italian ? ' e ritorno' : ' and back') : ''}';
  }

  PlannerState _with({
    List<PlanPoint>? points,
    bool? roundTrip,
    int? Function()? maxSac,
    AsyncValue<PlanAnswer>? Function()? route,
  }) => PlannerState(
    points: points ?? this.points,
    roundTrip: roundTrip ?? this.roundTrip,
    maxSac: maxSac != null ? maxSac() : this.maxSac,
    route: route != null ? route() : this.route,
  );
}

double _round6(double value) => (value * 1e6).round() / 1e6;

/// The planner's state.
final plannerProvider = NotifierProvider<Planner, PlannerState>(Planner.new);

/// Edits the plan and plans again; only the answer to the latest request is kept.
class Planner extends Notifier<PlannerState> {
  int _latest = 0;

  @override
  PlannerState build() => const PlannerState();

  /// Adds a point at the end, unless the plan is [PlannerState.full].
  Future<void> add(PlanPoint point) async {
    if (state.full) return;
    await _change(state._with(points: [...state.points, point]));
  }

  /// Removes the point at [index].
  Future<void> remove(int index) =>
      _change(state._with(points: [...state.points]..removeAt(index)));

  /// Moves the point at [from] so it ends up at [to].
  Future<void> move(int from, int to) {
    final points = [...state.points];
    points.insert(to, points.removeAt(from));
    return _change(state._with(points: points));
  }

  /// Replaces the plan with [points] (at most [maxPlanPoints]), back to the start if [roundTrip],
  /// any difficulty, and plans it.
  Future<void> load(List<PlanPoint> points, {required bool roundTrip}) =>
      _change(PlannerState(points: points.take(maxPlanPoints).toList(), roundTrip: roundTrip));

  /// Back to the start, or not.
  Future<void> setRoundTrip(bool roundTrip) => _change(state._with(roundTrip: roundTrip));

  /// The hardest grade allowed, or null for any.
  Future<void> setMaxSac(int? maxSac) => _change(state._with(maxSac: () => maxSac));

  /// Starts again.
  void clear() {
    _latest++;
    state = const PlannerState();
  }

  Future<void> _change(PlannerState next) async {
    final request = ++_latest;
    if (!next.canPlan) {
      state = next._with(route: () => null);
      return;
    }
    state = next._with(route: () => const AsyncLoading());
    final answer = await AsyncValue.guard(
      () => ref.read(aretApiProvider).planning.planRoute(body: next.request()),
    );
    if (request != _latest) return;
    state = state._with(route: () => answer);
  }

  /// The route as GPX 1.1.
  Future<List<int>> gpx() => ref.read(aretApiProvider).planning.planGpx(body: state.request());
}

/// A pre-built route as the route tiles carry it (aret-maps: OpenStreetMap hiking relations, mostly
/// CAI trails, with elevation from TINITALY; ADR-0015).
library;

import '../../api/generated/aret_api.dart';

/// One route's fields from a tapped tile feature, or from the routes near a place.
class PrebuiltRoute {
  const PrebuiltRoute({
    required this.osmId,
    this.name,
    this.ref,
    this.network,
    required this.difficulty,
    required this.complete,
    required this.lengthM,
    this.ascentM,
    this.descentM,
    this.eleMax,
    this.durationMin,
    this.durationReverseMin,
    this.start,
  });

  /// The route from a feature's properties, or null without an OpenStreetMap id. Vector tiles
  /// drop empty fields: elevation and times are missing where the route leaves TINITALY's area.
  static PrebuiltRoute? fromProperties(Map<Object?, Object?> properties) {
    final osmId = _int(properties['osm_id']);
    if (osmId == null) return null;
    return PrebuiltRoute(
      osmId: osmId,
      name: _text(properties['name']),
      ref: _text(properties['ref']),
      network: _text(properties['network']),
      difficulty: _text(properties['difficulty']) ?? 'unknown',
      complete: properties['complete'] == true || properties['complete'] == 'true',
      lengthM: _int(properties['length_m']) ?? 0,
      ascentM: _int(properties['ascent_m']),
      descentM: _int(properties['descent_m']),
      eleMax: _int(properties['ele_max']),
      durationMin: _int(properties['duration_min']),
      durationReverseMin: _int(properties['duration_reverse_min']),
    );
  }

  /// The route from `/v1/routes` (routes near a place).
  factory PrebuiltRoute.fromNearby(NearbyRoute route) => PrebuiltRoute(
    osmId: route.osmId,
    name: route.name,
    ref: route.ref,
    network: route.network,
    difficulty: route.difficulty,
    complete: route.complete,
    lengthM: route.lengthM.round(),
    ascentM: route.ascentM?.round(),
    descentM: route.descentM?.round(),
    eleMax: route.eleMax?.round(),
    durationMin: route.durationMin,
    durationReverseMin: route.durationReverseMin,
    start: switch (route.start) {
      [final lon, final lat, ...] => (lon: lon.toDouble(), lat: lat.toDouble()),
      _ => null,
    },
  );

  /// The route from `/v1/routes/{osm_id}` (a hike that followed it, repeated).
  factory PrebuiltRoute.fromDetail(RouteDetail route) => PrebuiltRoute(
    osmId: route.osmId,
    name: route.name,
    ref: route.ref,
    network: route.network,
    difficulty: route.difficulty,
    complete: route.complete,
    lengthM: route.lengthM.round(),
    ascentM: route.ascentM?.round(),
    descentM: route.descentM?.round(),
    eleMax: route.eleMax?.round(),
    durationMin: route.durationMin,
    durationReverseMin: route.durationReverseMin,
    start: switch (route.start) {
      [final lon, final lat, ...] => (lon: lon.toDouble(), lat: lat.toDouble()),
      _ => null,
    },
  );

  /// The OpenStreetMap relation.
  final int osmId;
  final String? name;

  /// The CAI number.
  final String? ref;

  /// `lwn`, `rwn`, `nwn` or `iwn`.
  final String? network;

  /// From `cai_scale` or `sac_scale` (`T`, `E`, `EE`, `mountain_hiking`…), or `unknown`: never
  /// guessed.
  final String difficulty;

  /// False when the relation has gaps in OpenStreetMap: drawn in pieces, never joined.
  final bool complete;
  final int lengthM;
  final int? ascentM;
  final int? descentM;
  final int? eleMax;

  /// Walking time from the route's lower end up (DIN 33466, no breaks).
  final int? durationMin;

  /// Walking time back down.
  final int? durationReverseMin;

  /// Where it starts, when known (routes listed near a place; not from a tapped tile, already in
  /// view): the map moves there.
  final ({double lon, double lat})? start;

  /// The name, or `CAI <ref>` for a route with only a number: a name is never made up.
  String get title => displayTitle();

  String displayTitle({bool italian = false}) =>
      name ?? (ref != null ? 'CAI $ref' : (italian ? 'Percorso senza nome' : 'Unnamed route'));

  /// The network's scope, from its OpenStreetMap code.
  String? get networkScope => displayNetworkScope();

  String? displayNetworkScope({bool italian = false}) => switch (network) {
    'lwn' => italian ? 'rete locale' : 'local network',
    'rwn' => italian ? 'rete regionale' : 'regional network',
    'nwn' => italian ? 'rete nazionale' : 'national network',
    'iwn' => italian ? 'rete internazionale' : 'international network',
    final other => other,
  };

  /// The relation on openstreetmap.org.
  Uri get osmUrl => Uri.parse('https://www.openstreetmap.org/relation/$osmId');

  @override
  bool operator ==(Object other) => other is PrebuiltRoute && other.osmId == osmId;

  @override
  int get hashCode => osmId.hashCode;
}

/// The first pre-built route among queried map features (GeoJSON-like maps), or null.
PrebuiltRoute? firstPrebuiltRoute(List<Object?> features) {
  for (final feature in features) {
    if (feature case {'properties': final Map<Object?, Object?> properties}) {
      final route = PrebuiltRoute.fromProperties(properties);
      if (route != null) return route;
    }
  }
  return null;
}

int? _int(Object? value) => switch (value) {
  final num n => n.round(),
  final String s => num.tryParse(s)?.round(),
  _ => null,
};

String? _text(Object? value) => switch (value) {
  final String s when s.trim().isNotEmpty => s,
  _ => null,
};

/// User-facing labels for structured places and routes from ARET and its map tiles.
library;

import '../../api/generated/aret_api.dart';
import 'format.dart';

/// The code is used for icons and logic; only its display label is translated.
String placeKindLabel(String kind, {required bool italian}) {
  final (en, it) = switch (kind) {
    'peak' => ('Peak', 'Vetta'),
    'pass' || 'saddle' => ('Pass', 'Valico'),
    'hut' || 'alpine_hut' => ('Mountain hut', 'Rifugio'),
    'wilderness_hut' || 'shelter' => ('Shelter', 'Bivacco'),
    'trailhead' => ('Trailhead', 'Partenza del sentiero'),
    'car_park' || 'parking' => ('Car park', 'Parcheggio'),
    'village' => ('Village', 'Paese'),
    'settlement' => ('Settlement', 'Centro abitato'),
    'viewpoint' => ('Viewpoint', 'Punto panoramico'),
    _ => ('Place', 'Luogo'),
  };
  return italian ? it : en;
}

/// Where a place is, to tell same-named places apart: "Stazzema (LU) · Toscana"; "Toscana" with
/// only the region; null when nothing is known (abroad, or an older catalogue). Names as
/// OpenStreetMap has them; the province stands in for a missing comune.
String? placeAreaLabel(PlaceArea? area) {
  final local = area?.comune ?? area?.province;
  final code = area?.provinceCode;
  final parts = [if (local != null) code == null ? local : '$local ($code)', ?area?.region];
  return parts.isEmpty ? null : parts.join(' · ');
}

/// How close a tour that doesn't reach a place comes to it: "passes 650 m from the summit",
/// "passa a 1,2 km dal rifugio". [kind] is the place's (`peak`, `pass`, `hut`…).
String approachLabel(num metres, String kind, {required bool italian}) {
  final distance = metres < 1000 ? '${metres.round()} m' : km(metres, italian: italian);
  final (en, it) = switch (kind) {
    'peak' => ('the summit', 'dalla vetta'),
    'pass' || 'saddle' => ('the pass', 'dal passo'),
    'hut' || 'alpine_hut' || 'wilderness_hut' || 'shelter' => ('the hut', 'dal rifugio'),
    'settlement' || 'village' => ('the village', 'dal paese'),
    _ => ('the place', 'dal luogo'),
  };
  return italian ? 'passa a $distance $it' : 'passes $distance from $en';
}

/// Replace only the generated descriptor on parking entries, not the toponym.
String placeDisplayName(String name, String kind, {required bool italian, bool compact = false}) {
  if (!italian || !const {'car_park', 'parking'}.contains(kind)) return name;
  const prefix = 'car park near ';
  if (name.startsWith(prefix) && name.length > prefix.length) {
    if (compact) return name.substring(prefix.length);
    return 'parcheggio vicino a ${name.substring(prefix.length)}';
  }
  return name == 'car park' ? 'parcheggio' : name;
}

/// Keep authored titles and official names. The catalogue currently combines the
/// destination and start with an English "from" (`Towards <destination> from <start>` for a tour
/// that doesn't reach it); render those templates locally.
String catalogueTourTitle({
  required String title,
  required String? destination,
  required String start,
  required String startKind,
  required bool italian,
}) {
  if (!italian || destination == null || destination.isEmpty) return title;
  final from = 'da ${placeDisplayName(start, startKind, italian: true)}';
  if (title == '$destination from $start') return '$destination $from';
  if (title == 'Towards $destination from $start') return 'Verso $destination $from';
  return title;
}

/// A tour card's heading: the [destination], or `Towards <destination>` for a tour that doesn't
/// reach it ([reaches] false), never as if it reached the summit.
String tourCardTitle(String destination, {required bool reaches, required bool italian}) =>
    reaches ? destination : '${italian ? 'Verso' : 'Towards'} $destination';

/// Human-readable surface/grade from a route; retain official CAI/SAC codes.
String routeGradeLabel(String? code, {required bool italian}) {
  final labels = switch (code) {
    null || '' || 'unknown' => ('Not graded', 'Non classificato'),
    'road' => ('Road', 'Strada'),
    'track' => ('Track', 'Strada forestale o agricola'),
    'path' => ('Path', 'Sentiero'),
    'hiking' => ('Hiking', 'Escursionismo'),
    'mountain_hiking' => ('Mountain hiking', 'Escursionismo di montagna'),
    'demanding_mountain_hiking' => (
      'Demanding mountain hiking',
      'Escursionismo di montagna impegnativo',
    ),
    'alpine_hiking' => ('Alpine hiking', 'Escursionismo alpino'),
    'demanding_alpine_hiking' => ('Demanding alpine hiking', 'Escursionismo alpino impegnativo'),
    'difficult_alpine_hiking' => ('Difficult alpine hiking', 'Escursionismo alpino difficile'),
    final String code => (code, code),
  };
  return italian ? labels.$2 : labels.$1;
}

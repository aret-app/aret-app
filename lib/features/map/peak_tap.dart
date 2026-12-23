/// A peak tapped on the map, matched to the place catalogue so its tours can be asked for.
library;

import 'package:maplibre_gl/maplibre_gl.dart';

import '../../api/generated/aret_api.dart';
import 'place_search_field.dart';
import 'route_flow.dart';

/// How far a catalogue peak may be from the basemap's label for the same summit: both come from
/// OpenStreetMap, but the basemap places labels from its own copy.
const peakMatchM = 300.0;

/// A peak label from the basemap: its name and where it is.
typedef TappedPeak = ({String name, LatLng at});

/// The first named peak among rendered features (`queryRenderedFeatures`), or null.
TappedPeak? peakFromFeatures(List<Object?> features) {
  for (final feature in features) {
    if (feature case {
      'properties': final Map<Object?, Object?> properties,
      'geometry': {'type': 'Point', 'coordinates': [final num lon, final num lat, ...]},
    }) {
      final name = properties['name'];
      if (name is String && name.trim().length >= 2) {
        return (name: name.trim(), at: LatLng(lat.toDouble(), lon.toDouble()));
      }
    }
  }
  return null;
}

/// The catalogue peak for [peak]: searched by name with the places nearest to it first (many
/// peaks share a name), then [matchingPeak].
Future<PlaceHit?> findPeak(AretApi api, TappedPeak peak) async {
  final answer = await api.places.searchPlaces(
    q: peak.name,
    limit: 10,
    near: placeSearchNear(peak.at),
  );
  return matchingPeak(answer.places, peak);
}

/// The catalogue peak among [hits] closest to [peak], if within [peakMatchM].
PlaceHit? matchingPeak(List<PlaceHit> hits, TappedPeak peak) {
  PlaceHit? best;
  var bestM = peakMatchM;
  for (final hit in hits) {
    if (hit.kind != 'peak' || hit.position.length < 2) continue;
    final at = LatLng(hit.position[1].toDouble(), hit.position[0].toDouble());
    final metres = metresBetween(at, peak.at);
    if (metres <= bestM) {
      best = hit;
      bestM = metres;
    }
  }
  return best;
}

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/features/map/peak_tap.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

PlaceHit _hit(String id, String kind, double lon, double lat) =>
    PlaceHit(id: id, kind: kind, type: kind, name: 'Etna', position: [lon, lat], score: 1);

void main() {
  test('reads the first named peak among rendered features', () {
    final peak = peakFromFeatures([
      {
        'properties': <String, Object?>{},
        'geometry': {
          'type': 'Point',
          'coordinates': [1, 2],
        },
      },
      {
        'properties': {'name': ' Etna ', 'ele': 3357},
        'geometry': {
          'type': 'Point',
          'coordinates': [14.994, 37.751],
        },
      },
    ]);
    expect(peak?.name, 'Etna');
    expect(peak?.at.latitude, closeTo(37.751, 1e-9));
    expect(peak?.at.longitude, closeTo(14.994, 1e-9));
    expect(peakFromFeatures(const []), isNull);
  });

  test('matches the catalogue peak at the same spot, not a namesake elsewhere', () {
    const tapped = (name: 'Etna', at: LatLng(37.751, 14.994));
    final hits = [
      _hit('far', 'peak', 14.289, 41.237), // Monte Etna in Campania, 400 km away
      _hit('village', 'settlement', 14.994, 37.751), // not a peak
      _hit('summit', 'peak', 14.9941, 37.7512), // ~25 m away
    ];
    expect(matchingPeak(hits, tapped)?.id, 'summit');
    expect(matchingPeak([hits.first], tapped), isNull);
  });
}

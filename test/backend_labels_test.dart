import 'dart:convert';
import 'dart:io';

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/features/map/prebuilt_route.dart';
import 'package:aret/features/plan/planner.dart';
import 'package:aret/features/route/backend_labels.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

void main() {
  test('says where a place is with what is known', () {
    expect(
      placeAreaLabel(
        const PlaceArea(
          comune: 'Stazzema',
          province: 'Lucca',
          provinceCode: 'LU',
          region: 'Toscana',
        ),
      ),
      'Stazzema (LU) · Toscana',
    );
    expect(placeAreaLabel(const PlaceArea(region: 'Toscana')), 'Toscana');
    // Valle d'Aosta has no province
    expect(
      placeAreaLabel(const PlaceArea(comune: 'Courmayeur', region: "Valle d'Aosta")),
      "Courmayeur · Valle d'Aosta",
    );
    expect(
      placeAreaLabel(const PlaceArea(province: 'Lucca', provinceCode: 'LU', region: 'Toscana')),
      'Lucca (LU) · Toscana',
    );
    expect(placeAreaLabel(const PlaceArea()), isNull);
    expect(placeAreaLabel(null), isNull);
  });

  test('localizes a generated backend tour in list and detail from the same fields', () {
    final list = ToursAnswer.fromJson(
      jsonDecode(File('test/fixtures/tours_answer.json').readAsStringSync())
          as Map<String, Object?>,
    );
    final detail = TourDetailAnswer.fromJson(
      jsonDecode(File('test/fixtures/tour_detail_answer.json').readAsStringSync())
          as Map<String, Object?>,
    );
    final tour = list.tours.first;
    String title(bool italian) => catalogueTourTitle(
      title: tour.title,
      destination: list.place.name,
      start: tour.start.name,
      startKind: tour.start.kind.toJson(),
      italian: italian,
    );
    expect(title(false), 'Pania della Croce from car park near Foce del Piglionico');
    expect(title(true), 'Pania della Croce da parcheggio vicino a Foce del Piglionico');
    expect(
      catalogueTourTitle(
        title: detail.tour.title,
        destination: detail.place.name,
        start: detail.tour.start.name,
        startKind: detail.tour.start.kind.toJson(),
        italian: true,
      ),
      title(true),
    );
  });

  test('does not rewrite an authored itinerary title or an official place name', () {
    expect(
      catalogueTourTitle(
        title: 'Via Normale Pania della Croce',
        destination: 'Pania della Croce',
        start: 'Foce del Piglionico',
        startKind: 'village',
        italian: true,
      ),
      'Via Normale Pania della Croce',
    );
    expect(placeDisplayName('Rifugio Rossi', 'hut', italian: false), 'Rifugio Rossi');
    expect(placeKindLabel('hut', italian: true), 'Rifugio');
    expect(placeKindLabel('hut', italian: false), 'Mountain hut');
    expect(routeGradeLabel('track', italian: true), 'Strada forestale o agricola');
    expect(routeGradeLabel('EE', italian: false), 'EE');
  });

  test('planner title and tile labels follow the chosen language', () {
    const plan = PlannerState(
      points: [
        PlanPoint('Foce del Piglionico', LatLng(44, 10)),
        PlanPoint('Pania della Croce', LatLng(44.1, 10.1)),
      ],
      roundTrip: true,
    );
    expect(plan.title, 'Foce del Piglionico → Pania della Croce and back');
    expect(plan.displayTitle(italian: true), 'Foce del Piglionico → Pania della Croce e ritorno');
    const trail = PrebuiltRoute(
      osmId: 1,
      difficulty: 'EE',
      complete: true,
      lengthM: 1,
      network: 'rwn',
    );
    expect(trail.displayTitle(italian: true), 'Percorso senza nome');
    expect(trail.displayNetworkScope(italian: true), 'rete regionale');
  });
}

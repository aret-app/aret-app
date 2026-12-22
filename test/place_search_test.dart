// Search results say where each place is, so same-named places can be told apart.

import 'package:aret/app/providers.dart';
import 'package:aret/app/theme.dart';
import 'package:aret/features/map/place_search_field.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';

/// Two peaks called Monte Croce (one known down to its comune, one only by region), and a hut with
/// long names everywhere.
Map<String, Object?> monteCroceAnswer() => {
  'places': [
    {
      'id': 'node/1',
      'kind': 'peak',
      'type': 'peak',
      'name': 'Monte Croce',
      'ele': 1314,
      'position': [10.25, 44.0],
      'area': {
        'comune': 'Stazzema',
        'province': 'Lucca',
        'province_code': 'LU',
        'region': 'Toscana',
      },
      'score': 1.2,
    },
    {
      'id': 'node/2',
      'kind': 'peak',
      'type': 'peak',
      'name': 'Monte Croce',
      'ele': 808,
      'position': [11.1, 44.3],
      'area': {'region': 'Emilia-Romagna'},
      'score': 1.2,
    },
    {
      'id': 'node/3',
      'kind': 'hut',
      'type': 'alpine_hut',
      'name': 'Rifugio Monte Croce di Comelico al Passo di Monte Croce Carnico',
      'ele': 1360,
      'position': [12.9, 46.6],
      'area': {
        'comune': 'San Giorgio di Valle Venosta e Sesto in Pusteria',
        'province': 'Bolzano',
        'province_code': 'BZ',
        'region': 'Trentino-Alto Adige',
      },
      'score': 0.9,
    },
    {
      'id': 'node/4',
      'kind': 'peak',
      'type': 'peak',
      'name': 'Monte Croce di Ferro',
      'position': [7.0, 45.9],
      'score': 0.8,
    },
  ],
  'data': {'attribution': '© OpenStreetMap contributors', 'license': 'ODbL-1.0'},
};

/// The search field over [answer], with "monte croce" typed and the results shown.
Future<void> pumpSearch(WidgetTester tester, Map<String, Object?> answer) async {
  final api = FakeApi({'/api/places/v1/places': (_) => (status: 200, body: answer)});
  await tester.pumpWidget(
    ProviderScope(
      overrides: [dioProvider.overrideWithValue(api.dio())],
      child: MaterialApp(
        theme: lightTheme(),
        darkTheme: darkTheme(),
        home: Scaffold(
          body: SingleChildScrollView(child: PlaceSearchField(onSelected: (_) {})),
        ),
      ),
    ),
  );
  await tester.enterText(find.byType(TextField), 'monte croce');
  await tester.pump(const Duration(milliseconds: 310));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('same-named places are told apart by comune, province and region', (tester) async {
    await pumpSearch(tester, monteCroceAnswer());
    expect(find.text('Monte Croce'), findsNWidgets(2));
    expect(find.text('Peak · 1314 m · Stazzema (LU) · Toscana'), findsOneWidget);
    expect(find.text('Peak · 808 m · Emilia-Romagna'), findsOneWidget, reason: 'region only');
    expect(find.text('Peak'), findsOneWidget, reason: 'nothing known: kind only, as before');
  });
}

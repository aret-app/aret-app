import 'package:aret/app/app.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/account/account.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_kratos.dart';

Future<void> pumpApp(WidgetTester tester, {Map<String, Object> saved = const {}}) async {
  SharedPreferences.setMockInitialValues(saved);
  final preferences = await SharedPreferences.getInstance();
  // The map needs a platform view, so tests open on "Me"
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        // A signed-out Kratos and no secure storage: no network or plugins in tests
        dioProvider.overrideWithValue(FakeKratos().api.dio()),
        sessionStoreProvider.overrideWithValue(MemorySessionStore()),
      ],
      child: const AretApp(initialLocation: '/me'),
    ),
  );
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('a dev build says so and shows the developer tools', (tester) async {
    await pumpApp(tester);
    expect(find.text('Aret Dev'), findsOneWidget);
    expect(find.byWidgetPredicate((w) => w is Banner && w.message == 'DEV'), findsOneWidget);
    expect(find.text('Developer tools'), findsOneWidget);
    expect(find.textContaining('Backend: http://127.0.0.1:8080'), findsOneWidget);
    expect(find.text('Log in'), findsOneWidget);
    expect(find.text('Create an account'), findsOneWidget);
  });

  testWidgets('has the four sections', (tester) async {
    await pumpApp(tester);
    for (final label in ['Map', 'Plan', 'Record', 'Me']) {
      expect(find.text(label), findsWidgets);
    }
    // Map and Plan need a platform view for the map, so the test switches to Record
    await tester.tap(find.text('Record'));
    await tester.pumpAndSettle();
    expect(find.textContaining('GPS in the background'), findsOneWidget);
  });

  testWidgets('the backend address can be changed and is remembered', (tester) async {
    await pumpApp(tester);
    await tester.enterText(find.byType(TextField), 'http://192.168.1.20:8080/');
    await tester.tap(find.text('Use this address'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Backend: http://192.168.1.20:8080'), findsOneWidget);

    await tester.enterText(find.byType(TextField), 'nonsense');
    await tester.tap(find.text('Use this address'));
    await tester.pumpAndSettle();
    expect(find.text('Not an http(s) address'), findsOneWidget);

    await tester.tap(find.text('Back to the build\'s'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Backend: http://127.0.0.1:8080'), findsOneWidget);
  });

  testWidgets('an address saved earlier is used at start', (tester) async {
    await pumpApp(tester, saved: {'dev.apiBaseUrl': 'https://beta.example.org'});
    expect(find.textContaining('Backend: https://beta.example.org'), findsOneWidget);
  });
}

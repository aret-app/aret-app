import 'package:aret/app/providers.dart';
import 'package:aret/features/plan/plan_screen.dart';
import 'package:aret/features/plan/planner.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import 'support/fake_api.dart';

void main() {
  testWidgets('a routing failure is visible even with the planner sheet collapsed', (tester) async {
    // Use MapLibre's desktop placeholder instead of a native map.
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final api = FakeApi({
      '/api/places/v1/plan': (_) => (status: 503, body: {'status': 503}),
    });
    final container = ProviderContainer.test(overrides: [dioProvider.overrideWithValue(api.dio())]);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: const MaterialApp(
          locale: Locale('it'),
          supportedLocales: [Locale('it')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: Scaffold(body: PlanScreen()),
        ),
      ),
    );
    expect(find.text('Cerca la partenza'), findsOneWidget);
    expect(find.text('Cerca l’arrivo'), findsOneWidget);
    await tester.tap(find.text('Scegli sulla mappa'));
    await tester.pumpAndSettle();
    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pumpAndSettle();
    final planner = container.read(plannerProvider.notifier);
    await planner.add(PlanPoint.picked(const LatLng(43.4765, 10.3619)));
    final planning = planner.add(PlanPoint.picked(const LatLng(43.4724, 10.3609)));
    await tester.pumpAndSettle();
    await planning;
    expect(api.requests.last.path, '/api/places/v1/plan');
    final error = find.text('Pianificazione non disponibile al momento. Riprova più tardi.');
    expect(error, findsOneWidget);
    expect(error.hitTestable(), findsOneWidget);
    planner.clear();
    await tester.pumpAndSettle();
    expect(error, findsNothing);
  });
}

import 'dart:math' show Point;

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/app/theme.dart';
import 'package:aret/features/map/aret_map.dart';
import 'package:aret/features/plan/plan_screen.dart';
import 'package:aret/features/plan/planner.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/recording/position.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';

void main() {
  test('a plan along a hike is kept by its trace: two loops from one car park, two slots', () {
    final route = PlanAnswer.fromJson(fixture('plan_answer')).route;
    const parking = LatLng(44.052598, 10.342544);
    const east = [parking, LatLng(44.0526, 10.35), LatLng(44.06, 10.35), parking];
    const west = [parking, LatLng(44.0526, 10.33), LatLng(44.06, 10.33), parking];
    final ref = planRecording(route, trace: east);
    expect(ref.kind, 'plan');
    expect(planRecording(route, trace: west).ref, isNot(ref.ref));
    expect(planRecording(route, trace: [...east]), ref, reason: 'the same hike again');
    expect(ref.ref, isNot(planRecording(route).ref), reason: 'not the plan of its ends');
    expect(planRecording(route).ref, planRef(route.points));
  });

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
    expect(
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Calcola percorso')).onPressed,
      isNull,
    );
    await tester.tap(find.text('Sulla mappa'));
    await tester.pumpAndSettle();
    final tap = tester.widget<AretMap>(find.byType(AretMap)).onTap!;
    tap(const Point(0, 0), const LatLng(43.4765, 10.3619));
    await tester.pumpAndSettle();
    expect(find.text('Tocca la mappa per scegliere l’arrivo'), findsOneWidget);
    tap(const Point(0, 0), const LatLng(43.4765, 10.3619));
    await tester.pumpAndSettle();
    expect(
      tester.widget<FilledButton>(find.widgetWithText(FilledButton, 'Calcola percorso')).onPressed,
      isNull,
    );
    await tester.ensureVisible(find.text('Annulla ultimo punto'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Annulla ultimo punto'));
    await tester.pumpAndSettle();
    expect(container.read(plannerProvider).points, hasLength(1));
    tap(const Point(0, 0), const LatLng(43.4724, 10.3609));
    await tester.pumpAndSettle();
    expect(api.requests.where((r) => r.path == '/api/places/v1/plan'), isEmpty);
    await tester.drag(find.byType(ListView), const Offset(0, 400));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Calcola percorso'));
    await tester.pumpAndSettle();
    final planner = container.read(plannerProvider.notifier);
    expect(api.requests.last.path, '/api/places/v1/plan');
    final error = find.text('Pianificazione non disponibile al momento. Riprova più tardi.');
    expect(error, findsOneWidget);
    expect(error.hitTestable(), findsOneWidget);
    planner.clear();
    await tester.pumpAndSettle();
    expect(error, findsNothing);
  });

  testWidgets(
    'the options are full rows: 48 px tall, toggled anywhere on them, state not by colour',
    (tester) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      tester.view.physicalSize = const Size(390, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final container = ProviderContainer.test(
        overrides: [dioProvider.overrideWithValue(FakeApi({}).dio())],
      );
      await tester.pumpWidget(
        UncontrolledProviderScope(
          container: container,
          child: MaterialApp(
            theme: lightTheme(),
            locale: const Locale('it'),
            supportedLocales: const [Locale('it')],
            localizationsDelegates: GlobalMaterialLocalizations.delegates,
            home: const Scaffold(body: PlanScreen()),
          ),
        ),
      );
      // The sheet grows to its full height
      await tester.drag(find.text('Scegli partenza e arrivo.'), const Offset(0, -600));
      await tester.pumpAndSettle();
      final options = find.text('Opzioni percorso');
      expect(tester.getSize(options.hitTestable()).width, greaterThan(200));
      final disclosure = find.ancestor(of: options, matching: find.byType(InkWell)).first;
      expect(tester.getSize(disclosure).height, greaterThanOrEqualTo(48));
      await tester.tap(options);
      await tester.pumpAndSettle();
      for (final (title, hint) in [
        ('Ritorna alla partenza', 'Da un altro sentiero, se disponibile'),
      ]) {
        final row = find.ancestor(of: find.text(title), matching: find.byType(SwitchListTile));
        final size = tester.getSize(row);
        expect(size.height, greaterThanOrEqualTo(48), reason: title);
        expect(size.width, greaterThanOrEqualTo(300), reason: title);
        bool on() => tester.widget<SwitchListTile>(row).value;
        expect(on(), isFalse, reason: title);
        expect(
          tester.getSemantics(row),
          isSemantics(hasToggledState: true, isToggled: false),
          reason: title,
        );
        // Not the switch: its explanation, at the row's other end
        await tester.tap(find.text(hint));
        await tester.pumpAndSettle();
        expect(on(), isTrue, reason: title);
        expect(tester.getSemantics(row), isSemantics(isToggled: true), reason: title);
        // On and off differ by the thumb's icon, not by colour alone
        expect(
          find.descendant(of: row, matching: find.byType(Switch)),
          findsOneWidget,
          reason: title,
        );
      }
      expect(container.read(plannerProvider).roundTrip, isTrue);
      for (final limit in [1, 2, 3, 4, 5, null]) {
        final field = find.text('Difficoltà massima');
        await tester.ensureVisible(field);
        await tester.pumpAndSettle();
        await tester.tap(field);
        await tester.pumpAndSettle();
        expect(find.byType(Dialog), findsNothing);
        final choices = find.byKey(const ValueKey('difficulty-picker'));
        final current = container.read(plannerProvider).maxSac;
        final active = find.text(current == null ? 'Qualsiasi difficoltà' : 'T$current');
        expect(tester.getSemantics(active), isSemantics(isSelected: true, isButton: true));
        expect(find.descendant(of: choices, matching: find.byIcon(Icons.check)), findsOneWidget);
        final option = find.descendant(
          of: choices,
          matching: find.text(limit == null ? 'Qualsiasi difficoltà' : 'T$limit'),
        );
        await tester.ensureVisible(option);
        await tester.pumpAndSettle();
        await tester.tap(option);
        await tester.pumpAndSettle();
        expect(find.text('T1'), findsNothing);
        expect(container.read(plannerProvider).request().maxSac, limit);
      }
      final thumb = lightTheme().switchTheme.thumbIcon!;
      expect(thumb.resolve({WidgetState.selected})?.icon, Icons.check);
      expect(thumb.resolve({})?.icon, Icons.close);
    },
  );

  testWidgets('Ripeti\'s plan along a hike shows as the plan, ready to start', (tester) async {
    debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
    addTearDown(() => debugDefaultTargetPlatformOverride = null);
    tester.view.physicalSize = const Size(390, 1600);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('app.aret/free_recording');
    messenger.setMockMethodCallHandler(
      channel,
      (call) async => switch (call.method) {
        'status' => {'recording': false, 'points': 0},
        'list' => <Object>[],
        _ => null,
      },
    );
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.setMockInitialValues({'recording.sync': false});
    final api = FakeApi({
      '/api/places/v1/plan/trace': (_) => (status: 200, body: fixture('plan_answer')),
    });
    final container = ProviderContainer.test(
      overrides: [
        dioProvider.overrideWithValue(api.dio()),
        sharedPreferencesProvider.overrideWithValue(await SharedPreferences.getInstance()),
        freeRecordingSupportedProvider.overrideWithValue(true),
      ],
    );
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: container,
        child: MaterialApp(
          theme: lightTheme(),
          locale: const Locale('it'),
          supportedLocales: const [Locale('it')],
          localizationsDelegates: GlobalMaterialLocalizations.delegates,
          home: const Scaffold(body: PlanScreen()),
        ),
      ),
    );
    const start = LatLng(44.052598, 10.342544);
    final planning = container.read(plannerProvider.notifier).loadTrace(const [
      start,
      LatLng(44.0388, 10.3324),
      LatLng(44.034456, 10.324105),
    ]);
    // The hiker is at the start
    container.read(userPositionProvider.notifier).update(start);
    // The plan, then the weather's request it starts (a 404 here)
    for (var i = 0; i < 3; i++) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump(const Duration(milliseconds: 500));
    }
    await planning;
    await tester.drag(find.text('Pianifica').first, const Offset(0, -600));
    await tester.pump(const Duration(seconds: 1));
    expect(api.requests.first.path, '/api/places/v1/plan/trace');
    expect(find.textContaining('Percorso dalla tua escursione.'), findsOneWidget);
    expect(find.text('Percorso dalla tua escursione'), findsOneWidget, reason: 'card');
    expect(find.textContaining('Partenza · '), findsOneWidget);
    expect(find.textContaining('Arrivo · '), findsOneWidget);
    final inizia = find.widgetWithText(FilledButton, 'Inizia');
    await tester.ensureVisible(inizia);
    await tester.pump(const Duration(seconds: 1));
    expect(tester.widget<FilledButton>(inizia).onPressed, isNotNull);
  });
}

// Every screen that can render without a map, at phone, landscape, tablet and desktop sizes, with
// normal and doubled text (accessibility setting): no overflow anywhere. A layout error fails the
// test by itself.

import 'dart:convert';

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/app.dart';
import 'package:aret/app/config.dart';
import 'package:aret/app/map_with_panel.dart';
import 'package:aret/app/minimal.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/app/theme.dart';
import 'package:aret/features/account/account.dart';
import 'package:aret/features/map/aret_map.dart';
import 'package:aret/features/map/explore.dart';
import 'package:aret/features/map/layer_toggles.dart';
import 'package:aret/features/map/map_screen.dart';
import 'package:aret/features/map/map_sources.dart';
import 'package:aret/features/plan/planner.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/recording/recording_widgets.dart';
import 'package:aret/features/route/route_card.dart';
import 'package:aret/features/route/route_view.dart';
import 'package:aret/features/tracks/tracks.dart';
import 'package:aret/features/tracks/tracks_screen.dart';
import 'package:aret/features/weather/radar.dart';
import 'package:aret/features/weather/radar_bar.dart';
import 'package:aret/features/weather/rain_along_the_way.dart';
import 'package:flutter/rendering.dart' show RenderParagraph;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart' show LatLng, MapLibrePlatform;
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'map_controls_test.dart' show RecordingCamera, mapReady;
import 'minimal_map_test.dart' show MapSurface;
import 'near_tours_test.dart' show nearToursAnswer, pania;
import 'place_search_test.dart'
    show monteCroceAnswer, pumpMapSearch, pumpSearch, scrollToTheLastResult;
import 'radar_test.dart' show lastFrames, radarAt;
import 'route_rain_test.dart' show openPage, pickWeatherDay, openDepartures;
import 'support/fake_api.dart';
import 'support/fake_kratos.dart';
import 'tracks_test.dart' show summary;

/// Small phones (an iPhone SE, a typical small Android), phone, a short browser window (phones are
/// portrait-only), tablet, desktop.
const sizes = [
  Size(320, 568),
  Size(360, 640),
  Size(390, 844),
  Size(844, 390),
  Size(1024, 768),
  Size(1440, 900),
];
const textScales = [1.0, 2.0];

void main() {
  void atEverySize(String name, Future<void> Function(WidgetTester tester) body) {
    for (final size in sizes) {
      for (final scale in textScales) {
        for (final brightness in Brightness.values) {
          testWidgets(
            '$brightness $name at ${size.width.round()}×${size.height.round()}, text ×$scale',
            (tester) async {
              tester.platformDispatcher.platformBrightnessTestValue = brightness;
              addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
              tester.view.physicalSize = size;
              tester.view.devicePixelRatio = 1;
              tester.platformDispatcher.textScaleFactorTestValue = scale;
              addTearDown(tester.view.reset);
              addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
              await body(tester);
            },
          );
        }
      }
    }
  }

  Future<void> app(
    WidgetTester tester,
    String location, {
    bool signedIn = false,
    FakeKratos? kratos,
  }) async {
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          // Shows what only recording phones have (the sync switch on Me)
          freeRecordingSupportedProvider.overrideWithValue(true),
          dioProvider.overrideWithValue(((kratos ?? FakeKratos())..signedIn = signedIn).api.dio()),
          sessionStoreProvider.overrideWithValue(
            MemorySessionStore()..token = signedIn ? 'token-1' : null,
          ),
        ],
        child: AretApp(initialLocation: location),
      ),
    );
    await tester.pumpAndSettle();
  }

  /// On phones the map runs under the floating navigation bar: [targets] (a page's scrolling
  /// area, the buttons over the map) end above it.
  void clearOfBar(WidgetTester tester, List<Finder> targets) {
    if (tester.view.physicalSize.width >= wideLayout) return;
    final bar = tester.getRect(find.byKey(const ValueKey('navigation-footer'))).top;
    for (final target in targets) {
      expect(tester.getRect(target.first).bottom, lessThanOrEqualTo(bar + .01), reason: '$target');
    }
  }

  // Signed out: the pages open without a login
  for (final location in ['/login', '/register', '/recover', '/verify', '/dev']) {
    atEverySize(location, (tester) => app(tester, location));
  }
  atEverySize('/me signed in', (tester) async {
    await app(tester, '/me', signedIn: true);
    for (final section in ['Account', 'Language', 'Sync', 'Sources and credits']) {
      await tester.ensureVisible(find.text(section));
      await tester.pumpAndSettle();
      await tester.tap(find.text(section));
      await tester.pumpAndSettle();
    }
    clearOfBar(tester, [find.byType(Scrollable).first]);
  });
  atEverySize('/me/username signed in', (tester) async {
    await app(tester, '/me/username', signedIn: true);
    clearOfBar(tester, [find.byType(Scrollable).first]);
  });

  /// The phone's recorder with one hike stopped to finish later (a long title) and one running.
  void recorder() {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('app.aret/free_recording');
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return {'recording': true, 'points': 2, 'id': 'run', 'title': 'Escursione del 20 dic'};
        case 'list':
          return [
            {
              'id': 'd',
              'title': 'Pania della Croce da Col di Favilla per il Sentiero 7 e la Foce di Mosceta',
              'started': 1765353600.0,
              'seconds': 1500.0,
              'points': 3,
              'completed': false,
            },
          ];
        case 'points':
          if ((call.arguments as Map)['from'] != 0) return <Object>[];
          return [
            {'lat': 44.0, 'lon': 10.0, 'elevation': 1000.0, 'speed': 1.0, 'time': 1765353600.0},
            {'lat': 44.009, 'lon': 10.0, 'elevation': 1100.0, 'time': 1765354200.0},
            {'lat': 44.018, 'lon': 10.0, 'elevation': 1050.0, 'time': 1765355100.0},
          ];
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
  }

  atEverySize('/tracks signed in', (tester) async {
    recorder();
    final kratos = FakeKratos();
    kratos.api.routes['/api/tracks/v1/tracks'] = (_) => (
      status: 200,
      body: {
        'items': [summary('t1', 'Procinto', '09-02')],
        'next_cursor': 'c1',
      },
    );
    await app(tester, '/tracks', signedIn: true, kratos: kratos);
    // The account's list arrives after the login's round trips
    for (var waited = 0; waited < 5000; waited += 20) {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 20)));
      await tester.pumpAndSettle();
      if (find.byType(LinearProgressIndicator).evaluate().isEmpty) break;
    }
    await tester.scrollUntilVisible(
      find.text('Procinto'),
      200,
      scrollable: find.descendant(of: find.byType(TracksScreen), matching: find.byType(Scrollable)),
    );
    expect(find.byType(ActivityCard), findsWidgets);
    expect(find.byIcon(Icons.delete_outline), findsWidgets, reason: 'on the stopped hikes');
    clearOfBar(tester, [find.byType(Scrollable).first]);
  });

  atEverySize('activity cards of every kind: one size, one layout', (tester) async {
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('app.aret/free_recording');
    messenger.setMockMethodCallHandler(channel, (call) async {
      switch (call.method) {
        case 'status':
          return {'recording': true, 'points': 2, 'id': 'run', 'title': 'Escursione del 24 dic'};
        case 'points':
          if ((call.arguments as Map)['id'] == 'zero' || (call.arguments as Map)['from'] != 0) {
            return <Object>[];
          }
          return [
            {'lat': 44.0, 'lon': 10.0, 'elevation': 1000.0, 'time': 1765353600.0},
            {'lat': 44.009, 'lon': 10.0, 'elevation': 1100.0, 'time': 1765354200.0},
          ];
      }
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    LocalRecording phone(String id, String title, {String? kind, bool completed = true}) =>
        LocalRecording.fromMap({
          'id': id,
          'title': title,
          'started': 1765353600.0,
          'seconds': 600.0,
          'points': id == 'zero' ? 0 : 2,
          'completed': completed,
          if (kind != null) 'route': {'kind': kind, 'ref': '1'},
        });
    TrackSummary account(String id, String title, {String? kind}) => TrackSummary.fromJson({
      ...summary(id, title, '12-10'),
      if (kind != null) 'route': {'kind': kind, 'ref': '1'},
    });
    // A long name from search, kept by an older recording
    const long = 'Verso Pania Secca da Parcheggio vicino a Foce del Piglionico';
    final started = DateTime.utc(2025, 12, 10, 8);
    final cards = [
      const ActivityCard.running(id: 'run', title: 'Escursione del 24 dic'),
      ActivityCard(Activity(id: 'free', started: started, local: phone('free', 'Free hike'))),
      ActivityCard(
        Activity(
          id: 'tour',
          started: started,
          local: phone('tour', long, kind: 'tour'),
        ),
      ),
      ActivityCard(
        Activity(
          id: 'trail',
          started: started,
          local: phone('trail', 'Sentiero 7', kind: 'route', completed: false),
        ),
      ),
      ActivityCard(
        Activity(
          id: 'plan',
          started: started,
          local: phone('plan', 'Piano', kind: 'plan'),
          remote: account('plan', 'Piano', kind: 'plan'),
        ),
      ),
      ActivityCard(
        Activity(
          id: 'acct',
          started: started,
          remote: account('acct', 'Procinto', kind: 'tour'),
        ),
      ),
      ActivityCard(Activity(id: 'acct2', started: started, remote: account('acct2', ''))),
      ActivityCard(Activity(id: 'zero', started: started, local: phone('zero', 'No points'))),
    ];
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          freeRecordingSupportedProvider.overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: lightTheme(),
          darkTheme: darkTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              padding: const EdgeInsets.all(16),
              child: Center(
                child: ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 640),
                  child: Column(children: cards),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    Rect within(Finder card, Finder part) {
      final rect = tester.getRect(find.descendant(of: card, matching: part).first);
      return rect.shift(-tester.getTopLeft(card));
    }

    final found = find.byType(ActivityCard);
    expect(found, findsNWidgets(cards.length));
    final first = found.at(1);
    for (var i = 0; i < cards.length; i++) {
      final card = found.at(i);
      expect(tester.getSize(card), tester.getSize(first), reason: 'card $i');
      // The title, the metrics and the delete button in the same places
      // A title is as wide as its text, on one line
      final title = within(card, find.byType(Text));
      expect(
        (title.topLeft, title.height),
        (within(first, find.byType(Text)).topLeft, within(first, find.byType(Text)).height),
        reason: 'card $i',
      );
      expect(within(card, find.byType(MetricStrip)), within(first, find.byType(MetricStrip)));
      if (i > 0) {
        expect(within(card, find.byType(IconButton)), within(first, find.byType(IconButton)));
      }
    }
    expect(find.descendant(of: found.first, matching: find.byType(IconButton)), findsNothing);
    // The long name: one line, cut short on a phone
    final title = tester.renderObject<RenderParagraph>(
      find.descendant(of: find.text(long), matching: find.byType(RichText)),
    );
    expect(title.maxLines, 1);
    if (tester.view.physicalSize.width < 800) expect(title.didExceedMaxLines, isTrue);
  });

  atEverySize('a hike\'s numbers in the panel', (tester) async {
    recorder();
    SharedPreferences.setMockInitialValues({});
    final preferences = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          sharedPreferencesProvider.overrideWithValue(preferences),
          freeRecordingSupportedProvider.overrideWithValue(true),
        ],
        child: MaterialApp(
          theme: lightTheme(),
          darkTheme: darkTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: TrackDetailPanel(id: 'd', onMark: (_) {}),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Resume'), findsOneWidget);
    expect(find.text('Repeat'), findsOneWidget);
    expect(find.byTooltip('Manage activity'), findsOneWidget);
    // The confirmation, with the hike's long name and where it goes from
    await tester.ensureVisible(find.text('Delete'));
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('Delete activity?'), findsOneWidget);
    expect(find.text('It will be removed from this iPhone.'), findsOneWidget);
    await tester.ensureVisible(find.text('Cancel'));
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
  });

  atEverySize('a tour and a plan with the map buttons, panel raised and folded', (tester) async {
    final create = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = create);
    // No travelling dots on the route: the test can settle
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    final kratos = FakeKratos();
    kratos.api.routes.addAll({
      '/api/places/v1/tours': (_) => (status: 200, body: fixture('tours_answer')),
      '/api/places/v1/tours/detail': (_) => (status: 200, body: fixture('tour_detail_answer')),
      '/api/places/v1/plan': (_) => (status: 200, body: fixture('plan_answer')),
      '/api/weather/v1/route': (_) => (status: 200, body: fixture('route_rain_answer')),
      // No banner about an unreachable backend over the map
      '/api/places/health': (_) => (status: 200, body: {'status': 'ok'}),
    });
    await app(tester, '/map', signedIn: true, kratos: kratos);
    Future<void> settle() async {
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 150)));
      await tester.pumpAndSettle();
    }

    Future<void> raiseAndFold() async {
      final sheet = find.byType(DraggableScrollableSheet);
      if (sheet.evaluate().isEmpty) return;
      final controller = tester.widget<DraggableScrollableSheet>(sheet).controller!;
      for (final size in [1.0, 0.0]) {
        controller.jumpTo(size);
        await settle();
        // Raised as far as it goes, the panel never covers more than half the window
        expect(controller.size, lessThanOrEqualTo(.50 + 1e-9));
        // The map's buttons (or their menu) and the credits stay whole and tappable
        final menu = find.byTooltip('Layers and view').hitTestable();
        for (final control in [
          if (menu.evaluate().isEmpty) ...[
            'Relief',
            'Routes',
            'Fit the route',
          ] else
            'Layers and view',
        ]) {
          expect(find.byTooltip(control).hitTestable(), findsOneWidget, reason: control);
        }
        final credits = find.descendant(
          of: find.byType(MapSources),
          matching: find.byType(TextButton),
        );
        expect(credits.hitTestable(), findsOneWidget);
        final action = find.byKey(const ValueKey('route-action'));
        clearOfBar(tester, [
          credits,
          if (menu.evaluate().isEmpty) find.byTooltip('Relief') else menu,
          if (action.evaluate().isNotEmpty)
            find.descendant(of: action, matching: find.byType(FilledButton)),
        ]);
        // Where the buttons fold into one, their menu opened
        if (menu.evaluate().isNotEmpty) {
          await tester.tap(menu);
          await settle();
          expect(find.text('Relief'), findsOneWidget);
          clearOfBar(tester, [find.text('Relief')]);
          await tester.tapAt(const Offset(4, 200));
          await settle();
        }
      }
    }

    final scope = ProviderScope.containerOf(tester.element(find.byType(AretApp)));
    final explore = scope.read(exploreProvider.notifier);
    final tours = fixture('tours_answer');
    explore.select(
      PlaceHit.fromJson({...tours['place']! as Map<String, Object?>, 'type': 'peak', 'score': 1}),
    );
    await tester.runAsync(explore.loadTours);
    final first = scope.read(exploreProvider).tours!.value!.tours.first;
    await tester.runAsync(() => explore.openTour(first));
    await settle();
    // The fit button shows once the map is ready
    await mapReady(tester, RecordingCamera());
    await settle();
    expect(tester.widget<LayerToggles>(find.byType(LayerToggles)).onFit, isNotNull);
    await raiseAndFold();
    final planner = scope.read(plannerProvider.notifier);
    await tester.runAsync(() => planner.add(PlanPoint.picked(const LatLng(43.4765, 10.3619))));
    await tester.runAsync(() => planner.add(PlanPoint.picked(const LatLng(43.4724, 10.3609))));
    await tester.tap(find.text('Plan').last);
    await settle();
    await mapReady(tester, RecordingCamera());
    await settle();
    expect(tester.widget<LayerToggles>(find.byType(LayerToggles)).onFit, isNotNull);
    await raiseAndFold();
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(milliseconds: 200));
  });

  atEverySize('the map buttons folded into one, their menu open', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        child: MaterialApp(
          theme: lightTheme(),
          darkTheme: darkTheme(),
          home: Scaffold(
            body: SafeArea(
              child: Align(
                alignment: Alignment.topRight,
                child: Padding(
                  padding: const EdgeInsets.all(11),
                  child: LayerToggles(layout: TogglesLayout.collapsed, onFit: () {}),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Layers and view'));
    await tester.pumpAndSettle();
    // The last item, scrolled to where text x2 needs it
    await tester.ensureVisible(find.text('Fit the route'));
    await tester.pumpAndSettle();
    expect(find.text('Fit the route').hitTestable(), findsOneWidget);
  });

  atEverySize('a past hike\'s detail with its still map', (tester) async {
    recorder();
    final create = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = create);
    // No travelling dots on the hike's line: the test can settle
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    await app(tester, '/tracks/d', signedIn: true);
    clearOfBar(tester, [find.byType(Scrollable).first]);
    expect(find.byType(AretMap), findsOneWidget);
    expect(find.text('Sources'), findsOneWidget);
    expect(find.byTooltip('Relief'), findsNothing);
    expect(find.bySemanticsLabel('My location'), findsNothing);
  });

  atEverySize('finish recording with and without a fix', (tester) async {
    final name = TextEditingController(text: 'Monte');
    addTearDown(name.dispose);
    for (final empty in [true, false]) {
      await tester.pumpWidget(
        MaterialApp(
          theme: lightTheme(),
          darkTheme: darkTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: FinishPanel(
                empty: empty,
                fixes: const [],
                name: name,
                suggested: true,
                onSave: () {},
                onLater: () {},
                onCancel: () {},
                onDiscard: () {},
              ),
            ),
          ),
        ),
      );
      expect(find.text(empty ? 'No GPS track' : 'Finished?'), findsOneWidget);
    }
  });
  atEverySize('the name dialog after a completed hike', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme(),
        darkTheme: darkTheme(),
        home: Builder(
          builder: (context) => TextButton(
            onPressed: () => askHikeName(
              context,
              'Pania della Croce da Col di Favilla per il Sentiero 7 e la Foce di Mosceta',
            ),
            child: const Text('Name'),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Name'));
    await tester.pumpAndSettle();
    expect(find.text('Rename activity'), findsOneWidget);
    // With its error too
    await tester.enterText(find.byType(TextField), '');
    await tester.pumpAndSettle();
    expect(find.text('Enter a name.'), findsOneWidget);
  });

  atEverySize('a tour card in the panel', (tester) async {
    final route = RouteView.fromTour(TourDetailAnswer.fromJson(fixture('tour_detail_answer')).tour);
    // The panel's width: the whole phone, or the side panel on wide screens
    await tester.pumpWidget(
      MaterialApp(
        theme: lightTheme(),
        darkTheme: darkTheme(),
        home: Scaffold(
          body: SingleChildScrollView(
            child: RouteCard(route: route, credit: '© OpenStreetMap contributors', onMark: (_) {}),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Waypoints and details'));
    await tester.tap(find.text('Waypoints and details'));
    await tester.pumpAndSettle();
  });

  atEverySize('the tours coming closest to a place, in the panel', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [dioProvider.overrideWithValue(FakeApi({}).dio())],
        child: MaterialApp(
          theme: lightTheme(),
          darkTheme: darkTheme(),
          home: Scaffold(
            body: SingleChildScrollView(
              child: ToursPanel(
                place: pania,
                tours: AsyncData(ToursAnswer.fromJson(nearToursAnswer())),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('passes 650 m from the summit'), findsOneWidget);
  });

  atEverySize('search results with long names and where they are', (tester) async {
    await pumpSearch(tester, monteCroceAnswer());
    expect(find.textContaining('Stazzema (LU) · Toscana'), findsOneWidget);
  });

  atEverySize('20 search results over the map, scrolled to the last', (tester) async {
    await pumpMapSearch(tester);
    await scrollToTheLastResult(tester);
  });

  Future<void> weatherPage(
    WidgetTester tester, {
    required int days,
    Map<String, Object?>? rain,
  }) async {
    final route = RouteView.fromTour(TourDetailAnswer.fromJson(fixture('tour_detail_answer')).tour);
    final api = FakeApi({
      '/api/weather/v1/route': (_) => (
        status: 200,
        body:
            rain ??
            {
              ...fixture('route_rain_answer'),
              'stale': true,
              'alerts': [
                {
                  'date': '2026-12-02',
                  'zone': 'Serchio-Garfagnana-Lima',
                  'level': 'orange',
                  'storms': 'orange',
                  'floods': 'yellow',
                  'landslides': 'yellow',
                  'distance_m': 2300,
                },
              ],
            },
      ),
      '/api/weather/v1/route/days': (_) => days == 200
          ? (status: 200, body: daysFixture())
          : (status: days, body: {'title': 'Unavailable', 'status': days}),
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dioProvider.overrideWithValue(api.dio()),
          // The development build: the experimental suggestion box must fit too
          appConfigProvider.overrideWithValue(
            const AppConfig(
              flavor: Flavor.dev,
              apiBaseUrl: AppConfig.production,
              weatherAdvice: true,
            ),
          ),
        ],
        child: MaterialApp(
          theme: lightTheme(),
          darkTheme: darkTheme(),
          home: Scaffold(
            body: SingleChildScrollView(child: RainAlongTheWay(route: route)),
          ),
        ),
      ),
    );
    await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));
    await tester.pumpAndSettle();
    await tester.ensureVisible(find.text('Weather on route'));
    await openPage(tester);
  }

  atEverySize('the rain panel and its details', (tester) async {
    await weatherPage(tester, days: 200);
    await tester.ensureVisible(find.text('Sources and limits'));
    await tester.tap(find.text('Sources and limits'));
    await tester.pumpAndSettle();
    expect(find.textContaining('7 km grid'), findsOneWidget);
  });

  atEverySize('the next days: a day, its departures and the conditions', (tester) async {
    await weatherPage(tester, days: 200);
    await pickWeatherDay(tester, RouteDaysAnswer.fromJson(daysFixture()).days.last);
    await openDepartures(tester);
    final points = find.text('Point forecasts');
    await tester.ensureVisible(points);
    await tester.pumpAndSettle();
    await tester.tap(points);
    await tester.pumpAndSettle();
    expect(
      find.descendant(of: find.byType(BottomSheet), matching: find.text('High point')),
      findsOneWidget,
    );
    expect(find.textContaining(' → '), findsNWidgets(31));
  });

  atEverySize('the weather page and its card without a forecast', (tester) async {
    await weatherPage(
      tester,
      days: 503,
      rain: {...fixture('route_rain_answer'), 'status': 'unavailable', 'reason': 'budget'},
    );
    expect(find.text('Weather unavailable right now · try again later'), findsWidgets);
  });

  atEverySize('the radar card: known frames, unavailable to refresh, and its legend', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'radar.answer': jsonEncode(radarAt(lastFrames(12)))});
    final preferences = await SharedPreferences.getInstance();
    final api = FakeApi({
      '/api/weather/v1/radar': (_) => (status: 503, body: {'title': 'Unavailable', 'status': 503}),
    });
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          dioProvider.overrideWithValue(api.dio()),
          sharedPreferencesProvider.overrideWithValue(preferences),
        ],
        child: MaterialApp(
          theme: lightTheme(),
          darkTheme: darkTheme(),
          home: const Scaffold(
            body: MapWithPanel(map: SizedBox.expand(), focusOverlay: RadarFocus()),
          ),
        ),
      ),
    );
    final radar = ProviderScope.containerOf(tester.element(find.byType(RadarFocus)))
        .read(radarProvider.notifier);
    final loading = radar.load();
    await tester.pump(const Duration(seconds: 1));
    await loading;
    await tester.pumpAndSettle();
    expect(find.text('Retry'), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    await tester.ensureVisible(find.byTooltip('Intensity and sources'));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Intensity and sources'));
    await tester.pumpAndSettle();
    radar.hide();
  });
}

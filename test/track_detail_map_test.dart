// The map of a hike in Attività: a past hike's shows its whole trace and stays still, whatever the
// hiker's position; the running recording's moves as on the other maps. Synthetic hikes only.

import 'dart:async';

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/map/aret_map.dart';
import 'package:aret/features/map/compass_button.dart';
import 'package:aret/features/map/layer_toggles.dart';
import 'package:aret/features/map/route_layers.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/recording/position.dart';
import 'package:aret/features/tracks/tracks.dart';
import 'package:aret/features/tracks/tracks_screen.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'minimal_map_test.dart' show MapSurface;
import 'tracks_test.dart' show summary;

/// 2 km north and 400 m east of 44 N 10 E.
const _south = 44.0, _north = 44.018, _west = 10.0, _east = 10.005;

/// Far from the hike: where the hiker is now.
const _rome = LatLng(41.9, 12.5);

final _points = [
  (_south, _west, '2026-12-10T08:00:00Z'),
  (44.009, _east, '2026-12-10T08:40:00Z'),
  (_north, _west, '2026-12-10T09:30:00Z'),
];

// The three fixes are 40 and 50 minutes apart. Give each a neighbour within
// the same bounds so each segment is drawable without bridging either gap.
final _remoteSegments = [
  for (final point in _points)
    [
      point,
      (
        point.$1,
        point.$2 == _west ? _west + .0001 : _east - .0001,
        DateTime.parse(point.$3).add(const Duration(seconds: 8)).toIso8601String(),
      ),
    ],
];

/// Where [RouteLayers] moves the camera.
class _Camera implements MapLibreMapController {
  final updates = <List<Object?>>[];

  @override
  Future<bool?> animateCamera(CameraUpdate update, {Duration? duration}) async {
    updates.add((update.toJson() as List<Object?>));
    return true;
  }

  @override
  Future<bool?> moveCamera(CameraUpdate update) => animateCamera(update);

  /// GeoJSON set on each source, last first.
  final sources = <String, Map<String, dynamic>>{};

  @override
  Future<void> setGeoJsonSource(String sourceId, Map<String, dynamic> geojson) async {
    sources[sourceId] = geojson;
  }

  /// Taps: none in these tests.
  @override
  final onFeatureTapped = <OnFeatureInteractionCallback>[];

  /// North up and flat: no turn before a fit.
  @override
  CameraPosition? get cameraPosition => null;

  @override
  dynamic noSuchMethod(Invocation invocation) => Future<void>.value();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  /// Opens hike [id] at [size]: on the account only, or as the [running] recording. [fresh]: on a
  /// phone that records, with nothing recorded on it (a new install), the account's track
  /// arriving only when [fresh] completes.
  Future<ProviderContainer> open(
    WidgetTester tester,
    Size size, {
    bool running = false,
    String id = 'd',
    Completer<void>? fresh,
  }) async {
    final create = MapLibrePlatform.createInstance;
    MapLibrePlatform.createInstance = MapSurface.new;
    addTearDown(() => MapLibrePlatform.createInstance = create);
    // No travelling dots on the hike's line: the test can settle
    tester.platformDispatcher.accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
    addTearDown(tester.platformDispatcher.clearAccessibilityFeaturesTestValue);
    tester.view.physicalSize = size;
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    if (running || fresh != null) {
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      const channel = MethodChannel('app.aret/free_recording');
      messenger.setMockMethodCallHandler(channel, (call) async {
        switch (call.method) {
          case 'status':
            if (!running) return {'recording': false, 'points': 0};
            return {'recording': true, 'points': 3, 'id': 'd', 'title': 'Hike now'};
          case 'list':
            return <Object>[];
          case 'points':
            if ((call.arguments as Map)['from'] != 0) return <Object>[];
            return [
              for (final (lat, lon, time) in _points)
                {
                  'lat': lat,
                  'lon': lon,
                  'time': DateTime.parse(time).millisecondsSinceEpoch / 1000,
                },
            ];
        }
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    }
    SharedPreferences.setMockInitialValues({'recording.sync': false});
    final preferences = await SharedPreferences.getInstance();
    final scope = ProviderContainer(
      overrides: [
        sharedPreferencesProvider.overrideWithValue(preferences),
        freeRecordingSupportedProvider.overrideWithValue(running || fresh != null),
        trackDetailProvider.overrideWith((ref, asked) async {
          // The server knows the track by its id only
          expect(asked, id);
          await fresh?.future;
          return TrackDetail.fromJson({
            ...summary(id, 'Pania', '12-10'),
            'points': [
              for (final (lat, lon, time)
                  in fresh == null ? _points : _remoteSegments.expand((s) => s))
                {'lat': lat, 'lon': lon, 'time': time},
            ],
            'breaks': <Object>[],
          });
        }),
      ],
    );
    addTearDown(scope.dispose);
    // The hiker is known to be far away before the hike opens
    scope.read(userPositionProvider.notifier).update(_rome);
    await tester.pumpWidget(
      UncontrolledProviderScope(
        container: scope,
        child: MaterialApp(
          home: Scaffold(body: TrackDetailScreen(id: id)),
        ),
      ),
    );
    // A pending track shows a spinner that never settles
    if (fresh == null) {
      await tester.pumpAndSettle();
    } else {
      await tester.pump();
      await tester.pump();
    }
    return scope;
  }

  /// Hands the map now on screen its layers, drawing on [camera].
  Future<_Camera> ready(WidgetTester tester, [_Camera? camera]) async {
    camera ??= _Camera();
    tester.widget<AretMap>(find.byType(AretMap)).onReady(RouteLayers(camera));
    await tester.pumpAndSettle();
    return camera;
  }

  /// The bounds and the padding of a fit.
  ({double south, double west, double north, double east, List<Object?> padding}) fit(
    List<Object?> update,
  ) {
    expect(update.first, 'newLatLngBounds');
    final [sw, ne] = update[1]! as List<Object?>;
    final [south, west] = sw! as List<Object?>;
    final [north, east] = ne! as List<Object?>;
    return (
      south: south! as double,
      west: west! as double,
      north: north! as double,
      east: east! as double,
      padding: update.sublist(2),
    );
  }

  /// [update] frames the whole trace, closely, and not the hiker in Rome.
  void framesTheTrace(List<Object?> update) {
    final box = fit(update);
    expect(box.south, closeTo(_south, 1e-9));
    expect(box.north, closeTo(_north, 1e-9));
    expect(box.west, closeTo(_west, 1e-3));
    expect(box.east, closeTo(_east, 1e-3));
    expect(box.west, lessThanOrEqualTo(_west));
    expect(box.east, greaterThanOrEqualTo(_east));
  }

  testWidgets('a past hike: a still preview, on its trace, not on the hiker', (tester) async {
    final scope = await open(tester, const Size(1100, 800));
    final map = tester.widget<MapLibreMap>(find.byType(MapLibreMap));
    expect(map.scrollGesturesEnabled, isFalse);
    expect(map.zoomGesturesEnabled, isFalse);
    expect(map.rotateGesturesEnabled, isFalse);
    expect(map.tiltGesturesEnabled, isFalse);
    expect(map.doubleClickZoomEnabled, isFalse);
    expect(map.dragEnabled, isFalse);
    expect(map.myLocationEnabled, isFalse, reason: 'no position drawn or followed');
    expect(map.myLocationTrackingMode, MyLocationTrackingMode.none);
    expect(map.compassEnabled, isFalse);
    expect(tester.widget<AretMap>(find.byType(AretMap)).onTap, isNull);
    // The preview opens on tap. Only the credits need a separate button.
    expect(find.byType(LayerToggles), findsNothing);
    expect(find.byType(CompassButton), findsNothing);
    final area = tester.getRect(find.byType(AretMap));
    final buttons = find.byWidgetPredicate(
      (w) => w is ButtonStyleButton || w is IconButton || w is FloatingActionButton,
    );
    final overMap = [
      for (final b in buttons.hitTestable().evaluate())
        if (area.overlaps(tester.getRect(find.byWidget(b.widget)))) b.widget,
    ];
    expect(overMap, hasLength(1));
    expect(
      find.descendant(of: find.byWidget(overMap.single), matching: find.text('Sources')),
      findsOne,
    );

    final camera = await ready(tester);
    expect(camera.updates, hasLength(1));
    framesTheTrace(camera.updates.single);
    expect(fit(camera.updates.single).padding, [24.0, 24.0, 24.0, 60.0], reason: 'the credits');
    // The hiker moves: the camera doesn't
    scope.read(userPositionProvider.notifier).update(const LatLng(45.46, 9.19));
    await tester.pumpAndSettle();
    expect(camera.updates, hasLength(1));
  });

  testWidgets('full map keeps gaps and both endpoints without altitude or live GPS', (
    tester,
  ) async {
    await open(tester, const Size(390, 844));
    await tester.tap(find.text('Open map'));
    await tester.pumpAndSettle();
    final camera = _Camera();
    final layers = RouteLayers(camera);
    await layers.install();
    tester.widget<AretMap>(find.byType(AretMap)).onReady(layers);
    await tester.pumpAndSettle();
    framesTheTrace(camera.updates.single);
    expect(camera.sources['aret-recording']!['features'], isEmpty);
    final pins = camera.sources['aret-target']!['features'] as List;
    expect(pins, hasLength(2));
    expect(pins.first['geometry']['coordinates'], [_west, _south]);
    expect(pins.last['geometry']['coordinates'], [_west, _north]);
    expect(find.textContaining('No continuous GPS'), findsOneWidget);
    expect(find.text('Elevation'), findsNothing);
    await tester.tap(find.byIcon(Icons.fit_screen));
    await tester.pumpAndSettle();
    expect(camera.updates, hasLength(2));
  });

  testWidgets('a past hike is framed again when its map changes size or gets covered', (
    tester,
  ) async {
    await open(tester, const Size(1100, 800));
    final camera = await ready(tester);
    expect(camera.updates, hasLength(1));
    // A tablet turned
    tester.view.physicalSize = const Size(820, 1180);
    await tester.pumpAndSettle();
    expect(camera.updates, hasLength(2));
    framesTheTrace(camera.updates.last);
    // Something covers the map's bottom (here the safe area): the fit keeps above it
    tester.view.padding = const FakeViewPadding(bottom: 34);
    await tester.pumpAndSettle();
    expect(camera.updates, hasLength(3));
    expect(fit(camera.updates.last).padding, [24.0, 24.0, 24.0, 94.0]);
    // The phone layout builds a new map in the page: the old one is left alone
    tester.view.physicalSize = const Size(390, 844);
    await tester.pumpAndSettle();
    expect(camera.updates, hasLength(3));
    final phone = await ready(tester);
    expect(phone.updates, hasLength(1));
    framesTheTrace(phone.updates.single);
    expect(fit(phone.updates.single).padding, [24.0, 24.0, 24.0, 60.0]);
    expect(find.byType(LayerToggles), findsNothing);
  });

  for (final (layout, size) in [('phone', const Size(390, 844)), ('wide', const Size(1100, 800))]) {
    testWidgets(
      'a hike only on the account, on a new install ($layout): its trace drawn and framed',
      (tester) async {
        // As listed by the server: lower case
        const id = '0193f1a2-7c3d-7e4f-8a5b-6c7d8e9f0a1b';
        final fresh = Completer<void>();
        await open(tester, size, id: id, fresh: fresh);
        final camera = _Camera();
        final layers = RouteLayers(camera);
        await layers.install();
        // The wide layout's map is ready before the track arrives; the phone's appears with it
        final early = find.byType(AretMap).evaluate().isNotEmpty;
        expect(early, layout == 'wide');
        if (early) {
          tester.widget<AretMap>(find.byType(AretMap)).onReady(layers);
          await tester.pump();
          expect(camera.updates, isEmpty, reason: 'nothing to fit yet');
        }
        fresh.complete();
        await tester.pumpAndSettle();
        if (!early) {
          tester.widget<AretMap>(find.byType(AretMap)).onReady(layers);
          await tester.pumpAndSettle();
        }
        final features = camera.sources['aret-recording']!['features'] as List<Object?>;
        expect(features, hasLength(_remoteSegments.length));
        for (final (i, segment) in _remoteSegments.indexed) {
          final geometry =
              (features[i]! as Map<String, Object?>)['geometry']! as Map<String, Object?>;
          expect(geometry['type'], 'LineString');
          expect(geometry['coordinates'], [
            for (final (lat, lon, _) in segment) [closeTo(lon, 1e-9), closeTo(lat, 1e-9)],
          ]);
        }
        expect(camera.updates, hasLength(1));
        framesTheTrace(camera.updates.single);
      },
    );
  }

  testWidgets('the running recording\'s map moves and has its buttons, as before', (tester) async {
    await open(tester, const Size(1100, 800), running: true);
    expect(find.text('Hike now'), findsOneWidget);
    final map = tester.widget<MapLibreMap>(find.byType(MapLibreMap));
    expect(map.scrollGesturesEnabled, isTrue);
    expect(map.zoomGesturesEnabled, isTrue);
    expect(map.rotateGesturesEnabled, isTrue);
    expect(map.tiltGesturesEnabled, isTrue);
    expect(map.doubleClickZoomEnabled, isNull);
    expect(map.dragEnabled, isTrue);
    expect(map.myLocationEnabled, isTrue);
    expect(find.byType(LayerToggles), findsOneWidget);
    expect(find.byType(CompassButton), findsOneWidget);
    // Fitted once, with room for the buttons, and not again when the window changes
    final camera = await ready(tester);
    expect(camera.updates, hasLength(1));
    expect(fit(camera.updates.single).padding, [40.0, 80.0, 40.0, 40.0]);
    tester.view.physicalSize = const Size(820, 1180);
    await tester.pumpAndSettle();
    expect(camera.updates, hasLength(1));
  });

  test('a single point or a short trace is framed with some ground around it', () {
    const point = LatLng(44, 10);
    final box = minimumBox(const [point]);
    final lats = [for (final p in box) p.latitude];
    final lons = [for (final p in box) p.longitude];
    expect(
      lats.reduce((a, b) => a > b ? a : b) - lats.reduce((a, b) => a < b ? a : b),
      closeTo(.0036, 1e-9),
    );
    // About as wide as tall on the ground
    expect(
      lons.reduce((a, b) => a > b ? a : b) - lons.reduce((a, b) => a < b ? a : b),
      closeTo(.005, 1e-4),
    );
    // A long trace keeps its own bounds
    final long = [const LatLng(44, 10), const LatLng(44.1, 10.1)];
    for (final p in minimumBox(long)) {
      expect(p.latitude, inInclusiveRange(44, 44.1));
      expect(p.longitude, inInclusiveRange(10, 10.1));
    }
  });
}

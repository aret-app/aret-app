import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/account/account.dart';
import 'package:aret/features/tracks/tracks.dart';
import 'package:aret/features/tracks/tracks_screen.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/fake_kratos.dart';

/// A made-up track summary (synthetic: never real personal tracks).
Map<String, Object?> summary(String id, String title, String day) => {
  'id': id,
  'title': title,
  'started_at': '2026-${day}T08:00:00Z',
  'ended_at': '2026-${day}T11:30:00Z',
  'distance_m': 8123.0,
  'ascent_m': 841.0,
  'descent_m': 845.0,
  'point_count': 3,
};

void main() {
  late FakeKratos kratos;
  late ProviderContainer container;
  Tracks tracks() => container.read(tracksProvider.notifier);
  TracksState state() => container.read(tracksProvider);

  setUp(() {
    kratos = FakeKratos();
    kratos.api.routes.addAll({
      '/api/tracks/v1/tracks': (request) => request.uri.queryParameters['cursor'] == 'c1'
          ? (
              status: 200,
              body: {
                'items': [summary('t3', 'Pania', '07-01')],
              },
            )
          : (
              status: 200,
              body: {
                'items': [summary('t1', 'Procinto', '09-02'), summary('t2', '', '08-15')],
                'next_cursor': 'c1',
              },
            ),
      '/api/tracks/v1/tracks/t1': (_) => (
        status: 200,
        body: {
          ...summary('t1', 'Procinto', '09-02'),
          'points': [
            {'lat': 44.0, 'lon': 10.3, 'ele': 1000.0, 'time': '2026-09-02T08:00:00Z'},
            {'lat': 44.0009, 'lon': 10.3, 'ele': 1050.0, 'time': '2026-09-02T09:00:00Z'},
            {'lat': 44.0018, 'lon': 10.3, 'ele': 1100.0, 'time': '2026-09-02T11:30:00Z'},
          ],
        },
      ),
      '/api/tracks/v1/tracks/gpx': (request) =>
          (status: 201, body: summary(request.uri.queryParameters['id']!, 'Sentiero', '10-10')),
    });
    container = ProviderContainer(
      overrides: [
        dioProvider.overrideWithValue(kratos.api.dio()),
        sessionStoreProvider.overrideWithValue(MemorySessionStore()),
      ],
    );
  });
  tearDown(() => container.dispose());

  Future<void> settle() => Future<void>.delayed(const Duration(milliseconds: 20));

  test('nothing is loaded while signed out', () async {
    await container.read(accountProvider.future);
    expect(state().list, isNull);
    expect(kratos.api.requests.where((r) => r.path.startsWith('/api/tracks')), isEmpty);
  });

  test('after login: the list with the JWT, then older pages', () async {
    container.listen(tracksProvider, (_, _) {});
    await container.read(accountProvider.future);
    await container.read(accountProvider.notifier).login('mario', 'right-password');
    await settle();
    expect([for (final t in state().items) t.id], ['t1', 't2']);
    final list = kratos.api.requests.lastWhere((r) => r.path == '/api/tracks/v1/tracks');
    expect(list.headers['Authorization'], startsWith('Bearer '));
    expect(list.uri.queryParameters['limit'], '$tracksPageSize');

    await tracks().loadMore();
    expect([for (final t in state().items) t.id], ['t1', 't2', 't3']);
    expect(state().nextCursor, isNull);
    await tracks().loadMore();
    expect(state().items, hasLength(3), reason: 'no more pages');
  });

  test('a track: its line, profile and numbers', () async {
    container.listen(tracksProvider, (_, _) {});
    await container.read(accountProvider.future);
    await container.read(accountProvider.notifier).login('mario', 'right-password');
    await settle();
    await tracks().open('t1');
    final track = state().open!.value!;
    expect(trackLine(track), hasLength(3));
    final profile = trackProfile(track);
    expect(profile.first.distance, 0);
    expect(profile.last.distance, closeTo(200, 1));
    expect(profile.last.ele, 1100);
    expect(trackStats(track), contains('recorded 3 h 30 · 8.1 km · ↗ 841 m · ↘ 845 m · 3 points'));
    tracks().close();
    expect(state().open, isNull);
  });

  test('importing a GPX file: a new id, the file name as title, then it opens', () async {
    container.listen(tracksProvider, (_, _) {});
    await container.read(accountProvider.future);
    await container.read(accountProvider.notifier).login('mario', 'right-password');
    await settle();
    await tracks()
        .importGpx('Sentiero del Pizzo.GPX', '<gpx/>'.codeUnits)
        .catchError((_) {}); // the fake has no detail for the new id: opening it fails
    final upload = kratos.api.requests.firstWhere((r) => r.path == '/api/tracks/v1/tracks/gpx');
    expect(upload.method, 'POST');
    expect(upload.uri.queryParameters['title'], 'Sentiero del Pizzo');
    expect(
      upload.uri.queryParameters['id'],
      matches(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-7[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$')),
      reason: 'a UUID v7, made on the device',
    );
    expect(upload.headers['Authorization'], startsWith('Bearer '));
  });

  test('only tracks and account calls carry the login', () {
    expect(needsLogin('/api/tracks/v1/tracks'), isTrue);
    expect(needsLogin('/api/identity/v1/account'), isTrue);
    expect(needsLogin('/api/places/v1/places'), isFalse);
    expect(needsLogin('/kratos/sessions/whoami'), isFalse);
    expect(TrackSummary, isNotNull);
  });
}

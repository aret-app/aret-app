import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/providers.dart';
import 'package:aret/features/account/account.dart';
import 'package:aret/features/recording/hike_stats.dart';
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
  'completed': true,
  'break_count': 0,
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
            {'lat': 44.0009, 'lon': 10.3, 'time': '2026-09-02T09:00:00Z'},
            {'lat': 44.0018, 'lon': 10.3, 'ele': 1100.0, 'time': '2026-09-02T11:30:00Z'},
          ],
          'breaks': <Object>[],
        },
      ),
    });
    container = ProviderContainer(
      overrides: [
        dioProvider.overrideWithValue(kratos.api.dio()),
        sessionStoreProvider.overrideWithValue(MemorySessionStore()),
      ],
    );
  });
  tearDown(() => container.dispose());

  /// Waits for the first page: login, JWT and list are several async steps, slower on CI, so a
  /// fixed delay was flaky.
  Future<void> firstPage() async {
    for (var waited = 0; state().items.isEmpty; waited += 10) {
      if (waited >= 5000) fail('the first page never arrived');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }

  test('nothing is loaded while signed out', () async {
    await container.read(accountProvider.future);
    expect(state().list, isNull);
    expect(kratos.api.requests.where((r) => r.path.startsWith('/api/tracks')), isEmpty);
  });

  test('after login: the list with the JWT, then older pages', () async {
    container.listen(tracksProvider, (_, _) {});
    await container.read(accountProvider.future);
    await container.read(accountProvider.notifier).login('mario', 'right-password');
    await firstPage();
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

  test('a track: its points as fixes, its profile and numbers', () async {
    await container.read(accountProvider.future);
    await container.read(accountProvider.notifier).login('mario', 'right-password');
    final fixes = trackFixes(await container.read(trackDetailProvider('t1').future));
    expect(fixes, hasLength(3));
    expect(fixes.first.elevation, 1000);
    expect(fixes[1].elevation, isNull);
    final profile = hikeProfile(fixes);
    expect(profile.first.distance, 0);
    expect(profile.last.distance, closeTo(200, 1));
    expect(profile[1].ele, 1000, reason: 'no elevation: the last known one');
    expect(profile.last.ele, 1100);
    final stats = HikeStats.of(fixes);
    expect(stats.total, const Duration(hours: 3, minutes: 30));
    expect(stats.ascentM, 100);
  });

  test('every API call carries the login, except the health checks and Kratos', () {
    expect(needsLogin('/api/tracks/v1/tracks'), isTrue);
    expect(needsLogin('/api/identity/v1/account'), isTrue);
    expect(needsLogin('/api/places/v1/places'), isTrue);
    expect(needsLogin('/api/weather/v1/radar'), isTrue);
    expect(needsLogin('/api/places/health'), isFalse);
    expect(needsLogin('/kratos/sessions/whoami'), isFalse);
    expect(TrackSummary, isNotNull);
  });
}

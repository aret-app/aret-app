import 'dart:io';

import 'package:aret/api/generated/aret_api.dart';
import 'package:aret/app/api_errors.dart';
import 'package:aret/features/plan/plan_screen.dart';
import 'package:aret/features/recording/free_recording.dart';
import 'package:aret/features/recording/track_sync.dart';
import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/fake_api.dart';

/// A synthetic hike (never a real personal track): one fix a minute from 08:00, walking north
/// ~111 m a minute, except at the minutes in [still], spent where the previous fix was.
List<RecordedFix> _hike(int count, {Set<int> still = const {}}) {
  final start = DateTime.utc(2026, 9, 2, 8);
  final fixes = <RecordedFix>[];
  var lat = 44.0;
  for (var i = 0; i < count; i++) {
    if (i > 0 && !still.contains(i)) lat += 0.001;
    fixes.add(RecordedFix(LatLng(lat, 10.3), start.add(Duration(minutes: i))));
  }
  return fixes;
}

/// The server's answer to a batch or a PATCH.
Canned _summary(String id) => (
  status: 200,
  body: {
    'id': id,
    'title': '',
    'started_at': '2026-09-02T08:00:00Z',
    'ended_at': '2026-09-02T09:00:00Z',
    'distance_m': 0,
    'ascent_m': 0,
    'descent_m': 0,
    'point_count': 0,
    'completed': false,
    'break_count': 0,
  },
);

Canned _problem(int status, String detail) =>
    (status: status, body: {'title': 'Error', 'status': status, 'detail': detail});

const RecordingRoute _route = (kind: 'route', ref: '42');

SyncSource _stopped(String id, {bool completed = true, String? title = 'Sentiero 42'}) =>
    (id: id, title: title, route: _route, completed: completed);

void main() {
  late SharedPreferences prefs;
  late Map<String, List<RecordedFix>> fixes;
  late DateTime clock;

  Future<void> consent(bool? sync) async {
    SharedPreferences.setMockInitialValues({'recording.sync': ?sync});
    prefs = await SharedPreferences.getInstance();
  }

  setUp(() async {
    await consent(true);
    fixes = {};
    clock = DateTime.utc(2026, 9, 2, 12);
  });

  TrackSync engine() =>
      TrackSync(prefs, readFixes: (id) async => fixes[id] ?? const [], now: () => clock);

  String path(RequestOptions request) => '${request.method} ${request.uri.path}';
  List<Map<String, Object?>> pointsOf(RequestOptions request) =>
      (jsonBody(request)['points']! as List).cast<Map<String, Object?>>();

  test('batches of at most 500 in order, the first with title and route, then completed', () async {
    fixes['a'] = _hike(1200);
    final api = FakeApi({
      '/api/tracks/v1/tracks/a/points': (_) => _summary('a'),
      '/api/tracks/v1/tracks/a': (_) => _summary('a'),
    });
    final sync = engine();
    expect(sync.statusOf('a', points: 1200, completed: true).pending, 1200);
    expect(await sync.run(AretApi(api.dio()).tracks, [_stopped('a')]), isTrue);
    expect(api.requests.map(path), [
      'POST /api/tracks/v1/tracks/a/points',
      'POST /api/tracks/v1/tracks/a/points',
      'POST /api/tracks/v1/tracks/a/points',
      'PATCH /api/tracks/v1/tracks/a',
    ]);
    final batches = api.requests.take(3).map(pointsOf).toList();
    expect(batches.map((b) => b.length), [500, 500, 200]);
    expect(batches[1].first['time'], '2026-09-02T16:20:00.000Z', reason: 'the 501st fix');
    final first = jsonBody(api.requests.first);
    expect(first['title'], 'Sentiero 42');
    expect(first['route'], {'kind': 'route', 'ref': '42'});
    expect(jsonBody(api.requests[1]).containsKey('title'), isFalse);
    expect(jsonBody(api.requests[1]).containsKey('route'), isFalse);
    expect(jsonBody(api.requests.last), {'completed': true});
    expect(sync.uploaded('a'), 1200);
    expect(sync.statusOf('a', points: 1200, completed: true), (
      pending: 0,
      synced: true,
      error: null,
    ));
    // Nothing more to send
    await sync.run(AretApi(api.dio()).tracks, [_stopped('a')]);
    expect(api.requests, hasLength(4));
  });

  test('a failure keeps the batch, waits longer each time, and a restart resumes', () async {
    fixes['a'] = _hike(1200);
    fixes['b'] = _hike(10);
    var answer = 0;
    final api = FakeApi({
      '/api/tracks/v1/tracks/a/points': (_) =>
          answer++ == 1 ? _problem(503, 'down') : _summary('a'),
      '/api/tracks/v1/tracks/a': (_) => _summary('a'),
      '/api/tracks/v1/tracks/b/points': (_) => _summary('b'),
      '/api/tracks/v1/tracks/b': (_) => _summary('b'),
    });
    final sync = engine();
    final queue = [_stopped('a'), _stopped('b')];
    await sync.run(AretApi(api.dio()).tracks, queue);
    // One at a time: the failed batch stops the run, the next recording waits its turn
    expect(api.requests.map(path), List.filled(2, 'POST /api/tracks/v1/tracks/a/points'));
    expect(sync.uploaded('a'), 500);
    expect(sync.retryAt, clock.add(const Duration(seconds: 30)));
    expect(sync.backingOff, isTrue);
    // No signal at all, several times: 30 s doubling up to 15 min
    final offline = FakeApi({
      '/api/tracks/v1/tracks/a/points': (_) => throw const SocketException('no signal'),
    });
    final waits = <Duration>[];
    for (var i = 0; i < 6; i++) {
      await sync.run(AretApi(offline.dio()).tracks, queue);
      waits.add(sync.retryAt!.difference(clock));
    }
    expect(waits.map((w) => w.inSeconds), [60, 120, 240, 480, 900, 900]);
    expect(sync.uploaded('a'), 500, reason: 'nothing dropped');
    // The app restarts: progress comes from the settings store
    answer = 0;
    final restarted = engine();
    api.requests.clear();
    await restarted.run(AretApi(api.dio()).tracks, queue);
    final resent = api.requests.where((r) => r.uri.path.startsWith('/api/tracks/v1/tracks/a/'));
    expect(pointsOf(resent.first).first['time'], '2026-09-02T16:20:00.000Z');
    expect(jsonBody(resent.first).containsKey('title'), isFalse);
    expect(restarted.retryAt, isNotNull, reason: 'the 2nd batch fails again');
    expect(restarted.uploaded('a'), 1000);
    expect(restarted.uploaded('b'), 0);
    // Signal back
    answer = 2;
    clock = clock.add(const Duration(minutes: 1));
    await restarted.run(AretApi(api.dio()).tracks, queue);
    expect(restarted.retryAt, isNull);
    expect(restarted.uploaded('a'), 1200);
    expect(restarted.uploaded('b'), 10);
  });

  test('an ongoing break is sent, then sent again closed with the next batch', () async {
    // Still from minute 10 to 14; at minute 15 the hiker walks on
    final hike = _hike(25, still: {11, 12, 13, 14});
    final api = FakeApi({'/api/tracks/v1/tracks/run/points': (_) => _summary('run')});
    final sync = engine();
    const running = (id: 'run', title: null, route: null, completed: null);
    fixes['run'] = hike.sublist(0, 15);
    await sync.run(AretApi(api.dio()).tracks, [running]);
    fixes['run'] = hike;
    await sync.run(AretApi(api.dio()).tracks, [running]);
    final breaks = [for (final r in api.requests) jsonBody(r)['breaks']];
    expect(breaks, [
      [
        {
          'started_at': '2026-09-02T08:10:00.000Z',
          'lat': closeTo(44.01, 1e-9),
          'lon': closeTo(10.3, 1e-9),
        },
      ],
      [
        {
          'started_at': '2026-09-02T08:10:00.000Z',
          'ended_at': '2026-09-02T08:14:00.000Z',
          'lat': closeTo(44.01, 1e-9),
          'lon': closeTo(10.3, 1e-9),
        },
      ],
    ]);
    expect(pointsOf(api.requests.last), hasLength(10));
    // Running: no completed flag yet
    expect(api.requests.where((r) => r.method == 'PATCH'), isEmpty);
    expect(sync.statusOf('run', points: 25).synced, isTrue);
  });

  test('409 ends the upload; 400 sets the recording aside and the next one goes on', () async {
    fixes['done'] = _hike(600);
    fixes['bad'] = _hike(3);
    fixes['ok'] = _hike(3);
    final api = FakeApi({
      '/api/tracks/v1/tracks/done/points': (_) => _problem(409, 'track is completed'),
      '/api/tracks/v1/tracks/bad/points': (_) => _problem(400, 'point 0 is in the future'),
      '/api/tracks/v1/tracks/ok/points': (_) => _summary('ok'),
      '/api/tracks/v1/tracks/ok': (_) => _summary('ok'),
    });
    final sync = engine();
    final queue = [_stopped('done'), _stopped('bad'), _stopped('ok', completed: false)];
    await sync.run(AretApi(api.dio()).tracks, queue);
    expect(api.requests.map(path), [
      'POST /api/tracks/v1/tracks/done/points',
      'POST /api/tracks/v1/tracks/bad/points',
      'POST /api/tracks/v1/tracks/ok/points',
      'PATCH /api/tracks/v1/tracks/ok',
    ]);
    expect(jsonBody(api.requests.last), {'completed': false});
    expect(sync.retryAt, isNull);
    expect(sync.statusOf('done', points: 600, completed: true).synced, isTrue);
    final bad = sync.statusOf('bad', points: 3, completed: true);
    expect(bad.synced, isFalse);
    expect(describeApiError(bad.error!), 'point 0 is in the future');
    expect(sync.statusOf('ok', points: 3, completed: false).synced, isTrue);
    // Neither is tried again
    await sync.run(AretApi(api.dio()).tracks, queue);
    expect(api.requests, hasLength(4));
  });

  test('a new name goes up once the track is there, completed or not, only with consent', () async {
    fixes['done'] = _hike(3);
    fixes['new'] = _hike(3);
    final api = FakeApi({
      '/api/tracks/v1/tracks/done': (_) => _summary('done'),
      '/api/tracks/v1/tracks/new/points': (_) => _summary('new'),
      '/api/tracks/v1/tracks/new': (_) => _summary('new'),
    });
    await consent(false);
    // Uploaded and completed earlier, renamed since; and one never uploaded, renamed
    await prefs.setInt('recording.uploaded.done', 3);
    await prefs.setBool('recording.closed.done', true);
    await prefs.setString(TrackSync.titleKey('done'), 'Pania');
    await prefs.setString(TrackSync.titleKey('new'), 'Procinto');
    final queue = [_stopped('done', title: 'Pania'), _stopped('new', title: 'Procinto')];
    await engine().run(AretApi(api.dio()).tracks, queue);
    expect(api.requests, isEmpty, reason: 'sync off');
    await prefs.setBool('recording.sync', true);
    final sync = engine();
    await sync.run(AretApi(api.dio()).tracks, queue);
    expect(api.requests.map(path), [
      'PATCH /api/tracks/v1/tracks/done',
      'POST /api/tracks/v1/tracks/new/points',
      'PATCH /api/tracks/v1/tracks/new',
      'PATCH /api/tracks/v1/tracks/new',
    ]);
    expect(jsonBody(api.requests.first), {'completed': true, 'title': 'Pania'});
    expect(jsonBody(api.requests.last), {'completed': true, 'title': 'Procinto'});
    expect(prefs.getString(TrackSync.titleKey('done')), isNull);
    // Sent once
    await sync.run(AretApi(api.dio()).tracks, queue);
    expect(api.requests, hasLength(4));
  });

  test('nothing is sent without consent', () async {
    fixes['a'] = _hike(3);
    for (final answer in [false, null]) {
      await consent(answer);
      final api = FakeApi({'/api/tracks/v1/tracks/a/points': (_) => _summary('a')});
      expect(await engine().run(AretApi(api.dio()).tracks, [_stopped('a')]), isFalse);
      expect(api.requests, isEmpty);
    }
  });

  test('a deletion waits for signal, goes before any upload, then leaves the queue', () async {
    fixes['a'] = _hike(10);
    fixes['b'] = _hike(3);
    await prefs.setInt('recording.uploaded.a', 5);
    await prefs.setString(TrackSync.titleKey('a'), 'Renamed');
    final sync = engine();
    await sync.queueDelete('a');
    expect(sync.uploaded('a'), 0, reason: 'its upload and rename are cancelled');
    expect(prefs.containsKey(TrackSync.titleKey('a')), isFalse);
    final queue = [_stopped('a'), _stopped('b')];
    final offline = FakeApi({'/api/tracks/v1/tracks/a': (_) => throw const SocketException('no')});
    expect(await sync.run(AretApi(offline.dio()).tracks, queue), isFalse);
    expect(offline.requests.map(path), ['DELETE /api/tracks/v1/tracks/a'], reason: 'b waits');
    expect(sync.retryAt, clock.add(firstRetry));
    // The app restarts with signal, sync since turned off: the deletion goes all the same
    await prefs.setBool('recording.sync', false);
    final api = FakeApi({'/api/tracks/v1/tracks/a': (_) => (status: 204, body: '')});
    final restarted = engine();
    expect(restarted.pendingDeletes, ['a']);
    expect(await restarted.run(AretApi(api.dio()).tracks, queue), isTrue);
    expect(api.requests.map(path), ['DELETE /api/tracks/v1/tracks/a']);
    expect(restarted.pendingDeletes, isEmpty);
    expect(restarted.retryAt, isNull);
    // 404: the account never had it, or it went already: done too
    await restarted.queueDelete('b');
    final unknown = FakeApi({});
    await restarted.run(AretApi(unknown.dio()).tracks, const []);
    expect(unknown.requests.map(path), ['DELETE /api/tracks/v1/tracks/b']);
    expect(restarted.pendingDeletes, isEmpty);
  });

  test('410: deleted on the account elsewhere, its uploads are dropped for good', () async {
    fixes['a'] = _hike(600);
    fixes['b'] = _hike(3);
    fixes['c'] = _hike(3);
    // b: all its points up, a new name waiting
    await prefs.setInt('recording.uploaded.b', 3);
    await prefs.setBool('recording.closed.b', false);
    await prefs.setString(TrackSync.titleKey('b'), 'Renamed');
    final deleted = _problem(410, 'this track was deleted');
    final api = FakeApi({
      '/api/tracks/v1/tracks/a/points': (_) => deleted,
      '/api/tracks/v1/tracks/b/points': (_) => deleted,
      '/api/tracks/v1/tracks/b': (_) => deleted,
      '/api/tracks/v1/tracks/c/points': (_) => _summary('c'),
      '/api/tracks/v1/tracks/c': (_) => _summary('c'),
    });
    final sync = engine();
    final queue = [_stopped('a'), _stopped('b'), _stopped('c')];
    await sync.run(AretApi(api.dio()).tracks, queue);
    expect(api.requests.map(path), [
      'POST /api/tracks/v1/tracks/a/points',
      'PATCH /api/tracks/v1/tracks/b',
      'POST /api/tracks/v1/tracks/c/points',
      'PATCH /api/tracks/v1/tracks/c',
    ], reason: 'not a failure: the next one goes on');
    expect(sync.retryAt, isNull);
    for (final id in ['a', 'b']) {
      expect(sync.gone(id), isTrue);
      expect(sync.statusOf(id, points: 600, completed: true), (
        pending: 0,
        synced: true,
        error: null,
      ));
    }
    expect(prefs.containsKey(TrackSync.titleKey('b')), isFalse);
    // Never sent again
    api.requests.clear();
    await sync.run(AretApi(api.dio()).tracks, queue);
    expect(api.requests, isEmpty);
  });

  test('a plan is kept by an id from its points', () {
    const plan = [
      [10.30001, 44.00001],
      [10.31, 44.01],
    ];
    final ref = planRef(plan);
    expect(ref, matches(RegExp(r'^[0-9a-f]{12}$')));
    expect(
      planRef([
        [10.300011, 44.000012],
        [10.31, 44.01],
      ]),
      ref,
      reason: 'the same plan',
    );
    expect(planRef(plan.reversed.toList()), isNot(ref));
    expect(
      planRef([
        [10.30001, 44.00001],
        [10.32, 44.01],
      ]),
      isNot(ref),
    );
  });
}

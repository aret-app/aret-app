/// Uploads recordings to the hiker's account, with their consent ([syncTracksProvider]).
///
/// Offline first: the phone keeps every fix, and the upload follows when there is signal, oldest
/// recording first, in small batches sent one at a time. What the server acknowledged is kept in
/// the settings store, so a killed app resumes from the first batch not acknowledged.
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart' show AppLifecycleListener;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../api/generated/aret_api.dart';
import '../../app/providers.dart';
import '../tracks/tracks.dart';
import 'breaks.dart';
import 'free_recording.dart';
import 'sync_consent.dart';

/// At most this many points per request.
const syncBatchSize = 500;

/// While recording, pending points go up this often.
const syncInterval = Duration(minutes: 5);

/// The first wait after a network or server failure; it doubles on each failure in a row...
const firstRetry = Duration(seconds: 30);

/// ...up to this.
const lastRetry = Duration(minutes: 15);

/// One recording to upload: [completed] is the hiker's answer at stop, null while it runs.
typedef SyncSource = ({String id, String? title, RecordingRoute? route, bool? completed});

/// Where one recording stands: points not acknowledged yet, whether everything (points and, once
/// stopped, the completed flag) is on the server, and the failure that stopped its upload.
typedef RecordingSync = ({int pending, bool synced, Object? error});

/// The upload queue's decisions, without the platform channel or timers: what to send, in which
/// batches, and when to try again. The HTTP client is passed to [run].
class TrackSync {
  /// Uploads with progress kept in [prefs], reading a recording's fixes with [readFixes];
  /// [onChange] is called after every step the hiker could see.
  TrackSync(
    this._prefs, {
    required this.readFixes,
    this.onChange = _nothing,
    this.now = DateTime.now,
  });

  static void _nothing() {}

  final SharedPreferences _prefs;

  /// The clock, for the waits after failures.
  final DateTime Function() now;

  /// All the fixes of a recording, the running one too.
  final Future<List<RecordedFix>> Function(String id) readFixes;

  /// Called when progress, a failure or the completed flag changed.
  final void Function() onChange;

  /// Recordings the server refused (400), with the error: skipped until the app restarts.
  final _failed = <String, Object>{};

  Duration? _backoff;

  /// When to try again after the last run failed on the network or the server; null otherwise.
  DateTime? retryAt;

  /// Whether a failure asked to wait and the wait is not over.
  bool get backingOff => retryAt?.isAfter(now()) ?? false;

  bool get _consented => _prefs.getBool(syncTracksKey) ?? false;

  static String _uploadedKey(String id) => 'recording.uploaded.$id';
  static String _closedKey(String id) => 'recording.closed.$id';
  static String _goneKey(String id) => 'recording.gone.$id';

  /// Where the ids of tracks to delete from the account wait for signal.
  static const deletesKey = 'recording.deletes';

  /// Where a recording's new name waits for the server.
  static String titleKey(String id) => 'recording.title.$id';

  /// How many of recording [id]'s fixes (from the first) the server acknowledged.
  int uploaded(String id) => _prefs.getInt(_uploadedKey(id)) ?? 0;

  /// The completed flag the server last accepted for recording [id]; true too when it answered
  /// that the track is already completed (409). Null before.
  bool? closed(String id) => _prefs.getBool(_closedKey(id));

  /// Whether the account has (or had) any of recording [id]: a batch or its flag went up.
  bool sentToAccount(String id) => uploaded(id) > 0 || closed(id) != null;

  /// Whether the account answered that track [id] was deleted (410, from another device or the
  /// web): the phone's copy stays, and is never sent again.
  bool gone(String id) => _prefs.getBool(_goneKey(id)) ?? false;

  /// Tracks deleted on this phone whose deletion still has to reach the account.
  List<String> get pendingDeletes => _prefs.getStringList(deletesKey) ?? const [];

  /// Forgets everything kept about recording [id]: upload progress, flag, a name waiting.
  Future<void> forget(String id) async {
    for (final key in [_uploadedKey(id), _closedKey(id), _goneKey(id), titleKey(id)]) {
      await _prefs.remove(key);
    }
  }

  /// Deletes track [id] from the account with the next run (and every run after, until the
  /// server answers), and cancels its uploads and renames.
  Future<void> queueDelete(String id) async {
    await forget(id);
    if (!pendingDeletes.contains(id)) {
      await _prefs.setStringList(deletesKey, [...pendingDeletes, id]);
    }
    onChange();
  }

  /// Where recording [id] stands, with [points] fixes on the phone and the hiker's [completed]
  /// answer (null while it runs).
  RecordingSync statusOf(String id, {required int points, bool? completed}) {
    if (gone(id)) return (pending: 0, synced: true, error: null);
    final closed = this.closed(id);
    final pending = closed == true ? 0 : (points - uploaded(id)).clamp(0, points);
    return (
      pending: pending,
      synced:
          points == 0 ||
          closed == true ||
          (pending == 0 && (completed == null || closed == completed)),
      error: _failed[id],
    );
  }

  /// Sends the [pendingDeletes] first, then uploads [queue] (oldest first) one batch at a time
  /// through [tracks]. Stops at the first network or server failure and sets [retryAt]; a refused
  /// recording (400) is set aside and the next one goes on; one deleted on the account (410) is
  /// never sent again. No upload without consent; deletions go regardless (the hiker asked, and
  /// they carry no data). True if the server took anything.
  Future<bool> run(TracksClient tracks, List<SyncSource> queue) async {
    retryAt = null;
    var sent = false;
    for (final id in pendingDeletes) {
      try {
        await tracks.deleteTrack(id: id);
      } on DioException catch (error) {
        // 404: never reached the account, or already deleted there
        if (error.response?.statusCode != 404) {
          _waitAfterFailure();
          return sent;
        }
      }
      _backoff = null;
      sent = true;
      await _prefs.setStringList(deletesKey, [...pendingDeletes]..remove(id));
      onChange();
    }
    for (final recording in queue) {
      if (!_consented) break;
      if (_failed.containsKey(recording.id) ||
          gone(recording.id) ||
          pendingDeletes.contains(recording.id) ||
          (closed(recording.id) == true && _prefs.getString(titleKey(recording.id)) == null)) {
        continue;
      }
      try {
        if (await _upload(tracks, recording)) sent = true;
      } on DioException catch (error) {
        switch (error.response?.statusCode) {
          case 400:
            _failed[recording.id] = error;
          case 409:
            await _prefs.setBool(_closedKey(recording.id), true);
          case 410:
            // Deleted on the account elsewhere: drop what waits for it, never retry
            await forget(recording.id);
            await _prefs.setBool(_goneKey(recording.id), true);
          default:
            // No signal, a timeout, 5xx, 401 (the account renews or signs out): keep everything
            _waitAfterFailure();
            return sent;
        }
        onChange();
      }
    }
    return sent;
  }

  /// Sets [retryAt]: 30 s after the first failure in a row, doubling up to 15 min.
  void _waitAfterFailure() {
    final doubled = _backoff == null ? firstRetry : _backoff! * 2;
    _backoff = doubled > lastRetry ? lastRetry : doubled;
    retryAt = now().add(_backoff!);
  }

  /// Sends [recording]'s fixes not acknowledged yet, then, once stopped, its completed flag, then
  /// the name the hiker gave it, if any is waiting.
  Future<bool> _upload(TracksClient tracks, SyncSource recording) async {
    final id = recording.id;
    // Completed on the server: only a new name can still go
    final sent = closed(id) == true ? false : await _uploadPoints(tracks, recording);
    final title = _prefs.getString(titleKey(id));
    if (title != null && _consented && (uploaded(id) > 0 || closed(id) != null)) {
      // The PATCH needs the flag too: the one the server already has
      await tracks.updateTrack(
        id: id,
        body: TrackUpdate(completed: closed(id) ?? false, title: title),
      );
      _backoff = null;
      // Renamed again meanwhile: the newer name goes on the next run
      if (_prefs.getString(titleKey(id)) == title) await _prefs.remove(titleKey(id));
      onChange();
    }
    return sent;
  }

  Future<bool> _uploadPoints(TracksClient tracks, SyncSource recording) async {
    final id = recording.id;
    final fixes = await readFixes(id);
    // No fix, no track on the server: nothing to send, not even the flag
    if (fixes.isEmpty) return false;
    final breaks = findBreaks(fixes);
    var from = uploaded(id).clamp(0, fixes.length);
    var sent = false;
    while (from < fixes.length && _consented) {
      final to = (from + syncBatchSize).clamp(0, fixes.length);
      final route = recording.route;
      await tracks.appendPoints(
        id: id,
        body: PointBatch(
          // Used by the server only when the first batch creates the track
          title: from == 0 ? recording.title : null,
          route: from == 0 && route != null
              ? RouteRef(kind: RouteKind.fromJson(route.kind), ref: route.ref)
              : null,
          points: [
            for (final fix in fixes.sublist(from, to))
              RecordedPoint(
                time: fix.time,
                lat: fix.position.latitude,
                lon: fix.position.longitude,
                ele: fix.elevation,
                speed: fix.speed,
              ),
          ],
          breaks: [
            for (final pause in breaksInBatch(breaks, fixes, from, to))
              TrackBreak(
                startedAt: pause.startedAt,
                endedAt: pause.endedAt,
                lat: pause.position.latitude,
                lon: pause.position.longitude,
              ),
          ],
        ),
      );
      _backoff = null;
      from = to;
      sent = true;
      await _prefs.setInt(_uploadedKey(id), from);
      onChange();
    }
    final completed = recording.completed;
    if (from == fixes.length && completed != null && closed(id) != completed && _consented) {
      await tracks.updateTrack(
        id: id,
        body: TrackUpdate(completed: completed),
      );
      _backoff = null;
      await _prefs.setBool(_closedKey(id), completed);
      onChange();
    }
    return sent;
  }
}

/// The [breaks] the batch of [fixes] from [from] to [to] (exclusive) carries: those overlapping
/// it, from the last fix of the batch before, so a break that was still going when that batch
/// left goes again, now closed (the server updates a break by its start).
Iterable<RecordingBreak> breaksInBatch(
  List<RecordingBreak> breaks,
  List<RecordedFix> fixes,
  int from,
  int to,
) {
  final since = from == 0 ? null : fixes[from - 1].time;
  final until = fixes[to - 1].time;
  return breaks.where(
    (pause) =>
        !pause.startedAt.isAfter(until) &&
        (since == null || !(pause.endedAt?.isBefore(since) ?? false)),
  );
}

/// The upload, running in the background of the app on phones that record. Its value changes
/// whenever a recording's [RecordingSync] may have: watch it to redraw.
final trackSyncProvider = NotifierProvider<TrackSyncer, int>(TrackSyncer.new);

/// Starts uploads: when the app opens or returns to the foreground, when consent is given, when
/// a recording starts, resumes or stops, every [syncInterval] while recording, and after a failure
/// once its wait is over. One run at a time.
class TrackSyncer extends Notifier<int> {
  late TrackSync _sync;
  Timer? _retry;
  bool _running = false;
  bool _again = false;

  @override
  int build() {
    if (!ref.watch(freeRecordingSupportedProvider)) return 0;
    _sync = TrackSync(
      ref.watch(sharedPreferencesProvider),
      readFixes: _fixes,
      onChange: () {
        if (ref.mounted) state++;
      },
    );
    ref.listen(syncTracksProvider, (_, sync) {
      if (sync == true) unawaited(this.sync());
    });
    ref.listen(recordingProvider.select((status) => status.recording), (_, _) => unawaited(sync()));
    final tick = Timer.periodic(syncInterval, (_) {
      if (ref.read(recordingProvider).recording && !_sync.backingOff) unawaited(sync());
    });
    final lifecycle = AppLifecycleListener(onResume: () => unawaited(sync()));
    ref.onDispose(() {
      tick.cancel();
      _retry?.cancel();
      lifecycle.dispose();
    });
    // After build: the run reads the state build returns
    unawaited(Future.microtask(sync));
    return 0;
  }

  Future<List<RecordedFix>> _fixes(String id) async {
    try {
      return await readFixes(id);
    } on PlatformException {
      // Deleted meanwhile
      return const [];
    }
  }

  Future<List<SyncSource>> _queue() async {
    final List<LocalRecording> stopped;
    try {
      stopped = await listRecordings();
    } on Exception {
      // The next trigger tries again
      return const [];
    }
    stopped.sort((a, b) => a.started.compareTo(b.started));
    final running = ref.read(recordingProvider);
    return [
      for (final r in stopped)
        if (!r.localOnly) (id: r.id, title: r.title, route: r.route, completed: r.completed),
      // Last: still growing, and older recordings are complete
      if (running.id case final id?
          when running.recording && !ref.read(recordingProvider.notifier).localOnly)
        (id: id, title: running.title, route: running.route, completed: null),
    ];
  }

  RecordingSync savedStatus(String id, int points) {
    final status = _sync.statusOf(id, points: points, completed: true);
    final named = !ref.read(sharedPreferencesProvider).containsKey(TrackSync.titleKey(id));
    return (
      pending: status.pending,
      error: status.error,
      synced: status.synced && named && (_sync.gone(id) || _sync.uploaded(id) >= points),
    );
  }

  /// Covers active, paused and finished files, including after a restart.
  bool localOnly(String id) {
    final active = ref.read(recordingProvider);
    if (active.id == id) return ref.read(recordingProvider.notifier).localOnly;
    return ref.read(localRecordingsProvider).value?.any((r) => r.id == id && r.localOnly) ?? false;
  }

  /// See [TrackSync.sentToAccount].
  bool sentToAccount(String id) => _sync.sentToAccount(id);

  /// Track ids deleted on this phone, still to be deleted from the account.
  List<String> get pendingDeletes => _sync.pendingDeletes;

  /// Forgets recording [id], deleted from this phone and (or) from the account.
  Future<void> forget(String id) => _sync.forget(id);

  /// Deletes track [id] from the account as soon as there is signal (see [TrackSync.queueDelete]).
  Future<void> queueDelete(String id) async {
    await _sync.queueDelete(id);
    unawaited(sync());
  }

  /// Names recording [id] [title] on the phone and, with the hiker's consent, on the account with
  /// the next upload (started now unless stopping). Throws when the phone could not save it.
  Future<void> rename(String id, String title, {bool syncNow = true}) async {
    final local = localOnly(id);
    await renameRecording(id, title);
    ref.invalidate(localRecordingsProvider);
    if (local) return;
    if (!await ref.read(sharedPreferencesProvider).setString(TrackSync.titleKey(id), title)) {
      throw PlatformException(code: 'storage');
    }
    if (syncNow) await sync();
  }

  /// Uploads what is pending; a call during a run makes it run once more afterwards.
  Future<void> sync() async {
    if (ref.read(syncTracksProvider) != true && _sync.pendingDeletes.isEmpty) return;
    if (_running) {
      _again = true;
      return;
    }
    _running = true;
    try {
      do {
        _again = false;
        final sent = await _sync.run(ref.read(aretApiProvider).tracks, await _queue());
        if (sent && ref.mounted) ref.invalidate(tracksProvider);
      } while (_again && ref.mounted);
    } finally {
      _running = false;
    }
    _retry?.cancel();
    if (_sync.retryAt case final at? when ref.mounted) {
      _retry = Timer(at.difference(DateTime.now()), () => unawaited(sync()));
    }
  }
}

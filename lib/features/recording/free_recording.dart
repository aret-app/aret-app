/// Flutter interface to the iOS recorder. No network or account is involved.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

const _channel = MethodChannel('app.aret/free_recording');

/// Only iOS has a native recorder today; web and Android keep the existing activities view.
final freeRecordingSupportedProvider = Provider<bool>(
  (_) => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS,
);

/// Which route a recording follows: `tour` (ref: the tour's id), `route` (ref: the OpenStreetMap
/// relation id) or `plan` (ref: `planRef` of its points; empty in recordings made before it).
typedef RecordingRoute = ({String kind, String ref});

RecordingRoute? _route(Object? data) => switch (data) {
  {'kind': final String kind, 'ref': final String ref} => (kind: kind, ref: ref),
  _ => null,
};

/// Snapshot of a native recording; points count only after they are saved on disk. While it runs,
/// also its [id], the route it follows and where that route ends.
typedef RecordingState = ({
  bool recording,
  int points,
  String? error,
  String? id,
  RecordingRoute? route,
  String? title,
  LatLng? end,
});

const _idle = (
  recording: false,
  points: 0,
  error: null,
  id: null,
  route: null,
  title: null,
  end: null,
);

/// Summary of one private recording, independent of the server's tracks.
class LocalRecording {
  /// Reads the native channel's summary.
  LocalRecording.fromMap(Map<Object?, Object?> data)
    : id = data['id']! as String,
      started = DateTime.fromMillisecondsSinceEpoch(((data['started']! as num) * 1000).round()),
      elapsed = Duration(seconds: (data['seconds']! as num).round()),
      points = data['points']! as int,
      route = _route(data['route']),
      title = data['title'] as String?,
      completed = data['completed'] != false;

  final String id;
  final DateTime started;
  final Duration elapsed;
  final int points;

  /// The route it follows; null for recordings made before routes were kept.
  final RecordingRoute? route;

  /// The route's title when it started, or the name the hiker gave it.
  final String? title;

  /// False when the hiker stopped it to resume later.
  final bool completed;
}

/// One saved GPS fix.
class RecordedFix {
  /// Reads a fix from the native channel.
  RecordedFix.fromMap(Map<Object?, Object?> data)
    : position = LatLng((data['lat']! as num).toDouble(), (data['lon']! as num).toDouble()),
      elevation = (data['elevation'] as num?)?.toDouble(),
      speed = (data['speed'] as num?)?.toDouble(),
      time = DateTime.fromMillisecondsSinceEpoch(((data['time']! as num) * 1000).round());

  /// A fix built from another source (a synced track's point) or in tests.
  RecordedFix(this.position, this.time, {this.elevation, this.speed});

  final LatLng position;

  /// Metres above sea level, when the receiver measured it.
  final double? elevation;

  /// Metres per second, when the receiver measured it.
  final double? speed;
  final DateTime time;
}

/// The stopped recordings on the phone; the running one is not listed.
Future<List<LocalRecording>> listRecordings() async {
  final rows = await _channel.invokeListMethod<Map<Object?, Object?>>('list');
  return [for (final row in rows ?? <Map<Object?, Object?>>[]) LocalRecording.fromMap(row)];
}

/// Recording [id]'s fixes from the [from]th on; works on the running one too.
Future<List<RecordedFix>> readFixes(String id, {int from = 0}) async {
  final rows = await _channel.invokeListMethod<Map<Object?, Object?>>('points', {
    'id': id,
    'from': from,
  });
  return [for (final row in rows ?? <Map<Object?, Object?>>[]) RecordedFix.fromMap(row)];
}

/// Local summaries, available even when signed out or offline.
final localRecordingsProvider = FutureProvider<List<LocalRecording>>((_) => listRecordings());

/// The local recording of [route] the hiker stopped to resume later (the newest), if any.
final resumableRecordingProvider = Provider.family<LocalRecording?, RecordingRoute?>((ref, route) {
  if (route == null || !ref.watch(freeRecordingSupportedProvider)) return null;
  final recordings = ref.watch(localRecordingsProvider).value ?? const [];
  return recordings.where((r) => !r.completed && r.route == route).firstOrNull;
});

/// The recording drawn over a map showing [route]: the running one, else [route]'s to resume.
final shownRecordingProvider = Provider.family<String?, RecordingRoute?>((ref, route) {
  final status = ref.watch(recordingProvider);
  if (status.recording) return status.id;
  return ref.watch(resumableRecordingProvider(route))?.id;
});

/// A recording's fixes, read once and then, while it runs, only the new ones on each native update.
final recordedFixesProvider = NotifierProvider.autoDispose
    .family<RecordedFixes, List<RecordedFix>, String>(RecordedFixes.new);

/// Keeps one recording's fixes in step with the file on the phone.
class RecordedFixes extends Notifier<List<RecordedFix>> {
  /// The fixes of recording [id].
  RecordedFixes(this.id);

  final String id;
  bool _reading = false;
  bool _again = false;

  @override
  List<RecordedFix> build() {
    ref.listen(recordingProvider, (_, next) {
      if (next.id == id) unawaited(_read());
    });
    // After build: reading needs the state build returns
    unawaited(Future.microtask(_read));
    return const [];
  }

  Future<void> _read() async {
    // An update while reading is read right after, never lost
    if (_reading) {
      _again = true;
      return;
    }
    _reading = true;
    try {
      do {
        _again = false;
        final fixes = await readFixes(id, from: state.length);
        if (!ref.mounted) return;
        if (fixes.isNotEmpty) state = [...state, ...fixes];
      } while (_again);
    } on PlatformException {
      // A deleted recording: nothing to draw
    } on MissingPluginException {
      // No native channel in widget tests or unsupported builds
    } finally {
      _reading = false;
    }
  }
}

/// Fetches a GPX only for an explicit export action.
Future<Uint8List> recordingGpx(String id) async =>
    (await _channel.invokeMethod<Uint8List>('gpx', id))!;

/// Names recording [id] (the running one too) [title], on the phone only.
Future<void> renameRecording(String id, String title) =>
    _channel.invokeMethod<void>('rename', {'id': id, 'title': title});

/// Permanently removes a local recording after confirmation in the UI.
Future<void> deleteRecording(String id) => _channel.invokeMethod<void>('delete', id);

/// A committed Watch file makes the local list and consented upload queue dirty.
final watchImportProvider = NotifierProvider<WatchImports, int>(WatchImports.new);

class WatchImports extends Notifier<int> {
  @override
  int build() => 0;

  void received() => state++;
}

/// Controls native recording without owning its lifecycle.
final recordingProvider = NotifierProvider<FreeRecorder, RecordingState>(FreeRecorder.new);

/// Syncs Flutter's controls to native events and an initial status read.
class FreeRecorder extends Notifier<RecordingState> {
  @override
  RecordingState build() {
    if (ref.watch(freeRecordingSupportedProvider)) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'watchImported' && ref.mounted) {
          ref.invalidate(localRecordingsProvider);
          ref.read(watchImportProvider.notifier).received();
        }
        if (call.method == 'changed' && ref.mounted) {
          final wasRecording = state.recording;
          _refresh(call.arguments as Map<Object?, Object?>);
          if (wasRecording && !state.recording) ref.invalidate(localRecordingsProvider);
        }
      });
      ref.onDispose(() => _channel.setMethodCallHandler(null));
      unawaited(_readStatus());
    }
    return _idle;
  }

  Future<void> _readStatus() async {
    try {
      final status = await _channel.invokeMapMethod<Object?, Object?>('status');
      if (ref.mounted && status != null) _refresh(status);
    } on PlatformException {
      // The manual action will show an actionable error if the service is unavailable.
    } on MissingPluginException {
      // The native channel is not present in widget tests or unsupported builds.
    }
  }

  void _refresh(Map<Object?, Object?> data) {
    state = (
      recording: data['recording'] == true,
      points: data['points'] as int? ?? 0,
      error: data['error'] as String?,
      id: data['id'] as String?,
      route: _route(data['route']),
      title: data['title'] as String?,
      end: switch (data['end']) {
        [final num lon, final num lat] => LatLng(lat.toDouble(), lon.toDouble()),
        _ => null,
      },
    );
  }

  /// Starts a new recording of [route] (titled [title], ending at [end]; [loop] when it ends where
  /// it started), or resumes recording [resume]. The native side requests location permission
  /// when needed.
  Future<void> start({
    String? resume,
    RecordingRoute? route,
    String? title,
    LatLng? end,
    bool loop = false,
  }) async {
    final status = await _channel.invokeMapMethod<Object?, Object?>(
      'start',
      resume != null
          ? {'id': resume}
          : {
              if (route != null) 'route': {'kind': route.kind, 'ref': route.ref},
              'title': ?title,
              if (end != null) 'end': [end.longitude, end.latitude],
              'loop': loop,
            },
    );
    if (ref.mounted && status != null) _refresh(status);
  }

  /// Stops capture, saying whether the hike is [completed] (else it can be resumed), and returns
  /// the number of saved fixes.
  Future<int> stop({required bool completed}) async {
    final points = await _channel.invokeMethod<int>('stop', {'completed': completed}) ?? 0;
    // The native event can arrive before or after the method reply. Refresh only
    // on the transition so the local list isn't invalidated twice.
    if (ref.mounted && state.recording) {
      state = (
        recording: false,
        points: points,
        error: null,
        id: null,
        route: null,
        title: null,
        end: null,
      );
      ref.invalidate(localRecordingsProvider);
    }
    return points;
  }
}

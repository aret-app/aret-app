/// Flutter interface to the iOS recorder. No network or account is involved.
library;

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

const _channel = MethodChannel('app.aret/free_recording');

/// Only iOS has a native recorder today; web and Android keep the existing activities view.
final freeRecordingSupportedProvider = Provider<bool>(
  (_) => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS,
);

/// Snapshot of a native recording; points count only after they are saved on disk.
typedef RecordingState = ({bool recording, int points, String? error});

/// Summary of one private recording, independent of the server's tracks.
class LocalRecording {
  /// Reads the native channel's summary.
  LocalRecording.fromMap(Map<Object?, Object?> data)
    : id = data['id']! as String,
      started = DateTime.fromMillisecondsSinceEpoch(((data['started']! as num) * 1000).round()),
      elapsed = Duration(seconds: (data['seconds']! as num).round()),
      points = data['points']! as int;

  final String id;
  final DateTime started;
  final Duration elapsed;
  final int points;
}

/// Local summaries, available even when signed out or offline.
final localRecordingsProvider = FutureProvider<List<LocalRecording>>((_) async {
  final rows = await _channel.invokeListMethod<Map<Object?, Object?>>('list');
  return [for (final row in rows ?? <Map<Object?, Object?>>[]) LocalRecording.fromMap(row)];
});

/// Fetches a GPX only for an explicit export action.
Future<Uint8List> recordingGpx(String id) async =>
    (await _channel.invokeMethod<Uint8List>('gpx', id))!;

/// Permanently removes a local recording after confirmation in the UI.
Future<void> deleteRecording(String id) => _channel.invokeMethod<void>('delete', id);

/// Controls native recording without owning its lifecycle.
final recordingProvider = NotifierProvider<FreeRecorder, RecordingState>(FreeRecorder.new);

/// Syncs Flutter's controls to native events and an initial status read.
class FreeRecorder extends Notifier<RecordingState> {
  @override
  RecordingState build() {
    if (ref.watch(freeRecordingSupportedProvider)) {
      _channel.setMethodCallHandler((call) async {
        if (call.method == 'changed' && ref.mounted) {
          final wasRecording = state.recording;
          _refresh(call.arguments as Map<Object?, Object?>);
          if (wasRecording && !state.recording) ref.invalidate(localRecordingsProvider);
        }
      });
      ref.onDispose(() => _channel.setMethodCallHandler(null));
      unawaited(_readStatus());
    }
    return (recording: false, points: 0, error: null);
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
    );
  }

  /// Starts a free recording; the native side requests location permission when needed.
  Future<void> start() async {
    final status = await _channel.invokeMapMethod<Object?, Object?>('start');
    if (ref.mounted && status != null) _refresh(status);
  }

  /// Stops capture and returns the number of saved fixes.
  Future<int> stop() async {
    final points = await _channel.invokeMethod<int>('stop') ?? 0;
    // The native event can arrive before or after the method reply. Refresh only
    // on the transition so the local list isn't invalidated twice.
    if (ref.mounted && state.recording) {
      state = (recording: false, points: points, error: null);
      ref.invalidate(localRecordingsProvider);
    }
    return points;
  }
}

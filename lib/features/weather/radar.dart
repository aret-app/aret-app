/// The rain radar (weather-svc `GET /v1/radar`): observed frames of the last two hours, one every 5
/// minutes where Radar-DPC has one, shown one at a time or animated.
///
/// The frame list is kept on the device (a few kB in the settings), so reopening the radar shows the
/// last known frames at once; their tiles stay in MapLibre's tile cache, which keeps each frame's
/// tiles for the 2 hours the API allows (`Cache-Control: max-age=7200`).
library;

import 'dart:async';
import 'dart:convert';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/generated/aret_api.dart';
import '../../app/providers.dart';

/// What the radar shows.
class RadarState {
  const RadarState({this.answer, this.index = 0, this.playing = false, this.failure});

  /// The frames: the newest list, or the last known one while it comes; loading only when none is
  /// known; null while the radar is off.
  final AsyncValue<RadarAnswer>? answer;

  /// The frame shown, oldest first.
  final int index;

  /// Animating through the frames.
  final bool playing;

  /// Why the last ask for the frame list failed (or took longer than [Radar.patience]); the frames
  /// shown stay the last known ones.
  final Object? failure;

  /// The frames loaded so far.
  List<RadarFrame> get frames => answer?.value?.frames ?? const [];

  /// Whether the radar is on.
  bool get on => answer != null;
}

/// The radar's state.
final radarProvider = NotifierProvider<Radar, RadarState>(Radar.new);

/// Loads the frames and steps through them.
class Radar extends Notifier<RadarState> {
  /// Time per frame while playing.
  static const step = Duration(seconds: 1);

  /// While the radar is on, the frame list is fetched again this often: the newest frames, and the
  /// map's login header renewed before it expires (10 minutes, `aret_map.dart`).
  static const refresh = Duration(minutes: 5);

  /// Time between asks while the server fills in the last hour (it takes about 2 s after a pause).
  static const poll = Duration(seconds: 4);

  /// Longest wait for the frame list, asks again included.
  static const patience = Duration(seconds: 20);

  /// Frames in a full hour, 5 minutes apart.
  static const hour = 12;

  /// How long a frame is kept on the device: the server's window, and the tiles' cache lifetime.
  static const keep = Duration(hours: 2);

  /// A newest frame older than this is outdated (weather-svc's `STALE_AFTER`).
  static const staleAfter = Duration(minutes: 15);

  static const _storeKey = 'radar.answer';

  Timer? _timer;
  Timer? _refresh;
  String? _pausedId;

  /// Counts openings and closings: an answer for an earlier one is dropped.
  int _session = 0;

  @override
  RadarState build() {
    ref.onDispose(() {
      _timer?.cancel();
      _refresh?.cancel();
    });
    return const RadarState();
  }

  Future<RadarAnswer> _fetch() async {
    final answer = await ref.read(aretApiProvider).weather.radar();
    if (!ref.read(appConfigProvider).isDev && answer.data.attribution.startsWith('DEMO')) {
      throw StateError('Radar unavailable');
    }
    return answer;
  }

  /// Turns the radar on: shows the last known frames at once, then asks for the newest.
  Future<void> load() async {
    final session = ++_session;
    _stop();
    _refresh?.cancel();
    _pausedId = null;
    final known = _stored();
    state = RadarState(
      answer: known == null ? const AsyncLoading() : AsyncData(known),
      index: (known?.frames.length ?? 1) - 1,
    );
    await _ask(session);
    if (session != _session) return;
    _refresh = Timer.periodic(refresh, (_) => _ask(session));
  }

  /// Asks for the frame list again after a failure, keeping the frame shown.
  Future<void> retry() => _ask(_session);

  /// Asks for the frame list; while the server is still filling in the last hour, asks again every
  /// [poll], for up to [patience] in all. With no answer in that time, keeps the frames shown and
  /// sets [RadarState.failure].
  Future<void> _ask(int session) async {
    var asking = true;
    RadarAnswer? got;
    Future<void> asks() async {
      while (asking) {
        final answer = await _fetch();
        if (!asking || session != _session) return;
        got = answer;
        _show(answer);
        if (hourComplete(answer)) return;
        await Future<void>.delayed(poll);
      }
    }

    try {
      await asks().timeout(patience);
    } on Object catch (error) {
      if (got != null || session != _session) return; // partial history, still shown
      state = RadarState(
        answer: state.answer is AsyncData ? state.answer : AsyncError(error, StackTrace.current),
        index: state.index,
        playing: state.playing,
        failure: error is TimeoutException
            ? DioException(
                requestOptions: RequestOptions(path: '/api/weather/v1/radar'),
                type: DioExceptionType.receiveTimeout,
              )
            : error,
      );
    } finally {
      asking = false;
    }
  }

  /// Shows a new frame list, keeping the frame the user picked if it is still listed.
  void _show(RadarAnswer answer) {
    final frames = answer.frames;
    // No frames yet (the server just woke up): keep the ones shown
    if (frames.isEmpty && state.frames.isNotEmpty) return;
    final paused = frames.indexWhere((frame) => frame.id == _pausedId);
    state = RadarState(
      answer: AsyncData(answer),
      index: frames.isEmpty
          ? 0
          : state.playing
          ? state.index % frames.length
          : (paused >= 0 ? paused : frames.length - 1),
      playing: state.playing,
    );
    if (frames.isNotEmpty) _save(answer);
  }

  /// The last frame list kept on the device, without frames older than [keep] (deleted from the
  /// store too); null if none is left.
  RadarAnswer? _stored() {
    try {
      final store = ref.read(sharedPreferencesProvider);
      final text = store.getString(_storeKey);
      if (text == null) return null;
      final kept = RadarAnswer.fromJson(jsonDecode(text) as Map<String, Object?>);
      final now = DateTime.now();
      final frames = [
        for (final frame in kept.frames)
          if (now.difference(frame.time) < keep) frame,
      ];
      if (frames.isEmpty) {
        unawaited(store.remove(_storeKey));
        return null;
      }
      return RadarAnswer(
        frames: frames,
        product: kept.product,
        minZoom: kept.minZoom,
        maxZoom: kept.maxZoom,
        bounds: kept.bounds,
        stale: kept.stale || now.difference(frames.last.time) > staleAfter,
        legend: kept.legend,
        data: kept.data,
      );
    } on Object {
      return null; // no store (tests), or one from an older app version: nothing known
    }
  }

  void _save(RadarAnswer answer) {
    try {
      unawaited(ref.read(sharedPreferencesProvider).setString(_storeKey, jsonEncode(answer)));
    } on Object {
      // No store (tests): the radar works without it
    }
  }

  /// Turns the radar off. The frame list stays on the device for the next opening.
  void hide() {
    _session++;
    _stop();
    _refresh?.cancel();
    state = const RadarState();
  }

  /// Shows frame [index] (and stops playing).
  void show(int index) {
    if (index < 0 || index >= state.frames.length) return;
    _stop();
    _pausedId = state.frames[index].id;
    state = RadarState(answer: state.answer, index: index, failure: state.failure);
  }

  /// Plays or pauses the animation.
  void togglePlay() {
    if (state.playing) {
      show(state.index);
      return;
    }
    if (state.frames.length < 2) return;
    state = RadarState(
      answer: state.answer,
      index: state.index,
      playing: true,
      failure: state.failure,
    );
    _timer = Timer.periodic(step, (_) {
      // The list can change while playing (refreshed every 5 minutes): count it every time
      final count = state.frames.length;
      state = RadarState(
        answer: state.answer,
        index: (state.index + 1) % count,
        playing: true,
        failure: state.failure,
      );
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }
}

/// Whether [answer] is up to date and has a frame for every 5 minutes of its last hour.
bool hourComplete(RadarAnswer answer) {
  final frames = answer.frames;
  if (answer.stale || frames.length < Radar.hour) return false;
  final from = frames.last.time.subtract(const Duration(hours: 1));
  return frames.where((frame) => frame.time.isAfter(from)).length >= Radar.hour;
}

/// The order the map loads the frames' tiles in: the frame shown, then newest to oldest.
List<String> prefetchOrder(List<RadarFrame> frames, int shown) => [
  if (shown >= 0 && shown < frames.length) frames[shown].id,
  for (final frame in frames.reversed)
    if (frame.id != frames.elementAtOrNull(shown)?.id) frame.id,
];

/// Frames whose tiles start loading together.
const prefetchBatch = 4;

/// Time between two batches: at most [prefetchBatch] frames a second, each a few tiles of the
/// visible area, keeps a phone far under the gateway's 1,200 tiles a minute.
const prefetchPause = Duration(seconds: 1);

/// Starts loading the tiles of the frames [pending] lists with [load], [prefetchBatch] at a time and
/// [prefetchPause] apart, until none is pending. [pending] is asked again before every batch, so a
/// newer list or another frame shown changes what comes next.
Future<void> prefetchFrames(
  List<String> Function() pending,
  Future<void> Function(String id) load,
) async {
  while (true) {
    final next = pending().take(prefetchBatch).toList();
    if (next.isEmpty) return;
    for (final id in next) {
      await load(id);
    }
    await Future<void>.delayed(prefetchPause);
  }
}

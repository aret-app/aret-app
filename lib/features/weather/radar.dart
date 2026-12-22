/// The rain radar (weather-svc `GET /v1/radar`): frames of the last two hours, one every 5 minutes,
/// shown one at a time or animated.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../api/generated/aret_api.dart';
import '../../app/providers.dart';

/// What the radar shows.
class RadarState {
  const RadarState({this.answer, this.index = 0, this.playing = false});

  /// The frames, once asked for; null while the radar is off.
  final AsyncValue<RadarAnswer>? answer;

  /// The frame shown, oldest first.
  final int index;

  /// Animating through the frames.
  final bool playing;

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

  Timer? _timer;
  Timer? _refresh;
  DateTime? _pausedAt;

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

  /// Turns the radar on: loads the frames and shows the newest.
  Future<void> load() async {
    _stop();
    _pausedAt = null;
    state = const RadarState(answer: AsyncLoading());
    final answer = await AsyncValue.guard(_fetch);
    if (state.answer == null) return; // turned off meanwhile
    state = RadarState(answer: answer, index: (answer.value?.frames.length ?? 1) - 1);
    _refresh?.cancel();
    _refresh = Timer.periodic(refresh, (_) => _update());
  }

  /// Follow the newest frame until the user picks a time or pauses playback.
  Future<void> _update() async {
    final answer = await AsyncValue.guard(_fetch);
    final count = answer.value?.frames.length ?? 0;
    // Turned off meanwhile, or no answer: keep the frames already shown
    if (state.answer == null || count == 0) return;
    final paused = answer.requireValue.frames.indexWhere((frame) => frame.time == _pausedAt);
    state = RadarState(
      answer: answer,
      index: state.playing ? state.index % count : (paused >= 0 ? paused : count - 1),
      playing: state.playing,
    );
  }

  /// Turns the radar off.
  void hide() {
    _stop();
    _refresh?.cancel();
    state = const RadarState();
  }

  /// Shows frame [index] (and stops playing).
  void show(int index) {
    if (index < 0 || index >= state.frames.length) return;
    _stop();
    _pausedAt = state.frames[index].time;
    state = RadarState(answer: state.answer, index: index);
  }

  /// Plays or pauses the animation.
  void togglePlay() {
    if (state.playing) {
      show(state.index);
      return;
    }
    if (state.frames.length < 2) return;
    state = RadarState(answer: state.answer, index: state.index, playing: true);
    _timer = Timer.periodic(step, (_) {
      // The list can change while playing (refreshed every 5 minutes): count it every time
      final count = state.frames.length;
      state = RadarState(answer: state.answer, index: (state.index + 1) % count, playing: true);
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }
}

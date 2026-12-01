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
  static const step = Duration(milliseconds: 400);

  Timer? _timer;

  @override
  RadarState build() {
    ref.onDispose(() => _timer?.cancel());
    return const RadarState();
  }

  /// Turns the radar on: loads the frames and shows the newest.
  Future<void> load() async {
    _stop();
    state = const RadarState(answer: AsyncLoading());
    final answer = await AsyncValue.guard(() => ref.read(aretApiProvider).weather.radar());
    if (state.answer == null) return; // turned off meanwhile
    state = RadarState(answer: answer, index: (answer.value?.frames.length ?? 1) - 1);
  }

  /// Turns the radar off.
  void hide() {
    _stop();
    state = const RadarState();
  }

  /// Shows frame [index] (and stops playing).
  void show(int index) {
    _stop();
    state = RadarState(answer: state.answer, index: index);
  }

  /// Plays or pauses the animation.
  void togglePlay() {
    if (state.playing) {
      _stop();
      state = RadarState(answer: state.answer, index: state.index);
      return;
    }
    final count = state.frames.length;
    if (count < 2) return;
    state = RadarState(answer: state.answer, index: state.index, playing: true);
    _timer = Timer.periodic(step, (_) {
      state = RadarState(answer: state.answer, index: (state.index + 1) % count, playing: true);
    });
  }

  void _stop() {
    _timer?.cancel();
    _timer = null;
  }
}

/// The phone's position as the map's location layer reports it (phones only; nothing is sent
/// anywhere).
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

/// The last position the map reported, or null before the first fix (or on the web).
final userPositionProvider = NotifierProvider<UserPosition, LatLng?>(UserPosition.new);

/// Expire GPS readiness once, even if MapLibre stops sending updates.
final recentPositionProvider = Provider.autoDispose<LatLng?>((ref) {
  ref.watch(userPositionProvider);
  final source = ref.read(userPositionProvider.notifier);
  final fix = source.recent;
  if (fix != null) {
    final remaining = source._observed!.add(UserPosition._validity).difference(DateTime.now());
    final timer = Timer(remaining, ref.invalidateSelf);
    ref.onDispose(timer.cancel);
  }
  return fix;
});

/// Holds the last reported position.
class UserPosition extends Notifier<LatLng?> {
  @override
  LatLng? build() => null;

  static const _validity = Duration(minutes: 2);
  DateTime? _observed;

  /// Do not pan to a cached fix after the phone has stopped reporting.
  LatLng? get recent {
    final at = _observed;
    if (at == null || DateTime.now().difference(at).abs() >= _validity) return null;
    return state;
  }

  /// A new fix from the map.
  void update(LatLng position, {DateTime? observed}) {
    final unchanged = position == state;
    _observed = observed ?? DateTime.now();
    state = position;
    // A cached fix and its fresh replacement can have identical coordinates.
    if (unchanged) ref.notifyListeners();
  }
}

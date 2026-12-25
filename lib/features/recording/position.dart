/// The phone's position as the map's location layer reports it (phones only; nothing is sent
/// anywhere).
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

/// The last position the map reported, or null before the first fix (or on the web).
final userPositionProvider = NotifierProvider<UserPosition, LatLng?>(UserPosition.new);

/// Holds the last reported position.
class UserPosition extends Notifier<LatLng?> {
  @override
  LatLng? build() => null;

  DateTime? _observed;

  /// Do not pan to a cached fix after the phone has stopped reporting.
  LatLng? get recent {
    final at = _observed;
    if (at == null || DateTime.now().difference(at).abs() > const Duration(minutes: 2)) return null;
    return state;
  }

  /// A new fix from the map.
  void update(LatLng position, {DateTime? observed}) {
    _observed = observed ?? DateTime.now();
    state = position;
  }
}

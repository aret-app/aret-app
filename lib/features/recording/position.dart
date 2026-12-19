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

  /// A new fix from the map.
  void update(LatLng position) => state = position;
}

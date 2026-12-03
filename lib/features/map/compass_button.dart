/// Our own compass, under the layers button: the map's built-in one sits in the same corner and
/// can't be tapped under our buttons. Shown only while the map is rotated; a tap turns it north up.
library;

import 'dart:math' as math;

import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:material_ui/material_ui.dart';

import '../../app/language.dart';

/// A needle pointing north while the map is rotated ([bearing] in degrees); hidden when north is up.
class CompassButton extends StatelessWidget {
  const CompassButton({super.key, required this.bearing, required this.onNorthUp});

  final ValueListenable<double> bearing;
  final VoidCallback onNorthUp;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder<double>(
    valueListenable: bearing,
    builder: (context, degrees, _) {
      if (degrees.abs() < 0.5 || (360 - degrees).abs() < 0.5) return const SizedBox.shrink();
      return Padding(
        padding: const EdgeInsets.only(top: 8),
        child: IconButton.filledTonal(
          tooltip: context.words('North up', 'Nord in alto'),
          onPressed: onNorthUp,
          icon: Transform.rotate(
            angle: -degrees * math.pi / 180,
            child: const Icon(Icons.navigation),
          ),
        ),
      );
    },
  );
}

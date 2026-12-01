/// Icons for the kinds of place the search returns.
library;

import 'package:material_ui/material_ui.dart';

/// The icon for a place kind (`peak`, `pass`, `hut`, `trailhead`, `settlement`).
IconData placeIcon(String kind) => switch (kind) {
  'peak' => Icons.landscape,
  'pass' => Icons.swap_vert,
  'hut' => Icons.cabin,
  'trailhead' => Icons.local_parking,
  'settlement' => Icons.location_city,
  _ => Icons.place,
};

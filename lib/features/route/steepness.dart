/// Steepness along a route, for the elevation chart: the absolute gradient over ~250 m, so steady
/// stretches read as bands instead of 50 m flickers (as in the backend's test console).
library;

import 'package:material_ui/material_ui.dart';

/// One steepness class: gradients below [below] percent.
class SteepnessClass {
  const SteepnessClass(this.below, this.label, this.color);

  final double below;
  final String label;
  final Color color;
}

/// Green (flat) to muted red (very steep).
const steepnessClasses = <SteepnessClass>[
  SteepnessClass(5, '< 5%', Color(0xFF7D9F94)),
  SteepnessClass(10, '5–10%', Color(0xFF91AE86)),
  SteepnessClass(15, '10–15%', Color(0xFFD2B675)),
  SteepnessClass(25, '15–25%', Color(0xFFE4A46C)),
  SteepnessClass(35, '25–35%', Color(0xFFD98260)),
  SteepnessClass(double.infinity, '≥ 35%', Color(0xFFC86C68)),
];

/// The class of a gradient in percent.
SteepnessClass steepnessOf(double percent) => steepnessClasses.firstWhere((c) => percent < c.below);

/// A profile sample: distance from the start and elevation, metres.
typedef Sample = ({double distance, double ele});

/// Index of the sample nearest to [distance] metres along; [samples] must not be empty.
int nearestSample(List<Sample> samples, double distance) {
  var best = 0;
  for (var i = 1; i < samples.length; i++) {
    if ((samples[i].distance - distance).abs() < (samples[best].distance - distance).abs()) {
      best = i;
    }
  }
  return best;
}

/// Absolute gradient (%) of the step from sample [i] to [i] + 1, measured from two samples before
/// to three after (about 250 m with samples every 50 m).
double gradientAt(List<Sample> samples, int i) {
  final a = samples[(i - 2).clamp(0, samples.length - 1)];
  final b = samples[(i + 3).clamp(0, samples.length - 1)];
  return b.distance > a.distance ? (b.ele - a.ele).abs() / (b.distance - a.distance) * 100 : 0;
}

/// How far is walked in each steepness class, in class order; classes not met are left out.
List<(SteepnessClass, double metres)> steepnessTotals(List<Sample> samples) {
  final walked = <SteepnessClass, double>{};
  for (var i = 0; i + 1 < samples.length; i++) {
    final c = steepnessOf(gradientAt(samples, i));
    walked[c] = (walked[c] ?? 0) + samples[i + 1].distance - samples[i].distance;
  }
  return [
    for (final c in steepnessClasses)
      if (walked[c] != null) (c, walked[c]!),
  ];
}

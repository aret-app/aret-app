/// Difficulty grades on routes: CAI and SAC scales from OpenStreetMap, or the kind of way.
library;

import '../../api/generated/aret_api.dart';

/// The official names, in order from easiest; shown when a grade is tapped or hovered.
const gradeNames = <String, String>{
  'T': 'CAI T, turistico',
  'E': 'CAI E, escursionistico',
  'EE': 'CAI EE, per escursionisti esperti',
  'EEA': 'CAI EEA, per escursionisti esperti con attrezzatura',
  'T1': 'SAC T1, hiking',
  'T2': 'SAC T2, mountain hiking',
  'T3': 'SAC T3, demanding mountain hiking',
  'T4': 'SAC T4, alpine hiking',
  'T5': 'SAC T5, demanding alpine hiking',
  'T6': 'SAC T6, difficult alpine hiking',
  'path': 'path without a grade in OpenStreetMap',
  'track': 'track (forest or farm road)',
  'road': 'road',
  'unknown': 'difficulty not recorded in OpenStreetMap',
};

/// Translates the explanation without changing the recorded grading code.
String gradeDescription(String grade, {bool italian = false}) {
  if (!italian) return gradeNames[grade] ?? grade;
  return switch (grade) {
    'T1' => 'SAC T1, escursionismo',
    'T2' => 'SAC T2, escursionismo di montagna',
    'T3' => 'SAC T3, escursionismo di montagna impegnativo',
    'T4' => 'SAC T4, escursionismo alpino',
    'T5' => 'SAC T5, escursionismo alpino impegnativo',
    'T6' => 'SAC T6, escursionismo alpino difficile',
    'path' => 'Sentiero senza grado in OpenStreetMap',
    'track' => 'Strada forestale o agricola',
    'road' => 'Strada',
    'unknown' => 'Difficoltà non indicata in OpenStreetMap',
    _ => gradeNames[grade] ?? grade,
  };
}

/// How far is walked at each grade, easiest first (`EEA-B` and the like count as `EEA`).
List<(String grade, double metres)> gradeTotals(List<GradedStretch> stretches) {
  final walked = <String, double>{};
  for (final stretch in stretches) {
    final grade = stretch.difficulty.startsWith('EEA') ? 'EEA' : stretch.difficulty;
    walked[grade] = (walked[grade] ?? 0) + (stretch.toM - stretch.fromM).toDouble();
  }
  final order = gradeNames.keys.toList();
  int rank(String grade) => order.contains(grade) ? order.indexOf(grade) : order.length;
  return walked.entries.map((e) => (e.key, e.value)).toList()
    ..sort((a, b) => rank(a.$1).compareTo(rank(b.$1)));
}

/// The hardest grades a planner may avoid, as `max_sac` (no limit by default, ADR-0006).
const sacLimits = <(int? maxSac, String label)>[
  (null, 'Any difficulty'),
  (1, 'Avoid harder than T1 (hiking)'),
  (2, 'Avoid harder than T2 (mountain hiking)'),
  (3, 'Avoid harder than T3 (demanding mountain hiking)'),
  (4, 'Avoid harder than T4 (alpine hiking)'),
  (5, 'Avoid harder than T5 (demanding alpine hiking)'),
];

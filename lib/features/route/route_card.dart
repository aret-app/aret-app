/// The detail card of a tour or a planned route: numbers and data only, never generated text.
library;

import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/language.dart';
import '../../app/minimal.dart';
import '../map/place_icons.dart';
import 'backend_labels.dart';
import 'elevation_chart.dart';
import 'format.dart';
import 'grades.dart';
import 'route_view.dart';
import 'steepness.dart';

/// Stats, difficulty along the way, the steepness chart, climbs and descents, places passed.
class RouteCard extends StatelessWidget {
  const RouteCard({
    super.key,
    required this.route,
    required this.credit,
    this.onMark,
    this.onGpx,
    this.weather,
    this.action,
    this.preview,
    this.subtitle,
  });

  final RouteView route;
  final Widget? preview;
  final String? subtitle;

  /// The data's credit (OpenStreetMap, TINITALY), shown under the card.
  final String credit;

  /// A spot to mark on the map (from the chart or a place), or null to clear it.
  final ValueChanged<LatLng?>? onMark;

  /// Downloads the route as GPX.
  final VoidCallback? onGpx;

  /// Optional weather panel, between the overview and the detailed route data.
  final Widget? weather;

  /// Optional main action (starting a recording at the route's start), above the GPX download.
  final Widget? action;

  /// The stats line: time, length, climb, descent, highest, lowest, hardest grade, shape.
  static String stats(RouteView route) => [
    '⏱ ${hoursMinutes(route.durationMin)}',
    km(route.lengthM),
    '↗ ${metresText(route.ascentM)}',
    '↘ ${metresText(route.descentM)}',
    if (route.highest != null) 'highest ${metresText(route.highest!.ele)}',
    if (route.lowest != null) 'lowest ${metresText(route.lowest!.ele)}',
    route.difficulty ?? 'not graded',
    route.shape,
  ].join(' · ');

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final grades = gradeTotals(route.difficulties);
    final steepness = steepnessTotals(route.samples);
    final slopes = [
      for (final s in route.climbs) (kind: context.words('↗ climb', '↗ salita'), slope: s),
      for (final s in route.descents) (kind: context.words('↘ descent', '↘ discesa'), slope: s),
    ]..sort((a, b) => a.slope.fromM.compareTo(b.slope.fromM));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(header: true, child: Text(route.title, style: Minimal.title)),
        if (subtitle case final line?)
          Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Text(line, style: Minimal.note(context)),
          ),
        if (preview case final map?) Padding(padding: const EdgeInsets.only(top: 11), child: map),
        const SizedBox(height: 13),
        MetricStrip(
          items: [
            (km(route.lengthM, italian: context.italian), context.words('Distance', 'Distanza')),
            ('+${metresText(route.ascentM)}', context.words('Ascent', 'Dislivello')),
            (hoursMinutes(route.durationMin), context.words('Est. time', 'Tempo stimato')),
          ],
        ),
        if (weather case final panel?) ...[const SizedBox(height: 10), panel],
        if (action case final button?) ...[const SizedBox(height: 8), button],
        const SizedBox(height: 10),
        Disclosure(
          title: context.words('Profile and stops', 'Profilo e tappe'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                routeGradeLabel(route.difficulty, italian: context.italian),
                style: Minimal.label,
              ),
              const SizedBox(height: 12),
              Text(
                [
                  context.words(
                    'Descent ${metresText(route.descentM)}',
                    'Discesa ${metresText(route.descentM)}',
                  ),
                  if (route.highest != null)
                    context.words(
                      'Highest ${metresText(route.highest!.ele)}',
                      'Quota massima ${metresText(route.highest!.ele)}',
                    ),
                  if (route.lowest != null)
                    context.words(
                      'Lowest ${metresText(route.lowest!.ele)}',
                      'Quota minima ${metresText(route.lowest!.ele)}',
                    ),
                ].join(' · '),
              ),
              if (grades.isNotEmpty) ...[
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      context.words('Difficulty along the way', 'Difficoltà lungo il percorso'),
                      style: theme.textTheme.labelLarge,
                    ),
                    for (final (grade, metres) in grades)
                      Tooltip(
                        message: gradeDescription(grade, italian: context.italian),
                        child: Chip(
                          visualDensity: VisualDensity.compact,
                          label: Text(
                            '${routeGradeLabel(grade, italian: context.italian)} ${km(metres, italian: context.italian)}',
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (route.samples.length >= 2) ...[
                const SizedBox(height: 12),
                ElevationChart(
                  samples: route.samples,
                  marks: [for (final p in route.placesPassed) p.distanceM.toDouble()],
                  onCursor: (distance) =>
                      onMark?.call(distance == null ? null : route.positionAt(distance)),
                ),
                const SizedBox(height: 4),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    for (final (steep, metres) in steepness)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(width: 14, height: 4, color: steep.color),
                          const SizedBox(width: 4),
                          Flexible(
                            child: Text(
                              '${steep.label} ${km(metres, italian: context.italian)}',
                              style: theme.textTheme.bodySmall,
                            ),
                          ),
                        ],
                      ),
                  ],
                ),
                Text(
                  context.words(
                    'Coloured by steepness: the absolute gradient over ~250 m.',
                    'La pendenza è calcolata in valore assoluto su circa 250 m.',
                  ),
                  style: theme.textTheme.bodySmall,
                ),
              ],
              if (slopes.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  context.words('Climbs and descents', 'Salite e discese'),
                  style: theme.textTheme.titleMedium,
                ),
                for (final (:kind, :slope) in slopes)
                  InkWell(
                    onTap: () => onMark?.call(route.positionAt(slope.fromM.toDouble())),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$kind · ${context.words("From", "Da")} ${km(slope.fromM, italian: context.italian)}',
                            style: Minimal.label,
                          ),
                          const SizedBox(height: 6),
                          LayoutBuilder(
                            builder: (context, box) {
                              final count =
                                  box.maxWidth >= MediaQuery.textScalerOf(context).scale(440)
                                  ? 4
                                  : box.maxWidth >= MediaQuery.textScalerOf(context).scale(210)
                                  ? 2
                                  : 1;
                              return Wrap(
                                runSpacing: 8,
                                children: [
                                  for (final (name, value) in [
                                    (
                                      context.words('Length', 'Lunghezza'),
                                      km(slope.toM - slope.fromM, italian: context.italian),
                                    ),
                                    (
                                      context.words('Change', 'Dislivello'),
                                      metresText(slope.changeM),
                                    ),
                                    (
                                      context.words('Average', 'Media'),
                                      '${slope.gradientPct.round()}%',
                                    ),
                                    (
                                      context.words('Steepest', 'Massima'),
                                      '${slope.maxGradientPct.round()}%',
                                    ),
                                  ])
                                    SizedBox(
                                      width: box.maxWidth / count,
                                      child: Column(
                                        crossAxisAlignment: CrossAxisAlignment.start,
                                        children: [
                                          Text(name, style: Minimal.note(context)),
                                          Text(value, style: Minimal.label),
                                        ],
                                      ),
                                    ),
                                ],
                              );
                            },
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
              if (route.placesPassed.isNotEmpty) ...[
                const SizedBox(height: 16),
                Text(
                  context.words('Along the way', 'Lungo il percorso'),
                  style: theme.textTheme.titleMedium,
                ),
                for (final (n, place) in route.placesPassed.indexed)
                  ListTile(
                    dense: true,
                    contentPadding: EdgeInsets.zero,
                    leading: CircleAvatar(radius: 12, child: Text('${n + 1}')),
                    title: Row(
                      children: [
                        Icon(placeIcon(place.kind), size: 16),
                        const SizedBox(width: 6),
                        Flexible(
                          child: Text(
                            placeDisplayName(place.name, place.kind, italian: context.italian),
                          ),
                        ),
                      ],
                    ),
                    subtitle: Text(
                      [
                        km(place.distanceM, italian: context.italian),
                        if (place.ele != null) metresText(place.ele!),
                      ].join(' · '),
                    ),
                    onTap: () => onMark?.call(
                      LatLng(place.position[1].toDouble(), place.position[0].toDouble()),
                    ),
                  ),
              ],
              const SizedBox(height: 12),
              Text(credit, style: theme.textTheme.bodySmall),

              if (onGpx != null) ...[
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: FilledButton.icon(
                    onPressed: onGpx,
                    icon: const Icon(Icons.download),
                    label: Text(context.words('Download GPX', 'Scarica GPX')),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

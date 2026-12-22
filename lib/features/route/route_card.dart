/// The detail card of a tour or a planned route: numbers and data only, never generated text.
library;

import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/language.dart';
import '../../app/map_with_panel.dart';
import '../../app/minimal.dart';
import '../map/place_icons.dart';
import 'backend_labels.dart';
import 'elevation_chart.dart';
import 'format.dart';
import 'grades.dart';
import 'route_view.dart';
import 'steepness.dart';

/// Stats, difficulty along the way, the elevation chart, climbs and descents, places passed.
class RouteCard extends StatelessWidget {
  const RouteCard({
    super.key,
    required this.route,
    required this.credit,
    this.onMark,
    this.onGpx,
    this.weather,
    this.subtitle,
  });

  final RouteView route;

  /// A short line under the title (where it starts, its shape); the hardest grade follows it.
  final String? subtitle;

  /// The data's credit (OpenStreetMap, TINITALY), shown at the card's end, never folded away.
  final String credit;

  /// A spot to mark on the map (from the chart or a place), or null to clear it.
  final ValueChanged<LatLng?>? onMark;

  /// Downloads the route as GPX.
  final VoidCallback? onGpx;

  /// Optional weather panel, between the overview and the detailed route data.
  final Widget? weather;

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
        Semantics(
          header: true,
          child: Text(route.title, style: Minimal.title.copyWith(fontSize: 26, letterSpacing: -1)),
        ),
        // The hardest grade is safety data: always in sight, above the details
        Padding(
          padding: const EdgeInsets.only(top: 5),
          child: Text(
            [?subtitle, routeGradeLabel(route.difficulty, italian: context.italian)].join(' · '),
            style: Minimal.note(context),
          ),
        ),
        const SizedBox(height: 13),
        MetricStrip(
          framed: true,
          center: true,
          items: [
            (km(route.lengthM, italian: context.italian), context.words('Distance', 'Distanza')),
            ('+${metresText(route.ascentM)}', context.words('Ascent', 'Dislivello')),
            (hoursMinutes(route.durationMin), context.words('Est. time', 'Tempo stimato')),
          ],
        ),
        if (route.samples.length >= 2 && route.samples.last.distance > 0) ...[
          const SizedBox(height: 10),
          SizedBox(
            width: double.infinity,
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              spacing: 10,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text(
                  context.words('Elevation profile', 'Profilo altimetrico'),
                  style: Minimal.heading,
                ),
                Text(context.words('Tap or drag', 'Tocca o scorri'), style: Minimal.note(context)),
              ],
            ),
          ),
          const SizedBox(height: 6),
          Container(
            decoration: BoxDecoration(
              color: theme.colorScheme.surfaceContainerLow,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: theme.colorScheme.outlineVariant),
            ),
            padding: const EdgeInsets.all(6),
            child: Builder(
              builder: (chart) => ElevationChart(
                key: ValueKey(
                  Object.hash(route.title, route.lengthM, Object.hashAll(route.positions)),
                ),
                height: 126,
                samples: route.samples,
                returns: route.shape != 'one way',
                onCursor: (distance) {
                  if (distance != null) InspectProfile(chart).dispatch(chart);
                  onMark?.call(distance == null ? null : route.positionAt(distance));
                },
              ),
            ),
          ),
        ],
        if (weather case final panel?) ...[const SizedBox(height: 10), panel],
        const SizedBox(height: 10),
        Disclosure(
          title: context.words('Route details', 'Dettagli del percorso'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              MetricStrip(
                framed: true,
                items: [
                  if (route.highest case final high?)
                    (metresText(high.ele), context.words('Highest point', 'Quota massima')),
                  ('+${metresText(route.ascentM)}', context.words('Ascent', 'Dislivello')),
                ],
              ),
              const SizedBox(height: 8),
              Text(
                [
                  context.words(
                    'Descent ${metresText(route.descentM)}',
                    'Discesa ${metresText(route.descentM)}',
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
                            '${routeGradeLabel(grade, italian: context.italian)} '
                            '${km(metres, italian: context.italian)}',
                          ),
                        ),
                      ),
                  ],
                ),
              ],
              if (route.samples.length >= 2) ...[
                const SizedBox(height: 12),
                Text(context.words('Gradients', 'Pendenze'), style: Minimal.label),
                Wrap(
                  spacing: 12,
                  runSpacing: 4,
                  children: [
                    for (final (steep, metres) in steepness)
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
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
                    'Absolute gradient over about 250 m.',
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
                            '$kind · ${context.words("From", "Da")} '
                            '${km(slope.fromM, italian: context.italian)}',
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
                Text(context.words('Waypoints', 'Tappe'), style: theme.textTheme.titleMedium),
                Ink(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: theme.colorScheme.outlineVariant),
                    color: theme.colorScheme.surfaceContainerLow,
                  ),
                  padding: const EdgeInsets.symmetric(horizontal: 10),
                  child: Column(
                    children: [
                      for (final (index, place) in route.placesPassed.indexed)
                        ListTile(
                          dense: true,
                          contentPadding: EdgeInsets.zero,
                          leading: CircleAvatar(
                            radius: 12,
                            backgroundColor: theme.colorScheme.primary,
                            foregroundColor: theme.colorScheme.onPrimary,
                            child: Text('${index + 1}', style: Minimal.label),
                          ),
                          title: Row(
                            children: [
                              Icon(placeIcon(place.kind), size: 16),
                              const SizedBox(width: 6),
                              Flexible(
                                child: Text(
                                  placeDisplayName(
                                    place.name,
                                    place.kind,
                                    italian: context.italian,
                                  ),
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
                  ),
                ),
              ],
              if (onGpx != null) ...[
                const SizedBox(height: 16),
                SizedBox(
                  width: double.infinity,
                  child: OutlinedButton.icon(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(48, 52),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                    ),
                    onPressed: onGpx,
                    icon: const Icon(Icons.download),
                    label: Text(context.words('Download GPX', 'Esporta GPX')),
                  ),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        Text(context.words('Route data', 'Dati del percorso'), style: Minimal.label),
        Text(credit, style: Minimal.note(context, 11)),
      ],
    );
  }
}

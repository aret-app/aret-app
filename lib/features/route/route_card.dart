/// The detail card of a tour or a planned route: numbers and data only, never generated text.
library;

import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart' show Slope, PlacePassed;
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
    final it = context.italian;
    final scheme = theme.colorScheme;
    final steepness = steepnessTotals(route.samples);
    final slopes = [
      for (final s in route.climbs) (kind: context.words('↗ climb', '↗ salita'), slope: s),
      for (final s in route.descents) (kind: context.words('↘ descent', '↘ discesa'), slope: s),
    ]..sort((a, b) => a.slope.fromM.compareTo(b.slope.fromM));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Semantics(
                    header: true,
                    child: Text(
                      route.title,
                      style: Minimal.title.copyWith(fontSize: 26, letterSpacing: -1),
                    ),
                  ),
                  if (subtitle != null) Text(subtitle!, style: Minimal.note(context)),
                ],
              ),
            ),
            const SizedBox(width: 8),
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 112),
              child: Container(
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(20),
                  color: scheme.primaryContainer,
                ),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
                child: Text(
                  routeGradeLabel(route.difficulty, italian: it),
                  style: Minimal.label.copyWith(color: scheme.onPrimaryContainer),
                ),
              ),
            ),
          ],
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
              Text(route.title, style: Minimal.heading),
              Text(
                context.words('Track elevations', 'Quote del tracciato'),
                style: Minimal.note(context),
              ),
              const SizedBox(height: 6),
              MetricStrip(
                framed: true,
                compact: true,
                center: true,
                items: [
                  if (route.lowest case final low?)
                    (metresText(low.ele), context.words('Minimum', 'Minima')),
                  if (route.highest case final high?)
                    (metresText(high.ele), context.words('Maximum', 'Massima')),
                  ('+${metresText(route.ascentM)}', context.words('Ascent', 'Dislivello')),
                  (metresText(route.descentM), context.words('Descent', 'Discesa')),
                ],
              ),
              if (grades.isNotEmpty)
                _Distribution(
                  context.words('Difficulty along the way', 'Difficoltà lungo il percorso'),
                  [
                    for (final (i, (grade, m)) in grades.indexed)
                      (
                        routeGradeLabel(grade, italian: it),
                        m,
                        Color.lerp(
                          scheme.onSurfaceVariant,
                          scheme.primary,
                          (i + 1) / grades.length,
                        )!,
                        gradeDescription(grade, italian: it),
                      ),
                  ],
                ),
              if (steepness.isNotEmpty)
                _Distribution(context.words('Gradient distribution', 'Distribuzione pendenze'), [
                  for (final c in steepnessClasses)
                    (
                      c.label,
                      steepness.where((r) => r.$1 == c).firstOrNull?.$2 ?? 0.0,
                      c.color,
                      c.label,
                    ),
                ]),
              if (slopes.isNotEmpty)
                _Preview(
                  title: context.words('Climbs and descents', 'Salite e discese'),
                  paired: true,
                  children: [
                    for (final entry in slopes)
                      _SlopeCard(
                        entry.kind,
                        entry.slope,
                        () => onMark?.call(route.positionAt(entry.slope.fromM.toDouble())),
                      ),
                  ],
                ),
              if (route.placesPassed.isNotEmpty)
                _Preview(
                  title: context.words('Waypoints', 'Tappe'),
                  children: [
                    for (final (index, place) in route.placesPassed.indexed)
                      _Stop(index + 1, place, onMark),
                  ],
                ),
              Disclosure(
                title: context.words('Methods and limits', 'Metodi e limiti'),
                child: Text(
                  context.words(
                    'The maximum comes from sampled track elevations. Waypoints use catalogue positions and elevations and can lie up to 75 m from a sample. Absolute gradient over about 250 m. Only major climbs and descents are listed.',
                    'La massima deriva dai campioni della traccia. Le tappe riportano posizione e quota di catalogo e possono distare fino a 75 m da un campione. Pendenza assoluta su circa 250 m. Sono elencate solo salite e discese principali.',
                  ),
                  style: Minimal.note(context),
                ),
              ),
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

class _Distribution extends StatelessWidget {
  const _Distribution(this.title, this.parts);
  final String title;
  final List<(String, double, Color, String)> parts;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      const SizedBox(height: 12),
      Text(title, style: Minimal.label),
      const SizedBox(height: 7),
      ClipRRect(
        borderRadius: BorderRadius.circular(5),
        child: Row(
          children: [
            for (final (_, m, color, _) in parts)
              if (m > 0)
                Expanded(
                  flex: (m * 100).ceil(),
                  child: Container(
                    height: 10,
                    color: color,
                    margin: const EdgeInsets.only(right: 1),
                  ),
                ),
          ],
        ),
      ),
      const SizedBox(height: 6),
      LayoutBuilder(
        builder: (context, box) {
          final unit = parts.any((p) => p.$1.length > 9) ? 160.0 : 112.0;
          final n = (box.maxWidth / MediaQuery.textScalerOf(context).scale(unit)).floor().clamp(
            1,
            3,
          );
          return Wrap(
            runSpacing: 6,
            children: [
              for (final (label, m, color, description) in parts)
                SizedBox(
                  width: box.maxWidth / n,
                  child: Tooltip(
                    message: description,
                    child: Row(
                      children: [
                        Icon(Icons.circle, size: 8, color: color),
                        const SizedBox(width: 4),
                        Expanded(child: Text(label, style: Minimal.label.copyWith(fontSize: 11))),
                        Flexible(
                          child: Text(
                            km(m, italian: context.italian),
                            style: Minimal.note(context, 10),
                          ),
                        ),
                        const SizedBox(width: 5),
                      ],
                    ),
                  ),
                ),
            ],
          );
        },
      ),
    ],
  );
}

class _Preview extends StatefulWidget {
  const _Preview({required this.title, required this.children, this.paired = false});
  final String title;
  final List<Widget> children;
  final bool paired;
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  bool all = false;
  @override
  Widget build(BuildContext context) {
    final limit = widget.paired ? 2 : 3;
    return Column(
      children: [
        SizedBox(
          width: double.infinity,
          child: Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(widget.title, style: Minimal.heading),
              if (widget.children.length > limit)
                TextButton(
                  onPressed: () => setState(() => all = !all),
                  child: Text(
                    all ? context.words('Less', 'Riduci') : context.words('See all', 'Vedi tutte'),
                  ),
                ),
            ],
          ),
        ),
        LayoutBuilder(
          builder: (context, box) {
            final paired =
                widget.paired && box.maxWidth >= MediaQuery.textScalerOf(context).scale(300);
            return Wrap(
              spacing: 8,
              runSpacing: widget.paired ? 8 : 0,
              children: [
                for (final item in widget.children.take(all ? widget.children.length : limit))
                  SizedBox(width: paired ? (box.maxWidth - 8) / 2 : box.maxWidth, child: item),
              ],
            );
          },
        ),
      ],
    );
  }
}

class _SlopeCard extends StatefulWidget {
  const _SlopeCard(this.kind, this.s, this.mark);
  final String kind;
  final Slope s;
  final VoidCallback mark;
  @override
  State<_SlopeCard> createState() => _SlopeCardState();
}

class _SlopeCardState extends State<_SlopeCard> {
  bool expanded = false;
  @override
  Widget build(BuildContext context) {
    final s = widget.s;
    final kind = widget.kind;
    final scheme = Theme.of(context).colorScheme;
    return Material(
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(
        side: BorderSide(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(14),
      ),
      child: InkWell(
        onTap: () {
          setState(() => expanded = !expanded);
          widget.mark();
        },
        child: Padding(
          padding: const EdgeInsets.all(9),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(child: Text('$kind · ${metresText(s.changeM)}', style: Minimal.label)),
                  Icon(expanded ? Icons.expand_less : Icons.expand_more, size: 16),
                ],
              ),
              if (!expanded)
                Text(
                  '${km(s.toM - s.fromM, italian: context.italian)} · ${context.words("avg", "media")} ${s.gradientPct.round()}%',
                  style: Minimal.note(context, 11),
                )
              else ...[
                Text(
                  '${context.words("From", "Da")} ${km(s.fromM, italian: context.italian)}',
                  style: Minimal.note(context, 11),
                ),
                for (final (name, value) in [
                  (
                    context.words('Length', 'Lunghezza'),
                    km(s.toM - s.fromM, italian: context.italian),
                  ),
                  (context.words('Average', 'Media'), '${s.gradientPct.round()}%'),
                  (context.words('Steepest', 'Massima'), '${s.maxGradientPct.round()}%'),
                ])
                  Row(
                    children: [
                      Expanded(child: Text(name, style: Minimal.note(context, 11))),
                      Flexible(child: Text(value, style: Minimal.label.copyWith(fontSize: 12))),
                    ],
                  ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _Stop extends StatelessWidget {
  const _Stop(this.index, this.place, this.mark);
  final int index;
  final PlacePassed place;
  final ValueChanged<LatLng?>? mark;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return InkWell(
      onTap: () => mark?.call(LatLng(place.position[1].toDouble(), place.position[0].toDouble())),
      child: IntrinsicHeight(
        child: Row(
          children: [
            SizedBox(
              width: 26,
              child: Stack(
                alignment: Alignment.center,
                children: [
                  VerticalDivider(color: scheme.outlineVariant),
                  CircleAvatar(
                    radius: 12,
                    backgroundColor: scheme.primaryContainer,
                    foregroundColor: scheme.onPrimaryContainer,
                    child: Text('$index', style: Minimal.label),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Container(
                constraints: const BoxConstraints(minHeight: 46),
                alignment: Alignment.centerLeft,
                child: Wrap(
                  spacing: 10,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    Text(
                      placeDisplayName(place.name, place.kind, italian: context.italian),
                      style: Minimal.label,
                    ),
                    Text(
                      [
                        km(place.distanceM, italian: context.italian),
                        if (place.ele != null)
                          '${metresText(place.ele!)} · ${context.words("catalogue", "catalogo")}',
                      ].join(' · '),
                      style: Minimal.note(context, 11),
                    ),
                  ],
                ),
              ),
            ),
            Icon(placeIcon(place.kind), size: 16, color: scheme.onSurfaceVariant),
          ],
        ),
      ),
    );
  }
}

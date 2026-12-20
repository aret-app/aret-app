/// The elevation profile, coloured by steepness. Moving over it (mouse) or along it (finger)
/// reports the distance, so the map can mark the spot.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/language.dart';
import 'format.dart';
import 'steepness.dart';

/// Elevation over distance, each step filled in its steepness class's colour.
class ElevationChart extends StatefulWidget {
  const ElevationChart({
    super.key,
    required this.samples,
    this.marks = const [],
    this.onCursor,
    this.height = 180,
  });

  /// The profile, at least two samples.
  final List<Sample> samples;

  /// Distances to mark with a numbered tick (the places passed).
  final List<double> marks;

  /// The distance under the pointer, or null when it leaves.
  final ValueChanged<double?>? onCursor;
  final double height;

  @override
  State<ElevationChart> createState() => _ElevationChartState();
}

class _ElevationChartState extends State<ElevationChart> {
  double? _cursor;

  void _point(Offset local, double width) {
    final length = widget.samples.lastOrNull?.distance ?? 0;
    if (length <= 0) return; // fewer than two samples, or a track that never moved
    final plot = width - _ChartPainter.left - _ChartPainter.right;
    if (plot <= 0) return;
    final distance = ((local.dx - _ChartPainter.left) / plot * length).clamp(0.0, length);
    setState(() => _cursor = distance);
    widget.onCursor?.call(distance);
  }

  void _leave() {
    setState(() => _cursor = null);
    widget.onCursor?.call(null);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final elevations = widget.samples.map((sample) => sample.ele);
        return Semantics(
          image: true,
          label: elevations.isEmpty
              ? context.words(
                  'Elevation profile unavailable',
                  'Profilo altimetrico non disponibile',
                )
              : context.italian
              ? 'Profilo altimetrico su ${km(widget.samples.last.distance, italian: true)}, quota da ${metresText(elevations.reduce(math.min))} a ${metresText(elevations.reduce(math.max))}.'
              : 'Elevation profile over ${km(widget.samples.last.distance)}, '
                    'from ${metresText(elevations.reduce(math.min))} to ${metresText(elevations.reduce(math.max))}.',
          child: MouseRegion(
            onHover: (event) => _point(event.localPosition, width),
            onExit: (_) => _leave(),
            child: GestureDetector(
              onHorizontalDragUpdate: (details) => _point(details.localPosition, width),
              onHorizontalDragEnd: (_) => _leave(),
              onTapDown: (details) => _point(details.localPosition, width),
              child: Stack(
                alignment: Alignment.topCenter,
                children: [
                  CustomPaint(
                    size: Size(width, widget.height),
                    painter: _ChartPainter(
                      italian: context.italian,
                      samples: widget.samples,
                      marks: widget.marks,
                      cursor: _cursor,
                      axis: theme.colorScheme.outline,
                      cursorColor: theme.colorScheme.onSurface,
                      text: theme.textTheme.labelSmall ?? const TextStyle(fontSize: 11),
                    ),
                  ),
                  if (_cursor case final distance?)
                    Builder(
                      builder: (context) {
                        final i = widget.samples
                            .indexWhere((s) => s.distance >= distance)
                            .clamp(0, widget.samples.length - 1);
                        return Container(
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
                          decoration: BoxDecoration(
                            color: theme.colorScheme.surface,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              '${km(distance, italian: context.italian)} · '
                              '${widget.samples[i].ele.round()} m · '
                              '${gradientAt(widget.samples, i).round()}%',
                              key: const ValueKey('elevation-readout'),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.labelMedium,
                            ),
                          ),
                        );
                      },
                    ),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}

class _ChartPainter extends CustomPainter {
  _ChartPainter({
    required this.italian,
    required this.samples,
    required this.marks,
    required this.cursor,
    required this.axis,
    required this.cursorColor,
    required this.text,
  });

  static const left = 44.0;
  static const right = 8.0;
  static const top = 8.0;
  static const bottom = 20.0;

  final List<Sample> samples;
  final List<double> marks;
  final double? cursor;
  final bool italian;
  final Color axis;
  final Color cursorColor;
  final TextStyle text;

  /// 1, 2 or 5 × 10ⁿ: round steps for about [ticks] ticks over [range].
  static double niceStep(double range, int ticks) {
    final rough = range / ticks;
    final power = math.pow(10, (math.log(rough) / math.ln10).floor()).toDouble();
    final step = [1.0, 2.0, 5.0, 10.0].firstWhere((m) => m * power >= rough);
    return step * power;
  }

  late double _width;

  void _label(Canvas canvas, String label, Offset at, {bool alignRight = false}) {
    final painter = TextPainter(
      text: TextSpan(
        text: label,
        style: text.copyWith(color: axis),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: _width);
    final x = alignRight ? at.dx - painter.width : at.dx;
    painter.paint(canvas, Offset(x.clamp(0.0, math.max(0.0, _width - painter.width)), at.dy));
  }

  @override
  void paint(Canvas canvas, Size size) {
    _width = size.width;
    final length = samples.lastOrNull?.distance ?? 0;
    if (length <= 0) return; // nothing to draw, and the axis steps would divide by zero
    if (size.width <= left + right) return;
    final elevations = samples.map((s) => s.ele);
    final yStep = niceStep(
      math.max(elevations.reduce(math.max) - elevations.reduce(math.min), 100),
      4,
    );
    final low = (elevations.reduce(math.min) / yStep).floor() * yStep;
    final high = math.max(low + yStep, (elevations.reduce(math.max) / yStep).ceil() * yStep);
    final plotWidth = size.width - left - right;
    final plotHeight = size.height - top - bottom;
    double x(double distance) => left + distance / length * plotWidth;
    double y(double ele) => top + (high - ele) / (high - low) * plotHeight;

    final grid = Paint()
      ..color = axis.withValues(alpha: 0.3)
      ..strokeWidth = 1;
    for (var ele = low; ele <= high + 0.1; ele += yStep) {
      canvas.drawLine(Offset(left, y(ele)), Offset(size.width - right, y(ele)), grid);
      _label(canvas, '${ele.round()} m', Offset(left - 4, y(ele) - 7), alignRight: true);
    }
    final xStep = niceStep(length / 1000, 5) * 1000;
    for (var d = 0.0; d <= length + 1; d += xStep) {
      _label(
        canvas,
        km(d, italian: italian).replaceAll(italian ? ',0 km' : '.0 km', ' km'),
        Offset(x(d) - 10, size.height - bottom + 4),
      );
    }

    // Each step as a trapezoid down to the base, in its steepness colour
    for (var i = 0; i + 1 < samples.length; i++) {
      final a = samples[i];
      final b = samples[i + 1];
      final path = Path()
        ..moveTo(x(a.distance), y(a.ele))
        ..lineTo(x(b.distance), y(b.ele))
        ..lineTo(x(b.distance), y(low))
        ..lineTo(x(a.distance), y(low))
        ..close();
      canvas.drawPath(path, Paint()..color = steepnessOf(gradientAt(samples, i)).color);
    }

    final markPaint = Paint()
      ..color = axis
      ..strokeWidth = 1;
    for (var n = 0; n < marks.length; n++) {
      final at = x(marks[n]);
      canvas.drawLine(Offset(at, top), Offset(at, top + 6), markPaint);
      _label(canvas, '${n + 1}', Offset(at - 3, top + 6));
    }

    final at = cursor;
    if (at != null) {
      final cursorPaint = Paint()
        ..color = cursorColor
        ..strokeWidth = 1.5;
      canvas.drawLine(Offset(x(at), top), Offset(x(at), size.height - bottom), cursorPaint);
    }
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.italian != italian ||
      old.samples != samples ||
      old.cursor != cursor ||
      old.marks != marks ||
      old.axis != axis;
}

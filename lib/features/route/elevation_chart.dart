/// Interactive profile of the recorded or planned samples.
library;

import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../../app/language.dart';
import 'format.dart';
import 'steepness.dart';

/// Elevation over distance, using a single accent.
class ElevationChart extends StatefulWidget {
  const ElevationChart({
    super.key,
    required this.samples,
    this.onCursor,
    this.height = 180,
    this.returns = false,
  });

  /// The profile, at least two samples.
  final List<Sample> samples;

  /// Distance of the selected sample. Selection persists after release.
  final ValueChanged<double?>? onCursor;
  final double height;
  final bool returns;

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
    final raw = ((local.dx - _ChartPainter.left) / plot * length).clamp(0.0, length);
    _select(nearestSample(widget.samples, raw));
  }

  void _select(int index) {
    final distance = widget.samples[index.clamp(0, widget.samples.length - 1)].distance;

    setState(() => _cursor = distance);
    widget.onCursor?.call(distance);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return LayoutBuilder(
      builder: (context, constraints) {
        final width = constraints.maxWidth;
        final elevations = widget.samples.map((sample) => sample.ele);
        return Semantics(
          slider: true,
          onIncrease: elevations.isEmpty
              ? null
              : () => _select(nearestSample(widget.samples, _cursor ?? 0) + 1),
          onDecrease: elevations.isEmpty
              ? null
              : () => _select(nearestSample(widget.samples, _cursor ?? 0) - 1),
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

            child: GestureDetector(
              onHorizontalDragUpdate: (details) => _point(details.localPosition, width),
              onHorizontalDragStart: (d) => _point(d.localPosition, width),
              onTapDown: (details) => _point(details.localPosition, width),
              child: Stack(
                alignment: Alignment.topCenter,
                children: [
                  CustomPaint(
                    size: Size(width, widget.height),
                    painter: _ChartPainter(
                      italian: context.italian,
                      samples: widget.samples,
                      cursor: _cursor,
                      axis: theme.colorScheme.onSurfaceVariant,
                      returns: widget.returns,
                      cursorColor: theme.colorScheme.primary,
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
                            color: theme.colorScheme.primaryContainer,
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Semantics(
                            liveRegion: true,
                            child: Text(
                              '${km(distance, italian: context.italian)} · '
                              '${widget.samples[i].ele.round()} m',
                              key: const ValueKey('elevation-readout'),
                              textAlign: TextAlign.center,
                              style: theme.textTheme.labelMedium?.copyWith(
                                color: theme.colorScheme.onPrimaryContainer,
                              ),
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
    required this.cursor,
    required this.axis,
    required this.returns,
    required this.cursorColor,
    required this.text,
  });

  static const left = 44.0;
  static const right = 8.0;
  static const top = 29.0;
  static const bottom = 20.0;

  final List<Sample> samples;
  final double? cursor;
  final bool italian, returns;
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
    _label(canvas, italian ? 'Partenza' : 'Start', Offset(left, size.height - bottom + 3));
    final end = returns ? (italian ? 'Rientro' : 'Return') : (italian ? 'Arrivo' : 'End');
    _label(
      canvas,
      '${km(length, italian: italian)} · $end',
      Offset(size.width - right, size.height - bottom + 3),
      alignRight: true,
    );
    if (plotWidth > 220) {
      _label(
        canvas,
        km(length / 2, italian: italian),
        Offset(x(length / 2) - 20, size.height - bottom + 3),
      );
    }
    Offset point(Sample s) => Offset(x(s.distance), y(s.ele));
    final path = Path()..addPolygon(samples.map(point).toList(), false);
    canvas.drawPath(
      Path.from(path)
        ..lineTo(x(length), y(low))
        ..lineTo(left, y(low))
        ..close(),
      Paint()..color = cursorColor.withValues(alpha: .16),
    );
    canvas.drawPath(
      path,
      Paint()
        ..color = cursorColor
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = 2.6
        ..style = PaintingStyle.stroke,
    );
    final at = cursor;
    final sample = at == null
        ? samples.reduce((a, b) => a.ele >= b.ele ? a : b)
        : samples[nearestSample(samples, at)];
    final dot = point(sample);
    if (at == null) {
      _label(
        canvas,
        '${italian ? 'Punto alto' : 'High point'} · ${sample.ele.round()} m',
        Offset(dot.dx - 48, 3),
      );
    } else {
      canvas.drawLine(
        dot,
        Offset(dot.dx, y(low)),
        Paint()
          ..color = cursorColor
          ..strokeWidth = 1.5,
      );
      canvas.drawCircle(dot, 6, Paint()..color = const Color(0xffffffff));
    }
    canvas.drawCircle(dot, 4, Paint()..color = cursorColor);
  }

  @override
  bool shouldRepaint(_ChartPainter old) =>
      old.italian != italian ||
      old.samples != samples ||
      old.cursor != cursor ||
      old.axis != axis ||
      old.cursorColor != cursorColor ||
      old.returns != returns;
}

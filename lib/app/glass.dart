/// Ossidiana Minimal's frosted glass surfaces and its line icons, for controls over the map.
library;

import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/rendering.dart' show PlatformViewHitTestBehavior;
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'theme.dart';

/// Whether to draw glass opaque: iOS's Reduce Transparency setting.
final opaqueGlassProvider = StreamProvider<bool>((ref) {
  if (kIsWeb || defaultTargetPlatform != TargetPlatform.iOS) return Stream.value(false);
  return const EventChannel('aret/reduceTransparency').receiveBroadcastStream().cast<bool>();
});

/// One capability check per app, including builds made with an older iOS SDK.
final _controlGlassProvider = FutureProvider<bool>((ref) async {
  try {
    return await const MethodChannel('aret/controlGlass').invokeMethod<bool>('available') ?? false;
  } on MissingPluginException {
    return false;
  } on PlatformException {
    return false;
  }
});

/// Only floating controls opt in. Never stack a Flutter filter over UIKit glass.
bool useControlGlass(BuildContext context, WidgetRef ref) =>
    !kIsWeb &&
    defaultTargetPlatform == TargetPlatform.iOS &&
    !MediaQuery.highContrastOf(context) &&
    !MediaQuery.disableAnimationsOf(context) &&
    !MediaQuery.accessibleNavigationOf(context) &&
    ref.watch(opaqueGlassProvider).value == false &&
    ref.watch(_controlGlassProvider).value == true;

/// A non-interactive platform view behind the original Flutter control.
class ControlGlass extends StatelessWidget {
  const ControlGlass({super.key, required this.radius, required this.child});
  final double radius;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    return Stack(
      children: [
        Positioned.fill(
          child: ExcludeSemantics(
            child: IgnorePointer(
              child: UiKitView(
                key: ValueKey((dark, radius)),
                viewType: 'aret/controlGlass',
                hitTestBehavior: PlatformViewHitTestBehavior.transparent,
                creationParamsCodec: const StandardMessageCodec(),
                creationParams: {'dark': dark, 'radius': radius},
              ),
            ),
          ),
        ),
        child,
      ],
    );
  }
}

/// A rounded, blurred translucent surface over the map; opaque when the system
/// asks for less transparency or more contrast.
class Glass extends ConsumerWidget {
  const Glass({super.key, required this.child, this.radius = 24, this.control = false});

  final Widget child;

  /// A floating control eligible for the system material.
  final bool control;

  /// The corners' radius.
  final double radius;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final opaque =
        (ref.watch(opaqueGlassProvider).value ?? true) || MediaQuery.highContrastOf(context);
    if (control && useControlGlass(context, ref)) {
      return ControlGlass(
        radius: radius,
        child: Padding(
          padding: const EdgeInsets.all(1),
          child: Material(type: MaterialType.transparency, child: child),
        ),
      );
    }
    final corners = BorderRadius.circular(radius);
    final body = Container(
      decoration: BoxDecoration(
        borderRadius: corners,
        color: opaque
            ? theme.colorScheme.surface
            : theme.extension<GlassTint>()?.color ?? theme.colorScheme.surface,
      ),
      padding: const EdgeInsets.all(1),
      foregroundDecoration: BoxDecoration(
        borderRadius: corners,
        border: Border.all(color: theme.colorScheme.outlineVariant, width: opaque ? 1 : 0.5),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );
    return ClipRRect(
      borderRadius: corners,
      child: opaque
          ? body
          : BackdropFilter(filter: ImageFilter.blur(sigmaX: 19, sigmaY: 19), child: body),
    );
  }
}

/// The line icons [LineIcon] draws.
enum Glyph { map, plan, record, activity, profile, search }

/// A thin-stroked [Glyph], in [color] or the theme's text colour.
class LineIcon extends StatelessWidget {
  const LineIcon(this.glyph, {super.key, this.size = 17, this.color});

  final Glyph glyph;

  /// Width and height, in logical pixels.
  final double size;

  final Color? color;
  @override
  Widget build(BuildContext context) => CustomPaint(
    size: Size.square(size),
    painter: _Stroke(glyph, color ?? Theme.of(context).colorScheme.onSurface),
  );
}

class _Stroke extends CustomPainter {
  _Stroke(this.glyph, this.color);
  final Glyph glyph;
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final pen = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    switch (glyph) {
      case Glyph.map:
        path
          ..moveTo(3, 5.5)
          ..lineTo(9, 3)
          ..lineTo(15, 5.5)
          ..lineTo(21, 3)
          ..lineTo(21, 18.5)
          ..lineTo(15, 21)
          ..lineTo(9, 18.5)
          ..lineTo(3, 21)
          ..close()
          ..moveTo(9, 3)
          ..lineTo(9, 18.5)
          ..moveTo(15, 5.5)
          ..lineTo(15, 21);
      case Glyph.plan:
        canvas.drawCircle(const Offset(5, 18), 2, pen);
        canvas.drawCircle(const Offset(19, 6), 2, pen);
        path
          ..moveTo(7, 18)
          ..lineTo(13, 18)
          ..arcToPoint(const Offset(13, 12), radius: const Radius.circular(3), clockwise: false)
          ..lineTo(11, 12)
          ..arcToPoint(const Offset(11, 6), radius: const Radius.circular(3))
          ..lineTo(17, 6);
      case Glyph.record:
        canvas.drawCircle(const Offset(12, 12), 9, pen);
        canvas.drawCircle(const Offset(12, 12), 3, Paint()..color = color);
      case Glyph.activity:
        path
          ..moveTo(2.5, 12)
          ..lineTo(6.5, 12)
          ..lineTo(9.5, 6)
          ..lineTo(13.5, 18)
          ..lineTo(16.5, 12)
          ..lineTo(21.5, 12);
      case Glyph.profile:
        canvas.drawCircle(const Offset(12, 8), 3.1, pen);
        path
          ..moveTo(5.5, 20)
          ..lineTo(5.5, 19)
          ..arcToPoint(const Offset(18.5, 19), radius: const Radius.circular(6.5))
          ..lineTo(18.5, 20);
      case Glyph.search:
        canvas.drawCircle(const Offset(10.6, 10.6), 5.6, pen);
        path
          ..moveTo(15, 15)
          ..lineTo(19.2, 19.2);
    }
    canvas.drawPath(path, pen);
  }

  @override
  bool shouldRepaint(_Stroke old) => glyph != old.glyph || color != old.color;
}

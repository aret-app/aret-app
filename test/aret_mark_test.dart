import 'dart:math';

import 'package:aret/app/appearance.dart';
import 'package:aret/app/aret_mark.dart';
import 'package:aret/app/theme.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  for (final palette in Palette.values) {
    for (final mode in ThemeMode.values) {
      for (final brightness in Brightness.values) {
        testWidgets('Crest on $palette, $mode, system $brightness', (tester) async {
          tester.platformDispatcher.platformBrightnessTestValue = brightness;
          addTearDown(tester.platformDispatcher.clearPlatformBrightnessTestValue);
          await tester.pumpWidget(
            MaterialApp(
              theme: lightTheme(palette),
              darkTheme: darkTheme(palette),
              themeMode: mode,
              home: const Scaffold(body: Center(child: AretMark(size: 64))),
            ),
          );
          final dark =
              mode == ThemeMode.dark || (mode == ThemeMode.system && brightness == Brightness.dark);
          final colors = colorsFor(palette, dark);
          final image = tester.widget<Image>(find.byType(Image));
          final expected = palette == Palette.obsidian
              ? Color(dark ? 0xffff985b : 0xffbd5220)
              : colors.action;
          expect(image.color, expected);
          expect(image.excludeFromSemantics, isTrue);
          final ink = expected.computeLuminance();
          for (final surface in [colors.background, colors.surface]) {
            final bg = surface.computeLuminance();
            expect((max(ink, bg) + .05) / (min(ink, bg) + .05), greaterThanOrEqualTo(3));
          }
        });
      }
    }
  }
}

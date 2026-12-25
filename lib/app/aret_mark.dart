import 'package:material_ui/material_ui.dart';

import 'appearance.dart';
import 'theme.dart';

/// Decorative crest. Only Obsidian has brand colours distinct from its controls.
class AretMark extends StatelessWidget {
  const AretMark({super.key, required this.size});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final dark = scheme.brightness == Brightness.dark;
    final obsidian = scheme.primary == colorsFor(Palette.obsidian, dark).action;
    return Image.asset(
      'assets/brand/crest.png',
      width: size,
      height: size,
      color: obsidian ? Color(dark ? 0xffff985b : 0xffbd5220) : scheme.primary,
      excludeFromSemantics: true,
    );
  }
}

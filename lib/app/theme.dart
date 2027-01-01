/// Shared colours, surfaces and controls for Aret's mobile and desktop layouts.
library;

import 'package:material_ui/material_ui.dart';

import 'appearance.dart';

// The same solid CTA in both modes. Fine text on a light surface needs a
// deeper shade of orange to keep 4.5:1 contrast, including over glass.
const _orange = Color(0xffff891e);
const _orangeInk = Color(0xff191817);

/// The light theme, in [palette]'s colours.
ThemeData lightTheme([Palette palette = Palette.obsidian]) => _theme(false, palette);

/// The dark theme, in [palette]'s colours.
ThemeData darkTheme([Palette palette = Palette.obsidian]) => _theme(true, palette);

/// A palette's colours for one brightness, in the design kit's order: background, card, text,
/// secondary text, rule, glass, accent, on accent, selection.
class MinimalColors {
  const MinimalColors(
    this.background,
    this.surface,
    this.ink,
    this.muted,
    this.line,
    this.glass,
    this.action,
    this.actionInk,
    this.tint,
  );
  final Color background, surface, ink, muted, line, glass, action, actionInk, tint;
}

/// [palette]'s colours, dark or light.
MinimalColors colorsFor(Palette palette, bool dark) => switch ((palette, dark)) {
  (Palette.obsidian, true) => const MinimalColors(
    Color(0xff101012),
    Color(0xff1b1b1e),
    Color(0xfff9f5ef),
    Color(0xffbcb6af),
    Color(0xff343438),
    Color(0xdf1f1f22),
    _orange,
    _orangeInk,
    Color(0xff343438),
  ),
  (Palette.obsidian, false) => const MinimalColors(
    Color(0xfff4f1ed),
    Color(0xfffffdfa),
    Color(0xff191817),
    Color(0xff59534e),
    Color(0xffe4ddd4),
    Color(0xd9fff9f1),
    Color(0xff993e00),
    Color(0xffffffff),
    Color(0xffefeff1),
  ),
  (Palette.slate, true) => const MinimalColors(
    Color(0xff101b22),
    Color(0xff1b2b34),
    Color(0xfff0f5f8),
    Color(0xffb1c1c9),
    Color(0xff334650),
    Color(0xec172936),
    Color(0xff9bd3f2),
    Color(0xff102936),
    Color(0xff203e51),
  ),
  (Palette.slate, false) => const MinimalColors(
    Color(0xfff4f4f0),
    Color(0xffffffff),
    Color(0xff14212a),
    Color(0xff455862),
    Color(0xffdce4e5),
    Color(0xedf8fbfb),
    Color(0xff145b85),
    Color(0xffffffff),
    Color(0xffdbeaf3),
  ),
  (Palette.petroleum, true) => const MinimalColors(
    Color(0xff0e1b1d),
    Color(0xff172a2c),
    Color(0xffeef9f8),
    Color(0xffafc9c8),
    Color(0xff2f4748),
    Color(0xe8172b2d),
    Color(0xff79dcd0),
    Color(0xff102a2a),
    Color(0xff1d4745),
  ),
  (Palette.petroleum, false) => const MinimalColors(
    Color(0xfff1f6f5),
    Color(0xfffbfefd),
    Color(0xff172b30),
    Color(0xff425b60),
    Color(0xffd2e3e3),
    Color(0xdeeff9f7),
    Color(0xff105c64),
    Color(0xffffffff),
    Color(0xffd6eeeb),
  ),
};

ThemeData _theme(bool dark, Palette palette) {
  final MinimalColors(
    :background,
    :surface,
    :ink,
    :muted,
    :line,
    :glass,
    :action,
    :actionInk,
    tint: secondarySurface,
  ) = colorsFor(
    palette,
    dark,
  );

  final scheme =
      ColorScheme.fromSeed(
        seedColor: action,
        brightness: dark ? Brightness.dark : Brightness.light,
      ).copyWith(
        primary: action,
        primaryFixed: palette == Palette.obsidian ? _orange : action,
        onPrimaryFixed: palette == Palette.obsidian ? _orangeInk : actionInk,
        surfaceTint: Colors.transparent,
        surfaceContainerHigh: dark ? const Color(0xff29292d) : const Color(0xffe6e6e9),
        onPrimary: actionInk,
        surface: surface,
        surfaceContainer: secondarySurface,
        surfaceContainerLow: surface,
        surfaceContainerHighest: secondarySurface,
        secondaryContainer: secondarySurface,
        onSecondaryContainer: action,
        onSurface: ink,
        onSurfaceVariant: muted,
        outline: muted,
        outlineVariant: line,
        primaryContainer: secondarySurface,
        onPrimaryContainer: action,
      );
  final shape = RoundedRectangleBorder(borderRadius: BorderRadius.circular(16));
  const minimum = Size(48, 48);
  return ThemeData(
    extensions: [GlassTint(glass)],
    fontFamily: 'Inter',
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: background,
    highlightColor: Colors.transparent,
    splashColor: Colors.transparent,
    popupMenuTheme: PopupMenuThemeData(color: surface, surfaceTintColor: Colors.transparent),
    chipTheme: ChipThemeData(
      backgroundColor: surface,
      selectedColor: secondarySurface,
      disabledColor: scheme.surfaceContainerHigh,
      checkmarkColor: action,
      surfaceTintColor: Colors.transparent,
    ),
    visualDensity: VisualDensity.standard,
    materialTapTargetSize: MaterialTapTargetSize.padded,
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: minimum,
        shape: shape,
        backgroundColor: scheme.primaryFixed,
        foregroundColor: scheme.onPrimaryFixed,
        disabledBackgroundColor: scheme.surfaceContainerHigh,
        disabledForegroundColor: muted,
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: minimum, foregroundColor: action),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(minimumSize: minimum, foregroundColor: action),
    ),
    // A selected segment and a disabled CTA must never share the accent.
    segmentedButtonTheme: SegmentedButtonThemeData(
      style: SegmentedButton.styleFrom(
        selectedBackgroundColor: secondarySurface,
        selectedForegroundColor: action,
        disabledForegroundColor: muted,
      ),
    ),
    // On and off told apart by the thumb's icon too, not by colour alone
    switchTheme: SwitchThemeData(
      thumbIcon: WidgetStateProperty.resolveWith(
        (states) => Icon(states.contains(WidgetState.selected) ? Icons.check : Icons.close),
      ),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      shape: shape.copyWith(side: BorderSide(color: scheme.outlineVariant)),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      indicatorColor: secondarySurface,
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: surface,
      indicatorColor: secondarySurface,
    ),
    searchBarTheme: SearchBarThemeData(
      backgroundColor: WidgetStatePropertyAll(surface),
      shape: WidgetStatePropertyAll(shape),
      side: WidgetStatePropertyAll(BorderSide(color: scheme.outlineVariant)),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: surface,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    ),
  );
}

/// The translucent colour [Glass] surfaces take in this theme.
class GlassTint extends ThemeExtension<GlassTint> {
  const GlassTint(this.color);

  final Color color;
  @override
  GlassTint copyWith({Color? color}) => GlassTint(color ?? this.color);
  @override
  GlassTint lerp(GlassTint? other, double t) => GlassTint(Color.lerp(color, other?.color, t)!);
}

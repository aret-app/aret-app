/// The Ossidiana Minimal look: shared type styles, the page frame, disclosures and metric strips.
library;

import 'package:material_ui/material_ui.dart';

/// Typography and layout shared by the pages in the Minimal boards.
abstract final class Minimal {
  /// A page's or a route's title (34 pt, tight).
  static const title = TextStyle(
    fontSize: 34,
    height: 1.08,
    letterSpacing: -2.55,
    fontWeight: FontWeight.w700,
  );

  /// Top-level pages, distinct from the large route titles.
  static final pageTitle = title.copyWith(fontSize: 30, height: 1.16, letterSpacing: -1);

  /// Map panels share the page hierarchy at a smaller scale.
  static final panelTitle = pageTitle.copyWith(fontSize: 24, letterSpacing: -.65);

  /// Secondary line immediately under a page or panel title.
  static TextStyle subtitle(BuildContext context) => note(context, 13);
  static const subtitleGap = SizedBox(height: 4);

  /// A section heading (16 pt).
  static const heading = TextStyle(
    fontSize: 16,
    height: 1.25,
    letterSpacing: -.35,
    fontWeight: FontWeight.w700,
  );

  /// A bold label: buttons, list titles, disclosure titles (13 pt).
  static const label = TextStyle(
    fontSize: 13,
    height: 1.3,
    letterSpacing: 0,
    fontWeight: FontWeight.w700,
  );

  /// A figure in a [MetricStrip], with tabular digits (19 pt).
  static const number = TextStyle(
    fontSize: 19,
    height: 1.2,
    letterSpacing: -1.14,
    fontWeight: FontWeight.w700,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  /// Secondary text in the theme's muted colour, [size] points.
  static TextStyle note(BuildContext context, [double size = 12]) => TextStyle(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    fontSize: size,
    height: 1.38,
    letterSpacing: 0,
  );

  /// A hairline between sections.
  static const rule = Divider(height: 1, thickness: 1);

  /// A page's main button: tinted, or [solid] in the action colour; at least 44 × 49.
  static ButtonStyle action(BuildContext context, {bool solid = false}) {
    final colors = Theme.of(context).colorScheme;
    return FilledButton.styleFrom(
      minimumSize: const Size(44, 49),
      backgroundColor: solid ? colors.primaryFixed : colors.primaryContainer,
      foregroundColor: solid ? colors.onPrimaryFixed : colors.onPrimaryContainer,
      disabledBackgroundColor: colors.surfaceContainerHigh,
      disabledForegroundColor: colors.onSurfaceVariant,
      textStyle: label.copyWith(fontFamily: 'Inter', fontSize: 14),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    );
  }
}

/// A scrolling text page (Profilo, Meteo): [children] in a column capped at 640 px, in the safe
/// area.
class MinimalPage extends StatelessWidget {
  const MinimalPage({super.key, required this.children, this.controller, this.top = 14});

  /// The page's content, stretched to its width.
  final List<Widget> children;

  /// Scrolls the page, e.g. back to the top.
  final ScrollController? controller;

  /// Space above the first child.
  final double top;

  @override
  Widget build(BuildContext context) => Material(
    color: Theme.of(context).scaffoldBackgroundColor,
    child: SafeArea(
      child: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 640),
          child: SingleChildScrollView(
            controller: controller,
            padding: EdgeInsets.fromLTRB(16, top, 16, 20),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
          ),
        ),
      ),
    ),
  );
}

/// A titled row that shows or hides [child] below it; closed at first.
class Disclosure extends StatefulWidget {
  const Disclosure({super.key, required this.title, required this.child, this.icon, this.subtitle});
  final IconData? icon;
  final String? subtitle;

  /// What the row says, closed or open.
  final String title;

  /// Shown under the row while open.
  final Widget child;

  @override
  State<Disclosure> createState() => _DisclosureState();
}

class _DisclosureState extends State<Disclosure> {
  bool _open = false;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      Minimal.rule,
      Semantics(
        button: true,
        expanded: _open,
        child: InkWell(
          onTap: () => setState(() => _open = !_open),
          // The whole row toggles; a full-size chevron says it can be opened
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 48),
            child: Row(
              children: [
                if (widget.icon != null) ...[
                  Icon(widget.icon, color: Theme.of(context).colorScheme.primary, size: 20),
                  const SizedBox(width: 10),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(widget.title, style: Minimal.label),
                      if (!_open && widget.subtitle != null)
                        Text(widget.subtitle!, style: Minimal.note(context, 12)),
                    ],
                  ),
                ),
                Icon(
                  _open ? Icons.expand_less : Icons.expand_more,
                  size: 24,
                  color: Theme.of(context).colorScheme.primary,
                ),
              ],
            ),
          ),
        ),
      ),
      if (_open) Padding(padding: const EdgeInsets.only(bottom: 12), child: widget.child),
    ],
  );
}

/// Equal columns at reference size, labelled rows when type no longer fits.
class MetricStrip extends StatelessWidget {
  const MetricStrip({
    super.key,
    required this.items,
    this.compact = false,
    this.icons,
    this.center = false,
    this.framed = false,
    this.uniform = false,
  });

  /// Each cell: its value and its label.
  final List<(String, String)> items;
  final List<IconData>? icons;
  final bool center;
  final bool framed;

  /// Smaller figures and padding (tour rows in a list).
  final bool compact;

  /// Each value and each label on a line of its own, whatever their length, so that strips line
  /// up from card to card: a value too long for its line shrinks, a label is cut short.
  final bool uniform;

  @override
  Widget build(BuildContext context) {
    final border = BorderSide(color: Theme.of(context).colorScheme.outlineVariant);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: framed ? Border.fromBorderSide(border) : Border(top: border, bottom: border),
        borderRadius: framed ? BorderRadius.circular(16) : null,
        color: framed ? Theme.of(context).colorScheme.surfaceContainerLow : null,
      ),
      child: LayoutBuilder(
        builder: (context, box) {
          final stacked =
              box.maxWidth < MediaQuery.textScalerOf(context).scale(compact ? 208 : 268);
          final cells = [
            for (final (i, (value, label)) in items.indexed)
              Container(
                decoration: BoxDecoration(
                  border: Border(left: i == 0 || stacked ? BorderSide.none : border),
                ),
                padding: EdgeInsets.fromLTRB(
                  i == 0 || stacked ? 6 : 10,
                  compact ? 6 : 11,
                  4,
                  compact ? 6 : 11,
                ),
                child: Wrap(
                  alignment: center && !stacked ? WrapAlignment.center : WrapAlignment.start,
                  direction: Axis.horizontal,
                  spacing: 10,
                  runSpacing: 3,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    if (icons case final symbols?)
                      Icon(
                        symbols[i],
                        size: 18,
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                      ),
                    SizedBox(
                      width: stacked && !uniform ? null : double.infinity,
                      child: switch (Text(
                        value,
                        textAlign: center && !stacked ? TextAlign.center : TextAlign.start,
                        style: compact ? Minimal.label : Minimal.number,
                        // The same height whichever glyphs (a dash for a missing value)
                        strutStyle: uniform
                            ? StrutStyle.fromTextStyle(
                                compact ? Minimal.label : Minimal.number,
                                forceStrutHeight: true,
                              )
                            : null,
                      )) {
                        final text when uniform => FittedBox(
                          fit: BoxFit.scaleDown,
                          alignment: center && !stacked
                              ? Alignment.center
                              : AlignmentDirectional.centerStart,
                          child: text,
                        ),
                        final text => text,
                      },
                    ),
                    Text(
                      label,
                      maxLines: uniform ? 1 : null,
                      overflow: uniform ? TextOverflow.ellipsis : null,
                      style: Minimal.note(context, 10),
                    ),
                  ],
                ),
              ),
          ];
          return stacked
              ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: cells)
              : IntrinsicHeight(
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [for (final cell in cells) Expanded(child: cell)],
                  ),
                );
        },
      ),
    );
  }
}

/// Shared action styling for the recording card and activity dialogs.
ButtonStyle activityAction(BuildContext context, {bool neutral = false, bool destructive = false}) {
  final colors = Theme.of(context).colorScheme;
  return FilledButton.styleFrom(
    backgroundColor: destructive
        ? const Color(0xffb20c26)
        : neutral
        ? colors.surfaceContainer
        : colors.primaryFixed,
    foregroundColor: destructive
        ? Colors.white
        : neutral
        ? colors.onSurface
        : colors.onPrimaryFixed,
    disabledBackgroundColor: colors.surfaceContainerHigh,
    disabledForegroundColor: colors.onSurfaceVariant,
    minimumSize: const Size(44, 46),
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(15)),
    textStyle: Minimal.label.copyWith(fontSize: 15, fontFamily: 'Inter'),
  );
}

/// Equal widths in a row, stacked for larger text and narrow windows.
class ActivityActions extends StatelessWidget {
  const ActivityActions({super.key, required this.first, required this.second});
  final Widget first, second;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => box.maxWidth < MediaQuery.textScalerOf(context).scale(252)
        ? Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: 8,
            children: [first, second],
          )
        : Row(
            spacing: 10,
            children: [
              Expanded(child: first),
              Expanded(child: second),
            ],
          ),
  );
}

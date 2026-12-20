import 'package:material_ui/material_ui.dart';

/// Typography and layout shared by the pages in the Minimal boards.
abstract final class Minimal {
  static const title = TextStyle(
    fontSize: 34,
    height: 1.08,
    letterSpacing: -2.55,
    fontWeight: FontWeight.w700,
  );
  static const heading = TextStyle(
    fontSize: 16,
    height: 1.25,
    letterSpacing: -.35,
    fontWeight: FontWeight.w700,
  );
  static const label = TextStyle(
    fontSize: 13,
    height: 1.3,
    letterSpacing: 0,
    fontWeight: FontWeight.w700,
  );
  static const number = TextStyle(
    fontSize: 19,
    height: 1.2,
    letterSpacing: -1.14,
    fontWeight: FontWeight.w700,
    fontFeatures: [FontFeature.tabularFigures()],
  );
  static TextStyle note(BuildContext context, [double size = 12]) => TextStyle(
    color: Theme.of(context).colorScheme.onSurfaceVariant,
    fontSize: size,
    height: 1.38,
    letterSpacing: 0,
  );
  static const rule = Divider(height: 1, thickness: 1);
  static ButtonStyle action(BuildContext context, {bool solid = false}) {
    final colors = Theme.of(context).colorScheme;
    return FilledButton.styleFrom(
      minimumSize: const Size(44, 49),
      backgroundColor: solid ? colors.primary : colors.primaryContainer,
      foregroundColor: solid ? colors.onPrimary : colors.primary,
      disabledBackgroundColor: colors.primaryContainer,
      disabledForegroundColor: colors.primary,
      textStyle: label.copyWith(fontFamily: 'Inter', fontSize: 14),
      padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
    );
  }
}

class MinimalPage extends StatelessWidget {
  const MinimalPage({super.key, required this.children, this.controller, this.top = 14});
  final List<Widget> children;
  final ScrollController? controller;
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

class MapPreview extends StatelessWidget {
  const MapPreview({super.key, required this.map, required this.onOpen, required this.label});
  final Widget map;
  final VoidCallback onOpen;
  final String label;
  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, box) => Semantics(
      button: true,
      label: label,
      onTap: onOpen,
      excludeSemantics: true,
      child: GestureDetector(
        onTap: onOpen,
        behavior: HitTestBehavior.opaque,
        child: ClipRRect(
          borderRadius: BorderRadius.circular(15),
          child: SizedBox(
            height: (box.maxWidth * .443).clamp(133, 250),
            child: IgnorePointer(child: map),
          ),
        ),
      ),
    ),
  );
}

class Disclosure extends StatefulWidget {
  const Disclosure({super.key, required this.title, required this.child});
  final String title;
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
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: [
                RotatedBox(
                  quarterTurns: _open ? 1 : 0,
                  child: const Icon(Icons.play_arrow, size: 12),
                ),
                const SizedBox(width: 4),
                Expanded(child: Text(widget.title, style: Minimal.label.copyWith(fontSize: 12))),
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
  const MetricStrip({super.key, required this.items, this.compact = false});
  final List<(String, String)> items;
  final bool compact;
  @override
  Widget build(BuildContext context) {
    final border = BorderSide(color: Theme.of(context).colorScheme.outlineVariant);
    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border(top: border, bottom: border),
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
                  direction: Axis.horizontal,
                  spacing: 10,
                  runSpacing: 3,
                  crossAxisAlignment: WrapCrossAlignment.center,
                  children: [
                    SizedBox(
                      width: stacked ? null : double.infinity,
                      child: Text(value, style: compact ? Minimal.label : Minimal.number),
                    ),
                    Text(label, style: Minimal.note(context, 10)),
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

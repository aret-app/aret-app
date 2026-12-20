/// The appearance card on Profilo: the theme (system, light, dark) and the palette.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/appearance.dart';
import '../../app/language.dart';
import '../../app/minimal.dart';
import '../../app/theme.dart';

/// The theme and palette choices; each choice is saved on the device at once.
class AppearanceCard extends ConsumerStatefulWidget {
  const AppearanceCard({super.key});

  @override
  ConsumerState<AppearanceCard> createState() => _AppearanceCardState();
}

class _AppearanceCardState extends ConsumerState<AppearanceCard> {
  bool _expanded = false;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final mode = ref.watch(themeModeProvider);
    final palette = ref.watch(paletteProvider);
    final dark = scheme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.fromLTRB(13, 6, 13, 14),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(18),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Wrap(
            alignment: WrapAlignment.spaceBetween,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(context.words('Appearance', 'Aspetto'), style: Minimal.heading),
              Semantics(
                button: true,
                expanded: _expanded,
                child: InkWell(
                  onTap: () => setState(() => _expanded = !_expanded),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Container(
                          width: 12,
                          height: 12,
                          decoration: BoxDecoration(color: scheme.primary, shape: BoxShape.circle),
                        ),
                        const SizedBox(width: 5),
                        Text('Palette', style: Minimal.note(context, 11)),
                        Icon(_expanded ? Icons.expand_less : Icons.expand_more, size: 16),
                      ],
                    ),
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 3),
          Semantics(
            label: context.words('Theme', 'Tema'),
            container: true,
            explicitChildNodes: true,
            child: Container(
              padding: const EdgeInsets.all(3),
              decoration: BoxDecoration(
                border: Border.all(color: scheme.outlineVariant),
                borderRadius: BorderRadius.circular(15),
              ),
              child: LayoutBuilder(
                builder: (context, box) {
                  final vertical = box.maxWidth < MediaQuery.textScalerOf(context).scale(190);
                  final choices = [
                    for (final t in ThemeMode.values)
                      _option(
                        context,
                        mode == t,
                        () => _choose(context, ref.read(themeModeProvider.notifier), t),
                        switch (t) {
                          ThemeMode.system => context.words('System', 'Sistema'),
                          ThemeMode.light => context.words('Light', 'Chiaro'),
                          ThemeMode.dark => context.words('Dark', 'Scuro'),
                        },
                      ),
                  ];
                  return vertical
                      ? Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: choices)
                      : Row(children: [for (final option in choices) Expanded(child: option)]);
                },
              ),
            ),
          ),
          if (_expanded) ...[
            const SizedBox(height: 6),
            for (final p in Palette.values)
              _option(
                context,
                palette == p,
                () => _choose(context, ref.read(paletteProvider.notifier), p),
                switch (p) {
                  Palette.obsidian => context.words('Obsidian', 'Ossidiana'),
                  Palette.slate => context.words('Alpine slate', 'Ardesia alpina'),
                  Palette.petroleum => context.words('Teal', 'Petrolio'),
                },
                colorsFor(p, dark),
              ),
          ],
        ],
      ),
    );
  }

  /// Saves [option]; if that fails the previous choice stays, and a short message says so.
  Future<void> _choose<T extends Enum>(BuildContext context, Choice<T> choice, T option) async {
    final messenger = ScaffoldMessenger.of(context);
    final failed = context.words('Couldn\'t save the choice', 'Scelta non salvata');
    if (!await choice.select(option)) messenger.showSnackBar(SnackBar(content: Text(failed)));
  }

  Widget _option(
    BuildContext context,
    bool selected,
    VoidCallback choose,
    String label, [
    MinimalColors? preview,
  ]) {
    final scheme = Theme.of(context).colorScheme;
    final color = selected ? scheme.primary : scheme.onSurfaceVariant;
    final text = Text(
      label,
      textAlign: preview == null ? TextAlign.center : TextAlign.start,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: color),
    );
    return Semantics(
      button: true,
      selected: selected,
      child: Material(
        color: selected ? scheme.primaryContainer : Colors.transparent,
        borderRadius: BorderRadius.circular(12),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: choose,
          child: Container(
            constraints: const BoxConstraints(minHeight: 44),
            alignment: Alignment.center,
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
            child: preview == null
                // Selected shown by a check too, not by colour alone
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (selected) ...[
                        Icon(Icons.check, size: 16, color: color),
                        const SizedBox(width: 4),
                      ],
                      Flexible(child: text),
                    ],
                  )
                : Row(
                    children: [
                      Container(
                        width: 42,
                        height: 26,
                        decoration: BoxDecoration(
                          color: preview.background,
                          borderRadius: BorderRadius.circular(9),
                          border: Border.all(color: scheme.outlineVariant),
                        ),
                        child: Icon(Icons.landscape_outlined, color: preview.action, size: 20),
                      ),
                      const SizedBox(width: 10),
                      Expanded(child: text),
                      if (selected) Icon(Icons.check, size: 18, color: color),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}

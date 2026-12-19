import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/appearance.dart';
import '../../app/language.dart';
import '../../app/theme.dart';

class AppearanceCard extends ConsumerWidget {
  const AppearanceCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final scheme = Theme.of(context).colorScheme;
    final mode = ref.watch(themeModeProvider);
    final palette = ref.watch(paletteProvider);
    final dark = scheme.brightness == Brightness.dark;
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: scheme.surface,
        border: Border.all(color: scheme.outlineVariant),
        borderRadius: BorderRadius.circular(20),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            context.words('Appearance', 'Aspetto'),
            style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
          ),
          const SizedBox(height: 10),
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
                        () => ref.read(themeModeProvider.notifier).select(t),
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
          const SizedBox(height: 14),
          const Text('Palette', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
          const SizedBox(height: 4),
          for (final p in Palette.values)
            _option(
              context,
              palette == p,
              () => ref.read(paletteProvider.notifier).select(p),
              switch (p) {
                Palette.obsidian => context.words('Obsidian', 'Ossidiana'),
                Palette.slate => context.words('Alpine slate', 'Ardesia alpina'),
                Palette.petroleum => context.words('Teal', 'Petrolio'),
              },
              colorsFor(p, dark),
            ),
        ],
      ),
    );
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
                ? text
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

/// The map's layer switches: relief, pre-built routes, rain radar.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/glass.dart';
import '../../app/language.dart';
import 'map_layers.dart';

/// A button opening the layer switches.
class LayersButton extends ConsumerWidget {
  const LayersButton({super.key, this.floating = false});

  /// Drawn as a glass button floating over the map (the map section), not a tonal one.
  final bool floating;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layers = ref.watch(mapLayersProvider);
    final switches = ref.read(mapLayersProvider.notifier);
    return MenuAnchor(
      menuChildren: [
        CheckboxMenuButton(
          // Stay open, to switch several layers in one go
          closeOnActivate: false,
          value: layers.relief,
          onChanged: (on) => switches.setRelief(on ?? false),
          child: Text(context.words('Relief', 'Rilievo')),
        ),
        CheckboxMenuButton(
          // Stay open, to switch several layers in one go
          closeOnActivate: false,
          value: layers.routes,
          onChanged: (on) => switches.setRoutes(on ?? false),
          child: Text(context.words('Pre-built routes', 'Percorsi esistenti')),
        ),
        CheckboxMenuButton(
          // Stay open, to switch several layers in one go
          closeOnActivate: false,
          value: layers.radar,
          onChanged: (on) => switches.setRadar(on ?? false),
          child: Text(context.words('Rain radar', 'Radar pioggia')),
        ),
      ],
      builder: (context, menu, _) => floating
          ? Glass(
              child: IconButton(
                tooltip: context.words('Map layers', 'Livelli mappa'),
                style: IconButton.styleFrom(
                  tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  minimumSize: const Size.square(44),
                  fixedSize: const Size.square(44),
                ),
                icon: const LineIcon(Glyph.layers),
                onPressed: () => menu.isOpen ? menu.close() : menu.open(),
              ),
            )
          : IconButton.filledTonal(
              tooltip: context.words('Map layers', 'Livelli mappa'),
              icon: const Icon(Icons.layers),
              onPressed: () => menu.isOpen ? menu.close() : menu.open(),
            ),
    );
  }
}

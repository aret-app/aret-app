/// The map's layer switches: relief, pre-built routes, rain radar.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/glass.dart';
import '../../app/language.dart';
import 'map_layers.dart';

/// A glass button at the map's bottom right, opening the layer switches (the map's only overlays
/// button: product owner, 2026-12-20).
class LayersButton extends ConsumerWidget {
  const LayersButton({super.key, this.radar = true, this.glass = true});

  /// Whether to offer the rain radar (not over past hikes).
  final bool radar;

  /// Whether it draws its own glass; false inside another glass control (the radar button's).
  final bool glass;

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
        if (radar)
          CheckboxMenuButton(
            // Stay open, to switch several layers in one go
            closeOnActivate: false,
            value: layers.radar,
            onChanged: (on) => switches.setRadar(on ?? false),
            child: Text(context.words('Rain radar', 'Radar pioggia')),
          ),
      ],
      builder: (context, menu, _) {
        final button = IconButton(
          tooltip: context.words('Map layers', 'Livelli mappa'),
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size.square(44),
            fixedSize: const Size.square(44),
          ),
          icon: const LineIcon(Glyph.layers),
          onPressed: () => menu.isOpen ? menu.close() : menu.open(),
        );
        return glass ? Glass(child: button) : button;
      },
    );
  }
}

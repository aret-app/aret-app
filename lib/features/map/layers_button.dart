/// The map's layer switches: relief, pre-built routes, rain radar.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'map_layers.dart';

/// A button opening the layer switches.
class LayersButton extends ConsumerWidget {
  const LayersButton({super.key});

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
          child: const Text('Relief'),
        ),
        CheckboxMenuButton(
          // Stay open, to switch several layers in one go
          closeOnActivate: false,
          value: layers.routes,
          onChanged: (on) => switches.setRoutes(on ?? false),
          child: const Text('Pre-built routes'),
        ),
        CheckboxMenuButton(
          // Stay open, to switch several layers in one go
          closeOnActivate: false,
          value: layers.radar,
          onChanged: (on) => switches.setRadar(on ?? false),
          child: const Text('Rain radar'),
        ),
      ],
      builder: (context, menu, _) => IconButton.filledTonal(
        tooltip: 'Map layers',
        icon: const Icon(Icons.layers),
        onPressed: () => menu.isOpen ? menu.close() : menu.open(),
      ),
    );
  }
}

/// The map's layer switches: relief, pre-built routes, rain radar.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/glass.dart';
import '../../app/language.dart';
import 'map_layers.dart';

/// Round glass buttons in a column at the map's top right, one per layer: Rilievo, Percorsi and,
/// with [radar], Radar meteo (product owner, 2026-12-20). A layer that is on fills its button.
class LayerToggles extends ConsumerWidget {
  const LayerToggles({super.key, this.radar = true});

  /// Whether to offer the rain radar (not over past hikes).
  final bool radar;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layers = ref.watch(mapLayersProvider);
    final switches = ref.read(mapLayersProvider.notifier);
    return Column(
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        _Toggle(
          on: layers.relief,
          icon: Icons.terrain,
          off: Icons.terrain_outlined,
          label: context.words('Relief', 'Rilievo'),
          onChanged: switches.setRelief,
        ),
        _Toggle(
          on: layers.routes,
          icon: Icons.route,
          off: Icons.route_outlined,
          label: context.words('Routes', 'Percorsi'),
          onChanged: switches.setRoutes,
        ),
        if (radar)
          _Toggle(
            on: layers.radar,
            icon: Icons.radar,
            off: Icons.radar_outlined,
            label: context.words('Weather radar', 'Radar meteo'),
            onChanged: switches.setRadar,
          ),
      ],
    );
  }
}

/// One layer's button: solid and filled while [on], clear glass while off; selected for screen
/// readers too.
class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.on,
    required this.icon,
    required this.off,
    required this.label,
    required this.onChanged,
  });

  final bool on;
  final IconData icon;

  /// The icon while off.
  final IconData off;
  final String label;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Glass(
      radius: 22,
      child: Semantics(
        selected: on,
        child: IconButton(
          tooltip: label,
          isSelected: on,
          style: IconButton.styleFrom(
            tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            minimumSize: const Size.square(44),
            fixedSize: const Size.square(44),
            backgroundColor: on ? scheme.primary : null,
            foregroundColor: on ? scheme.onPrimary : null,
          ),
          icon: Icon(on ? icon : off, size: 20),
          onPressed: () => onChanged(!on),
        ),
      ),
    );
  }
}

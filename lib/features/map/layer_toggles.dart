/// The map's layer switches (relief, pre-built routes, rain radar) and its recentring button.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/glass.dart';
import '../../app/language.dart';
import 'map_layers.dart';

/// Round glass buttons in a column at the map's top right, one per layer: Rilievo, Percorsi and,
/// with [radar], Radar meteo (product owner, 2026-12-20). Active layers use a tinted surface.
/// With [onFit], a fourth button frames the whole path again (product owner, 2026-12-24).
class LayerToggles extends ConsumerWidget {
  const LayerToggles({super.key, this.radar = true, this.horizontal = false, this.onFit});

  /// Whether to offer the rain radar (not over past hikes).
  final bool radar;

  /// Use a single row when the sheet leaves little vertical space.
  final bool horizontal;

  /// Fits the camera to the path on the map; no button without one.
  final VoidCallback? onFit;

  /// The buttons' length along their column or row: 44 each, 8 between.
  double get extent {
    final buttons = 2 + (radar ? 1 : 0) + (onFit == null ? 0 : 1);
    return buttons * 44 + (buttons - 1) * 8;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layers = ref.watch(mapLayersProvider);
    final switches = ref.read(mapLayersProvider.notifier);
    return Flex(
      direction: horizontal ? Axis.horizontal : Axis.vertical,
      mainAxisSize: MainAxisSize.min,
      spacing: 8,
      children: [
        _Toggle(
          on: layers.relief,
          symbol: Icons.terrain_outlined,
          label: context.words('Relief', 'Rilievo'),
          onChanged: switches.setRelief,
        ),
        _Toggle(
          on: layers.routes,
          symbol: Icons.route_outlined,
          label: context.words('Routes', 'Percorsi'),
          onChanged: switches.setRoutes,
        ),
        if (radar)
          _Toggle(
            on: layers.radar,
            symbol: Icons.radar_outlined,
            label: context.words('Weather radar', 'Radar meteo'),
            onChanged: switches.setRadar,
          ),
        if (onFit case final fit?)
          Glass(
            radius: 22,
            child: IconButton(
              tooltip: context.words('Fit the route', 'Centra sul percorso'),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                fixedSize: const Size.square(44),
                foregroundColor: Theme.of(context).colorScheme.onSurface,
              ),
              icon: const Icon(Icons.crop_free, size: 20),
              onPressed: fit,
            ),
          ),
      ],
    );
  }
}

/// One layer's button: tinted while [on], clear glass while off; selected for screen
/// readers too.
class _Toggle extends StatelessWidget {
  const _Toggle({
    required this.on,
    required this.symbol,
    required this.label,
    required this.onChanged,
  });

  final bool on;

  final IconData symbol;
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
            backgroundColor: on ? scheme.primary.withValues(alpha: .18) : null,
            foregroundColor: on ? scheme.primary : scheme.onSurface,
          ),
          icon: Icon(symbol, size: 20),
          onPressed: () => onChanged(!on),
        ),
      ),
    );
  }
}

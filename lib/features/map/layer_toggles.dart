/// The map's layer switches (relief, pre-built routes, rain radar) and its recentring button.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/glass.dart';
import '../../app/language.dart';
import 'map_layers.dart';

/// How [LayerToggles] shows its buttons: a column; a row where a raised panel would cover the
/// column; one button opening a menu of them where the row has no room either (product owner,
/// 2026-12-24).
enum TogglesLayout { column, row, collapsed }

/// A shared glass surface at the top right with one button per layer: Rilievo, Percorsi and,
/// with [radar], Radar meteo (product owner, 2026-12-20). Active layers use a tinted surface.
/// With [onFit], a fourth button frames the whole path again (product owner, 2026-12-24).
class LayerToggles extends ConsumerWidget {
  const LayerToggles({
    super.key,
    this.radar = true,
    this.layout = TogglesLayout.column,
    this.onFit,
  });

  /// Whether to offer the rain radar (not over past hikes).
  final bool radar;

  /// A column, a row or a single menu button, as the room around them allows.
  final TogglesLayout layout;

  /// Fits the camera to the path on the map; no button without one.
  final VoidCallback? onFit;

  /// The buttons' length along their column or row: 44 each, 2 between and a one-point rim.
  double get extent {
    final buttons = 2 + (radar ? 1 : 0) + (onFit == null ? 0 : 1);
    return buttons * 46;
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final layers = ref.watch(mapLayersProvider);
    final switches = ref.read(mapLayersProvider.notifier);
    if (layout == TogglesLayout.collapsed) {
      return _Menu(radar: radar, onFit: onFit, layers: layers, switches: switches);
    }
    return Glass(
      control: true,
      radius: 23,
      child: Flex(
        direction: layout == TogglesLayout.row ? Axis.horizontal : Axis.vertical,
        mainAxisSize: MainAxisSize.min,
        spacing: 2,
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
            IconButton(
              tooltip: context.words('Fit the route', 'Centra sul percorso'),
              style: IconButton.styleFrom(
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                fixedSize: const Size.square(44),
                foregroundColor: Theme.of(context).colorScheme.onSurface,
              ),
              icon: const Icon(Icons.crop_free, size: 20),
              onPressed: fit,
            ),
        ],
      ),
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
    return Semantics(
      selected: on,
      child: IconButton(
        tooltip: label,
        isSelected: on,
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          minimumSize: const Size.square(44),
          fixedSize: const Size.square(44),
          backgroundColor: on ? scheme.primaryContainer : Colors.transparent,
          highlightColor: Colors.transparent,
          splashFactory: NoSplash.splashFactory,
          foregroundColor: on ? scheme.primary : scheme.onSurface,
        ),
        icon: Badge(
          isLabelVisible: on,
          backgroundColor: scheme.primary,
          child: Icon(symbol, size: 20),
        ),
        onPressed: () => onChanged(!on),
      ),
    );
  }
}

/// What the collapsed menu lists.
enum _Item { relief, routes, radar, fit }

/// The buttons folded into one, with a dot while a layer is on; it opens a small menu anchored to
/// it with the same switches and the fit. Every choice closes the menu, as a tap outside, Escape
/// and the system back do.
class _Menu extends StatelessWidget {
  const _Menu({
    required this.radar,
    required this.onFit,
    required this.layers,
    required this.switches,
  });

  final bool radar;
  final VoidCallback? onFit;
  final MapLayers layers;
  final MapLayersSwitches switches;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final active = [layers.relief, layers.routes, if (radar) layers.radar].where((on) => on).length;
    PopupMenuItem<_Item> item(_Item value, IconData symbol, String label, {bool? on}) =>
        PopupMenuItem(
          value: value,
          child: Semantics(
            selected: on,
            child: Row(
              children: [
                Icon(symbol, size: 20, color: on ?? false ? scheme.primary : scheme.onSurface),
                const SizedBox(width: 12),
                Flexible(child: Text(label)),
              ],
            ),
          ),
        );
    return Glass(
      control: true,
      radius: 22,
      child: PopupMenuButton<_Item>(
        tooltip: context.words('Layers and view', 'Livelli e vista'),
        padding: EdgeInsets.zero,
        style: IconButton.styleFrom(
          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
          minimumSize: const Size.square(44),
          fixedSize: const Size.square(44),
          foregroundColor: scheme.onSurface,
        ),
        // A dot, not only a colour, while a layer is on; how many, for screen readers
        icon: Semantics(
          value: active == 0 ? null : context.words('$active on', '$active attivi'),
          child: Badge(
            isLabelVisible: active > 0,
            smallSize: 8,
            backgroundColor: scheme.primary,
            child: const Icon(Icons.layers_outlined, size: 20),
          ),
        ),
        position: PopupMenuPosition.under,
        color: scheme.surface,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(22),
          side: BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        onSelected: (item) => switch (item) {
          _Item.relief => switches.setRelief(!layers.relief),
          _Item.routes => switches.setRoutes(!layers.routes),
          _Item.radar => switches.setRadar(!layers.radar),
          _Item.fit => onFit?.call(),
        },
        itemBuilder: (context) => [
          item(
            _Item.relief,
            layers.relief ? Icons.terrain : Icons.terrain_outlined,
            context.words('Relief', 'Rilievo'),
            on: layers.relief,
          ),
          item(
            _Item.routes,
            layers.routes ? Icons.route : Icons.route_outlined,
            context.words('Routes', 'Percorsi'),
            on: layers.routes,
          ),
          if (radar)
            item(
              _Item.radar,
              layers.radar ? Icons.radar : Icons.radar_outlined,
              context.words('Weather radar', 'Radar meteo'),
              on: layers.radar,
            ),
          if (onFit != null)
            item(_Item.fit, Icons.crop_free, context.words('Fit the route', 'Centra sul percorso')),
        ],
      ),
    );
  }
}

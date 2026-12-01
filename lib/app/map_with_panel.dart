/// A map with a panel of details: beside it on wide screens, a sheet over it on phones.
library;

import 'package:material_ui/material_ui.dart';

/// [map] filling the space, with [panel] (if any) beside it or in a draggable sheet.
class MapWithPanel extends StatelessWidget {
  const MapWithPanel({super.key, required this.map, this.panel, this.overlay});

  final Widget map;

  /// The details; scrolls by itself.
  final Widget? panel;

  /// Drawn over the map (e.g. a search bar).
  final Widget? overlay;

  static const _wide = 900.0;
  static const _panelWidth = 440.0;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final panel = this.panel;
    // The map keeps its place in the tree (first child) whether or not there is a panel, so
    // showing or hiding the panel never recreates the map
    final mapArea = Stack(children: [map, ?overlay]);
    if (MediaQuery.sizeOf(context).width >= _wide) {
      return Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: mapArea),
          if (panel != null)
            SizedBox(
              width: _panelWidth,
              child: Material(
                elevation: 2,
                color: theme.colorScheme.surface,
                child: SafeArea(
                  left: false,
                  child: SingleChildScrollView(padding: const EdgeInsets.all(16), child: panel),
                ),
              ),
            ),
        ],
      );
    }
    return Stack(
      children: [
        mapArea,
        if (panel != null)
          DraggableScrollableSheet(
            initialChildSize: 0.42,
            minChildSize: 0.14,
            maxChildSize: 0.92,
            builder: (context, scroll) => Material(
              elevation: 6,
              color: theme.colorScheme.surface,
              borderRadius: const BorderRadius.vertical(top: Radius.circular(16)),
              child: ListView(
                controller: scroll,
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      margin: const EdgeInsets.only(bottom: 12),
                      decoration: BoxDecoration(
                        color: theme.colorScheme.outlineVariant,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  panel,
                ],
              ),
            ),
          ),
      ],
    );
  }
}

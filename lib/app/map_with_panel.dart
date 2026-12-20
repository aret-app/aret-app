/// A map with a panel of details: beside it on wide screens, a sheet over it on phones.
library;

import 'package:material_ui/material_ui.dart';

/// From this window width on, the app lays out for wide screens: a side rail instead of the bottom
/// bar, and panels beside the map instead of a sheet over it. Most phones in landscape count as
/// wide, where a bottom sheet would leave almost no map; smaller ones (568 or 667 px) keep the
/// phone layout. The only breakpoint: the navigation (`router.dart`) and the panels both use it.
const wideLayout = 800.0;

/// [map] filling the space, with [panel] (if any) beside it or in a draggable sheet.
class MapWithPanel extends StatelessWidget {
  const MapWithPanel({super.key, required this.map, this.panel, this.overlay, this.bottom});

  final Widget map;

  /// The details; scrolls by itself.
  final Widget? panel;

  /// Drawn over the map (e.g. a search bar).
  final Widget? overlay;

  /// Controls above the bottom edge, kept accessible when a sheet is open. Under a sheet they get
  /// at most a third of the window, so the sheet stays usable: scroll within if taller.
  final Widget? bottom;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final panel = this.panel;
    // The map keeps its place in the tree (first child) whether or not there is a panel, so
    // showing or hiding the panel never recreates the map
    final bottom = this.bottom;
    final width = MediaQuery.sizeOf(context).width;
    final underSheet = width < wideLayout && panel != null;
    final mapArea = Stack(children: [map, ?overlay, if (!underSheet) ?bottom]);
    if (width >= wideLayout) {
      return Row(
        // Keep the map mounted as the first child, with the panel beside the rail.
        textDirection: TextDirection.rtl,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: mapArea),
          if (panel != null)
            SizedBox(
              // About 40 % of the window: a usable map beside it on small landscape phones
              width: (width * 0.4).clamp(320.0, 440.0),
              child: Material(
                elevation: 2,
                color: theme.colorScheme.surface,
                child: SafeArea(
                  right: false,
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
          Column(
            children: [
              Expanded(
                child: DraggableScrollableSheet(
                  initialChildSize: 0.42,
                  minChildSize: 0.14,
                  maxChildSize: 0.92,
                  builder: (context, scroll) => Material(
                    elevation: 6,
                    color: theme.colorScheme.surface,
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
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
              ),
              if (bottom != null)
                ConstrainedBox(
                  constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height / 3),
                  child: bottom,
                ),
            ],
          ),
      ],
    );
  }
}

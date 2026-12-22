/// A map with a panel of details: beside it on wide screens, a sheet over it on phones.
library;

import 'dart:math';

import 'package:material_ui/material_ui.dart';

/// From this window width on, the app lays out for wide screens (tablets, the web; phones are
/// portrait-only): a side rail instead of the bottom bar, and panels beside the map instead of a
/// sheet over it. The only breakpoint: the navigation (`router.dart`) and the panels both use it.
const wideLayout = 800.0;

/// Sent by a [MapWithPanel.bottom] control that needs the map (the radar card opening): on a
/// phone, the sheet folds down to its smallest size; dragging it up again is the user's choice.
class MakeRoom extends Notification {
  const MakeRoom();
}

/// Keep a chart mounted while revealing the corresponding map position.
class InspectProfile extends Notification {
  const InspectProfile(this.chart);
  final BuildContext chart;
}

/// [map] filling the space, with [panel] (if any) beside it or in a draggable sheet.
///
/// On phones the map and the sheet run to the window's bottom edge, under the floating navigation
/// bar (`router.dart`), whose height arrives as the bottom of [MediaQuery.paddingOf]: the sheet's
/// sizes count only the part above the bar, and its content scrolls clear of it.
class MapWithPanel extends StatefulWidget {
  const MapWithPanel({
    super.key,
    required this.map,
    this.panel,
    this.overlay,
    this.bottom,
    this.credit,
    this.compact = false,
    this.profile = false,
  });

  /// On phones, the panel sits at its natural height (up to 70 % of the map) instead of in a
  /// draggable sheet: for a short panel such as a found place.
  final bool compact;
  final bool profile;

  final Widget map;

  /// The details; scrolls by itself.
  final Widget? panel;

  /// Drawn over the map (e.g. a search bar).
  final Widget? overlay;

  /// Controls along the bottom of the visible map (the radar's card, Registra): above the
  /// navigation bar, or on a phone with a sheet open, riding on the sheet's top edge (hidden while
  /// the sheet leaves them no room; [MakeRoom] folds it down).
  final Widget? bottom;
  final Widget? credit;

  @override
  State<MapWithPanel> createState() => _MapWithPanelState();
}

class _MapWithPanelState extends State<MapWithPanel> {
  final _sheet = DraggableScrollableController();

  @override
  void didUpdateWidget(MapWithPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.profile != widget.profile) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _sheet.isAttached) _sheet.reset();
      });
    }
  }

  @override
  void dispose() {
    _sheet.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final panel = widget.panel;
    // The map keeps its place in the tree (first child) whether or not there is a panel, so
    // showing or hiding the panel never recreates the map
    final bottom = widget.credit == null
        ? widget.bottom
        : SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, box) => box.maxHeight < 120
                  ? Row(
                      children: [
                        Expanded(child: widget.credit!),
                        Expanded(child: widget.bottom ?? const SizedBox.shrink()),
                      ],
                    )
                  : Column(
                      children: [
                        Expanded(child: widget.bottom ?? const SizedBox.shrink()),
                        ConstrainedBox(
                          constraints: const BoxConstraints(maxHeight: 56),
                          child: widget.credit!,
                        ),
                      ],
                    ),
            ),
          );
    final width = MediaQuery.sizeOf(context).width;
    final underSheet = width < wideLayout && panel != null;
    // [covered]: how much of the map's bottom the navigation bar and a folded sheet hide, given to
    // the map as its bottom padding (its credit button sits above it)
    Widget mapArea(double covered) => Stack(
      children: [
        MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(padding: MediaQuery.paddingOf(context).copyWith(bottom: covered)),
          child: widget.map,
        ),
        ?widget.overlay,
        if (!underSheet) ?bottom,
      ],
    );
    if (width >= wideLayout) {
      return Row(
        // Keep the map mounted as the first child, with the panel beside the rail.
        textDirection: TextDirection.rtl,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: mapArea(MediaQuery.paddingOf(context).bottom)),
          if (panel != null)
            SizedBox(
              // About 40 % of the window: a usable map beside it in small windows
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
    return LayoutBuilder(
      builder: (context, box) {
        final height = box.maxHeight;
        final insets = MediaQuery.paddingOf(context);
        final bar = min(insets.bottom, height / 2);
        // A fraction of the map above the navigation bar, as a fraction of the whole height
        double aboveBar(double fraction) => (bar + fraction * (height - bar)) / height;
        final middle = aboveBar(.56);
        final initial = widget.profile ? middle : aboveBar(.42);
        // Folded down, the sheet still shows its handle and title (short windows)
        final folded = aboveBar((72 / (height - bar)).clamp(.14, .42));
        if (widget.compact && panel != null) {
          // A single place occupies its natural height, including the space reserved
          // for the dock. A long name or enlarged text can scroll.
          return Stack(
            children: [
              // The place's sheet has no fixed height: the credit sits above the bar, under it
              ListenableBuilder(listenable: _sheet, builder: (_, _) => mapArea(bar)),
              Column(
                children: [
                  Expanded(
                    child: MediaQuery.removePadding(
                      context: context,
                      removeBottom: true,
                      child: bottom ?? const SizedBox.shrink(),
                    ),
                  ),
                  ConstrainedBox(
                    constraints: BoxConstraints(maxHeight: bar + (height - bar) * .70),
                    child: Material(
                      key: const ValueKey('place-sheet'),
                      color: theme.colorScheme.surface,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                      child: SingleChildScrollView(
                        padding: EdgeInsets.fromLTRB(
                          16 + insets.left,
                          8,
                          16 + insets.right,
                          12 + bar,
                        ),
                        child: panel,
                      ),
                    ),
                  ),
                ],
              ),
            ],
          );
        }
        return Stack(
          children: [
            ListenableBuilder(
              listenable: _sheet,
              builder: (context, _) => mapArea(
                panel == null
                    ? bar
                    : _sheet.isAttached
                    ? _sheet.pixels
                    : initial * height,
              ),
            ),
            if (panel != null) ...[
              DraggableScrollableSheet(
                controller: _sheet,
                initialChildSize: initial,
                minChildSize: folded,
                // Keep the attribution tappable even with the sheet fully extended.
                maxChildSize: widget.credit == null
                    ? aboveBar(.92)
                    : max(middle, min(aboveBar(.92), 1 - (insets.top + 64) / height)),
                builder: (context, scroll) => Material(
                  elevation: 6,
                  color: theme.colorScheme.surface,
                  borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                  child: ListView(
                    controller: scroll,
                    padding: EdgeInsets.fromLTRB(16 + insets.left, 8, 16 + insets.right, 24 + bar),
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
                      NotificationListener<InspectProfile>(
                        onNotification: (notification) {
                          if (_sheet.isAttached && _sheet.size > middle) {
                            _sheet.jumpTo(middle);
                            final chart = notification.chart;
                            WidgetsBinding.instance.addPostFrameCallback((_) {
                              if (!chart.mounted || !_sheet.isAttached) return;
                              final render = chart.findRenderObject();
                              if (render == null || !render.attached) return;
                              // Already visible profiles stay under the finger. Only scroll
                              // when enlarged text would put the chart behind the dock.
                              final frame = this.context.findRenderObject();
                              if (render is! RenderBox || frame is! RenderBox) return;
                              final y = render.localToGlobal(Offset.zero, ancestor: frame).dy;
                              if (y < height - _sheet.pixels ||
                                  y + render.size.height > height - bar) {
                                scroll.position.ensureVisible(render, alignment: .45);
                              }
                            });
                          }
                          return true;
                        },
                        child: panel,
                      ),
                    ],
                  ),
                ),
              ),
              if (bottom != null)
                ListenableBuilder(
                  listenable: _sheet,
                  builder: (context, _) {
                    final sheet = height * (_sheet.isAttached ? _sheet.size : initial);
                    return Positioned(
                      left: 0,
                      top: 0,
                      right: 0,
                      bottom: sheet,
                      // Kept mounted, so it can still ask for room (and hear the radar go on)
                      child: Offstage(
                        // Less than the radar's card or Registra needs: the panel has the user's attention
                        offstage: height - sheet < 56,
                        child: NotificationListener<MakeRoom>(
                          onNotification: (_) {
                            _sheet.animateTo(
                              folded,
                              duration: const Duration(milliseconds: 250),
                              curve: Curves.easeOut,
                            );
                            return true;
                          },
                          child: MediaQuery.removePadding(
                            context: context,
                            removeBottom: true,
                            child: bottom,
                          ),
                        ),
                      ),
                    );
                  },
                ),
            ],
          ],
        );
      },
    );
  }
}

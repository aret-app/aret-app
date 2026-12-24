/// A map with a panel of details: beside it on wide screens, a sheet over it on phones.
library;

import 'dart:math';

import 'package:material_ui/material_ui.dart';

/// From this window width on, the app lays out for wide screens (tablets, the web; phones are
/// portrait-only): a side rail instead of the bottom bar, and panels beside the map instead of a
/// sheet over it. The only breakpoint: the navigation (`router.dart`) and the panels both use it.
const wideLayout = 800.0;

/// The height of the credits' row under the map: their full line, or (a panel leaving the map
/// little height) only their ⓘ chip, still a 44 pt target.
const fullCredits = 56.0, compactCredits = 44.0;

/// Keep a chart mounted while revealing the corresponding map position.
class InspectProfile extends Notification {
  const InspectProfile(this.chart);
  final BuildContext chart;
}

/// [map] filling the space, with [panel] (if any) beside it or in a draggable sheet.
///
/// The shell and optional action each reserve their own space outside the map viewport.
class MapWithPanel extends StatefulWidget {
  const MapWithPanel({
    super.key,
    required this.map,
    this.panel,
    this.action,
    this.overlay,
    this.bottom,
    this.credit,
    this.compact = false,
    this.profile = false,
    this.focusOverlay,
    this.controls = 0,
  });

  /// The height [overlay]'s controls need under the safe area and above the credits: a raised
  /// panel never covers them (product owner, 2026-12-24).
  final double controls;

  /// On phones, the panel sits at its natural height (up to 60 % of the window, less where
  /// [controls] need the room) instead of in a draggable sheet: for a short panel such as a found
  /// place.
  final bool compact;
  final bool profile;

  /// An exclusive map mode. The sheet stays mounted with its scroll offset.
  final Widget? focusOverlay;
  final Widget map;

  /// The details; scrolls by itself.
  final Widget? panel;
  final Widget? action;

  /// Drawn over the map (e.g. a search bar).
  final Widget? overlay;

  /// Controls above the attribution when no exclusive overlay is active.
  final Widget? bottom;
  final Widget? credit;

  @override
  State<MapWithPanel> createState() => _MapWithPanelState();
}

class _MapWithPanelState extends State<MapWithPanel> {
  final _sheet = DraggableScrollableController();

  /// Keeps [MapWithPanel.overlay]'s state (the search field) as it moves above a place panel.
  final _overlay = GlobalKey();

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
    final focused = widget.focusOverlay != null;
    // The map keeps its place in the tree (first child) whether or not there is a panel, so
    // showing or hiding the panel never recreates the map
    // [credits]: the height of the credits' row
    Widget? bottomWith(double credits) => widget.credit == null
        ? widget.bottom
        : SafeArea(
            top: false,
            child: LayoutBuilder(
              builder: (context, box) => box.maxHeight < 120 && widget.bottom != null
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
                          // Less than 56 (a small phone, text x2): MapSources shows only its ⓘ chip
                          constraints: BoxConstraints(maxHeight: min(credits, box.maxHeight)),
                          child: widget.credit!,
                        ),
                      ],
                    ),
            ),
          );
    final width = MediaQuery.sizeOf(context).width;
    final underSheet = width < wideLayout && panel != null;
    // [covered]: how much of the map's bottom the sheet or safe area hide, given to
    // the map as its bottom padding (its credit button sits above it)
    final overlay = widget.overlay == null
        ? null
        : KeyedSubtree(key: _overlay, child: widget.overlay!);
    // [inStack]: false while a place panel lays the overlay out above itself
    Widget mapArea(double covered, {bool inStack = true, double credits = fullCredits}) => Stack(
      children: [
        MediaQuery(
          data: MediaQuery.of(context).copyWith(
            padding: MediaQuery.paddingOf(context).copyWith(bottom: focused ? 0 : covered),
          ),
          child: widget.map,
        ),
        if (focused)
          Positioned.fill(child: widget.focusOverlay!)
        else ...[
          if (overlay != null && inStack)
            Positioned.fill(
              bottom: covered + (widget.credit == null ? 0 : credits),
              child: overlay,
            ),
          if (!underSheet) ?bottomWith(credits),
        ],
      ],
    );
    Widget withAction(Widget content) => LayoutBuilder(
      builder: (context, bounds) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: content),
          if (widget.action case final action? when !focused)
            ConstrainedBox(
              key: const ValueKey('route-action'),
              constraints: BoxConstraints(maxHeight: bounds.maxHeight * .4),
              child: Material(
                color: theme.colorScheme.surface,
                child: SingleChildScrollView(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const Divider(height: 1),
                      Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 10), child: action),
                    ],
                  ),
                ),
              ),
            ),
        ],
      ),
    );
    if (width >= wideLayout) {
      return Row(
        // Keep the map mounted as the first child, with the panel beside the rail.
        textDirection: TextDirection.rtl,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: mapArea(MediaQuery.paddingOf(context).bottom)),
          if (panel != null)
            Offstage(
              offstage: focused,
              child: SizedBox(
                // About 40 % of the window: a usable map beside it in small windows
                width: (width * 0.4).clamp(320.0, 440.0),
                child: Material(
                  elevation: 2,
                  color: theme.colorScheme.surface,
                  child: SafeArea(
                    right: false,
                    child: withAction(
                      SingleChildScrollView(padding: const EdgeInsets.all(16), child: panel),
                    ),
                  ),
                ),
              ),
            ),
        ],
      );
    }
    return withAction(
      LayoutBuilder(
        builder: (context, box) {
          final height = box.maxHeight;
          final insets = MediaQuery.paddingOf(context);
          // Preserve room for the header, selected point and source link.
          final reserved = insets.top + (widget.profile ? 174.0 : 128.0);
          const middle = .56;
          // At most this share of the window: 40 % of the map always shows above a raised panel
          const highest = .60;
          final initial = widget.profile ? middle : .42;
          final folded = (72 / height).clamp(.14, .42);
          // Keep the attribution tappable even with the sheet fully extended.
          final tallest = widget.credit == null
              ? highest
              : max(middle, min(highest, 1 - reserved / height));
          // Under the safe area, the overlay's controls and the credits stay above the panel; the
          // credits shrink to their chip where their full line would take the panel's room
          double room(double credits) => 1 - (insets.top + widget.controls + credits) / height;
          final credits = widget.credit == null
              ? 0.0
              : panel != null && room(fullCredits) < tallest
              ? compactCredits
              : fullCredits;
          final top = max(folded, min(tallest, room(credits)));
          final start = min(initial, top);
          final bottom = bottomWith(credits);
          if (widget.compact && panel != null) {
            return Stack(
              children: [
                // The credit follows the place panel at its natural height.
                ListenableBuilder(
                  listenable: _sheet,
                  builder: (_, _) => mapArea(0, inStack: false, credits: credits),
                ),
                Offstage(
                  offstage: focused,
                  child: Column(
                    children: [
                      Expanded(
                        // The overlay ends where the panel starts, so its controls see the room
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            if (overlay != null) Positioned.fill(bottom: credits, child: overlay),
                            MediaQuery.removePadding(
                              context: context,
                              removeBottom: true,
                              child: bottom ?? const SizedBox.shrink(),
                            ),
                          ],
                        ),
                      ),
                      ConstrainedBox(
                        constraints: BoxConstraints(maxHeight: height * top),
                        child: Material(
                          key: const ValueKey('place-sheet'),
                          color: theme.colorScheme.surface,
                          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                          child: SingleChildScrollView(
                            padding: EdgeInsets.fromLTRB(
                              16 + insets.left,
                              8,
                              16 + insets.right,
                              12,
                            ),
                            child: panel,
                          ),
                        ),
                      ),
                    ],
                  ),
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
                      ? 0
                      : _sheet.isAttached
                      ? _sheet.size * height
                      : start * height,
                  credits: credits,
                ),
              ),
              if (panel != null) ...[
                Offstage(
                  offstage: focused,
                  child: DraggableScrollableSheet(
                    controller: _sheet,
                    initialChildSize: start,
                    minChildSize: folded,
                    maxChildSize: top,
                    builder: (context, scroll) => Material(
                      elevation: 6,
                      color: theme.colorScheme.surface,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                      child: ListView(
                        controller: scroll,
                        padding: EdgeInsets.fromLTRB(16 + insets.left, 8, 16 + insets.right, 16),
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
                                      y + render.size.height > height) {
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
                ),
                if (!focused && bottom != null)
                  ListenableBuilder(
                    listenable: _sheet,
                    builder: (context, _) {
                      final sheet = height * (_sheet.isAttached ? _sheet.size : start);
                      return Positioned(
                        left: 0,
                        top: 0,
                        right: 0,
                        bottom: sheet,
                        child: MediaQuery.removePadding(
                          context: context,
                          removeBottom: true,
                          child: bottom,
                        ),
                      );
                    },
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

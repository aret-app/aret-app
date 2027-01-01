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

/// [map] filling the space, with [panel] (if any) beside it or in a draggable sheet.
///
/// On phones the map and the sheet run to the window's bottom edge, under the floating navigation
/// bar (`router.dart`), whose height arrives as the bottom of [MediaQuery.paddingOf]: the sheet's
/// sizes count only the part above the bar, and everything interactive stays above it.
class MapWithPanel extends StatefulWidget {
  const MapWithPanel({
    super.key,
    required this.map,
    this.panel,
    this.action,
    this.recordingSheet = false,
    this.overlay,
    this.bottom,
    this.credit,
    this.creditGap = 0,
    this.compact = false,
    this.profile = false,
    this.focusOverlay,
    this.controls = 0,
  });

  /// The height [overlay]'s controls need under the safe area and above the credits: a raised
  /// panel never covers them (product owner, 2026-12-24).
  final double controls;

  /// On phones, the panel sits at its natural height (up to 50 % of the window, less where
  /// [controls] need the room) instead of in a draggable sheet: for a short panel such as a found
  /// place.
  final bool compact;
  final bool profile;

  /// An exclusive map mode. The sheet stays mounted with its scroll offset.
  final Widget? focusOverlay;

  /// Lets the exclusive overlay move its controls together without animating the map.
  static Animation<double> focusProgressOf(BuildContext context) =>
      context.findAncestorStateOfType<_MapWithPanelState>()?._progress ??
      const AlwaysStoppedAnimation(1);
  final Widget map;

  /// The details; scrolls by itself.
  final Widget? panel;
  final Widget? action;

  /// A rounded inline sheet with room for the four session metrics.
  final bool recordingSheet;

  /// Drawn over the map (e.g. a search bar).
  final Widget? overlay;

  /// Controls above the attribution when no exclusive overlay is active.
  final Widget? bottom;
  final Widget? credit;

  /// Extra clearance for floating controls above the navigation bar.
  final double creditGap;

  @override
  State<MapWithPanel> createState() => _MapWithPanelState();
}

class _MapWithPanelState extends State<MapWithPanel> with SingleTickerProviderStateMixin {
  late final _focus = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 260),
    reverseDuration: const Duration(milliseconds: 210),
  );
  late final _progress = _focus.drive(CurveTween(curve: Curves.easeInOutCubic));
  Widget? _leaving;

  final _sheet = DraggableScrollableController();

  /// Keeps [MapWithPanel.overlay]'s state (the search field) as it moves above a place panel.
  final _overlay = GlobalKey();
  final _card = GlobalKey();
  double _covered = 0;

  @override
  void initState() {
    super.initState();
    if (widget.focusOverlay != null) _focus.value = 1;
  }

  @override
  void didUpdateWidget(MapWithPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((widget.focusOverlay == null) != (oldWidget.focusOverlay == null)) {
      _leaving = null;
      final open = widget.focusOverlay != null;
      if (MediaQuery.disableAnimationsOf(context) || MediaQuery.accessibleNavigationOf(context)) {
        _focus.value = open ? 1 : 0;
      } else if (open) {
        _focus.forward();
      } else {
        // Keep only the presentation until it slides away. Radar playback has already stopped.
        _leaving = oldWidget.focusOverlay;
        _focus.reverse().then((_) {
          if (mounted && _focus.isDismissed) setState(() => _leaving = null);
        });
      }
    }
    if (oldWidget.profile != widget.profile) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && _sheet.isAttached) _sheet.reset();
      });
    }
  }

  @override
  void dispose() {
    _focus.dispose();
    _sheet.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final panel = widget.panel;
    final focus = widget.focusOverlay ?? _leaving;
    final focused = focus != null;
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
          Positioned.fill(child: focus)
        else ...[
          if (overlay != null && inStack)
            Positioned.fill(
              bottom:
                  covered +
                  (widget.credit == null ? 0 : credits + (underSheet ? 0 : widget.creditGap)),
              // On phones it ends above the bar already: its own safe area only at the top
              child: MediaQuery.removePadding(
                context: context,
                removeBottom: width < wideLayout,
                child: overlay,
              ),
            ),
          if (!underSheet && widget.creditGap > 0)
            Positioned.fill(bottom: widget.creditGap, child: bottomWith(credits)!)
          else if (!underSheet)
            ?bottomWith(credits),
        ],
      ],
    );
    // The action's strip runs under the navigation bar, its button above it; the map and sheet
    // end on the strip
    final action = focused ? null : widget.action;
    Widget withAction(Widget content) => LayoutBuilder(
      builder: (context, bounds) {
        final bar = MediaQuery.paddingOf(context).bottom;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              // Always this widget, so the action coming or going never recreates the map
              child: MediaQuery.removePadding(
                context: context,
                removeBottom: action != null,
                child: content,
              ),
            ),
            if (action != null)
              ConstrainedBox(
                key: const ValueKey('route-action'),
                constraints: BoxConstraints(maxHeight: bar + (bounds.maxHeight - bar) * .4),
                child: Material(
                  color: theme.colorScheme.surface,
                  child: Padding(
                    padding: EdgeInsets.only(bottom: bar),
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
              ),
          ],
        );
      },
    );
    if (width >= wideLayout) {
      return Row(
        // Keep the map mounted as the first child, with the panel beside the rail.
        textDirection: TextDirection.rtl,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(child: mapArea(MediaQuery.paddingOf(context).bottom)),
          if (panel != null || action != null)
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
                      SingleChildScrollView(
                        padding: const EdgeInsets.all(16),
                        child: panel ?? const SizedBox.shrink(),
                      ),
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
          // The sheet runs under the navigation bar; the sizes below count the map above it
          final bar = min(insets.bottom, height / 2);
          final visible = height - bar;
          double aboveBar(double fraction) => (bar + fraction * visible) / height;
          // At most half the window: half the map always shows above a raised panel (product
          // owner, 2026-12-25), so the elevation profile opens there, fully raised
          const highest = .50;
          final initial = widget.profile ? highest : .42;
          final folded = (72 / visible).clamp(.14, .42);
          // Under the safe area, the overlay's controls and the credits stay above the panel; the
          // credits shrink to their chip where their full line would take the panel's room
          double room(double credits) => 1 - (insets.top + widget.controls + credits) / visible;
          final credits = widget.credit == null
              ? 0.0
              : panel != null && room(fullCredits) < highest
              ? compactCredits
              : fullCredits;
          // Reserve the gap at maximum sheet height, not in the layer layout breakpoint.
          final top = aboveBar(max(folded, min(highest, room(credits + widget.creditGap))));
          final start = min(aboveBar(initial), top);
          final bottom = bottomWith(credits);
          if (widget.compact && panel != null) {
            if (widget.recordingSheet) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                final size = _card.currentContext?.size;
                if (mounted && size != null && _covered != size.height) {
                  setState(() => _covered = size.height);
                }
              });
            }
            return Stack(
              children: [
                // The credit follows the place panel at its natural height.
                ListenableBuilder(
                  listenable: _sheet,
                  builder: (_, _) => mapArea(
                    widget.recordingSheet ? _covered : 0,
                    inStack: false,
                    credits: credits,
                  ),
                ),
                Offstage(
                  offstage: focused,
                  child: Column(
                    children: [
                      Expanded(
                        // The overlay ends where the panel starts, so its controls see the room
                        child: MediaQuery.removePadding(
                          context: context,
                          removeBottom: true,
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              if (overlay != null) Positioned.fill(bottom: credits, child: overlay),
                              ?bottom,
                            ],
                          ),
                        ),
                      ),
                      if (widget.recordingSheet)
                        Padding(
                          key: _card,
                          padding: EdgeInsets.fromLTRB(
                            10 + insets.left,
                            5,
                            10 + insets.right,
                            bar + 4,
                          ),
                          child: Material(
                            color: theme.colorScheme.surface,
                            borderRadius: BorderRadius.circular(24),
                            clipBehavior: Clip.antiAlias,
                            child: Padding(
                              padding: const EdgeInsets.all(1),
                              child: ConstrainedBox(
                                constraints: BoxConstraints(maxHeight: max(0, visible * .5 - 10)),
                                child: SingleChildScrollView(
                                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
                                  child: panel,
                                ),
                              ),
                            ),
                          ),
                        )
                      else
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
                                12 + bar,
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
                      ? bar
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
                    minChildSize: aboveBar(folded),
                    maxChildSize: top,
                    builder: (context, scroll) => Material(
                      elevation: 6,
                      color: theme.colorScheme.surface,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
                      child: ListView(
                        controller: scroll,
                        padding: EdgeInsets.fromLTRB(
                          16 + insets.left,
                          8,
                          16 + insets.right,
                          16 + bar,
                        ),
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
                if (!focused && bottom != null)
                  ListenableBuilder(
                    listenable: _sheet,
                    builder: (context, _) {
                      final sheet = height * (_sheet.isAttached ? _sheet.size : start);
                      return Positioned(
                        left: 0,
                        top: 0,
                        right: 0,
                        bottom: sheet + widget.creditGap,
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

/// Searching places by name (places-svc `/v1/places`): typo- and accent-tolerant.
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/aret_mark.dart';
import '../../app/glass.dart';
import '../../app/language.dart';
import '../../app/providers.dart';
import '../recording/position.dart';
import '../route/backend_labels.dart';
import 'aret_map.dart';
import 'place_icons.dart';

/// [at] as a search's `near` (`longitude,latitude`), so same-named places nearest to it come
/// first; null when unknown or outside Italy (the API refuses those).
String? placeSearchNear(LatLng? at) => at == null || !italyBounds.contains(at)
    ? null
    : '${at.longitude.toStringAsFixed(5)},${at.latitude.toStringAsFixed(5)}';

/// A search bar with the places found under it; [onSelected] gets the chosen one.
class PlaceSearchField extends ConsumerStatefulWidget {
  const PlaceSearchField({
    super.key,
    required this.onSelected,
    this.hint,
    this.onEditing,
    this.planner = false,
    this.floating = false,
    this.clearOnSelect = false,
    this.near,
    this.maxHeight,
  });

  final ValueChanged<PlaceHit> onSelected;
  final String? hint;

  /// Called with true when the field gains focus (the user is typing) and false when it loses it.
  final ValueChanged<bool>? onEditing;

  /// Drawn as a plain outlined field inside the planner panel, not a Material search bar.
  final bool planner;

  /// Drawn as a glass bar floating over the map (the map section), not a Material search bar.
  final bool floating;

  /// Empty the field after a choice (e.g. when adding planner points).
  final bool clearOnSelect;

  /// Where the place searched for probably is (the map's centre), or null while the map isn't
  /// ready: then the hiker's position, if known.
  final LatLng? Function()? near;

  /// The most height the field and its results may take (the space over the map): the results
  /// scroll within it. Null: they take their full height.
  final double? maxHeight;

  @override
  ConsumerState<PlaceSearchField> createState() => _PlaceSearchFieldState();
}

class _PlaceSearchFieldState extends ConsumerState<PlaceSearchField> {
  final _focus = FocusNode();
  final _query = TextEditingController();
  Timer? _debounce;
  List<PlaceHit> _results = const [];
  Object? _error;
  String? _emptyQuery;

  @override
  void initState() {
    super.initState();
    _focus.addListener(() {
      widget.onEditing?.call(_focus.hasFocus);
      if (!_focus.hasFocus) {
        _debounce?.cancel();
        setState(() {
          _results = const [];
          _emptyQuery = null;
          _error = null;
        });
      }
    });
  }

  @override
  void dispose() {
    _debounce?.cancel();
    _focus.dispose();
    _query.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    if (text.trim().length < 2) {
      setState(() {
        _results = const [];
        _error = null;
        _emptyQuery = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () => _search(text.trim()));
  }

  Future<void> _search(String text) async {
    try {
      final answer = await ref
          .read(aretApiProvider)
          .places
          .searchPlaces(
            q: text,
            // Many places share a name (57 Monte Croce): enough to scroll to the right one
            limit: 20,
            near: placeSearchNear(widget.near?.call() ?? ref.read(userPositionProvider)),
          );
      // Only the answer to what is typed now
      if (!mounted ||
          ((widget.floating || widget.planner) && !_focus.hasFocus) ||
          _query.text.trim() != text) {
        return;
      }
      setState(() {
        _results = answer.places;
        _error = null;
        _emptyQuery = answer.places.isEmpty ? text : null;
      });
    } on Exception catch (error) {
      if (!mounted ||
          ((widget.floating || widget.planner) && !_focus.hasFocus) ||
          _query.text.trim() != text) {
        return;
      }
      setState(() {
        _results = const [];
        _error = error;
        _emptyQuery = null;
      });
    }
  }

  void _select(PlaceHit place) {
    // The field itself, not its scope: else the page's focus history keeps it, and coming back
    // from a pushed page (the weather) would focus it again and open the keyboard
    _focus.unfocus();
    setState(() {
      _results = const [];
      _query.text = widget.clearOnSelect ? '' : (place.name ?? place.id);
    });
    widget.onSelected(place);
  }

  void _clear() {
    _focus.requestFocus();
    _query.clear();
    _onChanged('');
  }

  @override
  Widget build(BuildContext context) {
    final results = Card(
      clipBehavior: Clip.antiAlias,
      child: ListView(
        shrinkWrap: true,
        physics: widget.maxHeight == null && widget.floating
            ? const NeverScrollableScrollPhysics()
            : null,
        padding: EdgeInsets.zero,
        children: [
          for (final place in _results)
            ListTile(
              leading: Icon(placeIcon(place.kind)),
              title: Text(
                placeDisplayName(place.name ?? place.id, place.kind, italian: context.italian),
              ),
              subtitle: Text(
                [
                  placeKindLabel(place.kind, italian: context.italian),
                  if (place.ele != null) '${place.ele!.round()} m',
                  // Tells same-named places apart
                  ?placeAreaLabel(place.area),
                ].join(' · '),
              ),
              onTap: () => _select(place),
            ),
        ],
      ),
    );
    final column = Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.planner)
          TextField(
            controller: _query,
            focusNode: _focus,
            onChanged: _onChanged,
            style: const TextStyle(fontSize: 12, letterSpacing: 0),
            decoration: InputDecoration(
              isDense: true,
              prefixIcon: const Icon(Icons.search, size: 18),
              contentPadding: const EdgeInsets.all(13),
              hintText: widget.hint,
              constraints: const BoxConstraints(minHeight: 44),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Theme.of(context).colorScheme.outlineVariant),
              ),
            ),
          )
        else if (widget.floating)
          Glass(
            control: true,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              excludeFromSemantics: true,
              onTap: _focus.requestFocus,
              child: Container(
                constraints: const BoxConstraints(minHeight: 45),
                padding: const EdgeInsets.symmetric(horizontal: 13),
                child: Row(
                  children: [
                    if (!_focus.hasFocus) ...[
                      const ExcludeSemantics(
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            AretMark(size: 28),
                            SizedBox(width: 4),
                            Text(
                              'ARET',
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                            ),
                          ],
                        ),
                      ),
                      Container(
                        width: 1,
                        height: 18,
                        margin: const EdgeInsets.symmetric(horizontal: 10),
                        color: Theme.of(context).colorScheme.outlineVariant,
                      ),
                    ],
                    const LineIcon(Glyph.search, size: 16),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TextField(
                        focusNode: _focus,
                        controller: _query,
                        onChanged: _onChanged,
                        textInputAction: TextInputAction.search,
                        style: const TextStyle(
                          fontSize: 14,
                          letterSpacing: 0,
                          fontWeight: FontWeight.bold,
                        ),
                        decoration: InputDecoration.collapsed(
                          hintText: widget.hint,
                          filled: false,
                          // A hint, not typed text: secondary colour, regular weight
                          hintStyle: TextStyle(
                            fontSize: 14,
                            letterSpacing: 0,
                            fontWeight: FontWeight.normal,
                            color: Theme.of(context).colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ),
                    ),
                    ValueListenableBuilder(
                      valueListenable: _query,
                      builder: (context, value, _) => value.text.isEmpty
                          ? const SizedBox.shrink()
                          : IconButton(
                              tooltip: context.words('Clear', 'Cancella'),
                              icon: const Icon(Icons.close),
                              onPressed: _clear,
                            ),
                    ),
                  ],
                ),
              ),
            ),
          )
        else
          SearchBar(
            controller: _query,
            hintText:
                widget.hint ??
                context.words(
                  'Search peaks, huts, passes, villages',
                  'Cerca cime, rifugi, valichi, paesi',
                ),
            leading: const Icon(Icons.search),
            trailing: [
              if (_query.text.isNotEmpty)
                IconButton(
                  tooltip: context.words('Clear', 'Cancella'),
                  icon: const Icon(Icons.close),
                  onPressed: _clear,
                ),
            ],
            onChanged: _onChanged,
          ),
        if (_error != null)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(describeApiError(_error!, italian: context.italian)),
            ),
          ),
        if (_emptyQuery case final query?)
          Card(
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Text(
                context.words('Nothing found for "$query".', 'Nessun risultato per «$query».'),
              ),
            ),
          ),
        if (_results.isNotEmpty)
          if (widget.maxHeight != null)
            Flexible(child: results)
          else if (widget.planner)
            // In the planner's panel, a few rows at a time that scroll, not 20 that stretch the panel
            ConstrainedBox(
              constraints: BoxConstraints(maxHeight: MediaQuery.sizeOf(context).height * 0.4),
              child: results,
            )
          else
            results,
      ],
    );
    final maxHeight = widget.maxHeight;
    if (maxHeight == null) return column;
    // At least the field and two results: in a very short window the map's overlay scrolls instead
    return ConstrainedBox(
      constraints: BoxConstraints(maxHeight: max(maxHeight, 200)),
      child: column,
    );
  }
}

/// Searching places by name (places-svc `/v1/places`): typo- and accent-tolerant.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/language.dart';
import '../../app/providers.dart';
import 'place_icons.dart';

/// A search bar with the places found under it; [onSelected] gets the chosen one.
class PlaceSearchField extends ConsumerStatefulWidget {
  const PlaceSearchField({
    super.key,
    required this.onSelected,
    this.hint,
    this.clearOnSelect = false,
  });

  final ValueChanged<PlaceHit> onSelected;
  final String? hint;

  /// Empty the field after a choice (e.g. when adding planner points).
  final bool clearOnSelect;

  @override
  ConsumerState<PlaceSearchField> createState() => _PlaceSearchFieldState();
}

class _PlaceSearchFieldState extends ConsumerState<PlaceSearchField> {
  final _query = TextEditingController();
  Timer? _debounce;
  List<PlaceHit> _results = const [];
  String? _error;

  @override
  void dispose() {
    _debounce?.cancel();
    _query.dispose();
    super.dispose();
  }

  void _onChanged(String text) {
    _debounce?.cancel();
    if (text.trim().length < 2) {
      setState(() {
        _results = const [];
        _error = null;
      });
      return;
    }
    _debounce = Timer(const Duration(milliseconds: 300), () => _search(text.trim()));
  }

  Future<void> _search(String text) async {
    try {
      final answer = await ref.read(aretApiProvider).places.searchPlaces(q: text, limit: 8);
      // Only the answer to what is typed now
      if (!mounted || _query.text.trim() != text) return;
      setState(() {
        _results = answer.places;
        _error = answer.places.isEmpty
            ? context.words('Nothing found for "$text".', 'Nessun risultato per «$text».')
            : null;
      });
    } on Exception catch (error) {
      if (!mounted || _query.text.trim() != text) return;
      setState(() {
        _results = const [];
        _error = describeApiError(error, italian: context.italian);
      });
    }
  }

  void _select(PlaceHit place) {
    FocusScope.of(context).unfocus();
    setState(() {
      _results = const [];
      _query.text = widget.clearOnSelect ? '' : (place.name ?? place.id);
    });
    widget.onSelected(place);
  }

  void _clear() {
    _query.clear();
    _onChanged('');
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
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
            child: Padding(padding: const EdgeInsets.all(12), child: Text(_error!)),
          ),
        if (_results.isNotEmpty)
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListView(
              shrinkWrap: true,
              padding: EdgeInsets.zero,
              children: [
                for (final place in _results)
                  ListTile(
                    leading: Icon(placeIcon(place.kind)),
                    title: Text(place.name ?? place.id),
                    subtitle: Text(
                      [place.kind, if (place.ele != null) '${place.ele!.round()} m'].join(' · '),
                    ),
                    onTap: () => _select(place),
                  ),
              ],
            ),
          ),
      ],
    );
  }
}

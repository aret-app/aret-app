/// The map: Aret's own tiles of the pilot region, relief and pre-built routes, with place search.
library;

import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/api_errors.dart';
import '../../app/providers.dart';
import 'place_icons.dart';

/// The map style (as in the backend's test console): our vector tiles from aret-tiles.pages.dev,
/// TINITALY relief and the pre-built routes in one colour.
const mapStyle = 'assets/map/style.json';

/// The pilot region (aret-maps `config/pilot-region.env`): the map stays inside it.
final pilotBounds = LatLngBounds(
  southwest: const LatLng(43.38, 9.29),
  northeast: const LatLng(44.45, 11.38),
);

/// Waymark red, as the routes on the map.
const _highlight = '#d7301f';

/// The map section.
class MapScreen extends ConsumerStatefulWidget {
  const MapScreen({super.key});

  @override
  ConsumerState<MapScreen> createState() => _MapScreenState();
}

class _MapScreenState extends ConsumerState<MapScreen> {
  MapLibreMapController? _map;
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

  void _onQueryChanged(String text) {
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
        _error = answer.places.isEmpty ? 'Nothing found for "$text".' : null;
      });
    } on Exception catch (error) {
      if (!mounted) return;
      setState(() {
        _results = const [];
        _error = describeApiError(error);
      });
    }
  }

  Future<void> _show(PlaceHit place) async {
    FocusScope.of(context).unfocus();
    setState(() {
      _results = const [];
      _query.text = place.name ?? place.id;
    });
    final map = _map;
    if (map == null) return;
    final at = LatLng(place.position[1].toDouble(), place.position[0].toDouble());
    await map.clearCircles();
    await map.addCircle(
      CircleOptions(
        geometry: at,
        circleRadius: 8,
        circleColor: _highlight,
        circleStrokeColor: '#ffffff',
        circleStrokeWidth: 2,
      ),
    );
    await map.animateCamera(CameraUpdate.newLatLngZoom(at, 13));
  }

  void _clear() {
    _query.clear();
    _onQueryChanged('');
    _map?.clearCircles();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        MapLibreMap(
          styleString: mapStyle,
          initialCameraPosition: const CameraPosition(target: LatLng(43.915, 10.335), zoom: 9),
          cameraTargetBounds: CameraTargetBounds(pilotBounds),
          minMaxZoomPreference: const MinMaxZoomPreference(6, 17),
          onMapCreated: (map) => _map = map,
        ),
        SafeArea(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 520),
              child: Padding(
                padding: const EdgeInsets.all(12),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    SearchBar(
                      controller: _query,
                      hintText: 'Search peaks, huts, passes, villages',
                      leading: const Icon(Icons.search),
                      trailing: [
                        if (_query.text.isNotEmpty)
                          IconButton(
                            tooltip: 'Clear',
                            icon: const Icon(Icons.close),
                            onPressed: _clear,
                          ),
                      ],
                      onChanged: _onQueryChanged,
                    ),
                    if (_error != null)
                      Card(
                        child: Padding(padding: const EdgeInsets.all(12), child: Text(_error!)),
                      ),
                    if (_results.isNotEmpty) _Results(places: _results, onSelected: _show),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// The places found, best first: name, kind and elevation.
class _Results extends StatelessWidget {
  const _Results({required this.places, required this.onSelected});

  final List<PlaceHit> places;
  final ValueChanged<PlaceHit> onSelected;

  @override
  Widget build(BuildContext context) {
    return Card(
      clipBehavior: Clip.antiAlias,
      child: ListView(
        shrinkWrap: true,
        padding: EdgeInsets.zero,
        children: [
          for (final place in places)
            ListTile(
              leading: Icon(placeIcon(place.kind)),
              title: Text(place.name ?? place.id),
              subtitle: Text(
                [place.kind, if (place.ele != null) '${place.ele!.round()} m'].join(' · '),
              ),
              onTap: () => onSelected(place),
            ),
        ],
      ),
    );
  }
}

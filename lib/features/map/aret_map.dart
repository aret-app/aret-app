/// The map as every section uses it: our style, kept to the pilot region, with Aret's layers.
library;

import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import 'route_layers.dart';

/// The map style (as in the backend's test console): our vector tiles from aret-tiles.pages.dev,
/// TINITALY relief and the pre-built routes in one colour. Moves to aret-maps (aret-maps#19).
const mapStyle = 'assets/map/style.json';

/// The pilot region (aret-maps `config/pilot-region.env`): the map stays inside it.
final pilotBounds = LatLngBounds(
  southwest: const LatLng(43.38, 9.29),
  northeast: const LatLng(44.45, 11.38),
);

/// A map of the pilot region; [onReady] gets its layers once the style has loaded.
class AretMap extends StatefulWidget {
  const AretMap({super.key, required this.onReady, this.onTap});

  final ValueChanged<RouteLayers> onReady;

  /// A tap (click) on the map, with its position.
  final ValueChanged<LatLng>? onTap;

  @override
  State<AretMap> createState() => _AretMapState();
}

class _AretMapState extends State<AretMap> {
  RouteLayers? _layers;

  @override
  Widget build(BuildContext context) => MapLibreMap(
    styleString: mapStyle,
    initialCameraPosition: const CameraPosition(target: LatLng(43.915, 10.335), zoom: 9),
    cameraTargetBounds: CameraTargetBounds(pilotBounds),
    minMaxZoomPreference: const MinMaxZoomPreference(6, 17),
    onMapCreated: (map) => _layers = RouteLayers(map),
    onStyleLoadedCallback: () async {
      final layers = _layers;
      if (layers == null) return;
      await layers.install();
      widget.onReady(layers);
    },
    onMapClick: (_, at) => widget.onTap?.call(at),
  );
}

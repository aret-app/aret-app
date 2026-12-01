/// The map as every section uses it: our style, kept to the pilot region, with Aret's layers and,
/// for a selected route, dots travelling along it in walking order.
library;

import 'package:flutter/scheduler.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import 'route_flow.dart';
import 'route_layers.dart';

/// The map style (as in the backend's test console): our vector tiles from aret-tiles.pages.dev,
/// TINITALY relief and the pre-built routes in one colour. Moves to aret-maps (aret-maps#19).
const mapStyle = 'assets/map/style.json';

/// The pilot region (aret-maps `config/pilot-region.env`): the map stays inside it.
final pilotBounds = LatLngBounds(
  southwest: const LatLng(43.38, 9.29),
  northeast: const LatLng(44.45, 11.38),
);

/// Time between dot updates: about 15 a second, smooth enough and light on batteries.
const _frame = Duration(milliseconds: 66);

/// A map of the pilot region; [onReady] gets its layers once the style has loaded.
class AretMap extends StatefulWidget {
  const AretMap({super.key, required this.onReady, this.onTap, this.flow});

  final ValueChanged<RouteLayers> onReady;

  /// A tap (click) on the map, with its position.
  final ValueChanged<LatLng>? onTap;

  /// The selected route's lines in walking order: dots travel along them. Null for none.
  final List<List<LatLng>>? flow;

  @override
  State<AretMap> createState() => _AretMapState();
}

class _AretMapState extends State<AretMap> with SingleTickerProviderStateMixin {
  RouteLayers? _layers;
  MapLibreMapController? _map;
  FlowPath? _path;
  double _zoom = 9;
  bool _moving = false;
  bool _drawing = false;
  final _clock = FlowClock(_frame);

  // A ticker stops by itself when the section is hidden or the app is in the background
  late final Ticker _ticker = createTicker(_tick);

  @override
  void initState() {
    super.initState();
    _setFlow(widget.flow);
  }

  @override
  void didUpdateWidget(AretMap old) {
    super.didUpdateWidget(old);
    final flow = widget.flow;
    final same = flow == null ? _path == null : (_path?.sameAs(flow) ?? false);
    if (!same) _setFlow(flow);
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  void _setFlow(List<List<LatLng>>? lines) {
    _path = lines == null ? null : FlowPath(lines);
    // The previous route's dots go at once
    _layers?.showFlow(const []);
    if (_path == null) {
      if (_ticker.isActive) _ticker.stop();
    } else {
      _start();
    }
  }

  void _start() {
    if (_ticker.isActive) return;
    _clock.restart();
    _ticker.start();
  }

  Future<void> _tick(Duration elapsed) async {
    final path = _path;
    final layers = _layers;
    // Still while the map moves; no overlapping updates; at most one every _frame
    if (path == null || layers == null || _moving || _drawing) return;
    if (!_clock.due(elapsed)) return;
    _drawing = true;
    try {
      await layers.showFlow(flowDots(path, elapsed, _zoom));
    } finally {
      _drawing = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    // Reduced motion (an accessibility setting): no travelling dots
    final still = MediaQuery.disableAnimationsOf(context);
    if (still && _ticker.isActive) {
      _ticker.stop();
      _layers?.showFlow(const []);
    } else if (!still && _path != null) {
      _start();
    }
    return MapLibreMap(
      styleString: mapStyle,
      initialCameraPosition: const CameraPosition(target: LatLng(43.915, 10.335), zoom: 9),
      cameraTargetBounds: CameraTargetBounds(pilotBounds),
      minMaxZoomPreference: const MinMaxZoomPreference(6, 17),
      trackCameraPosition: true,
      onMapCreated: (map) {
        _map = map;
        _layers = RouteLayers(map);
      },
      onStyleLoadedCallback: () async {
        final layers = _layers;
        if (layers == null) return;
        await layers.install();
        widget.onReady(layers);
      },
      onCameraMoveStarted: (_) => _moving = true,
      onCameraIdle: () {
        _moving = false;
        _zoom = _map?.cameraPosition?.zoom ?? _zoom;
      },
      onMapClick: (_, at) => widget.onTap?.call(at),
    );
  }
}

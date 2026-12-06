/// The map as every section uses it: our style, kept to the pilot region, with Aret's layers and,
/// for a selected route, dots travelling along it in walking order.
library;

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/providers.dart';
import '../account/account.dart';
import '../weather/radar.dart';
import 'map_layers.dart';
import 'route_flow.dart';
import 'route_layers.dart';
import 'web_tiles_stub.dart' if (dart.library.js_interop) 'web_tiles.dart';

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

/// A map of the pilot region; [onReady] gets its layers once the style has loaded. Every map follows
/// the layer switches (relief, pre-built routes, rain radar: [mapLayersProvider], [radarProvider]).
class AretMap extends ConsumerStatefulWidget {
  const AretMap({super.key, required this.onReady, this.onTap, this.flow, this.bearing});

  final ValueChanged<RouteLayers> onReady;

  /// A tap (click) on the map: where on the screen (logical pixels) and on the ground.
  final OnMapClickCallback? onTap;

  /// The selected route's lines in walking order: dots travel along them. Null for none.
  final List<List<LatLng>>? flow;

  /// Kept up to date with the map's rotation, for our own compass ([CompassButton]).
  final ValueNotifier<double>? bearing;

  @override
  ConsumerState<AretMap> createState() => _AretMapState();
}

class _AretMapState extends ConsumerState<AretMap> with SingleTickerProviderStateMixin {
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

  /// Shows or hides the relief and the pre-built routes.
  Future<void> _applyLayers(MapLayers switches) async {
    final layers = _layers;
    if (layers == null) return;
    await layers.setVisible(RouteLayers.reliefLayers, switches.relief);
    await layers.setVisible(RouteLayers.routeLayers, switches.routes);
  }

  /// Radar updates, one after another: two at once (the radar turned off and on quickly, or turned
  /// on as this map's style loads) both added the same layers, and the second failed.
  Future<void> _radarJob = Future<void>.value();

  /// Queues [_applyRadar] after the updates before it.
  void _queueRadar(RadarState? before, RadarState now) {
    _radarJob = _radarJob
        .then((_) => _applyRadar(before, now))
        .catchError((Object error) => debugPrint('radar update failed: $error'));
  }

  /// Loads new radar frames into this map, or shows another frame.
  Future<void> _applyRadar(RadarState? before, RadarState now) async {
    if (!mounted) return;
    final layers = _layers;
    if (layers == null) return;
    final answer = now.answer?.value;
    if (answer == null) {
      if (before?.answer?.value != null) await layers.clearRadar();
      return;
    }
    if (before?.answer?.value != answer) {
      final base = ref.read(apiBaseUrlProvider);
      final prefix = await _sendLogin(base);
      if (!mounted) return; // the map closed meanwhile
      await layers.setRadarFrames(
        [for (final frame in answer.frames) '$prefix$base/api/weather/${frame.tiles}'],
        minZoom: answer.minZoom,
        maxZoom: answer.maxZoom,
        bounds: [for (final b in answer.bounds) b.toDouble()],
        attribution: '${answer.data.attribution} (${answer.data.license})',
      );
    }
    await layers.showRadarFrame(now.index);
  }

  /// Radar tiles need the login like every API call, but the map loads them itself. On phones it
  /// sends the login header to our API; on the web the tiles go through [loadTilesWith]. Returns
  /// what goes before the tile URLs. Called with every new radar list, every 5 minutes.
  Future<String> _sendLogin(String base) async {
    final account = ref.read(accountProvider.notifier);
    if (kIsWeb) {
      final dio = ref.read(dioProvider);
      loadTilesWith((url) async {
        final login = {'Authorization': 'Bearer ${await account.jwt()}'};
        final tile = await dio.get<List<int>>(
          url,
          options: Options(responseType: ResponseType.bytes, headers: login),
        );
        return Uint8List.fromList(tile.data ?? const []);
      });
      return tilePrefix;
    }
    // A new JWT works 10 minutes, longer than the 5 until the next radar list renews it
    final token = await account.jwt(fresh: true);
    await _map?.setCustomHeaders(
      {'Authorization': 'Bearer $token'},
      ['^${RegExp.escape(base)}/api/'],
    );
    return '';
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(mapLayersProvider, (_, next) => _applyLayers(next));
    ref.listen(radarProvider, _queueRadar);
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
      // Our own compass sits under the layers button: the built-in one is in the same corner
      compassEnabled: false,
      onCameraMove: (position) => widget.bearing?.value = position.bearing,
      onMapCreated: (map) {
        _map = map;
        _layers = RouteLayers(map);
      },
      onStyleLoadedCallback: () async {
        final layers = _layers;
        if (layers == null) return;
        await layers.install();
        // Switches set before this map existed (e.g. the radar turned on in another section)
        await _applyLayers(ref.read(mapLayersProvider));
        _queueRadar(null, ref.read(radarProvider));
        widget.onReady(layers);
      },
      onCameraMoveStarted: (_) => _moving = true,
      onCameraIdle: () {
        _moving = false;
        _zoom = _map?.cameraPosition?.zoom ?? _zoom;
      },
      onMapClick: (point, at) => widget.onTap?.call(point, at),
    );
  }
}

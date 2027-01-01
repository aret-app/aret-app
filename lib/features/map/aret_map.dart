/// The map as every section uses it: our style, kept to Italy, with Aret's layers and, for a selected
/// route, dots travelling along it in walking order.
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart' show RadarAnswer;
import '../../app/providers.dart';
import '../account/account.dart';
import '../recording/breaks.dart';
import '../recording/free_recording.dart';
import '../recording/position.dart';
import '../weather/radar.dart';
import 'base_colors.dart';
import 'map_layers.dart';
import 'route_flow.dart';
import 'route_layers.dart';
import 'web_tiles_stub.dart' if (dart.library.js_interop) 'web_tiles.dart';

/// The map style: the basemap, TINITALY relief and the pre-built routes of all of Italy, all tiles
/// from our API (`{api}` in the file is replaced by its address).
const mapStyle = 'assets/map/style.json';

/// What the map shows before the style's tiles can carry the login.
const _blankStyle = '{"version":8,"sources":{},"layers":[]}';

/// All of Italy (aret-maps `config/italy.env`): the map stays inside it.
final italyBounds = LatLngBounds(
  southwest: const LatLng(35.4, 6.6),
  northeast: const LatLng(47.1, 18.6),
);

/// How often phones renew the login their maps send: a session JWT lasts 10 minutes.
const _renewLogin = Duration(minutes: 4);

/// Time between dot updates: about 15 a second, smooth enough and light on batteries.
const _frame = Duration(milliseconds: 66);

/// The gap between what covers the map's bottom (the bar, a folded sheet) and the controls along
/// it (Registra).
const mapControlsBottom = 14.0;

/// Initial neighbourhood view shared by Map and an empty Plan.
CameraUpdate? initialGpsCamera(WidgetRef ref) {
  final fix = ref.read(userPositionProvider.notifier).recent;
  if (fix == null || !fix.latitude.isFinite || !fix.longitude.isFinite) return null;
  return CameraUpdate.newLatLngZoom(fix, 14);
}

/// A map of Italy; [onReady] gets its layers once the style has loaded. Every map follows
/// the layer switches (relief, pre-built routes, rain radar: [mapLayersProvider], [radarProvider]);
/// the radar only with [radar].
class AretMap extends ConsumerStatefulWidget {
  const AretMap({
    super.key,
    required this.onReady,
    this.onTap,
    this.onGesture,
    this.flow,
    this.bearing,
    this.recordingRoute,
    this.radar = true,
    this.fixed = false,
    this.exploreHistory = false,
  });

  final ValueChanged<RouteLayers> onReady;

  /// A tap (click) on the map: where on the screen (logical pixels) and on the ground.
  final OnMapClickCallback? onTap;

  /// User camera motion only. Programmatic changes must not cancel initial positioning.
  final VoidCallback? onGesture;

  /// The selected route's lines in walking order: dots travel along them. Null for none.
  final List<List<LatLng>>? flow;

  /// Kept up to date with the map's rotation, for our own compass ([CompassButton]).
  final ValueNotifier<double>? bearing;

  /// The selected route: its recording to resume is drawn over it. A running recording is always
  /// drawn.
  final RecordingRoute? recordingRoute;

  /// Whether to draw the rain radar when it is on: not over past hikes (Attività).
  final bool radar;

  /// A map that only shows (a past hike): no gestures, no hiker's position; only the code moves
  /// its camera.
  final bool fixed;

  /// Allow camera gestures on a historical trace without enabling live GPS.
  final bool exploreHistory;

  @override
  ConsumerState<AretMap> createState() => _AretMapState();
}

class _AretMapState extends ConsumerState<AretMap> with SingleTickerProviderStateMixin {
  RouteLayers? _layers;
  MapLibreMapController? _map;

  /// The recorded fixes drawn last.
  List<String>? _starts;
  List<RecordedFix> _recording = const [];
  FlowPath? _path;
  double _zoom = 9;
  bool _moving = false;
  bool _drawing = false;
  final _clock = FlowClock(_frame);

  /// What goes before our tile URLs (the web's loader), once the login is set.
  String _tilePrefix = tilePrefix;
  Timer? _loginTimer;

  // A ticker stops by itself when the section is hidden or the app is in the background
  late final Ticker _ticker = createTicker(_tick);

  @override
  void initState() {
    super.initState();
    _setFlow(widget.flow);
  }

  bool? _dark;
  Color? _accent;
  Timer? _themeTimer;

  Future<void> _colorRoute() async {
    final hex = _accent!.toARGB32().toRadixString(16).substring(2);
    try {
      await _layers?.accent('#$hex', _dark!);
    } on Exception catch (error) {
      debugPrint('Map route colour: $error');
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final dark = Theme.of(context).brightness == Brightness.dark;
    final accent = Theme.of(context).colorScheme.primary;
    if (_accent != accent || _dark != dark) {
      _accent = accent;
      // Coalesce intermediate colours from Flutter's animated theme change.
      _themeTimer?.cancel();
      if (_styleReady) _themeTimer = Timer(const Duration(milliseconds: 80), _colorRoute);
    }
    if (_dark == dark) return;
    _dark = dark;
    if (_styleReady) unawaited(_recolor());
  }

  Future<void> _recolor() async {
    final dark = _dark!;
    for (final entry in baseColors(dark).entries) {
      if (!mounted || dark != _dark) return;
      try {
        await _map!.setLayerProperties(entry.key, entry.value);
      } on Exception catch (error) {
        debugPrint('Map colour ${entry.key}: $error');
      }
    }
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
    _loginTimer?.cancel();
    _themeTimer?.cancel();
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

  Future<void> _showRecording() async {
    await _layers?.showRecording(recordingLines(_recording, starts: _starts), [
      for (final stop in findBreaks(_recording)) stop.position,
    ]);
  }

  /// Shows or hides the relief and the pre-built routes.
  Future<void> _applyLayers(MapLayers switches) async {
    final layers = _layers;
    if (layers == null) return;
    await layers.setVisible(RouteLayers.reliefLayers, switches.relief);
    await layers.setVisible(RouteLayers.routeLayers, switches.routes);
  }

  // MapLibre writes must be serial. While one is running, only keep the latest cursor position.
  RadarAnswer? _installedRadar;
  bool _radarBusy = false;
  bool _radarPending = false;
  bool _styleReady = false;

  Future<void> _syncRadar() async {
    if (!_styleReady || !widget.radar) return;
    _radarPending = true;
    if (_radarBusy) return;
    _radarBusy = true;
    try {
      while (mounted && _radarPending) {
        _radarPending = false;
        try {
          await _applyRadar(_layers!, ref.read(radarProvider));
        } catch (error) {
          debugPrint('radar update failed: $error');
        }
      }
    } finally {
      _radarBusy = false;
    }
  }

  Future<void> _applyRadar(RouteLayers layers, RadarState now) async {
    final answer = now.answer?.value;
    if (answer == null) {
      if (_installedRadar != null) await layers.clearRadar();
      _installedRadar = null;
      return;
    }
    if (!identical(_installedRadar, answer)) {
      final base = ref.read(apiBaseUrlProvider);
      await layers.setRadarFrames(
        {
          for (final frame in answer.frames)
            frame.id: '$_tilePrefix$base/api/weather/${frame.tiles}',
        },
        minZoom: answer.minZoom,
        maxZoom: answer.maxZoom,
        bounds: [for (final b in answer.bounds) b.toDouble()],
        attribution: '${answer.data.attribution} (${answer.data.license})',
      );
      _installedRadar = answer;
    }
    if (!_radarPending && now.frames.isNotEmpty) {
      await layers.showRadarFrame(now.frames[now.index].id);
    }
    unawaited(_prefetchRadar(layers));
  }

  bool _prefetching = false;

  /// Loads every listed frame's tiles for the area shown, a few frames at a time, so the slider
  /// and playback show frames already there. Loaded frames keep following the map as it moves.
  Future<void> _prefetchRadar(RouteLayers layers) async {
    if (_prefetching) return;
    _prefetching = true;
    try {
      await prefetchFrames(() {
        if (!mounted) return const [];
        final now = ref.read(radarProvider);
        return [
          for (final id in prefetchOrder(now.frames, now.index))
            if (!layers.radarLoaded.contains(id)) id,
        ];
      }, layers.loadRadarFrame);
    } catch (error) {
      debugPrint('radar prefetch failed: $error');
    } finally {
      _prefetching = false;
    }
  }

  /// Loads our style once the map sends the login with its tiles. Without signal the login can't be
  /// renewed: the map still shows the tiles it keeps on the device.
  Future<void> _loadStyle(MapLibreMapController map) async {
    final base = ref.read(apiBaseUrlProvider);
    try {
      _tilePrefix = await _sendLogin(base);
    } catch (error) {
      debugPrint('map login: $error');
    }
    if (!kIsWeb) {
      _loginTimer?.cancel();
      _loginTimer = Timer.periodic(_renewLogin, (_) {
        _sendLogin(base).catchError((Object error) {
          debugPrint('map login: $error');
          return '';
        });
      });
    }
    final style = (await rootBundle.loadString(mapStyle)).replaceAll('{api}', '$_tilePrefix$base');
    if (!mounted) return;
    await map.setStyle(style);
  }

  /// Tiles need the login like every API call, but the map loads them itself. On phones it sends
  /// the login header to our API (for every map in the app); on the web the tiles go through
  /// [loadTilesWith]. Returns what goes before the tile URLs.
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
    // A new JWT works 10 minutes, longer than the time until the next renewal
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
    ref.listen(radarProvider, (_, _) => _syncRadar());
    final gestures = !widget.fixed || widget.exploreHistory;
    final shown = widget.fixed ? null : ref.watch(shownRecordingProvider(widget.recordingRoute));
    final recording = shown == null
        ? const <RecordedFix>[]
        : ref.watch(recordedFixesProvider(shown));
    if (!identical(recording, _recording)) {
      _starts = shown == null
          ? null
          : ref.read(sharedPreferencesProvider).getStringList(segmentKey(shown));
      _recording = recording;
      _showRecording();
    }
    // Reduced motion (an accessibility setting): no travelling dots
    final still = MediaQuery.disableAnimationsOf(context);
    if (still && _ticker.isActive) {
      _ticker.stop();
      _layers?.showFlow(const []);
    } else if (!still && _path != null) {
      _start();
    }
    final padding = MediaQuery.paddingOf(context);
    _layers?.bottomInset = padding.bottom + 60;
    return MapLibreMap(
      styleString: _blankStyle,
      // Supplied by MapSources on all platforms, including the active overlays.
      attributionEnabled: false,
      initialCameraPosition: const CameraPosition(target: LatLng(43.915, 10.335), zoom: 9),
      cameraTargetBounds: CameraTargetBounds(italyBounds),
      minMaxZoomPreference: const MinMaxZoomPreference(6, 17),
      trackCameraPosition: true,
      // Our own compass (CompassButton): the built-in one would sit under the search bar
      compassEnabled: false,
      // Phones show where the hiker is; the route panel needs it to start a recording at the start
      myLocationEnabled: !kIsWeb && !widget.fixed,
      rotateGesturesEnabled: gestures,
      scrollGesturesEnabled: gestures,
      zoomGesturesEnabled: gestures,
      tiltGesturesEnabled: gestures,
      // Null keeps the web's defaults on the other maps (it needs all five to change any)
      doubleClickZoomEnabled: gestures ? null : false,
      dragEnabled: gestures,
      onUserLocationUpdated: widget.fixed
          ? null
          : (location) => ref
                .read(userPositionProvider.notifier)
                .update(location.position, observed: location.timestamp),
      onCameraMove: (position) => widget.bearing?.value = position.bearing,
      onMapCreated: (map) {
        _map = map;
        _layers = RouteLayers(
          map,
          frame: () {
            if (!mounted) return null;
            final size = context.size;
            if (size == null) return null;
            return (size: size, padding: MediaQuery.paddingOf(context));
          },
        )..bottomInset = padding.bottom + 60;
        _loadStyle(map);
      },
      onStyleLoadedCallback: () async {
        final layers = _layers;
        if (layers == null) return;
        // The blank style first, then ours
        if (!(await _map?.getSourceIds() ?? const []).contains('aret')) return;
        await layers.install();
        // Switches set before this map existed (e.g. the radar turned on in another section)
        await _applyLayers(ref.read(mapLayersProvider));
        await _showRecording();
        _styleReady = true;
        unawaited(_recolor());
        unawaited(_colorRoute());
        unawaited(_syncRadar());
        widget.onReady(layers);
      },
      onCameraMoveStarted: (reason) {
        _moving = true;
        if (reason == CameraMoveReason.gesture) widget.onGesture?.call();
      },
      onCameraIdle: () {
        _moving = false;
        _zoom = _map?.cameraPosition?.zoom ?? _zoom;
      },
      onMapClick: (point, at) => widget.onTap?.call(point, at),
    );
  }
}

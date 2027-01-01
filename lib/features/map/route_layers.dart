/// Aret's own layers over the base map: tour lines, the selected route, numbered places, planner
/// points and a marker. Sources and layers are added once, when the style has loaded; afterwards
/// only their GeoJSON changes.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart' show Offset, Rect, ValueChanged, Size, EdgeInsets;

import 'base_colors.dart';
import 'peak_tap.dart';
import 'prebuilt_route.dart';

/// Logical pixels left between the search field, layer buttons and credit.
Rect markerViewport(Size size, EdgeInsets padding) {
  final free = math.max(0.0, size.height - padding.bottom - padding.top);
  // Short map viewports lay out the layer controls under the header.
  final top = padding.top + math.min(free < 288 ? 126.0 : 88.0, free * .52);
  final bottom = size.height - padding.bottom - math.min(60.0, free * .32);
  return Rect.fromLTRB(24 + padding.left, top, size.width - padding.right - 80, bottom);
}

/// Smallest pan that puts the cursor in the unobstructed part of the map.
Offset markerPan(Rect rect, Offset point) => Offset(
  point.dx - point.dx.clamp(rect.left, rect.right),
  point.dy - point.dy.clamp(rect.top, rect.bottom),
);

/// One colour per tour in a list (as in the backend's test console); a selected route has one colour.
const tourColors = [
  '#e6194b', '#3cb44b', '#4363d8', '#f58231', '#911eb4', //
  '#00a3a3', '#f032e6', '#9a6324', '#808000', '#000075',
];

/// The selected tour or planned route.
const routeColor = '#2a6fdb';

/// The path walked in a recording, outlined over the route.
const recordingColor = '#d9480f';

/// Where rain becomes likely, and where a storm is a risk, along the route.
const rainColor = '#1971c2';
const stormColor = '#7b1fa2';

const _font = ['Noto Sans Regular'];
const _empty = <String, dynamic>{'type': 'FeatureCollection', 'features': <Object>[]};

/// Draws on one map; call [install] from the map's `onStyleLoadedCallback`.
class RouteLayers {
  RouteLayers(this.map, {this.frame});

  /// The map's size and the padding of what covers its edges (safe area, the panel), read when
  /// the camera moves; null before layout.
  final ({Size size, EdgeInsets padding})? Function()? frame;

  Rect? _viewport() => switch (frame?.call()) {
    (:final size, :final padding) => markerViewport(size, padding),
    null => null,
  };

  /// A single pan, keeping zoom and bearing, centred above the current sheet.
  Future<void> centerPosition(LatLng here) async {
    _revision++;
    _pendingSpot = null;
    _selection = null;
    final rect = _viewport();
    if (rect == null || rect.isEmpty) {
      await map.animateCamera(CameraUpdate.newLatLng(here));
      return;
    }
    final point = await map.toScreenLocation(here);
    await map.animateCamera(
      CameraUpdate.scrollBy(
        point.x.toDouble() - rect.center.dx,
        point.y.toDouble() - rect.center.dy,
      ),
    );
  }

  double _bottomInset = 0;
  LatLng? _selection;

  // If the sheet grows after scrubbing, keep the same point in view.
  set bottomInset(double value) {
    final growing = value > _bottomInset;
    _bottomInset = value;
    if (_selection case final target? when growing) unawaited(_follow(target));
  }

  int _revision = 0;
  LatLng? _pendingSpot;
  bool _following = false;

  final MapLibreMapController map;
  bool _installed = false;

  /// Called with a route's index (in the list given to [showLines]) when its line is tapped.
  ValueChanged<int>? onRouteTapped;

  static const _lines = 'aret-lines';
  static const _places = 'aret-places';
  static const _points = 'aret-points';
  static const _mark = 'aret-mark';
  static const _target = 'aret-target';
  static const _flow = 'aret-flow';
  static const _recording = 'aret-recording';
  static const _breaks = 'aret-breaks';
  static const _weather = 'aret-weather';

  /// A wide, invisible line over the routes: a finger hits it more easily than the 4 px line.
  static const _tapArea = 'aret-lines-tap';

  /// Line features get the id `route × idsPerRoute + line`: MapLibre GL JS keeps only numeric ids.
  static const idsPerRoute = 1000;

  /// Adds the sources and layers (once).
  Future<void> install() async {
    if (_installed) return;
    _installed = true;
    for (final source in [
      _lines,
      _recording,
      _breaks,
      _flow,
      _places,
      _points,
      _weather,
      _target,
      _mark,
    ]) {
      await map.addGeoJsonSource(source, _empty);
    }
    await map.addLineLayer(
      _lines,
      '$_lines-casing',
      const LineLayerProperties(
        lineColor: '#ffffff',
        lineWidth: 7,
        lineJoin: 'round',
        lineCap: 'round',
      ),
      enableInteraction: false,
    );
    await map.addLineLayer(
      _lines,
      _lines,
      const LineLayerProperties(
        lineColor: ['get', 'color'],
        lineWidth: 4,
        lineJoin: 'round',
        lineCap: 'round',
      ),
    );
    await map.addLineLayer(
      _lines,
      _tapArea,
      const LineLayerProperties(lineColor: '#000000', lineOpacity: 0, lineWidth: 22),
    );
    map.onFeatureTapped.add((point, coordinates, id, layerId, annotation) {
      if (layerId != _tapArea) return;
      final feature = int.tryParse(id) ?? double.tryParse(id)?.toInt();
      if (feature != null) onRouteTapped?.call(feature ~/ idsPerRoute);
    });
    // A light casing separates the recorded line from both relief and the planned route.
    for (final (id, color, width) in [
      ('$_recording-edge', '#fffaf4', 6.0),
      (_recording, recordingColor, 3.0),
    ]) {
      await map.addLineLayer(
        _recording,
        id,
        LineLayerProperties(
          lineColor: color,
          lineWidth: width,
          lineCap: 'round',
          lineJoin: 'round',
        ),
        enableInteraction: false,
      );
    }
    await map.addCircleLayer(
      _breaks,
      _breaks,
      const CircleLayerProperties(
        circleRadius: 5,
        circleColor: '#ffffff',
        circleStrokeColor: recordingColor,
        circleStrokeWidth: 2.5,
      ),
      enableInteraction: false,
    );
    // The direction dots: on the route line, under the numbered places
    await map.addCircleLayer(
      _flow,
      _flow,
      const CircleLayerProperties(
        circleRadius: 2.6,
        circleColor: '#ffffff',
        circleStrokeColor: routeColor,
        circleStrokeWidth: 0.8,
      ),
      enableInteraction: false,
    );
    for (final source in [_places, _points]) {
      await map.addCircleLayer(
        source,
        source,
        CircleLayerProperties(
          circleRadius: source == _points ? 11 : 9,
          circleColor: source == _points ? '#222222' : routeColor,
          circleStrokeColor: '#ffffff',
          circleStrokeWidth: 2,
        ),
      );
      await map.addSymbolLayer(
        source,
        '$source-labels',
        const SymbolLayerProperties(
          textField: ['get', 'label'],
          textFont: _font,
          textSize: 11,
          textColor: '#ffffff',
          textAllowOverlap: true,
          textIgnorePlacement: true,
        ),
        enableInteraction: false,
      );
    }
    // The style has no sprite and its font no weather symbols: a coloured dot and a word
    await map.addCircleLayer(
      _weather,
      _weather,
      const CircleLayerProperties(
        circleRadius: 7,
        circleColor: ['get', 'color'],
        circleStrokeColor: '#ffffff',
        circleStrokeWidth: 2,
      ),
      enableInteraction: false,
    );
    await map.addSymbolLayer(
      _weather,
      '$_weather-labels',
      const SymbolLayerProperties(
        textField: ['get', 'label'],
        textFont: _font,
        textSize: 12,
        textColor: ['get', 'color'],
        textHaloColor: '#ffffff',
        textHaloWidth: 1.5,
        textAnchor: 'top',
        textRadialOffset: 0.9,
        textAllowOverlap: true,
      ),
      enableInteraction: false,
    );
    // A place the open tour doesn't reach, named, and where the tour comes closest to it
    await map.addCircleLayer(
      _target,
      _target,
      const CircleLayerProperties(
        circleRadius: ['get', 'radius'],
        circleColor: ['get', 'color'],
        circleStrokeColor: '#ffffff',
        circleStrokeWidth: 2,
      ),
      enableInteraction: false,
    );
    await map.addSymbolLayer(
      _target,
      '$_target-labels',
      const SymbolLayerProperties(
        textField: ['get', 'label'],
        textFont: _font,
        textSize: 12,
        textColor: '#222222',
        textHaloColor: '#ffffff',
        textHaloWidth: 1.5,
        textAnchor: 'top',
        textRadialOffset: 0.9,
        textAllowOverlap: true,
      ),
      enableInteraction: false,
    );
    await map.addCircleLayer(
      _mark,
      _mark,
      const CircleLayerProperties(
        circleRadius: 7,
        circleColor: '#000000',
        circleStrokeColor: '#ffffff',
        circleStrokeWidth: 3,
      ),
      enableInteraction: false,
    );
  }

  /// Repaint the active route only. Keep the comparison lines in their list colours.
  Future<void> accent(String color, bool dark) async {
    await map.setLayerProperties(_mark, ColorPatch({'circle-color': color}));
    await map.setLayerProperties(
      _lines,
      ColorPatch({
        'line-color': [
          'match',
          ['get', 'color'],
          routeColor,
          color,
          ['get', 'color'],
        ],
      }),
    );
    await map.setLayerProperties(
      '$_lines-casing',
      ColorPatch({
        'line-color': [
          'match',
          ['get', 'color'],
          routeColor,
          dark ? '#1b1009' : '#ffffff',
          '#ffffff',
        ],
      }),
    );
  }

  /// Shows [routes] (each a set of lines, e.g. a tour's way up and down), each in its colour.
  Future<void> showLines(List<({List<List<LatLng>> lines, String color})> routes) async {
    if (!_installed) return;
    await map.setGeoJsonSource(_lines, {
      'type': 'FeatureCollection',
      'features': [
        for (final (r, route) in routes.indexed)
          for (final (l, line) in route.lines.indexed)
            {
              'type': 'Feature',
              'id': r * idsPerRoute + l,
              'properties': {'color': route.color},
              'geometry': {
                'type': 'LineString',
                'coordinates': [
                  for (final p in line) [p.longitude, p.latitude],
                ],
              },
            },
      ],
    });
  }

  /// Numbered places along the selected route.
  Future<void> showPlaces(List<LatLng> places) => _numbered(_places, places);

  /// The planner's points: S for the start, then 1, 2… and the destination last.
  Future<void> showPlanPoints(List<LatLng> points) => _numbered(_points, points, start: true);

  Future<void> _numbered(String source, List<LatLng> points, {bool start = false}) async {
    if (!_installed) return;
    await map.setGeoJsonSource(source, {
      'type': 'FeatureCollection',
      'features': [
        for (final (i, p) in points.indexed)
          {
            'type': 'Feature',
            'properties': {'label': start && i == 0 ? 'S' : '${start ? i : i + 1}'},
            'geometry': {
              'type': 'Point',
              'coordinates': [p.longitude, p.latitude],
            },
          },
      ],
    });
  }

  /// The direction dots (empty to hide them).
  Future<void> showFlow(List<LatLng> dots) async {
    if (!_installed) return;
    await map.setGeoJsonSource(_flow, {
      'type': 'FeatureCollection',
      'features': [
        for (final p in dots)
          {
            'type': 'Feature',
            'properties': <String, Object>{},
            'geometry': {
              'type': 'Point',
              'coordinates': [p.longitude, p.latitude],
            },
          },
      ],
    });
  }

  /// A recording's separate [paths], with a marker at each of its [breaks] (empty to hide).
  Future<void> showRecording(List<List<LatLng>> paths, List<LatLng> breaks) async {
    if (!_installed) return;
    await map.setGeoJsonSource(_recording, {
      'type': 'FeatureCollection',
      'features': [
        for (final path in paths)
          if (path.length >= 2)
            {
              'type': 'Feature',
              'properties': <String, Object>{},
              'geometry': {
                'type': 'LineString',
                'coordinates': [
                  for (final p in path) [p.longitude, p.latitude],
                ],
              },
            },
      ],
    });
    await map.setGeoJsonSource(_breaks, {
      'type': 'FeatureCollection',
      'features': [
        for (final p in breaks)
          {
            'type': 'Feature',
            'properties': <String, Object>{},
            'geometry': {
              'type': 'Point',
              'coordinates': [p.longitude, p.latitude],
            },
          },
      ],
    });
  }

  /// Where rain becomes likely or a storm is a risk along the route, each with a short [label]
  /// (empty to hide them).
  Future<void> showWeather(List<({LatLng at, bool storm, String label})> marks) async {
    if (!_installed) return;
    await map.setGeoJsonSource(_weather, {
      'type': 'FeatureCollection',
      'features': [
        for (final mark in marks)
          {
            'type': 'Feature',
            'properties': {'color': mark.storm ? stormColor : rainColor, 'label': mark.label},
            'geometry': {
              'type': 'Point',
              'coordinates': [mark.at.longitude, mark.at.latitude],
            },
          },
      ],
    });
  }

  Map<String, dynamic> _point(LatLng at, Map<String, Object> properties) => {
    'type': 'Feature',
    'properties': properties,
    'geometry': {
      'type': 'Point',
      'coordinates': [at.longitude, at.latitude],
    },
  };

  /// Distinct circles still render without cached map fonts. A loop has concentric pins.
  Future<void> showEndpoints(LatLng first, LatLng last, {required bool italian}) async {
    if (!_installed) return;
    final start = italian ? 'P' : 'S';
    final finish = italian ? 'A' : 'F';
    await map.setGeoJsonSource(_target, {
      'type': 'FeatureCollection',
      'features': [
        _point(first, {'radius': 10, 'color': routeColor, 'label': first == last ? '' : start}),
        _point(last, {
          'radius': 6,
          'color': '#222222',
          'label': first == last ? '$start/$finish' : finish,
        }),
      ],
    });
  }

  /// A place the open tour doesn't reach, with its [name], and the tour's closest point to it
  /// ([approach]); null to hide them.
  Future<void> showTarget(({LatLng place, String name, LatLng approach})? target) async {
    if (!_installed) return;
    await map.setGeoJsonSource(_target, {
      'type': 'FeatureCollection',
      'features': [
        if (target != null) ...[
          _point(target.approach, {'radius': 6, 'color': routeColor, 'label': ''}),
          _point(target.place, {'radius': 8, 'color': '#222222', 'label': target.name}),
        ],
      ],
    });
  }

  /// Marks one spot (e.g. under the chart's cursor), or clears it.
  Future<void> mark(LatLng? spot, {bool follow = false}) async {
    if (!_installed) return;
    _selection = follow ? spot : null;
    if (!follow || spot == null) {
      _revision++;
      _pendingSpot = null;
    }
    final revision = _revision;
    await map.setGeoJsonSource(_mark, {
      'type': 'FeatureCollection',
      'features': [
        if (spot != null)
          {
            'type': 'Feature',
            'properties': <String, Object>{},
            'geometry': {
              'type': 'Point',
              'coordinates': [spot.longitude, spot.latitude],
            },
          },
      ],
    });
    if (spot == null || !follow || frame == null || revision != _revision) return;
    await _follow(spot);
  }

  Future<void> _follow(LatLng spot) async {
    _pendingSpot = spot;
    if (_following) return;
    _following = true;
    try {
      // Coalesce drag updates while a projection is in flight. Discarding
      // every projection overtaken by a pointer event would starve the pan.
      while (_pendingSpot != null) {
        await SchedulerBinding.instance.endOfFrame;
        final target = _pendingSpot;
        _pendingSpot = null;
        if (target == null || _viewport() == null) break;
        final generation = _revision;
        final point = await map.toScreenLocation(target);
        final rect = _viewport();
        if (rect == null || rect.isEmpty || generation != _revision) continue;
        final pan = markerPan(rect, Offset(point.x.toDouble(), point.y.toDouble()));
        if (pan.distance > .5) await map.moveCamera(CameraUpdate.scrollBy(pan.dx, pan.dy));
      }
    } finally {
      _following = false;
    }
  }

  /// The base style's layers, by what they show (assets/map/style.json).
  static const reliefLayers = ['hillshade'];

  /// The pre-built routes' layers.
  static const routeLayers = ['routes', 'routes-incomplete', 'route-refs', 'route-selected'];

  /// Half the side of the square searched around a tap: a finger is wider than a 2 px route.
  static const _tapRadius = 12.0;

  /// The pre-built route drawn at [point] (logical pixels), or null. Hidden routes are not found.
  Future<PrebuiltRoute?> prebuiltRouteAt(math.Point<double> point) async {
    final features = await map.queryRenderedFeaturesInRect(
      Rect.fromCenter(
        center: Offset(point.x, point.y),
        width: 2 * _tapRadius,
        height: 2 * _tapRadius,
      ),
      const ['routes', 'routes-incomplete'],
      null,
    );
    return firstPrebuiltRoute(features);
  }

  /// The basemap peak whose label is at [point] (logical pixels), or null.
  Future<TappedPeak?> peakAt(math.Point<double> point) async {
    final features = await map.queryRenderedFeaturesInRect(
      Rect.fromCenter(
        center: Offset(point.x, point.y),
        width: 2 * _tapRadius,
        height: 2 * _tapRadius,
      ),
      const ['peaks'],
      null,
    );
    return peakFromFeatures(features);
  }

  /// Highlights the pre-built route [osmId] (null: none).
  Future<void> highlightPrebuiltRoute(int? osmId) => map.setLayerFilter('route-selected', [
    '==',
    ['get', 'osm_id'],
    osmId ?? -1,
  ]);

  /// Shows or hides base style layers.
  Future<void> setVisible(List<String> layerIds, bool visible) async {
    for (final id in layerIds) {
      await map.setLayerVisibility(id, visible);
    }
  }

  /// The radar frames on the map, by frame id, and those whose tiles are loading or loaded.
  final _radar = <String>{};
  final _radarLoaded = <String>{};
  String? _radarShown;

  /// The radar frames on the map whose tiles are loading or loaded.
  Set<String> get radarLoaded => _radarLoaded;

  /// Puts the radar frames [tileUrls] lists (frame id to a URL with `{z}/{x}/{y}`) on the map,
  /// all hidden, under the routes and labels, over the relief. Frames already there are kept with
  /// their tiles; frames no longer listed are removed.
  Future<void> setRadarFrames(
    Map<String, String> tileUrls, {
    required int minZoom,
    required int maxZoom,
    required List<double> bounds,
    required String attribution,
  }) async {
    for (final id in _radar.where((id) => !tileUrls.containsKey(id)).toList()) {
      await _removeRadarFrame(id);
    }
    for (final MapEntry(key: id, value: url) in tileUrls.entries) {
      if (!_radar.add(id)) continue;
      final source = 'aret-radar-$id';
      await map.addSource(
        source,
        RasterSourceProperties(
          tiles: [url],
          tileSize: 256,
          minzoom: minZoom.toDouble(),
          maxzoom: maxZoom.toDouble(),
          bounds: bounds,
          attribution: attribution,
        ),
      );
      // A layer that MapLibre doesn't draw (opacity 0) but whose tiles it loads once visible:
      // switching frames then shows tiles already there
      await map.addRasterLayer(
        source,
        '$source-load',
        const RasterLayerProperties(rasterOpacity: 0, visibility: 'none'),
        belowLayerId: 'routes',
      );
      await map.addRasterLayer(
        source,
        source,
        const RasterLayerProperties(rasterOpacity: 0.75, rasterFadeDuration: 0, visibility: 'none'),
        belowLayerId: 'routes',
      );
    }
  }

  /// Starts loading radar frame [id]'s tiles for the area shown, and keeps them up to date as the
  /// map moves, without drawing them.
  Future<void> loadRadarFrame(String id) async {
    if (!_radar.contains(id) || !_radarLoaded.add(id)) return;
    await map.setLayerVisibility('aret-radar-$id-load', true);
  }

  /// Shows radar frame [id] and hides the one shown before.
  Future<void> showRadarFrame(String id) async {
    if (id == _radarShown || !_radar.contains(id)) return;
    final previous = _radarShown;
    await map.setLayerVisibility('aret-radar-$id', true);
    if (previous != null && _radar.contains(previous)) {
      await map.setLayerVisibility('aret-radar-$previous', false);
    }
    _radarShown = id;
  }

  Future<void> _removeRadarFrame(String id) async {
    _radar.remove(id);
    _radarLoaded.remove(id);
    if (_radarShown == id) _radarShown = null;
    await map.removeLayer('aret-radar-$id');
    await map.removeLayer('aret-radar-$id-load');
    await map.removeSource('aret-radar-$id');
  }

  /// Removes the radar frames. Their tiles stay in MapLibre's cache until they expire.
  Future<void> clearRadar() async {
    for (final id in _radar.toList()) {
      await _removeRadarFrame(id);
    }
  }

  /// Clears everything Aret drew.
  Future<void> clear() async {
    _revision++;
    _selection = null;
    _pendingSpot = null;
    for (final source in [_lines, _flow, _places, _points, _weather, _target, _mark]) {
      if (_installed) await map.setGeoJsonSource(source, _empty);
    }
  }

  /// Fits the camera to [points] (at least [minimumBox]), north up and flat, clear of the controls
  /// and of what covers the map's bottom (a panel: [frame]'s bottom padding, or [bottomInset];
  /// [bottom] at least). Where that would leave the route less than [fitRoom] px, as over the
  /// elevation profile, the route takes the credits' row and then the controls' margin. A [margin]
  /// replaces all of that padding (a map without controls to keep clear). The fit wins over a pan
  /// following the chart's cursor, until the cursor moves again.
  Future<void> fit(Iterable<LatLng> points, {double bottom = 40, EdgeInsets? margin}) async {
    final all = points.toList();
    if (all.isEmpty) return;
    _revision++;
    _selection = null;
    _pendingSpot = null;
    var (south, west, north, east) = (90.0, 180.0, -90.0, -180.0);
    for (final p in minimumBox(all)) {
      south = math.min(south, p.latitude);
      north = math.max(north, p.latitude);
      west = math.min(west, p.longitude);
      east = math.max(east, p.longitude);
    }
    var (top, right, under) = (80.0, 40.0, math.max(bottom, _bottomInset));
    if (margin == null) {
      if (frame?.call() case (:final size, :final padding)) {
        right = 80;
        top = markerViewport(size, padding).top;
        under = math.max(bottom, padding.bottom + 60);
        under = (size.height - top - fitRoom).clamp(math.min(padding.bottom + 8, under), under);
        top = (size.height - under - fitRoom).clamp(math.min(padding.top + 10, top), top);
        // Less than this shows only where the panel leaves under 66 px of map
        if (size.height - top - under < 48) return;
      }
    }
    // newLatLngBounds keeps the bearing and tilt, and a tilted map frames the bounds off centre
    if (map.cameraPosition case final camera? when camera.bearing != 0 || camera.tilt != 0) {
      await map.moveCamera(
        CameraUpdate.newCameraPosition(CameraPosition(target: camera.target, zoom: camera.zoom)),
      );
    }
    await map.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(southwest: LatLng(south, west), northeast: LatLng(north, east)),
        left: margin?.left ?? 40,
        top: margin?.top ?? top,
        right: margin?.right ?? right,
        bottom: margin?.bottom ?? under,
      ),
    );
  }

  /// The least height a fit leaves the route, in logical pixels, where the window has it.
  static const fitRoom = 120.0;
}

/// [line] with the corners of a box about 400 m across around its middle: a single point or a
/// short trace shows some of the ground around it, not the map's closest zoom.
List<LatLng> minimumBox(List<LatLng> line) {
  final lats = [for (final p in line) p.latitude];
  final lons = [for (final p in line) p.longitude];
  final lat = (lats.reduce(math.min) + lats.reduce(math.max)) / 2;
  final lon = (lons.reduce(math.min) + lons.reduce(math.max)) / 2;
  const half = .0018;
  // Degrees of longitude shrink with latitude
  final across = half / math.cos(lat * math.pi / 180);
  return [...line, LatLng(lat - half, lon - across), LatLng(lat + half, lon + across)];
}

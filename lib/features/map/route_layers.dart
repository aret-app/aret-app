/// Aret's own layers over the base map: tour lines, the selected route, numbered places, planner
/// points and a marker. Sources and layers are added once, when the style has loaded; afterwards
/// only their GeoJSON changes.
library;

import 'dart:math' as math;

import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart' show Offset, Rect, ValueChanged;

import 'base_colors.dart';
import 'peak_tap.dart';
import 'prebuilt_route.dart';

/// One colour per tour in a list (as in the backend's test console); a selected route has one colour.
const tourColors = [
  '#e6194b', '#3cb44b', '#4363d8', '#f58231', '#911eb4', //
  '#00a3a3', '#f032e6', '#9a6324', '#808000', '#000075',
];

/// The selected tour or planned route.
const routeColor = '#2a6fdb';

/// The path walked in a recording, dotted over the route.
const recordingColor = '#d9480f';

/// Where rain becomes likely, and where a storm is a risk, along the route.
const rainColor = '#1971c2';
const stormColor = '#7b1fa2';

const _font = ['Noto Sans Regular'];
const _empty = <String, dynamic>{'type': 'FeatureCollection', 'features': <Object>[]};

/// Draws on one map; call [install] from the map's `onStyleLoadedCallback`.
class RouteLayers {
  RouteLayers(this.map);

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
    // The walked path, dotted over the route, and where the hiker stopped
    await map.addLineLayer(
      _recording,
      _recording,
      const LineLayerProperties(
        lineColor: recordingColor,
        lineWidth: 4,
        lineDasharray: [1, 1.5],
        lineJoin: 'round',
      ),
      enableInteraction: false,
    );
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

  /// A recording's [path] as a dotted line, with a marker at each of its [breaks] (empty to hide).
  Future<void> showRecording(List<LatLng> path, List<LatLng> breaks) async {
    if (!_installed) return;
    await map.setGeoJsonSource(_recording, {
      'type': 'FeatureCollection',
      'features': [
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

  /// A place the open tour doesn't reach, with its [name], and the tour's closest point to it
  /// ([approach]); null to hide them.
  Future<void> showTarget(({LatLng place, String name, LatLng approach})? target) async {
    if (!_installed) return;
    Map<String, dynamic> point(LatLng at, Map<String, Object> properties) => {
      'type': 'Feature',
      'properties': properties,
      'geometry': {
        'type': 'Point',
        'coordinates': [at.longitude, at.latitude],
      },
    };
    await map.setGeoJsonSource(_target, {
      'type': 'FeatureCollection',
      'features': [
        if (target != null) ...[
          point(target.approach, {'radius': 6, 'color': routeColor, 'label': ''}),
          point(target.place, {'radius': 8, 'color': '#222222', 'label': target.name}),
        ],
      ],
    });
  }

  /// Marks one spot (e.g. under the chart's cursor), or clears it.
  Future<void> mark(LatLng? spot) async {
    if (!_installed) return;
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

  int _radarFrames = 0;
  int? _radarShown;

  /// Loads radar frames as raster layers, all invisible: [tileUrls] oldest first, each with
  /// `{z}/{x}/{y}`. Under the routes and labels, over the relief.
  Future<void> setRadarFrames(
    List<String> tileUrls, {
    required int minZoom,
    required int maxZoom,
    required List<double> bounds,
    required String attribution,
  }) async {
    await clearRadar();
    for (final (i, url) in tileUrls.indexed) {
      final id = 'aret-radar-$i';
      await map.addSource(
        id,
        RasterSourceProperties(
          tiles: [url],
          tileSize: 256,
          minzoom: minZoom.toDouble(),
          maxzoom: maxZoom.toDouble(),
          bounds: bounds,
          attribution: i == 0 ? attribution : null,
        ),
      );
      await map.addRasterLayer(
        id,
        id,
        const RasterLayerProperties(rasterOpacity: 0.75, rasterFadeDuration: 0, visibility: 'none'),
        belowLayerId: 'routes',
      );
    }
    _radarFrames = tileUrls.length;
  }

  /// Shows radar frame [index] and hides the one shown before.
  Future<void> showRadarFrame(int index) async {
    if (index == _radarShown || index >= _radarFrames) return;
    final previous = _radarShown;
    await map.setLayerVisibility('aret-radar-$index', true);
    if (previous != null) {
      await map.setLayerVisibility('aret-radar-$previous', false);
    }
    _radarShown = index;
  }

  /// Removes the radar frames.
  Future<void> clearRadar() async {
    for (var i = 0; i < _radarFrames; i++) {
      await map.removeLayer('aret-radar-$i');
      await map.removeSource('aret-radar-$i');
    }
    _radarFrames = 0;
    _radarShown = null;
  }

  /// Clears everything Aret drew.
  Future<void> clear() async {
    for (final source in [_lines, _flow, _places, _points, _weather, _target, _mark]) {
      if (_installed) await map.setGeoJsonSource(source, _empty);
    }
  }

  /// Fits the camera to [points], keeping [bottom] logical pixels clear (a sheet over the map).
  Future<void> fit(Iterable<LatLng> points, {double bottom = 40}) async {
    final all = points.toList();
    if (all.isEmpty) return;
    var (south, west, north, east) = (90.0, 180.0, -90.0, -180.0);
    for (final p in all) {
      south = math.min(south, p.latitude);
      north = math.max(north, p.latitude);
      west = math.min(west, p.longitude);
      east = math.max(east, p.longitude);
    }
    await map.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(southwest: LatLng(south, west), northeast: LatLng(north, east)),
        left: 40,
        top: 80,
        right: 40,
        bottom: bottom,
      ),
    );
  }
}

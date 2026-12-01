/// Which of the map's layers are shown: relief, pre-built routes, rain radar.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../weather/radar.dart';

/// The layers switched on.
class MapLayers {
  const MapLayers({this.relief = true, this.routes = true, this.radar = false});

  final bool relief;
  final bool routes;
  final bool radar;
}

/// The map's layer switches.
final mapLayersProvider = NotifierProvider<MapLayersSwitches, MapLayers>(MapLayersSwitches.new);

/// Switches layers on and off; the radar loads its frames when switched on.
class MapLayersSwitches extends Notifier<MapLayers> {
  @override
  MapLayers build() => const MapLayers();

  /// The TINITALY relief.
  void setRelief(bool on) =>
      state = MapLayers(relief: on, routes: state.routes, radar: state.radar);

  /// The pre-built routes (CAI trails).
  void setRoutes(bool on) =>
      state = MapLayers(relief: state.relief, routes: on, radar: state.radar);

  /// The rain radar.
  Future<void> setRadar(bool on) async {
    state = MapLayers(relief: state.relief, routes: state.routes, radar: on);
    final radar = ref.read(radarProvider.notifier);
    on ? await radar.load() : radar.hide();
  }
}

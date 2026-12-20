/// Ossidiana Minimal's colours for the basemap, patched over `assets/map/style.json` per theme.
library;

import 'package:maplibre_gl/maplibre_gl.dart';

// MapLibre serializes typed properties with skipNulls:false. Send ONLY colour
// keys, so a change of theme cannot reset a width, opacity, filter or label.
class _Paint implements LayerProperties {
  const _Paint(this.values);
  final Map<String, dynamic> values;
  @override
  Map<String, dynamic> toJson({bool skipNulls = true}) => values;
}

/// The basemap's colours by layer id, dark or light: only `*-color` paint properties.
// shortcut: the app recolours the style at run time; the style should move to aret-maps
// (aret-maps#19), and the light colours could live in style.json itself.
Map<String, LayerProperties> baseColors(bool dark) {
  final water = dark ? '#273b48' : '#b8cbd6';
  return {
    'background': _Paint({'background-color': dark ? '#333436' : '#eeeae5'}),
    'landcover': _Paint({
      'fill-color': [
        'match',
        ['get', 'class'],
        'wood',
        dark ? '#344339' : '#cdd9bb',
        'grass',
        dark ? '#40493c' : '#dfe5ce',
        'farmland',
        dark ? '#454339' : '#eae7db',
        'rock',
        dark ? '#474542' : '#dcd8d2',
        'ice',
        dark ? '#636d73' : '#f6f9fa',
        'sand',
        dark ? '#50493e' : '#eee6d4',
        'wetland',
        dark ? '#394946' : '#d8e3de',
        dark ? '#41423e' : '#e6e5dc',
      ],
    }),
    'park': const _Paint({'fill-color': '#698469', 'fill-outline-color': '#698469'}),
    'residential': _Paint({'fill-color': dark ? '#454140' : '#e3ded8'}),
    'water': _Paint({'fill-color': water}),
    'waterway': _Paint({'line-color': water}),
    'roads': _Paint({
      'line-color': [
        'match',
        ['get', 'class'],
        ['motorway', 'trunk'],
        dark ? '#ba966e' : '#e6b781',
        ['primary', 'secondary'],
        dark ? '#a6997a' : '#ead298',
        dark ? '#86858a' : '#ffffff',
      ],
    }),
    'tracks': _Paint({'line-color': dark ? '#c5aa81' : '#9a7446'}),
    for (final id in ['places', 'peaks'])
      id: _Paint({
        'text-color': dark ? '#f5f2ee' : (id == 'places' ? '#333333' : '#5b3a1e'),
        'text-halo-color': dark ? '#242427' : '#ffffff',
      }),
  };
}

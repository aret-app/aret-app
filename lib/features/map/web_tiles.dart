/// Web only: MapLibre GL JS loads tiles itself and can't add the login header, so tile URLs that
/// start with [tilePrefix] go through the app's own loader instead (MapLibre's `addProtocol`).
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';
import 'dart:typed_data';

/// Put before a tile URL to load it with [loadTilesWith].
const tilePrefix = 'aret+';

/// Loads every tile whose URL starts with [tilePrefix] with [load], which gets the URL without it.
/// Replaces the loader set before. Needs MapLibre GL JS loaded: call it once a map exists.
void loadTilesWith(Future<Uint8List> Function(String url) load) {
  JSPromise<JSObject> fetch(JSObject request, JSObject abort) => () async {
    final url = (request['url']! as JSString).toDart.substring(tilePrefix.length);
    // shortcut: ignores MapLibre's abort, tiles scrolled away still finish; the web build is for
    // testing, wire `abort` to a dio CancelToken if it becomes a hiker's app
    return JSObject()..['data'] = Uint8List.fromList(await load(url)).buffer.toJS;
  }().toJS;
  final maplibre = globalContext['maplibregl']! as JSObject;
  // MapLibre picks the loader by what comes before "://": aret+http or aret+https
  for (final scheme in ['http', 'https']) {
    maplibre.callMethod('addProtocol'.toJS, '$tilePrefix$scheme'.toJS, fetch.toJS);
  }
}

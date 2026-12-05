/// Android and iOS: the map sends the login header itself, see `web_tiles.dart`.
library;

import 'dart:typed_data';

/// Nothing goes before tile URLs.
const tilePrefix = '';

/// Web only.
void loadTilesWith(Future<Uint8List> Function(String url) load) =>
    throw UnsupportedError('web only');

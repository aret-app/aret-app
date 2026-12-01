/// Saving a file the app made (e.g. a GPX): a download on the web, the share sheet on phones
/// (save to Files, open in another app).
library;

export 'save_file_io.dart' if (dart.library.js_interop) 'save_file_web.dart';

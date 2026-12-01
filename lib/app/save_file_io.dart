import 'dart:typed_data';

import 'package:share_plus/share_plus.dart';

/// Opens the share sheet with [bytes] as [name].
Future<void> saveFile(List<int> bytes, {required String name, required String mimeType}) async {
  await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(Uint8List.fromList(bytes), mimeType: mimeType, name: name)],
      fileNameOverrides: [name],
    ),
  );
}

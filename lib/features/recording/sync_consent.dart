/// Whether recorded hikes go to the hiker's account. Only the choice is kept here: the upload
/// comes with the tracks sync.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/settings_store.dart';

/// True to sync recordings to the account, false to keep them on the phone, null before the
/// hiker was asked (at their first Start).
final syncTracksProvider = NotifierProvider<SyncTracks, bool?>(SyncTracks.new);

/// The hiker's answer, kept in the settings store.
class SyncTracks extends Notifier<bool?> {
  static const _key = 'recording.sync';

  @override
  bool? build() => ref.watch(sharedPreferencesProvider).getBool(_key);

  /// Stores the answer.
  Future<void> set(bool sync) async {
    state = sync;
    await ref.read(sharedPreferencesProvider).setBool(_key, sync);
  }
}

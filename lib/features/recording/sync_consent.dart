/// Whether recorded hikes go to the hiker's account. Only the choice is kept here: the upload is
/// `track_sync.dart`.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/settings_store.dart';

/// Where the answer is kept in the settings store.
const syncTracksKey = 'recording.sync';

/// True to sync recordings to the account, false to keep them on the phone, null before the
/// hiker was asked (at their first Start).
final syncTracksProvider = NotifierProvider<SyncTracks, bool?>(SyncTracks.new);

/// The hiker's answer, kept in the settings store.
class SyncTracks extends Notifier<bool?> {
  @override
  bool? build() => ref.watch(sharedPreferencesProvider).getBool(syncTracksKey);

  /// Stores the answer.
  Future<void> set(bool sync) async {
    state = sync;
    await ref.read(sharedPreferencesProvider).setBool(syncTracksKey, sync);
  }
}

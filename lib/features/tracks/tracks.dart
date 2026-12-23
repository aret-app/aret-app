/// The hiker's tracks on Aret's server (tracks-svc): the list and one track. Tracks come from
/// recording in the app (GPX files are not imported or exported by hikers).
library;

import 'dart:async';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../api/generated/aret_api.dart';
import '../../app/providers.dart';
import '../account/account.dart';
import '../recording/free_recording.dart';

/// Tracks per page.
const tracksPageSize = 20;

/// What the tracks section shows.
class TracksState {
  const TracksState({this.items = const [], this.nextCursor, this.list});

  /// Loaded so far, newest first.
  final List<TrackSummary> items;

  /// Where the next page starts; null on the last page.
  final String? nextCursor;

  /// The list's loading state (null before the first load, e.g. signed out).
  final AsyncValue<void>? list;

  TracksState copyWith({
    List<TrackSummary>? items,
    String? Function()? nextCursor,
    AsyncValue<void>? Function()? list,
  }) => TracksState(
    items: items ?? this.items,
    nextCursor: nextCursor != null ? nextCursor() : this.nextCursor,
    list: list != null ? list() : this.list,
  );
}

/// The tracks section's state; empty while signed out.
final tracksProvider = NotifierProvider<Tracks, TracksState>(Tracks.new);

/// Loads the hiker's tracks; follows logins and logouts.
class Tracks extends Notifier<TracksState> {
  @override
  TracksState build() {
    final signedIn = ref.watch(accountProvider.select((a) => a.value?.identityId));
    if (signedIn == null) return const TracksState();
    // The first page, once this build has returned
    Future.microtask(refresh);
    return const TracksState(list: AsyncLoading());
  }

  AretApi get _api => ref.read(aretApiProvider);

  /// Reloads the first page.
  Future<void> refresh() async {
    state = state.copyWith(list: () => const AsyncLoading());
    try {
      final page = await _api.tracks.listTracks(limit: tracksPageSize);
      state = state.copyWith(
        items: page.items,
        nextCursor: () => page.nextCursor,
        list: () => const AsyncData(null),
      );
    } on Exception catch (error, stack) {
      state = state.copyWith(list: () => AsyncError(error, stack));
    }
  }

  /// Loads the next page.
  Future<void> loadMore() async {
    final cursor = state.nextCursor;
    if (cursor == null || state.list is AsyncLoading) return;
    state = state.copyWith(list: () => const AsyncLoading());
    try {
      final page = await _api.tracks.listTracks(limit: tracksPageSize, cursor: cursor);
      state = state.copyWith(
        items: [...state.items, ...page.items],
        nextCursor: () => page.nextCursor,
        list: () => const AsyncData(null),
      );
    } on Exception catch (error, stack) {
      state = state.copyWith(list: () => AsyncError(error, stack));
    }
  }

  /// Renames track [id] on the account to [title]; the PATCH needs its [completed] flag too, sent
  /// as it is. Throws when the server refuses or can't be reached.
  Future<void> rename(String id, String title, {required bool completed}) async {
    final renamed = await _api.tracks.updateTrack(
      id: id,
      body: TrackUpdate(completed: completed, title: title),
    );
    state = state.copyWith(items: [for (final t in state.items) t.id == renamed.id ? renamed : t]);
  }

  /// Deletes track [id] from the account (404: it is not there, nothing to do) and from the list.
  /// Throws when the server refuses or can't be reached.
  Future<void> delete(String id) async {
    try {
      await _api.tracks.deleteTrack(id: id);
    } on DioException catch (error) {
      if (error.response?.statusCode != 404) rethrow;
    }
    drop(id);
  }

  /// Takes track [id] off the list (deleted, or its deletion waiting for signal).
  void drop(String id) => state = state.copyWith(
    items: [
      for (final t in state.items)
        if (t.id.toLowerCase() != id.toLowerCase()) t,
    ],
  );
}

/// One track on the account with all its points.
final trackDetailProvider = FutureProvider.autoDispose.family<TrackDetail, String>(
  (ref, id) => ref.read(aretApiProvider).tracks.getTrack(id: id),
);

/// A synced track's points as fixes, to work out its numbers as the phone does its own.
List<RecordedFix> trackFixes(TrackDetail track) => [
  for (final p in track.points)
    RecordedFix(
      LatLng(p.lat.toDouble(), p.lon.toDouble()),
      p.time,
      elevation: p.ele?.toDouble(),
      speed: p.speed?.toDouble(),
    ),
];

/// One hike in Attività: on this phone ([local]), on the account ([remote]), or both, under the
/// same id (a synced recording keeps its id).
class Activity {
  const Activity({required this.id, required this.started, this.local, this.remote});

  final String id;
  final DateTime started;
  final LocalRecording? local;
  final TrackSummary? remote;

  /// The phone's title first; null when neither has one.
  String? get title => local?.title ?? ((remote?.title ?? '').isEmpty ? null : remote!.title);

  /// Stopped to resume later (the phone's answer first).
  bool get toComplete => !(local?.completed ?? remote?.completed ?? true);

  /// What the hike followed (the phone's record first); null for a free recording.
  RecordingRoute? get route => local?.route ?? followed(remote?.route);
}

/// The account's record of what a track followed, as the phone keeps it.
RecordingRoute? followed(RouteRef? route) =>
    route == null ? null : (kind: route.kind.toJson(), ref: route.ref);

/// [local] and [remote] hikes in one list, newest first, each once (the phone's copy and the
/// account's share their id), without the [running] recording, which the list shows apart.
///
/// Ids match ignoring case: the iPhone names its recordings with upper-case UUIDs, the server
/// answers with lower-case ones.
List<Activity> mergeActivities(
  List<LocalRecording> local,
  List<TrackSummary> remote, {
  String? running,
}) {
  final byId = <String, Activity>{
    for (final r in remote) r.id.toLowerCase(): Activity(id: r.id, started: r.startedAt, remote: r),
  };
  for (final l in local) {
    final key = l.id.toLowerCase();
    byId[key] = Activity(id: l.id, started: l.started, local: l, remote: byId[key]?.remote);
  }
  byId.remove(running?.toLowerCase());
  return byId.values.toList()..sort((a, b) => b.started.compareTo(a.started));
}

/// The hiker's tracks on Aret's server (tracks-svc): the list, one track, GPX in and out.
library;

import 'dart:async';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:uuid/uuid.dart';

import '../../api/generated/aret_api.dart';
import '../../app/providers.dart';
import '../account/account.dart';
import '../route/steepness.dart';

/// Tracks per page.
const tracksPageSize = 20;

/// What the tracks section shows.
class TracksState {
  const TracksState({this.items = const [], this.nextCursor, this.list, this.open});

  /// Loaded so far, newest first.
  final List<TrackSummary> items;

  /// Where the next page starts; null on the last page.
  final String? nextCursor;

  /// The list's loading state (null before the first load, e.g. signed out).
  final AsyncValue<void>? list;

  /// The track opened, with all its points.
  final AsyncValue<TrackDetail>? open;

  TracksState copyWith({
    List<TrackSummary>? items,
    String? Function()? nextCursor,
    AsyncValue<void>? Function()? list,
    AsyncValue<TrackDetail>? Function()? open,
  }) => TracksState(
    items: items ?? this.items,
    nextCursor: nextCursor != null ? nextCursor() : this.nextCursor,
    list: list != null ? list() : this.list,
    open: open != null ? open() : this.open,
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

  /// Opens one track with all its points.
  Future<void> open(String id) async {
    state = state.copyWith(open: () => const AsyncLoading());
    final detail = await AsyncValue.guard(() => _api.tracks.getTrack(id: id));
    state = state.copyWith(open: () => detail);
  }

  /// Back to the list.
  void close() => state = state.copyWith(open: () => null);

  /// Uploads a GPX file as a new track (id made here, so a retry never duplicates it), then
  /// opens it. The title is the file's name without `.gpx`.
  Future<void> importGpx(String fileName, List<int> bytes) async {
    final id = const Uuid().v7();
    final title = fileName.replaceAll(RegExp(r'\.gpx$', caseSensitive: false), '');
    await _api.tracks.importGpx(id: id, title: title, body: bytes);
    await refresh();
    await open(id);
  }

  /// A track as GPX 1.1.
  Future<List<int>> exportGpx(String id) => _api.tracks.exportGpx(id: id);
}

/// A track's points as a line for the map.
List<LatLng> trackLine(TrackDetail track) => [
  for (final p in track.points) LatLng(p.lat.toDouble(), p.lon.toDouble()),
];

/// A track's elevation profile for the chart: distance from the start and elevation.
List<Sample> trackProfile(TrackDetail track) {
  final samples = <Sample>[];
  var distance = 0.0;
  TrackPoint? previous;
  for (final p in track.points) {
    if (previous != null) distance += _metres(previous, p);
    samples.add((distance: distance, ele: p.ele.toDouble()));
    previous = p;
  }
  return samples;
}

double _metres(TrackPoint a, TrackPoint b) {
  const earth = 6371008.8;
  final latitude = (a.lat + b.lat) / 2 * math.pi / 180;
  final x = (b.lon - a.lon) * math.pi / 180 * math.cos(latitude);
  final y = (b.lat - a.lat) * math.pi / 180;
  return earth * math.sqrt(x * x + y * y);
}

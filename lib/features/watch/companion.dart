/// Authenticated phone adapter. WC requests select typed API calls, never URLs.
library;

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../api/generated/aret_api.dart';
import '../../app/language.dart';
import '../../app/providers.dart';
import '../account/account.dart';
import '../map/aret_map.dart';
import '../map/explore.dart';
import '../map/map_sources.dart';
import '../map/route_flow.dart';
import '../map/route_layers.dart';
import '../plan/plan_screen.dart';
import '../plan/planner.dart';
import '../route/route_view.dart';

const _channel = MethodChannel('app.aret/watch');
bool get _ios => !kIsWeb && defaultTargetPlatform == TargetPlatform.iOS;

Future<void> _post(String method, String value) async {
  if (!_ios) return;
  try {
    await _channel.invokeMethod<void>(method, value);
  } on MissingPluginException {
    return;
  } on PlatformException {
    return;
  }
}

typedef _Row = Map<String, Object?>;

_Row _route(RouteDetail r) => {
  'id': 'route:${r.osmId}',
  'title': r.name ?? r.ref ?? r.osmId.toString(),
  'lines': r.geometry.coordinates,
  'length': r.lengthM,
  'ascent': r.ascentM,
  'grade': r.difficulty,
  'minutes': r.durationMin,
  'complete': r.complete,
  'area': [r.from, r.to].nonNulls.join(' → '),
};

_Row _view(RouteView r, String id) => {
  'id': id,
  'title': r.title,
  'length': r.lengthM,
  'ascent': r.ascentM,
  'minutes': r.durationMin,
  'grade': r.difficulty,
  'lines': [
    for (final path in flowLines(r.lines, outAndBack: r.shape == 'out & back'))
      [
        for (final p in path) [p.longitude, p.latitude],
      ],
  ],
  'profile': [
    for (final s in r.samples) [s.distance, s.ele],
  ],
};

_Row _tour(TourDetail t) => {..._view(RouteView.fromTour(t), 'tour:${t.id}'), 'area': t.start.name};

_Row _plan(PlannedRoute r, String title, String id) => {
  ..._view(RouteView.fromPlan(r, title: title), 'plan:$id'),
  'points': r.points,
};

Future<Object> _lookup(AretApi api, Map<Object?, Object?> msg) async {
  switch (msg['op']) {
    case 'near':
      final result = await api.routes.routesNear(
        lat: msg['lat']! as num,
        lon: msg['lon']! as num,
        radiusM: msg['tap'] == true ? 200 : 3000,
      );
      return [
        for (final r in result.routes.take(12))
          {
            'id': 'route:${r.osmId}',
            'title': r.name ?? r.ref ?? r.osmId.toString(),
            'length': r.lengthM,
            'ascent': r.ascentM,
            'grade': r.difficulty,
            'minutes': r.durationMin,
            'complete': r.complete,
          },
      ];
    case 'places':
      final result = await api.places.searchPlaces(q: msg['q']! as String, limit: 8);
      return [
        for (final p in result.places)
          {
            'id': 'place:${p.id}',
            'title': p.name ?? p.id,
            'area': [p.area?.comune, p.area?.region].nonNulls.join(' · '),
          },
      ];
    case 'tours':
      final result = await api.tours.toursTo(to: msg['id']! as String, closest: true);
      return [
        for (final t in result.tours.take(12))
          {
            'id': 'tour:${t.id}',
            'title': t.title,
            'area': t.start.name,
            'length': t.lengthM,
            'ascent': t.ascentM,
            'minutes': t.durationMin,
            'grade': t.difficulty,
          },
      ];
    case 'route':
      return _route((await api.routes.routeDetail(osmId: int.parse(msg['id']! as String))).route);
    case 'tour':
      final parts = (msg['id']! as String).split('~');
      return _tour((await api.tours.tourDetail(to: parts.first, from: parts.last)).tour);
    case 'plan':
      final points = [for (final p in msg['points']! as List) (p as List).cast<num>()];
      if (points.length >= 2 && points.length <= maxPlanPoints) {
        final answer = await api.planning.planRoute(
          body: PlanRequest(points: points, roundTrip: false),
        );
        return _plan(answer.route, 'ARET · ${points.length}', planRef(points));
      }
  }
  throw const FormatException();
}

/// Latest confirmed owner frame for the phone shell.
final watchStateProvider = NotifierProvider<WatchState, Map<Object?, Object?>>(WatchState.new);

/// Keeps one listener across the four persistent branches.
class WatchState extends Notifier<Map<Object?, Object?>> {
  int _revision = 0;
  @override
  Map<Object?, Object?> build() {
    if (!_ios) return const {};
    _channel.setMethodCallHandler((call) async {
      if (call.method == 'state') {
        state = call.arguments as Map;
        return null;
      }
      if (call.method == 'lookup' && ref.read(accountProvider).value != null) {
        return jsonEncode(await _lookup(ref.read(aretApiProvider), call.arguments as Map));
      }
      return null;
    });
    ref.onDispose(() => _channel.setMethodCallHandler(null));
    ref.listen(accountProvider, (_, next) {
      if (next is AsyncData) {
        _revision++;
        unawaited(_post('account', next.value?.identityId ?? ''));
      }
    }, fireImmediately: true);
    ref.listen(exploreProvider, (_, next) async {
      final rev = ++_revision;
      final tour = next.tour?.value?.tour;
      if (tour != null) await _post('select', jsonEncode(_tour(tour)));
      if (next.route case final route?) {
        try {
          final answer = await ref.read(routeDetailProvider(route.osmId).future);
          if (ref.mounted && rev == _revision) {
            await _post('select', jsonEncode(_route(answer.route)));
          }
        } on Exception {
          return;
        }
      }
    });
    ref.listen(plannerProvider, (_, next) {
      _revision++;
      if (next.route case AsyncData(:final value)) {
        final id = planRecording(value.route, trace: next.trace).ref;
        unawaited(_post('select', jsonEncode(_plan(value.route, next.title, id))));
      }
    });
    return const {};
  }
}

/// Owner actions never toggle optimistically. The next frame confirms the change.
class WatchStrip extends ConsumerWidget {
  const WatchStrip({super.key, required this.child});
  final Widget child;
  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final frame = ref.watch(watchStateProvider);
    final remote = frame['watch'] == true;
    final active = frame['id'] != null;
    final paused = frame['paused'] == true;
    final connected = frame['reachable'] == true;
    final visible = active || frame['route'] != null;
    Future<void> command(String action) async {
      if (action == 'finish') {
        final ok = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: Text(c.words('End Watch hike?', 'Termina sul Watch?')),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: Text(c.words('Cancel', 'Annulla')),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: Text(c.words('Finish', 'Termina')),
              ),
            ],
          ),
        );
        if (ok != true) return;
      }
      final accepted = await _channel.invokeMethod<bool>('control', {
        'cmd': action,
        'id': frame['id'],
        'rev': frame['rev'],
      });
      if (accepted != true && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.words('Not confirmed', 'Comando non confermato'))),
        );
      }
    }

    final title = frame['route'] ?? frame['title'] ?? '';
    return Column(
      children: [
        if (visible)
          SafeArea(
            bottom: false,
            child: Row(
              children: [
                const SizedBox(width: 8),
                IconButton(
                  icon: const Icon(Icons.watch_outlined),
                  tooltip: context.words('Watch map', 'Mappa Watch'),
                  onPressed: () => showModalBottomSheet<void>(
                    context: context,
                    useSafeArea: true,
                    isScrollControlled: true,
                    builder: (_) => const _WatchMap(),
                  ),
                ),
                Expanded(
                  child: Text(
                    [
                      remote || !active ? 'Watch' : 'iPhone',
                      if (title != '') title,
                      if (active) '${frame['metres']} m',
                      if (frame['seconds'] case final int seconds)
                        Duration(seconds: seconds).toString().split('.').first,
                      if (paused) context.words('Paused', 'In pausa'),
                      if (active && !remote && connected && frame['confirmed'] != true)
                        context.words('Open ARET on Watch', 'Apri ARET sul Watch'),
                      if (!connected) context.words('Watch offline', 'Watch scollegato'),
                    ].join(' · '),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
                if (!active)
                  IconButton(
                    tooltip: MaterialLocalizations.of(context).closeButtonLabel,
                    onPressed: () => _post('dismiss', ''),
                    icon: const Icon(Icons.close),
                  ),
                if (active)
                  IconButton(
                    tooltip: paused
                        ? context.words('Resume', 'Riprendi')
                        : context.words('Pause', 'Pausa'),
                    onPressed: remote && !connected
                        ? null
                        : () => command(paused ? 'resume' : 'pause'),
                    icon: Icon(paused ? Icons.play_arrow : Icons.pause),
                  ),
                if (remote)
                  IconButton(
                    tooltip: context.words('Finish', 'Termina'),
                    onPressed: connected ? () => command('finish') : null,
                    icon: const Icon(Icons.stop),
                  ),
              ],
            ),
          ),
        Expanded(child: child),
      ],
    );
  }
}

/// Only displays peer data. No second native recorder or upload queue.
class _WatchMap extends ConsumerStatefulWidget {
  const _WatchMap();
  @override
  ConsumerState<_WatchMap> createState() => _WatchMapState();
}

class _WatchMapState extends ConsumerState<_WatchMap> {
  RouteLayers? _layers;
  Future<void> _draw(Map<Object?, Object?> value, {bool fit = false}) async {
    final layers = _layers;
    if (layers == null) return;
    List<LatLng> path(List<dynamic> points) => [
      for (final pair in points) LatLng((pair[1] as num).toDouble(), (pair[0] as num).toDouble()),
    ];
    final lines = [for (final line in value['lines'] as List? ?? const []) path(line as List)];
    final fixes = path(value['track'] as List? ?? const []);
    await layers.showLines([(lines: lines, color: '#ff985b')]);
    if (value['watch'] == true) await layers.showRecording(fixes, const []);
    await layers.mark(fixes.lastOrNull);
    final all = [...lines.expand((line) => line), ...fixes];
    if (fit && all.length > 1) await layers.fit(all);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(watchStateProvider, (_, next) => _draw(next));
    return FractionallySizedBox(
      heightFactor: 0.87,
      child: Column(
        children: [
          Row(
            children: [
              const CloseButton(),
              Expanded(
                child: Text(
                  ref.watch(watchStateProvider)['route'] as String? ?? 'ARET Watch',
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ),
          Expanded(
            child: AretMap(
              radar: false,
              onReady: (layers) {
                _layers = layers;
                unawaited(_draw(ref.read(watchStateProvider), fit: true));
              },
            ),
          ),
          const SafeArea(top: false, child: MapSources(includeRadar: false)),
        ],
      ),
    );
  }
}

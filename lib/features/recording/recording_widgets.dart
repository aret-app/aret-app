/// Preparation, in-progress controls and dashboard for the iOS recorder.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/language.dart';
import '../../app/minimal.dart';
import '../../app/save_file.dart';
import '../../app/settings_store.dart';
import '../map/aret_map.dart';
import '../map/map_sources.dart';
import '../map/route_flow.dart';
import '../route/elevation_chart.dart';
import '../route/format.dart';
import '../weather/time_format.dart';
import 'breaks.dart';
import 'free_recording.dart';
import 'hike_stats.dart';
import 'position.dart';
import 'sync_consent.dart';
import 'track_sync.dart';

part 'finish_recording.dart';

String _errorMessage(BuildContext context, String? code) => switch (code) {
  'permission' => context.words(
    'Allow location for ARET in Settings to record a route.',
    'Consenti l’accesso alla posizione per ARET in Impostazioni per registrare.',
  ),
  'accuracy' => context.words(
    'Turn on Precise Location for ARET in Settings to record a route.',
    'Attiva Posizione esatta per ARET in Impostazioni per registrare.',
  ),
  'storage' => context.words(
    'Could not save this GPS update. Check your available space.',
    'Impossibile salvare questo aggiornamento GPS. Controlla lo spazio disponibile.',
  ),
  'resume' => context.words(
    'This recording can no longer be resumed.',
    'Questa registrazione non si può più riprendere.',
  ),
  _ => context.words('GPS recording is unavailable.', 'La registrazione GPS non è disponibile.'),
};

/// How close to a route a recording can begin, anywhere along it (a hiker may join it from a village
/// or a car park beside it): positions are often off by tens of metres.
const startReachM = 200.0;

void _tell(BuildContext context, String message) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

/// Shows the recorder's errors (location revoked, storage full) as they happen, wherever [context]
/// is: call from a screen's `build`.
void listenToRecordingErrors(BuildContext context, WidgetRef ref) {
  ref.listen(recordingProvider, (previous, next) {
    if (next.error != null && previous?.error != next.error) {
      _tell(context, _errorMessage(context, next.error));
    }
  });
}

/// The longest name the account keeps for a hike, in characters (tracks-svc `MAX_TITLE_CHARS`).
const maxHikeNameChars = 200;

/// Why [name] can't name a hike, or null when it can: the server trims it and takes up to
/// [maxHikeNameChars] characters; an empty name would leave the hike without one.
String? hikeNameProblem(String name, {required bool italian}) {
  final trimmed = name.trim();
  if (trimmed.isEmpty) return italian ? 'Scrivi un nome.' : 'Enter a name.';
  if (trimmed.runes.length > maxHikeNameChars) {
    return italian
        ? 'Al massimo $maxHikeNameChars caratteri.'
        : '$maxHikeNameChars characters at most.';
  }
  return null;
}

/// Asks for a hike's name, starting from [current]: Save keeps it as it is in one tap. The trimmed
/// name, or null when the hiker closed the dialog.
Future<String?> askHikeName(BuildContext context, String current) => showDialog<String>(
  context: context,
  builder: (_) => _HikeNameDialog(current: current),
);

class _HikeNameDialog extends StatefulWidget {
  const _HikeNameDialog({required this.current});

  final String current;

  @override
  State<_HikeNameDialog> createState() => _HikeNameDialogState();
}

class _HikeNameDialogState extends State<_HikeNameDialog> {
  late final _name = TextEditingController(text: widget.current);

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final problem = hikeNameProblem(_name.text, italian: context.italian);
    void save() {
      if (problem == null) Navigator.pop(context, _name.text.trim());
    }

    final colors = Theme.of(context).colorScheme;
    return Dialog(
      elevation: 0,
      backgroundColor: colors.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
      insetPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 16),
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 380),
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Semantics(
                header: true,
                child: Text(
                  context.words('Rename activity', 'Rinomina attività'),
                  style: Minimal.heading.copyWith(fontSize: 21),
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _name,
                autofocus: true,
                maxLines: null,
                textCapitalization: TextCapitalization.sentences,
                textInputAction: TextInputAction.done,
                decoration: InputDecoration(
                  errorText: problem,
                  filled: true,
                  fillColor: colors.surface,
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: colors.primary),
                  ),
                ),
                onChanged: (_) => setState(() {}),
                onSubmitted: (_) => save(),
              ),
              const SizedBox(height: 18),
              ActivityActions(
                first: FilledButton(
                  style: activityAction(context, neutral: true),
                  onPressed: () => Navigator.pop(context),
                  child: Text(context.words('Cancel', 'Annulla')),
                ),
                second: FilledButton(
                  style: activityAction(context),
                  onPressed: problem == null ? save : null,
                  child: Text(context.words('Save', 'Salva')),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Names recording [id] [title] on the phone (and on the account with the next silent upload,
/// if the hiker allowed it); tells the hiker when the phone could not save it.
Future<void> renameRecordingAndTell(
  BuildContext context,
  WidgetRef ref,
  String id,
  String title,
) async {
  try {
    await ref.read(trackSyncProvider.notifier).rename(id, title);
  } on PlatformException catch (error) {
    if (context.mounted) _tell(context, _errorMessage(context, error.code));
  } on MissingPluginException {
    if (context.mounted) _tell(context, _errorMessage(context, null));
  }
}

/// Starts (or resumes) the native recorder and tells the hiker when it fails.
Future<void> _start(
  BuildContext context,
  WidgetRef ref,
  Future<void> Function(FreeRecorder recorder) start,
) async {
  try {
    await start(ref.read(recordingProvider.notifier));
  } on PlatformException catch (error) {
    if (context.mounted) _tell(context, _errorMessage(context, error.code));
  } on MissingPluginException {
    if (context.mounted) _tell(context, _errorMessage(context, null));
  }
}

String _stopLabel(BuildContext context, RecordingState status) => status.points == 0
    ? context.words('Stop · waiting for GPS', 'Ferma · in attesa del GPS')
    : context.words('Stop · ${status.points} points', 'Ferma · ${status.points} punti');

/// Stops the running recording, after asking whether the hike is completed.
class StopRecordingButton extends ConsumerStatefulWidget {
  const StopRecordingButton({super.key, this.dashboard = false, this.compact = false});
  final bool dashboard, compact;

  @override
  ConsumerState<StopRecordingButton> createState() => _StopRecordingButtonState();
}

class _StopRecordingButtonState extends ConsumerState<StopRecordingButton> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) => SizedBox(
    width: double.infinity,
    child: FilledButton.icon(
      style: widget.compact ? activityAction(context, neutral: true) : null,
      onPressed: _busy
          ? null
          : () async {
              if (_busy) return;
              setState(() => _busy = true);
              if (widget.dashboard) {
                Navigator.pop(context, true);
                return;
              } else {
                await _finish(context, ProviderScope.containerOf(context, listen: false));
              }
              if (mounted) setState(() => _busy = false);
            },
      icon: const Icon(Icons.stop),
      label: Text(
        widget.compact
            ? context.words('Finish', 'Termina')
            : widget.dashboard
            ? context.words('Finish recording', 'Termina registrazione')
            : _stopLabel(context, ref.watch(recordingProvider)),
      ),
    ),
  );
}

/// In a route's panel: starts recording once the hiker is within [startReachM] of the route's
/// [lines], anywhere along it, or resumes the route's recording the hiker stopped to finish later;
/// until then it shows how far the route is. While recording it opens the dashboard. A new hike is
/// named as a free recording is (route names can be long); what it followed is kept apart.
class StartRecordingButton extends ConsumerStatefulWidget {
  const StartRecordingButton({
    super.key,
    required this.lines,
    required this.route,
    this.loop = false,
    this.confirm = false,
    this.plannedM,
    this.minutes,
  });

  /// The route's lines, in walking order.
  final List<List<LatLng>> lines;

  /// Which route this is, kept with the recording.
  final RecordingRoute route;

  /// Whether the hike ends where it started (a loop or an out-and-back): else at the last point.
  final bool loop;

  /// Explicit start label in the preparation sheet.
  final bool confirm;
  final num? plannedM;
  final int? minutes;

  @override
  ConsumerState<StartRecordingButton> createState() => _StartRecordingButtonState();
}

class _StartRecordingButtonState extends ConsumerState<StartRecordingButton> {
  bool _busy = false;

  Future<void> _begin(LocalRecording? resume) async {
    if (_busy || ref.read(recordingProvider).recording) return;
    setState(() => _busy = true);
    final lines = widget.lines.where((line) => line.isNotEmpty);
    await _start(
      context,
      ref,
      (recorder) => resume != null
          ? recorder.start(resume: resume.id)
          : recorder.start(
              route: widget.route,
              title: freeRecordingTitle(DateTime.now(), italian: context.italian),
              end: lines.isEmpty ? null : (widget.loop ? lines.first.first : lines.last.last),
              loop: widget.loop,
            ),
    );
    if (mounted && ref.read(recordingProvider).recording) {
      ref.read(_planProvider.notifier).remember(widget.route, widget.plannedM, widget.minutes);
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(freeRecordingSupportedProvider)) return const SizedBox.shrink();
    if (ref.watch(recordingProvider.select((status) => status.recording))) {
      return FilledButton.icon(
        onPressed: () => _dashboard(context),
        icon: const Icon(Icons.fiber_manual_record),
        label: Text(context.words('Recording', 'Registrazione')),
      );
    }
    final resume = ref.watch(resumableRecordingProvider(widget.route));
    final here = ref.watch(recentPositionProvider);
    final away = here == null ? null : metresToRoute(here, widget.lines);
    final atRoute = away != null && away <= startReachM;
    final access = widget.confirm ? ref.watch(locationAccessProvider).value : null;
    final blocked = access == 'permission' || access == 'accuracy' || access == 'unavailable';
    final reason = blocked
        ? _errorMessage(context, access)
        : atRoute
        ? null
        : away == null
        ? context.words('Waiting for position', 'In attesa della posizione')
        : context.words(
            'Go to the route · ${km(away)}',
            'Avvicinati al percorso · ${km(away, italian: true)}',
          );
    final button = FilledButton(
      style: widget.confirm ? activityAction(context) : Minimal.action(context, solid: true),
      onPressed: atRoute && !blocked && !_busy ? () => _begin(resume) : null,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            resume != null
                ? context.words('Resume', 'Riprendi')
                : widget.confirm
                ? context.words('Start', 'Avvia')
                : context.words('Start', 'Inizia'),
          ),
          if (!widget.confirm && reason != null)
            Text(reason, textAlign: TextAlign.center, style: Minimal.note(context, 11)),
        ],
      ),
    );
    if (widget.confirm) return _ChoiceActions(start: button, reason: reason);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [button]);
  }
}

/// The same change action remains reachable while geometry loads or is unavailable.
class _ChoiceActions extends ConsumerWidget {
  const _ChoiceActions({required this.start, this.reason});
  final Widget start;
  final String? reason;
  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ActivityActions(
        first: OutlinedButton(
          style: OutlinedButton.styleFrom(
            minimumSize: const Size(44, 46),
            foregroundColor: Theme.of(context).colorScheme.onSurface,
            shape: const StadiumBorder(),
          ),
          onPressed: ref.read(recordFlowProvider.notifier).choose,
          child: Text(context.words('Change', 'Cambia')),
        ),
        second: start,
      ),
      if (reason != null)
        Padding(
          padding: const EdgeInsets.only(top: 6),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              const Icon(Icons.location_on_outlined, size: 16),
              const SizedBox(width: 4),
              Flexible(
                child: Text(reason!, style: Minimal.note(context), textAlign: TextAlign.center),
              ),
            ],
          ),
        ),
    ],
  );
}

/// The number and total time of the breaks in recording [id], once its fixes are read.
class _BreaksText extends ConsumerWidget {
  const _BreaksText({required this.id});

  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final fixes = ref.watch(recordedFixesProvider(id));
    if (fixes.isEmpty) return const SizedBox.shrink();
    final breaks = findBreaks(fixes);
    final minutes = breaksTotal(breaks, fixes.last.time).inMinutes;
    return Text(switch (breaks.length) {
      0 => context.words('No breaks', 'Nessuna sosta'),
      1 => context.words('1 break · $minutes min', '1 sosta · $minutes min'),
      final n => context.words('$n breaks · $minutes min', '$n soste · $minutes min'),
    });
  }
}

/// The running recording's card: its title, its breaks and the stop button.
class CurrentRecording extends ConsumerWidget {
  const CurrentRecording({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final status = ref.watch(recordingProvider);
    if (!status.recording) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              status.title ?? context.words('Recording', 'Registrazione in corso'),
              style: Theme.of(context).textTheme.titleMedium,
            ),
            if (status.id case final id?) ...[_BreaksText(id: id)],
            const SizedBox(height: 8),
            const StopRecordingButton(),
          ],
        ),
      ),
    );
  }
}

/// A free recording's title: `Hike on 20 Dec` (`Escursione del 20 dic`).
String freeRecordingTitle(DateTime day, {required bool italian}) =>
    italian ? 'Escursione del ${dayMonth(day, italian: true)}' : 'Hike on ${dayMonth(day)}';

/// `0:42`, `12:05`, `1:02:09`.
String stopwatch(Duration elapsed) {
  String two(int n) => n.toString().padLeft(2, '0');
  final (h, m, s) = (elapsed.inHours, elapsed.inMinutes % 60, elapsed.inSeconds % 60);
  return h > 0 ? '$h:${two(m)}:${two(s)}' : '${elapsed.inMinutes}:${two(s)}';
}

/// Preparation lives in the map branch, independently of native session state.
enum RecordFlow { closed, prepare, catalogue, summary, details, free, browse }

/// Controls the map's inline recording sheet.
final recordFlowProvider = NotifierProvider<RecordFlowController, RecordFlow>(
  RecordFlowController.new,
);

/// Browsing reuses map search, nearby routes and the tour catalogue.
class RecordFlowController extends Notifier<RecordFlow> {
  @override
  RecordFlow build() => RecordFlow.closed;
  void open() => state = RecordFlow.prepare;
  void browse() => state = RecordFlow.browse;
  void summarize() => state = RecordFlow.summary;
  void details() => state = RecordFlow.details;
  void choose() => state = RecordFlow.catalogue;
  void free() => state = RecordFlow.free;
  void close() => state = RecordFlow.closed;
}

/// A selected catalogue entry and its existing start control.
typedef RecordingChoice = ({
  List<List<List<num>>> profiles,
  String title,
  num length,
  num? ascent,
  int? minutes,
  Widget start,
});

/// The summary and its detail share the same sheet and the same map camera.
class _Itinerary extends ConsumerWidget {
  const _Itinerary(this.choice);
  final RecordingChoice choice;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final details = ref.watch(recordFlowProvider) == RecordFlow.details;
    final flow = ref.read(recordFlowProvider.notifier);
    final metrics = [
      (km(choice.length, italian: context.italian), context.words('Length', 'Lunghezza')),
      if (choice.ascent case final a?)
        ('↑ ${metresText(a)}', context.words('Ascent', 'Dislivello')),
      if (choice.minutes case final m?)
        (hoursMinutes(m), context.words('Estimated time', 'Tempo stimato')),
    ];
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onVerticalDragEnd: (d) {
            final v = d.primaryVelocity ?? 0;
            if (details && v > 0) flow.summarize();
            if (!details && v < 0) flow.details();
          },
          child: Column(
            children: [
              Container(
                width: 36,
                height: 4,
                margin: const EdgeInsets.only(bottom: 6),
                decoration: BoxDecoration(
                  color: Theme.of(context).colorScheme.outline,
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
              Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          choice.title,
                          style: Minimal.heading,
                          maxLines: details ? null : 1,
                          overflow: details ? null : TextOverflow.ellipsis,
                        ),
                        if (!details)
                          Text(
                            metrics.map((m) => m.$1).join(' · '),
                            style: Minimal.subtitle(context),
                          ),
                      ],
                    ),
                  ),
                  if (!details)
                    IconButton(
                      tooltip: context.words('Trail details', 'Dettagli sentiero'),
                      onPressed: flow.details,
                      icon: const Icon(Icons.info_outline, size: 21),
                    ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 8),
        if (details) ...[
          MetricStrip(items: metrics, compact: true, center: true),
          for (final piece in choice.profiles)
            if (piece.length >= 2 &&
                piece.every((p) => p.length >= 2 && p[0].isFinite && p[1].isFinite) &&
                piece.last.first > piece.first.first)
              ElevationChart(
                height: 96,
                samples: [for (final p in piece) (distance: p[0].toDouble(), ele: p[1].toDouble())],
              ),
          const SizedBox(height: 8),
          OutlinedButton(
            style: OutlinedButton.styleFrom(
              minimumSize: const Size(44, 46),
              foregroundColor: Theme.of(context).colorScheme.onSurface,
              shape: const StadiumBorder(),
            ),
            onPressed: flow.summarize,
            child: Text(context.words('Back to recording', 'Torna a Registra')),
          ),
        ] else if (choice.start is StartRecordingButton)
          choice.start
        else
          _ChoiceActions(start: choice.start),
      ],
    );
  }
}

/// Prepare a hike, or display the existing session inline.
class RecordButton extends ConsumerStatefulWidget {
  const RecordButton({super.key, this.choice});
  final RecordingChoice? choice;

  @override
  ConsumerState<RecordButton> createState() => _RecordButtonState();
}

class _RecordButtonState extends ConsumerState<RecordButton> {
  bool _busy = false;
  Timer? _clock;
  late final AppLifecycleListener _lifecycle;
  List<RecordedFix>? _lastFixes;
  late HikeStats _stats;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => ref.invalidate(locationAccessProvider));
    void tick(bool running) {
      _clock?.cancel();
      if (running) {
        _clock = Timer.periodic(const Duration(seconds: 1), (_) {
          if (TickerMode.valuesOf(context).enabled) setState(() {});
        });
      }
    }

    ref.listenManual(
      recordingProvider.select((s) => s.recording),
      (_, active) => tick(active),
      fireImmediately: true,
    );
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _clock?.cancel();
    super.dispose();
  }

  Future<void> _begin() async {
    if (_busy || ref.read(recordingProvider).recording) return;
    setState(() => _busy = true);
    final title = freeRecordingTitle(DateTime.now(), italian: context.italian);
    await _start(context, ref, (recorder) => recorder.start(title: title));
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(freeRecordingSupportedProvider)) return const SizedBox.shrink();
    final status = ref.watch(recordingProvider);
    final scheme = Theme.of(context).colorScheme;
    final paused = ref.watch(pausedHikeProvider);
    if (!status.recording && paused == null) {
      final flow = ref.read(recordFlowProvider.notifier);
      final choice = widget.choice;
      if (choice != null) return _Itinerary(choice);
      final here = ref.watch(recentPositionProvider);
      final access = ref.watch(locationAccessProvider).value;
      final ready = access == 'allowed' && here != null;
      final unavailable = access == 'permission' || access == 'accuracy' || access == 'unavailable';
      final gps = ready
          ? context.words('GPS ready', 'GPS pronto')
          : unavailable
          ? context.words('GPS unavailable', 'GPS non disponibile')
          : context.words('Acquiring GPS', 'GPS in acquisizione');
      Widget option(bool selected, IconData icon, String label, VoidCallback select) => Semantics(
        selected: selected,
        button: true,
        child: InkWell(
          onTap: select,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 46),
            child: Row(
              children: [
                Icon(
                  selected ? Icons.radio_button_checked : Icons.radio_button_off,
                  color: selected ? scheme.primary : scheme.onSurface,
                ),
                const SizedBox(width: 12),
                Icon(icon, size: 22),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    label,
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w500),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(context.words('Record', 'Registra'), style: Minimal.panelTitle),
          Minimal.subtitleGap,
          Row(
            children: [
              Icon(
                ready
                    ? Icons.circle
                    : unavailable
                    ? Icons.gps_off
                    : Icons.gps_not_fixed,
                size: ready ? 12 : 18,
                color: ready
                    ? (scheme.brightness == Brightness.dark
                          ? const Color(0xff41cd65)
                          : const Color(0xff18733c))
                    : scheme.onSurfaceVariant,
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(gps, style: Minimal.subtitle(context))),
            ],
          ),
          if (unavailable) Text(_errorMessage(context, access), style: Minimal.note(context)),
          const SizedBox(height: 6),
          option(
            true,
            Icons.directions_walk,
            context.words('Free recording', 'Registrazione libera'),
            flow.free,
          ),
          Minimal.rule,
          option(
            false,
            Icons.terrain_outlined,
            context.words('Follow a route', 'Segui un itinerario'),
            flow.choose,
          ),
          const SizedBox(height: 10),
          FilledButton(
            style: activityAction(context),
            onPressed: _busy || unavailable ? null : _begin,
            child: Text(context.words('Start recording', 'Avvia registrazione')),
          ),
          const SizedBox(height: 5),
          Text(
            context.words('Saved on this device', 'Salvataggio sul dispositivo'),
            textAlign: TextAlign.center,
            style: Minimal.note(context),
          ),
        ],
      );
    }
    final fixes = switch (status.id ?? paused) {
      final id? => ref.watch(recordedFixesProvider(id)),
      null => const <RecordedFix>[],
    };
    final now = paused == null ? DateTime.now() : ref.read(recordingProvider.notifier).pausedAt;
    final elapsed = fixes.isEmpty || now == null || now.isBefore(fixes.first.time)
        ? Duration.zero
        : now.difference(fixes.first.time);
    if (!identical(fixes, _lastFixes)) {
      _lastFixes = fixes;
      _stats = HikeStats.of(fixes);
    }
    final stats = _stats;
    final waiting = fixes.isEmpty;
    final pause = FilledButton.icon(
      style: activityAction(context),
      onPressed: _busy || status.points == 0 || status.id == null
          ? null
          : () async {
              if (_busy) return;
              setState(() => _busy = true);
              final scope = ProviderScope.containerOf(context, listen: false);
              try {
                await scope.read(recordingProvider.notifier).pause();
              } on PlatformException catch (e) {
                if (context.mounted) _tell(context, _errorMessage(context, e.code));
              } finally {
                if (mounted) setState(() => _busy = false);
              }
            },
      icon: const Icon(Icons.pause),
      label: Text(context.words('Pause', 'Pausa')),
    );
    final saved = paused == null
        ? null
        : ref.watch(localRecordingsProvider).value?.where((r) => r.id == paused).firstOrNull;
    final time = stopwatch(elapsed);
    final timer = elapsed.inHours == 0 ? '00:${time.padLeft(5, '0')}' : time.padLeft(8, '0');
    final altitude = fixes.lastOrNull?.elevation;
    final metrics = [
      (
        waiting ? '—' : km(stats.distanceM, italian: context.italian),
        context.words('Distance', 'Distanza'),
      ),
      (
        stats.highestM == null ? '—' : metresText(stats.ascentM),
        context.words('Ascent', 'Dislivello'),
      ),
      if (altitude != null) (metresText(altitude), context.words('Altitude', 'Quota')),
    ];
    final clock = Semantics(
      label: context.words('Time', 'Tempo'),
      child: Text(timer, style: Minimal.number.copyWith(fontSize: 25, letterSpacing: -.6)),
    );
    final title = Text(
      paused != null
          ? context.words('Paused', 'In pausa')
          : waiting
          ? context.words('Waiting for GPS', 'In attesa del GPS')
          : context.words('Recording in progress', 'In registrazione'),
      style: Minimal.label.copyWith(fontSize: 15),
    );
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        InkWell(
          onTap: paused == null ? () => _dashboard(context) : null,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 44),
            child: Row(
              children: [
                Icon(
                  paused == null ? Icons.circle : Icons.pause,
                  size: paused == null ? 12 : 20,
                  color: scheme.primary,
                ),
                const SizedBox(width: 7),
                Expanded(child: title),
                if (saved?.localOnly == true)
                  Flexible(
                    child: Text(
                      context.words('Only on this device', 'Solo sul dispositivo'),
                      style: Minimal.note(context),
                    ),
                  ),
                if (paused == null) const Icon(Icons.expand_more, size: 19),
              ],
            ),
          ),
        ),
        const SizedBox(height: 2),
        LayoutBuilder(
          builder: (context, box) {
            final stacked = box.maxWidth < MediaQuery.textScalerOf(context).scale(300);
            final values = Row(
              children: [
                for (final (i, (value, label)) in metrics.indexed)
                  Expanded(
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      decoration: BoxDecoration(
                        border: i == 0
                            ? null
                            : Border(left: BorderSide(color: scheme.outlineVariant)),
                      ),
                      child: Column(
                        children: [
                          Text(value, style: Minimal.label, textAlign: TextAlign.center),
                          Text(
                            label,
                            style: Minimal.note(context, 11),
                            textAlign: TextAlign.center,
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
            if (stacked) return Column(spacing: 6, children: [clock, values]);
            return Row(
              children: [
                Flexible(
                  flex: 4,
                  child: FittedBox(fit: BoxFit.scaleDown, child: clock),
                ),
                Expanded(flex: 7, child: values),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        ActivityActions(
          first: paused == null ? pause : ResumeRecordingButton(id: paused),
          second: IgnorePointer(
            ignoring: _busy || (paused != null && saved == null),
            child: const StopRecordingButton(compact: true),
          ),
        ),
      ],
    );
  }
}

typedef _Plan = ({RecordingRoute route, num? length, int? minutes});
final _planProvider = NotifierProvider<_PlanState, _Plan?>(_PlanState.new);

class _PlanState extends Notifier<_Plan?> {
  @override
  _Plan? build() => null;
  void remember(RecordingRoute route, num? length, int? minutes) =>
      state = (route: route, length: length, minutes: minutes);
}

Future<void> _dashboard(BuildContext context) async {
  final finish = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    showDragHandle: true,
    isScrollControlled: true,
    builder: (_) => const _RecordingSheet(),
  );
  if (finish == true && context.mounted) {
    await _finish(context, ProviderScope.containerOf(context, listen: false));
  }
}

/// Live metrics from the same saved fixes as Activities. Only the clock ticks.
class RecordingMetrics extends StatelessWidget {
  const RecordingMetrics({super.key, required this.fixes});
  final List<RecordedFix> fixes;
  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    final stats = HikeStats.of(fixes);
    final waiting = fixes.isEmpty;
    final altitude = fixes.lastOrNull?.elevation;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Icon(Icons.gps_fixed, size: 18, color: scheme.primary),
            Text(
              waiting
                  ? context.words('WAITING FOR GPS', 'IN ATTESA DEL GPS')
                  : context.words('GPS · RECORDING', 'GPS · IN REGISTRAZIONE'),
              style: Minimal.label.copyWith(color: scheme.primary),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          context.words('Recording', 'Registrazione'),
          style: Minimal.title.copyWith(fontSize: 26, letterSpacing: -1),
        ),
        if (waiting)
          Text(
            context.words('Looking for your position.', 'Stiamo cercando la tua posizione.'),
            style: Minimal.note(context, 14),
          ),
        Container(
          margin: const EdgeInsets.symmetric(vertical: 14),
          padding: const EdgeInsets.fromLTRB(12, 12, 12, 4),
          decoration: BoxDecoration(
            border: Border.all(color: scheme.outlineVariant),
            borderRadius: BorderRadius.circular(20),
            color: scheme.surfaceContainerLow,
          ),
          child: Column(
            children: [
              Text(
                context.words('TIME', 'TEMPO'),
                style: Minimal.label.copyWith(letterSpacing: 2, color: scheme.onSurfaceVariant),
              ),
              StreamBuilder(
                stream: waiting ? null : Stream.periodic(const Duration(seconds: 1), (i) => i),
                builder: (context, _) {
                  final d = waiting ? Duration.zero : DateTime.now().difference(fixes.first.time);
                  final label = [
                    d.inHours,
                    d.inMinutes % 60,
                    d.inSeconds % 60,
                  ].map((n) => n.toString().padLeft(2, '0')).join(':');
                  return FittedBox(
                    fit: BoxFit.scaleDown,
                    child: Text(label, style: Minimal.number.copyWith(fontSize: 40)),
                  );
                },
              ),
              const SizedBox(height: 10),
              MetricStrip(
                center: true,
                icons: const [Icons.route_outlined, Icons.terrain, Icons.location_on_outlined],
                items: [
                  (
                    waiting ? '— km' : km(stats.distanceM, italian: context.italian),
                    context.words('Distance', 'Distanza'),
                  ),
                  (
                    fixes.where((f) => f.elevation != null).take(2).length < 2
                        ? '— m'
                        : '+${metresText(stats.ascentM)}',
                    context.words('Ascent', 'Dislivello'),
                  ),
                  (
                    altitude == null ? '— m' : metresText(altitude),
                    context.words('Altitude', 'Quota'),
                  ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }
}

/// The running recording's card in a sheet; it closes once the recording stops.
class _RecordingSheet extends ConsumerWidget {
  const _RecordingSheet();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.listen(recordingProvider.select((status) => status.recording), (_, recording) {
      if (!recording) Navigator.pop(context);
    });
    final status = ref.watch(recordingProvider);
    final plan = ref.watch(_planProvider);
    final id = status.id;
    final fixes = id == null ? const <RecordedFix>[] : ref.watch(recordedFixesProvider(id));
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RecordingMetrics(fixes: fixes),
            if (status.error case final code?)
              Text(
                _errorMessage(context, code),
                style: Minimal.label.copyWith(color: Theme.of(context).colorScheme.error),
              ),
            if (status.title case final title?) Text(title, style: Minimal.heading),
            if (status.route != null)
              Text(
                [
                  context.words('Planned route', 'Itinerario pianificato'),
                  if (plan != null && plan.route == status.route) ...[
                    if (plan.length case final m?) km(m, italian: context.italian),
                    if (plan.minutes case final t?) hoursMinutes(t),
                  ],
                ].join(' · '),
                style: Minimal.note(context),
              ),
            if (id != null) _BreaksText(id: id),
            const SizedBox(height: 12),
            const StopRecordingButton(dashboard: true),
          ],
        ),
      ),
    );
  }
}

/// Resumes recording [id], stopped earlier to finish later.
class ResumeRecordingButton extends ConsumerStatefulWidget {
  const ResumeRecordingButton({super.key, required this.id});

  final String id;

  @override
  ConsumerState<ResumeRecordingButton> createState() => _ResumeRecordingButtonState();
}

class _ResumeRecordingButtonState extends ConsumerState<ResumeRecordingButton> {
  bool _busy = false;

  Future<void> _resume() async {
    if (_busy || ref.read(recordingProvider).recording) return;
    setState(() => _busy = true);
    await _start(context, ref, (recorder) => recorder.start(resume: widget.id));
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => FilledButton.icon(
    style: activityAction(context),
    onPressed: _busy || ref.watch(recordingProvider.select((status) => status.recording))
        ? null
        : _resume,
    icon: const Icon(Icons.play_arrow),
    label: Text(context.words('Resume', 'Riprendi')),
  );
}

/// Saves recording [id] as a GPX file, on the hiker's request.
Future<void> exportRecordingGpx(BuildContext context, String id) async {
  try {
    final data = await recordingGpx(id);
    if (!context.mounted) return;
    await saveFile(data, name: 'aret-$id.gpx', mimeType: 'application/gpx+xml');
  } on Exception {
    if (context.mounted) {
      _tell(context, context.words('GPX export failed.', 'Esportazione GPX non riuscita.'));
    }
  }
}

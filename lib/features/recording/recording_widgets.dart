/// Preparation, in-progress controls and dashboard for the iOS recorder.
library;

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/aret_mark.dart';
import '../../app/glass.dart';
import '../../app/language.dart';
import '../../app/minimal.dart';
import '../../app/save_file.dart';
import '../../app/settings_store.dart';
import '../map/aret_map.dart';
import '../map/map_sources.dart';
import '../map/route_flow.dart';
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

/// Asks once, at the first Start ever, whether recordings go to the account. False when the hiker
/// closed the question without answering.
Future<bool> _askSyncOnce(BuildContext context, WidgetRef ref) async {
  if (ref.read(syncTracksProvider) != null) return true;
  final sync = await showModalBottomSheet<bool>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (context) => SafeArea(
      top: false,
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(22, 0, 22, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Icon(Icons.cloud_upload_outlined, size: 46),
            const SizedBox(height: 14),
            Text(
              context.words('Save your hikes', 'Salva le tue uscite'),
              textAlign: TextAlign.center,
              style: Minimal.heading,
            ),
            const SizedBox(height: 10),
            Text(
              context.words(
                'Save hikes on ARET to find them on your other devices.',
                'Puoi salvare le escursioni su ARET e ritrovarle sugli altri dispositivi.',
              ),
              textAlign: TextAlign.center,
            ),
            const SizedBox(height: 22),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: Text(context.words('Sync with ARET', 'Sincronizza con ARET')),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => Navigator.pop(context, false),
              child: Text(context.words('Only on this device', 'Solo sul dispositivo')),
            ),
          ],
        ),
      ),
    ),
  );
  if (sync == null || !context.mounted) return false;
  await ref.read(syncTracksProvider.notifier).set(sync);
  return true;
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

    return AlertDialog(
      // Large text on a small phone
      scrollable: true,
      title: Text(context.words('Name this hike', 'Nome dell’escursione')),
      content: TextField(
        controller: _name,
        autofocus: true,
        maxLines: null,
        textCapitalization: TextCapitalization.sentences,
        textInputAction: TextInputAction.done,
        decoration: InputDecoration(errorText: problem),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => save(),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(context.words('Cancel', 'Annulla')),
        ),
        FilledButton(
          onPressed: problem == null ? save : null,
          child: Text(context.words('Save', 'Salva')),
        ),
      ],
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
    if (await _askSyncOnce(context, ref) && mounted) {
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
    ref.watch(userPositionProvider);
    final here = ref.read(userPositionProvider.notifier).recent;
    final away = here == null ? null : metresToRoute(here, widget.lines);
    final atRoute = away != null && away <= startReachM;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        FilledButton(
          style: Minimal.action(context, solid: true),
          onPressed: atRoute && !_busy ? () => _begin(resume) : null,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                resume == null
                    ? widget.confirm
                          ? context.words('Start recording', 'Avvia registrazione')
                          : context.words('Start', 'Inizia')
                    : context.words('Resume', 'Riprendi'),
              ),
              if (!atRoute)
                Text(
                  away == null
                      ? context.words('Waiting for position', 'In attesa della posizione')
                      : context.words(
                          'Go to the route · ${km(away)}',
                          'Avvicinati al percorso · ${km(away, italian: true)}',
                        ),
                  textAlign: TextAlign.center,
                  style: Minimal.note(context, 11),
                ),
            ],
          ),
        ),
      ],
    );
  }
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
enum RecordFlow { closed, prepare, catalogue, free, browse }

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
  void choose() => state = RecordFlow.catalogue;
  void free() => state = RecordFlow.free;
  void close() => state = RecordFlow.closed;
}

/// A selected catalogue entry and its existing start control.
typedef RecordingChoice = ({String title, num length, num? ascent, int? minutes, Widget start});

/// Prepare a hike, or display the existing session inline.
class RecordButton extends ConsumerStatefulWidget {
  const RecordButton({super.key, this.choice});
  final RecordingChoice? choice;

  @override
  ConsumerState<RecordButton> createState() => _RecordButtonState();
}

class _RecordButtonState extends ConsumerState<RecordButton> {
  bool _busy = false;
  late final Timer _clock;
  late final AppLifecycleListener _lifecycle;
  List<RecordedFix>? _lastFixes;
  late HikeStats _stats;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(onResume: () => ref.invalidate(locationAccessProvider));
    // Refresh elapsed time independently of the five-metre fix interval.
    _clock = Timer.periodic(const Duration(seconds: 1), (_) {
      setState(() {});
    });
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    _clock.cancel();
    super.dispose();
  }

  Future<void> _begin() async {
    if (_busy || ref.read(recordingProvider).recording) return;
    setState(() => _busy = true);
    if (await _askSyncOnce(context, ref) && mounted) {
      final title = freeRecordingTitle(DateTime.now(), italian: context.italian);
      await _start(context, ref, (recorder) => recorder.start(title: title));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(freeRecordingSupportedProvider)) return const SizedBox.shrink();
    final status = ref.watch(recordingProvider);
    final scheme = Theme.of(context).colorScheme;
    if (!status.recording) {
      final paused = ref.watch(pausedHikeProvider);
      if (paused != null) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              context.words('Paused · saved on this iPhone', 'In pausa · salvata su questo iPhone'),
              style: Minimal.label,
            ),
            Row(
              children: [
                Expanded(child: ResumeRecordingButton(id: paused)),
                IconButton(
                  tooltip: context.words(
                    'Dismiss and resume later in Activities',
                    'Chiudi e riprendi da Attività',
                  ),
                  onPressed: () => ref.read(recordingProvider.notifier).dismissPause(),
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
          ],
        );
      }
      final flow = ref.read(recordFlowProvider.notifier);
      final choice = widget.choice;
      ref.watch(userPositionProvider);
      final access = ref.watch(locationAccessProvider).value;
      final ready = access == 'allowed' && ref.read(userPositionProvider.notifier).recent != null;
      final unavailable = access == 'permission' || access == 'accuracy' || access == 'unavailable';
      final gps = ready
          ? context.words('GPS ready', 'GPS pronto')
          : unavailable
          ? context.words('GPS unavailable', 'GPS non disponibile')
          : context.words('Acquiring GPS', 'GPS in acquisizione');
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  context.words('Record a hike', 'Registra un’escursione'),
                  style: Minimal.heading.copyWith(fontSize: 21),
                ),
              ),
              IconButton(
                tooltip: context.words('Close', 'Chiudi'),
                onPressed: flow.close,
                icon: const Icon(Icons.close),
              ),
            ],
          ),
          Row(
            children: [
              Icon(
                ready
                    ? Icons.check_circle
                    : unavailable
                    ? Icons.gps_off
                    : Icons.gps_not_fixed,
                size: 19,
                color: scheme.primary,
              ),
              const SizedBox(width: 6),
              Expanded(child: Text(gps)),
            ],
          ),
          if (unavailable) Text(_errorMessage(context, access), style: Minimal.note(context)),
          const SizedBox(height: 10),
          Container(
            decoration: BoxDecoration(
              border: Border.all(color: scheme.primary),
              borderRadius: BorderRadius.circular(14),
              color: scheme.primary.withValues(alpha: .07),
            ),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
            child: Row(
              children: [
                if (choice == null) const Icon(Icons.route_outlined) else const AretMark(size: 30),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        choice?.title ?? context.words('Free recording', 'Registrazione libera'),
                        style: Minimal.label,
                      ),
                      Text(
                        choice == null
                            ? context.words(
                                'Record without a route',
                                'Registra il tuo percorso senza itinerario',
                              )
                            : [
                                km(choice.length, italian: context.italian),
                                if (choice.ascent case final a?) '+${metresText(a)}',
                                if (choice.minutes case final m?) hoursMinutes(m),
                              ].join(' · '),
                        style: Minimal.note(context),
                      ),
                    ],
                  ),
                ),
                if (choice == null)
                  Icon(Icons.radio_button_checked, color: scheme.primary)
                else
                  TextButton(
                    onPressed: flow.choose,
                    child: Text(context.words('Change', 'Modifica')),
                  ),
              ],
            ),
          ),
          if (choice == null)
            ListTile(
              contentPadding: const EdgeInsets.symmetric(horizontal: 10),
              leading: const Icon(Icons.signpost_outlined),
              title: Text(
                context.words('Follow a route', 'Segui un itinerario'),
                style: Minimal.label,
              ),
              subtitle: Text(
                context.words('Choose from the catalogue', 'Scegli un itinerario dal catalogo'),
                style: Minimal.note(context),
              ),
              trailing: const Icon(Icons.chevron_right),
              onTap: flow.choose,
            )
          else
            TextButton(
              onPressed: flow.free,
              child: Text(context.words('Free recording', 'Registrazione libera')),
            ),
          choice?.start ??
              FilledButton(
                style: Minimal.action(context, solid: true),
                onPressed: _busy || unavailable ? null : _begin,
                child: Text(context.words('Start recording', 'Avvia registrazione')),
              ),
        ],
      );
    }
    final fixes = switch (status.id) {
      final id? => ref.watch(recordedFixesProvider(id)),
      null => const <RecordedFix>[],
    };
    final elapsed = fixes.isEmpty ? Duration.zero : DateTime.now().difference(fixes.first.time);
    if (!identical(fixes, _lastFixes)) {
      _lastFixes = fixes;
      _stats = HikeStats.of(fixes);
    }
    final stats = _stats;
    final waiting = fixes.isEmpty;
    final pause = OutlinedButton.icon(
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
    final finish = IgnorePointer(ignoring: _busy, child: const StopRecordingButton(compact: true));
    return Glass(
      radius: 22,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            InkWell(
              onTap: () => _dashboard(context),
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 48),
                child: Row(
                  children: [
                    Icon(Icons.circle, size: 12, color: scheme.primary),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Text(
                        waiting
                            ? context.words('Waiting for GPS', 'In attesa del GPS')
                            : context.words('Recording in progress', 'Registrazione in corso'),
                        style: Minimal.label,
                      ),
                    ),
                    const Icon(Icons.expand_more),
                  ],
                ),
              ),
            ),
            MetricStrip(
              center: true,
              compact: true,
              icons: const [
                Icons.timer_outlined,
                Icons.route_outlined,
                Icons.north_east,
                Icons.terrain_outlined,
              ],
              items: [
                (
                  elapsed.inHours == 0
                      ? '00:${stopwatch(elapsed).padLeft(5, '0')}'
                      : stopwatch(elapsed),
                  context.words('Time', 'Tempo'),
                ),
                (
                  waiting ? '—' : km(stats.distanceM, italian: context.italian),
                  context.words('Distance', 'Distanza'),
                ),
                (
                  stats.highestM == null ? '—' : '+${metresText(stats.ascentM)}',
                  context.words('Ascent', 'Salita'),
                ),
                (
                  switch (fixes.lastOrNull?.elevation) {
                    final elevation? => metresText(elevation),
                    null => '—',
                  },
                  context.words('Altitude', 'Quota'),
                ),
              ],
            ),
            const SizedBox(height: 8),
            LayoutBuilder(
              builder: (context, box) => box.maxWidth < MediaQuery.textScalerOf(context).scale(270)
                  ? Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [pause, finish],
                    )
                  : Row(
                      children: [
                        Expanded(child: pause),
                        const SizedBox(width: 8),
                        Expanded(child: finish),
                      ],
                    ),
            ),
          ],
        ),
      ),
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
    if (await _askSyncOnce(context, ref) && mounted) {
      await _start(context, ref, (recorder) => recorder.start(resume: widget.id));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => FilledButton.icon(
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

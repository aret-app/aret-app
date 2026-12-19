/// iOS-only recording controls (started from a route's panel at its start) and the local recordings
/// section of Activities.
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/api_errors.dart';
import '../../app/language.dart';
import '../../app/save_file.dart';
import '../map/route_flow.dart';
import '../route/format.dart';
import '../weather/time_format.dart';
import 'breaks.dart';
import 'free_recording.dart';
import 'position.dart';
import 'sync_consent.dart';
import 'track_sync.dart';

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
  final sync = await showDialog<bool>(
    context: context,
    builder: (context) => AlertDialog(
      scrollable: true,
      title: Text(
        context.words('Save hikes to your account?', 'Salvare le escursioni sul tuo account?'),
      ),
      content: Text(
        context.words(
          'They sync automatically when there is signal.',
          'Si sincronizzano automaticamente quando c’è segnale.',
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context, false),
          child: Text(context.words('No', 'No')),
        ),
        TextButton(
          onPressed: () => Navigator.pop(context, true),
          child: Text(context.words('Yes', 'Sì')),
        ),
      ],
    ),
  );
  if (sync == null) return false;
  await ref.read(syncTracksProvider.notifier).set(sync);
  return true;
}

/// Asks whether the hike is completed; [suggested] is the answer shown as the main action. Null
/// when the hiker closed the dialog (keep recording).
Future<bool?> askCompleted(BuildContext context, {required bool suggested}) => showDialog<bool>(
  context: context,
  builder: (context) {
    Widget choice(bool completed, String label) => completed == suggested
        ? FilledButton(onPressed: () => Navigator.pop(context, completed), child: Text(label))
        : TextButton(onPressed: () => Navigator.pop(context, completed), child: Text(label));
    return AlertDialog(
      // Large text on a small phone
      scrollable: true,
      title: Text(context.words('Hike completed?', 'Escursione completata?')),
      actions: [
        choice(false, context.words('I’ll resume later', 'Riprendo più tardi')),
        choice(true, context.words('Yes, completed', 'Sì, completata')),
      ],
    );
  },
);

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

/// Asks whether the hike is completed (suggesting yes near the route's end), stops the recorder
/// and tells the hiker what happened.
Future<void> _stop(BuildContext context, WidgetRef ref) async {
  final completed = await askCompleted(
    context,
    suggested: suggestCompleted(
      ref.read(userPositionProvider),
      ref.read(recordingProvider).end,
      reachM: startReachM,
    ),
  );
  if (completed == null || !context.mounted) return;
  try {
    final saved = await ref.read(recordingProvider.notifier).stop(completed: completed);
    if (!context.mounted) return;
    _tell(
      context,
      saved == 0
          ? context.words('No GPS points saved.', 'Nessun punto GPS salvato.')
          : context.words(
              'Saved on this iPhone. Open Activities to see it.',
              'Salvata su questo iPhone. La trovi in Attività.',
            ),
    );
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
  const StopRecordingButton({super.key});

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
              setState(() => _busy = true);
              await _stop(context, ref);
              if (mounted) setState(() => _busy = false);
            },
      icon: const Icon(Icons.stop),
      label: Text(_stopLabel(context, ref.watch(recordingProvider))),
    ),
  );
}

/// In a route's panel: starts recording once the hiker is within [startReachM] of the route's
/// [lines], anywhere along it, or resumes the route's recording the hiker stopped to finish later;
/// until then it shows how far the route is. While recording it stops it.
class StartRecordingButton extends ConsumerStatefulWidget {
  const StartRecordingButton({
    super.key,
    required this.lines,
    required this.route,
    required this.title,
    this.loop = false,
  });

  /// The route's lines, in walking order.
  final List<List<LatLng>> lines;

  /// Which route this is, kept with the recording.
  final RecordingRoute route;

  /// The route's title, kept with the recording.
  final String title;

  /// Whether the hike ends where it started (a loop or an out-and-back): else at the last point.
  final bool loop;

  @override
  ConsumerState<StartRecordingButton> createState() => _StartRecordingButtonState();
}

class _StartRecordingButtonState extends ConsumerState<StartRecordingButton> {
  bool _busy = false;

  Future<void> _begin(LocalRecording? resume) async {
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
                title: widget.title,
                end: lines.isEmpty ? null : (widget.loop ? lines.first.first : lines.last.last),
                loop: widget.loop,
              ),
      );
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(freeRecordingSupportedProvider)) return const SizedBox.shrink();
    if (ref.watch(recordingProvider.select((status) => status.recording))) {
      return const StopRecordingButton();
    }
    final resume = ref.watch(resumableRecordingProvider(widget.route));
    final here = ref.watch(userPositionProvider);
    final away = here == null ? null : metresToRoute(here, widget.lines);
    final atRoute = away != null && away <= startReachM;
    return SizedBox(
      width: double.infinity,
      child: FilledButton.icon(
        onPressed: atRoute && !_busy ? () => _begin(resume) : null,
        icon: Icon(resume == null ? Icons.fiber_manual_record : Icons.play_arrow),
        label: Text(switch (away) {
          null when resume != null => context.words(
            'Resume · waiting for position',
            'Riprendi · in attesa della posizione',
          ),
          null => context.words(
            'Start · waiting for position',
            'Inizia · in attesa della posizione',
          ),
          _ when atRoute =>
            resume == null ? context.words('Start', 'Inizia') : context.words('Resume', 'Riprendi'),
          final metres => context.words(
            'Go to the route · ${km(metres, italian: false)}',
            'Avvicinati al percorso · ${km(metres, italian: true)}',
          ),
        }),
      ),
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

/// Whether recording [id] (with [points] fixes; [completed] once stopped) is on the account.
class _SyncText extends ConsumerWidget {
  const _SyncText({required this.id, required this.points, this.completed});

  final String id;
  final int points;
  final bool? completed;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    ref.watch(trackSyncProvider);
    if (ref.watch(syncTracksProvider) != true) {
      return Text(context.words('On this phone', 'Sul telefono'));
    }
    final status = ref
        .read(trackSyncProvider.notifier)
        .statusOf(id, points: points, completed: completed);
    if (status.error case final error?) {
      final detail = describeApiError(error, italian: context.italian);
      return Text(
        context.words('Not synced: $detail', 'Non sincronizzata: $detail'),
        style: TextStyle(color: Theme.of(context).colorScheme.error),
      );
    }
    return Text(switch (status) {
      (synced: true, pending: _, error: _) => context.words('Synced', 'Sincronizzata'),
      (pending: 0, synced: _, error: _) => context.words(
        'Waiting for network',
        'In attesa di rete',
      ),
      (:final pending, synced: _, error: _) => context.words(
        'Waiting for network · $pending points',
        'In attesa di rete · $pending punti',
      ),
    });
  }
}

/// The running recording, at the top of Activities, with its stop button.
class _CurrentRecording extends ConsumerWidget {
  const _CurrentRecording();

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
            if (status.id case final id?) ...[
              _BreaksText(id: id),
              _SyncText(id: id, points: status.points),
            ],
            const SizedBox(height: 8),
            const StopRecordingButton(),
          ],
        ),
      ),
    );
  }
}

/// Private recordings, visible before sign-in or remote track loading.
class LocalRecordingsPanel extends ConsumerWidget {
  const LocalRecordingsPanel({super.key});

  Future<void> _export(BuildContext context, LocalRecording recording) async {
    try {
      final data = await recordingGpx(recording.id);
      if (!context.mounted) return;
      await saveFile(data, name: 'aret-${recording.id}.gpx', mimeType: 'application/gpx+xml');
    } on Exception {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(context.words('GPX export failed.', 'Esportazione GPX non riuscita.')),
          ),
        );
      }
    }
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, LocalRecording recording) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.words('Delete this recording?', 'Eliminare questa registrazione?')),
        content: Text(context.words('This cannot be undone.', 'Non potrai recuperarla.')),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: Text(context.words('Cancel', 'Annulla')),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(context.words('Delete', 'Elimina')),
          ),
        ],
      ),
    );
    if (confirmed != true || !context.mounted) return;
    try {
      await deleteRecording(recording.id);
      if (context.mounted) ref.invalidate(localRecordingsProvider);
    } on Exception {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(context.words('Delete failed.', 'Eliminazione non riuscita.'))),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(freeRecordingSupportedProvider)) return const SizedBox.shrink();
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Semantics(
          header: true,
          child: Text(
            context.words('On this iPhone', 'Su questo iPhone'),
            style: theme.textTheme.titleLarge,
          ),
        ),
        const SizedBox(height: 8),
        const _CurrentRecording(),
        switch (ref.watch(localRecordingsProvider)) {
          AsyncData(:final value) when value.isEmpty => Text(
            context.words(
              'Open a route and tap Start when you are on it.',
              'Apri un percorso e tocca Inizia quando ci sei sopra.',
            ),
          ),
          AsyncData(:final value) => Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final item in value)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(item.title ?? dayAndClock(item.started, italian: context.italian)),
                  subtitle: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (!item.completed)
                        Text(
                          context.words('To resume', 'Da riprendere'),
                          style: TextStyle(color: Theme.of(context).colorScheme.primary),
                        ),
                      Text(
                        [
                          if (item.title != null)
                            dayAndClock(item.started, italian: context.italian),
                          context.words('${item.points} GPS points', '${item.points} punti GPS'),
                          '${item.elapsed.inMinutes} min',
                        ].join(' · '),
                      ),
                      _BreaksText(id: item.id),
                      _SyncText(id: item.id, points: item.points, completed: item.completed),
                    ],
                  ),
                  trailing: PopupMenuButton<String>(
                    tooltip: context.words('Recording actions', 'Azioni registrazione'),
                    onSelected: (action) =>
                        action == 'export' ? _export(context, item) : _delete(context, ref, item),
                    itemBuilder: (context) => [
                      PopupMenuItem(
                        value: 'export',
                        child: Text(context.words('Export GPX', 'Esporta GPX')),
                      ),
                      PopupMenuItem(
                        value: 'delete',
                        child: Text(context.words('Delete', 'Elimina')),
                      ),
                    ],
                  ),
                ),
            ],
          ),
          AsyncError() => Text(
            context.words(
              'Could not read local recordings.',
              'Impossibile leggere le registrazioni locali.',
            ),
          ),
          _ => const LinearProgressIndicator(),
        },
        const Divider(height: 32),
      ],
    );
  }
}

/// iOS-only recording controls (started from a route's panel at its start) and the local recordings
/// section of Activities.
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/language.dart';
import '../../app/save_file.dart';
import '../map/route_flow.dart';
import '../route/format.dart';
import '../weather/time_format.dart';
import 'free_recording.dart';
import 'position.dart';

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
  _ => context.words('GPS recording is unavailable.', 'La registrazione GPS non è disponibile.'),
};

/// How close to a route a recording can begin, anywhere along it (a hiker may join it from a village
/// or a car park beside it): positions are often off by tens of metres.
const startReachM = 200.0;

void _tell(BuildContext context, String message) =>
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

/// Starts or stops the native recorder and tells the hiker what happened.
Future<void> _toggleRecording(
  BuildContext context,
  WidgetRef ref, {
  required bool recording,
}) async {
  final recorder = ref.read(recordingProvider.notifier);
  try {
    if (recording) {
      final saved = await recorder.stop();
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
    } else {
      await recorder.start();
    }
  } on PlatformException catch (error) {
    if (context.mounted) _tell(context, _errorMessage(context, error.code));
  } on MissingPluginException {
    if (context.mounted) _tell(context, _errorMessage(context, null));
  }
}

String _stopLabel(BuildContext context, RecordingState status) => status.points == 0
    ? context.words('Stop · waiting for GPS', 'Ferma · in attesa del GPS')
    : context.words('Stop · ${status.points} points', 'Ferma · ${status.points} punti');

/// In a route's panel: starts recording once the hiker is within [startReachM] of the [route],
/// anywhere along it; until then it shows how far the route is. While recording it stops it.
class StartRecordingButton extends ConsumerStatefulWidget {
  const StartRecordingButton({super.key, required this.route});

  /// The route's lines.
  final List<List<LatLng>> route;

  @override
  ConsumerState<StartRecordingButton> createState() => _StartRecordingButtonState();
}

class _StartRecordingButtonState extends ConsumerState<StartRecordingButton> {
  bool _busy = false;

  Future<void> _toggle(bool recording) async {
    setState(() => _busy = true);
    await _toggleRecording(context, ref, recording: recording);
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(freeRecordingSupportedProvider)) return const SizedBox.shrink();
    final status = ref.watch(recordingProvider);
    final Widget button;
    if (status.recording) {
      button = FilledButton.icon(
        onPressed: _busy ? null : () => _toggle(true),
        icon: const Icon(Icons.stop),
        label: Text(_stopLabel(context, status)),
      );
    } else {
      final here = ref.watch(userPositionProvider);
      final away = here == null ? null : metresToRoute(here, widget.route);
      final atStart = away != null && away <= startReachM;
      button = FilledButton.icon(
        onPressed: atStart && !_busy ? () => _toggle(false) : null,
        icon: const Icon(Icons.fiber_manual_record),
        label: Text(switch (away) {
          null => context.words(
            'Start · waiting for position',
            'Inizia · in attesa della posizione',
          ),
          _ when atStart => context.words('Start', 'Inizia'),
          final metres => context.words(
            'Go to the route · ${km(metres, italian: false)}',
            'Avvicinati al percorso · ${km(metres, italian: true)}',
          ),
        }),
      );
    }
    return SizedBox(width: double.infinity, child: button);
  }
}

/// On the map while a recording runs, so it can be stopped with no route panel open.
class RecordingStopBar extends ConsumerStatefulWidget {
  const RecordingStopBar({super.key});

  @override
  ConsumerState<RecordingStopBar> createState() => _RecordingStopBarState();
}

class _RecordingStopBarState extends ConsumerState<RecordingStopBar> {
  bool _busy = false;

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(freeRecordingSupportedProvider)) return const SizedBox.shrink();
    ref.listen(recordingProvider, (previous, next) {
      if (next.error != null && previous?.error != next.error) {
        _tell(context, _errorMessage(context, next.error));
      }
    });
    final status = ref.watch(recordingProvider);
    if (!status.recording) return const SizedBox.shrink();
    return FilledButton.icon(
      onPressed: _busy
          ? null
          : () async {
              setState(() => _busy = true);
              await _toggleRecording(context, ref, recording: true);
              if (mounted) setState(() => _busy = false);
            },
      icon: const Icon(Icons.stop),
      label: Text(_stopLabel(context, status)),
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
                  title: Text(dayAndClock(item.started, italian: context.italian)),
                  subtitle: Text(
                    context.words(
                      '${item.points} GPS points · ${item.elapsed.inMinutes} min',
                      '${item.points} punti GPS · ${item.elapsed.inMinutes} min',
                    ),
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

/// iOS-only recording controls and the local recordings section of Activities.
library;

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/language.dart';
import '../../app/save_file.dart';
import '../weather/time_format.dart';
import 'free_recording.dart';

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

/// The map can start or stop recording without a selected route.
class RecordButton extends ConsumerStatefulWidget {
  const RecordButton({super.key});

  @override
  ConsumerState<RecordButton> createState() => _RecordButtonState();
}

class _RecordButtonState extends ConsumerState<RecordButton> {
  bool _busy = false;

  void _tell(String message) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(message)));

  Future<void> _toggle(bool recording) async {
    setState(() => _busy = true);
    final recorder = ref.read(recordingProvider.notifier);
    try {
      if (recording) {
        final saved = await recorder.stop();
        if (!mounted) return;
        _tell(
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
      if (mounted) _tell(_errorMessage(context, error.code));
    } on MissingPluginException {
      if (mounted) _tell(_errorMessage(context, null));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!ref.watch(freeRecordingSupportedProvider)) return const SizedBox.shrink();
    final status = ref.watch(recordingProvider);
    ref.listen(recordingProvider, (previous, next) {
      if (next.error != null && previous?.error != next.error) {
        _tell(_errorMessage(context, next.error));
      }
    });
    final label = status.recording
        ? status.points == 0
              ? context.words('Stop · waiting for GPS', 'Ferma · in attesa del GPS')
              : context.words('Stop · ${status.points} points', 'Ferma · ${status.points} punti')
        : context.words('Record', 'Registra');
    return FilledButton.icon(
      onPressed: _busy ? null : () => _toggle(status.recording),
      icon: Icon(status.recording ? Icons.stop : Icons.fiber_manual_record),
      label: Text(label),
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
            context.words('Start a free recording from the map.', 'Tocca Registra sulla mappa.'),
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

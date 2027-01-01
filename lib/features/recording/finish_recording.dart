part of 'recording_widgets.dart';

typedef _Saved = ({String id, String title, int points, bool localOnly});

Future<void> _finish(BuildContext context, ProviderContainer scope) async {
  final status = scope.read(recordingProvider);
  final paused = scope
      .read(localRecordingsProvider)
      .value
      ?.where((r) => r.id == scope.read(pausedHikeProvider))
      .firstOrNull;
  final id = status.id ?? paused?.id;
  if (id == null) return;
  final router = GoRouter.maybeOf(context);
  final nav = Navigator.of(context, rootNavigator: true);
  final saved = await showModalBottomSheet<_Saved>(
    context: context,
    useRootNavigator: true,
    useSafeArea: true,
    isScrollControlled: true,
    enableDrag: false,
    showDragHandle: false,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(26)),
    ),
    builder: (_) => _FinishSheet(
      id: id,
      paused: paused,
      title:
          status.title ??
          paused?.title ??
          freeRecordingTitle(DateTime.now(), italian: context.italian),
    ),
  );
  if (saved == null || !nav.mounted) return;
  final path = await nav.push<String>(
    MaterialPageRoute(fullscreenDialog: true, builder: (_) => _Summary(saved)),
  );
  if (path != null && nav.mounted) router?.go(path);
}

class _FinishSheet extends ConsumerStatefulWidget {
  const _FinishSheet({required this.id, required this.title, this.paused});
  final LocalRecording? paused;
  final String id, title;
  @override
  ConsumerState<_FinishSheet> createState() => _FinishState();
}

class _FinishState extends ConsumerState<_FinishSheet> {
  late final name = TextEditingController(text: widget.title);
  bool busy = false;
  String? error;
  @override
  void dispose() {
    name.dispose();
    super.dispose();
  }

  Future<void> stop(bool completed, {bool empty = false}) async {
    final status = ref.read(recordingProvider);
    final paused = widget.paused;
    if (busy || (paused == null && (status.id != widget.id || empty != (status.points == 0)))) {
      return;
    }
    final localOnly = paused?.localOnly ?? ref.read(recordingProvider.notifier).localOnly;
    final title = name.text.trim();
    setState(() {
      busy = true;
      error = null;
    });
    try {
      if (paused != null) {
        final recorder = ref.read(recordingProvider.notifier);
        if (completed) {
          if (!paused.localOnly && title != paused.title) {
            await ref.read(trackSyncProvider.notifier).rename(paused.id, title, syncNow: false);
            if (!mounted) return;
          }
          await recorder.finishPaused(paused.id, title);
          if (mounted && !paused.localOnly) unawaited(ref.read(trackSyncProvider.notifier).sync());
        } else {
          recorder.dismissPause();
        }
      } else if (completed && title != status.title) {
        await ref.read(trackSyncProvider.notifier).rename(widget.id, title, syncNow: false);
        if (!mounted) return;
        if (ref.read(recordingProvider).id != widget.id) {
          Navigator.pop(context);
          return;
        }
      }
      final points =
          paused?.points ?? await ref.read(recordingProvider.notifier).stop(completed: completed);
      if (!mounted) return;
      Navigator.pop<_Saved>(
        context,
        completed && points > 0
            ? (id: widget.id, title: title, points: points, localOnly: localOnly)
            : null,
      );
      if (!completed && points > 0) {
        _tell(
          context,
          context.words(
            'Saved on this iPhone. Resume in Tracks.',
            'Salvata su questo iPhone. Riprendi da Attività.',
          ),
        );
      }
    } on Exception catch (e) {
      if (!mounted) return;
      if (paused == null && ref.read(recordingProvider).id != widget.id) {
        Navigator.pop(context);
        return;
      }
      setState(() {
        busy = false;
        error = _errorMessage(context, e is PlatformException ? e.code : null);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(recordingProvider.select((s) => s.id), (_, id) {
      if (!busy && id != widget.id && ModalRoute.of(context)?.isCurrent == true) {
        Navigator.pop(context);
      }
    });
    final status = ref.watch(recordingProvider);
    final suggested =
        status.route == null ||
        suggestCompleted(ref.watch(userPositionProvider), status.end, reachM: startReachM);
    return PopScope(
      canPop: !busy,
      child: SafeArea(
        top: false,
        child: SingleChildScrollView(
          padding: EdgeInsets.fromLTRB(18, 10, 18, 18 + MediaQuery.viewInsetsOf(context).bottom),
          child: AbsorbPointer(
            absorbing: busy,
            child: FinishPanel(
              fixes: ref.watch(recordedFixesProvider(widget.id)),
              empty: widget.paused == null && status.points == 0,
              name: name,
              suggested: suggested,
              onSave: () => stop(true),
              onLater: () => stop(false),
              onDiscard: () => stop(false, empty: true),
              onCancel: () => Navigator.pop(context),
              error: error,
              busy: busy,
            ),
          ),
        ),
      ),
    );
  }
}

Widget _button(
  BuildContext context,
  String label,
  IconData icon,
  VoidCallback? press, {
  bool primary = true,
}) {
  final colors = Theme.of(context).colorScheme;
  final style = Minimal.action(context, solid: true);
  return Padding(
    padding: const EdgeInsets.only(top: 10),
    child: FilledButton.icon(
      style: primary
          ? style
          : style.copyWith(
              backgroundColor: WidgetStatePropertyAll(
                Color.alphaBlend(colors.onSurface.withValues(alpha: .035), colors.surface),
              ),
              foregroundColor: WidgetStatePropertyAll(colors.onSurface),
              side: WidgetStatePropertyAll(BorderSide(color: colors.outlineVariant)),
            ),
      onPressed: press,
      icon: Icon(icon),
      label: Text(label, textAlign: TextAlign.center),
    ),
  );
}

Widget _badge(BuildContext context, IconData icon, Color color) => CircleAvatar(
  radius: 24,
  backgroundColor: color.withValues(alpha: .15),
  child: Icon(icon, color: color, size: 28),
);

Widget _box(BuildContext context, Widget child) => Container(
  padding: const EdgeInsets.all(14),
  decoration: BoxDecoration(
    color: Theme.of(context).colorScheme.surfaceContainerLow,
    borderRadius: BorderRadius.circular(16),
    border: Border.all(color: Theme.of(context).colorScheme.outlineVariant),
  ),
  child: child,
);

Widget _metrics(BuildContext context, List<RecordedFix> fixes) {
  final stats = HikeStats.of(fixes);
  final time = stats.moving;
  return MetricStrip(
    framed: true,
    center: true,
    items: [
      (
        fixes.isEmpty ? '—' : km(stats.distanceM, italian: context.italian),
        context.words('Distance', 'Distanza'),
      ),
      (
        fixes.where((f) => f.elevation != null).take(2).length < 2
            ? '— m'
            : '+${metresText(stats.ascentM)}',
        context.words('Ascent', 'Dislivello'),
      ),
      (
        fixes.isEmpty
            ? '—'
            : [
                time.inHours,
                time.inMinutes % 60,
                time.inSeconds % 60,
              ].map((n) => n.toString().padLeft(2, '0')).join(':'),
        context.words('Active time', 'Tempo attivo'),
      ),
    ],
  );
}

/// Edits stay in the sheet until the hiker explicitly completes the recording.
class FinishPanel extends StatelessWidget {
  const FinishPanel({
    super.key,
    required this.empty,
    required this.fixes,
    required this.name,
    required this.suggested,
    required this.onSave,
    required this.onLater,
    required this.onDiscard,
    required this.onCancel,
    this.error,
    this.busy = false,
  });
  final bool empty, suggested, busy;
  final List<RecordedFix> fixes;
  final TextEditingController name;
  final VoidCallback onSave, onLater, onDiscard, onCancel;
  final String? error;
  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final warning = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xffffbf70)
        : const Color(0xff874400);
    Widget note(String text) =>
        Text(text, textAlign: TextAlign.center, style: Minimal.note(context));
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Center(child: Container(width: 40, height: 4, color: colors.outlineVariant)),
        const SizedBox(height: 10),
        Row(
          children: [
            _badge(
              context,
              empty ? Icons.warning_amber : Icons.check,
              empty ? warning : colors.primary,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    empty
                        ? context.words('No GPS track', 'Nessuna traccia GPS')
                        : context.words('Finished?', 'Hai finito?'),
                    style: Minimal.title.copyWith(fontSize: 23, letterSpacing: -.8),
                  ),
                  Text(
                    empty
                        ? context.words(
                            'Still waiting for GPS.',
                            'La registrazione è ancora in attesa.',
                          )
                        : context.words(
                            'Choose how to finish recording.',
                            'Scegli come terminare la registrazione.',
                          ),
                    style: Minimal.note(context),
                  ),
                ],
              ),
            ),
            IconButton.filledTonal(
              style: IconButton.styleFrom(
                backgroundColor: colors.outlineVariant,
                foregroundColor: colors.onSurfaceVariant,
              ),
              tooltip: MaterialLocalizations.of(context).closeButtonTooltip,
              onPressed: onCancel,
              icon: const Icon(Icons.close, size: 18),
            ),
          ],
        ),
        const SizedBox(height: 14),
        if (busy) const LinearProgressIndicator(),
        if (error != null) Text(error!, style: TextStyle(color: colors.error)),
        if (empty) ...[
          _box(
            context,
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.location_on_outlined, color: warning),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.words('Position unavailable', 'Posizione non disponibile'),
                        style: Minimal.heading,
                      ),
                      Text(
                        context.words(
                          'No GPS points recorded. If you stop now, nothing will be saved.',
                          'Non sono stati registrati punti GPS. Se termini ora, la traccia non verrà salvata.',
                        ),
                        style: Minimal.note(context, 14),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _button(
            context,
            context.words('Continue recording', 'Continua registrazione'),
            Icons.play_arrow_outlined,
            onCancel,
          ),
          _button(
            context,
            context.words('Stop without saving', 'Termina senza salvare'),
            Icons.stop_outlined,
            onDiscard,
            primary: false,
          ),
          const SizedBox(height: 14),
          note(
            context.words(
              'No empty activity will be created.',
              'Nessuna attività vuota verrà creata.',
            ),
          ),
        ] else ...[
          _metrics(context, fixes),
          const SizedBox(height: 16),
          Text(context.words('Hike name', 'Nome escursione'), style: Minimal.label),
          const SizedBox(height: 6),
          ValueListenableBuilder(
            valueListenable: name,
            builder: (context, value, _) {
              final problem = hikeNameProblem(value.text, italian: context.italian);
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  TextField(
                    controller: name,
                    readOnly: busy,
                    textCapitalization: TextCapitalization.sentences,
                    style: Minimal.heading,
                    decoration: InputDecoration(
                      filled: true,
                      fillColor: colors.surfaceContainerLow,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
                      suffixIcon: Icon(Icons.edit_outlined, color: colors.primary),
                      helperMaxLines: 3,
                      errorMaxLines: 3,
                      helperText: context.words(
                        'You can edit it later.',
                        'Puoi modificarlo anche più tardi.',
                      ),
                      errorText: problem,
                    ),
                  ),
                  const SizedBox(height: 10),
                  _button(
                    context,
                    context.words('Save and finish', 'Salva e termina'),
                    Icons.check,
                    problem == null ? onSave : null,
                    primary: suggested,
                  ),
                ],
              );
            },
          ),
          _button(
            context,
            context.words('I’ll resume later', 'Riprendo più tardi'),
            Icons.pause,
            onLater,
            primary: !suggested,
          ),
          TextButton(
            onPressed: onCancel,
            child: Text(context.words('Continue recording', 'Continua a registrare')),
          ),
          const SizedBox(height: 12),
          note(
            context.words(
              'Your hike stays on this device.\nSync follows your settings.',
              'L’attività resta sul dispositivo.\nLa sincronizzazione segue le tue impostazioni.',
            ),
          ),
        ],
      ],
    );
  }
}

class _Summary extends ConsumerStatefulWidget {
  const _Summary(this.saved);
  final _Saved saved;
  @override
  ConsumerState<_Summary> createState() => _SummaryState();
}

class _SummaryState extends ConsumerState<_Summary> {
  late final fixes = readFixes(widget.saved.id);
  @override
  Widget build(BuildContext context) {
    final saved = widget.saved;
    final enabled = ref.watch(syncTracksProvider) == true;
    ref.watch(trackSyncProvider);
    final sync = ref.read(trackSyncProvider.notifier).savedStatus(saved.id, saved.points);
    final message = saved.localOnly
        ? context.words('Only on this device', 'Solo sul dispositivo')
        : !enabled
        ? context.words('Sync off', 'Sincronizzazione disattivata')
        : sync.error != null
        ? context.words('Sync failed', 'Sincronizzazione non riuscita')
        : sync.synced
        ? context.words('Synced', 'Sincronizzata')
        : context.words('Sync pending', 'Sincronizzazione in attesa');
    final green = Theme.of(context).brightness == Brightness.dark
        ? const Color(0xff95d5ab)
        : const Color(0xff226339);
    return Scaffold(
      body: MinimalPage(
        children: [
          Center(child: _badge(context, Icons.check, green)),
          const SizedBox(height: 8),
          Text(
            context.words('Hike saved', 'Escursione salvata'),
            textAlign: TextAlign.center,
            style: Minimal.title.copyWith(fontSize: 26, letterSpacing: -1),
          ),
          Text(
            context.words('Find your hike in Tracks.', 'La tua uscita è in Attività.'),
            textAlign: TextAlign.center,
            style: Minimal.note(context, 14),
          ),
          const SizedBox(height: 18),
          FutureBuilder(
            future: fixes,
            builder: (context, snapshot) {
              final data = snapshot.data;
              if (snapshot.connectionState != ConnectionState.done) {
                return const LinearProgressIndicator();
              }
              if (data == null || data.length != saved.points) {
                return Text(
                  context.words('Track preview unavailable.', 'Anteprima traccia non disponibile.'),
                );
              }
              final line = data.map((p) => p.position).toList();
              return Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: SizedBox(
                      height: 228,
                      child: MediaQuery.removePadding(
                        context: context,
                        removeTop: true,
                        removeBottom: true,
                        child: Stack(
                          alignment: Alignment.bottomLeft,
                          children: [
                            AretMap(
                              fixed: true,
                              radar: false,
                              onReady: (layers) async {
                                if (line.every((p) => p == line.first)) {
                                  await layers.map.moveCamera(
                                    CameraUpdate.newLatLngZoom(line.first, 14),
                                  );
                                  await layers.mark(line.first);
                                } else {
                                  await layers.showRecording(
                                    recordingLines(
                                      data,
                                      starts: ref
                                          .read(sharedPreferencesProvider)
                                          .getStringList(segmentKey(saved.id)),
                                    ),
                                    const [],
                                  );
                                  await layers.fit(line);
                                }
                              },
                            ),
                            const MapSources(includeRadar: false),
                          ],
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text(
                    saved.title,
                    style: Minimal.title.copyWith(fontSize: 22, letterSpacing: -.6),
                  ),
                  Text(
                    MaterialLocalizations.of(context).formatMediumDate(data.first.time),
                    style: Minimal.note(context, 14),
                  ),
                  const SizedBox(height: 12),
                  _metrics(context, data),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          _box(
            context,
            Row(
              children: [
                Icon(Icons.check, color: green),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        context.words('Saved on this iPhone', 'Salvata su questo iPhone'),
                        style: Minimal.heading,
                      ),
                      Text(message, style: Minimal.note(context, 13)),
                    ],
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          _button(
            context,
            context.words('View activity', 'Vedi attività'),
            Icons.show_chart,
            () => Navigator.pop(context, '/tracks/${saved.id}'),
          ),
          _button(
            context,
            context.words('Back to map', 'Torna alla mappa'),
            Icons.map_outlined,
            () => Navigator.pop(context, '/map'),
            primary: false,
          ),
        ],
      ),
    );
  }
}

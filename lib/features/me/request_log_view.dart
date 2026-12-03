/// Dev builds: the request log in the developer tools.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/language.dart';
import '../../app/request_log.dart';

/// The latest calls to the backend, newest first, with a button to clear them.
class RequestLogView extends ConsumerWidget {
  const RequestLogView({super.key});

  /// Rows shown; the log keeps more ([RequestLog.size]).
  static const shown = 50;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final log = ref.watch(requestLogProvider);
    final mono = theme.textTheme.bodySmall?.copyWith(fontFamily: 'monospace');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                context.words('Requests (${log.length})', 'Richieste (${log.length})'),
                style: theme.textTheme.titleSmall,
              ),
            ),
            TextButton(
              onPressed: log.isEmpty ? null : ref.read(requestLogProvider.notifier).clear,
              child: Text(context.words('Clear', 'Cancella')),
            ),
          ],
        ),
        if (log.isEmpty)
          Text(
            context.words('No calls yet.', 'Nessuna richiesta.'),
            style: theme.textTheme.bodySmall,
          )
        else
          for (final request in log.take(shown))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Text(
                '${_time(request.at)}  ${request.method} ${request.address} → '
                '${request.status ?? request.error} · ${request.took.inMilliseconds} ms',
                style: mono?.copyWith(color: request.ok ? null : theme.colorScheme.error),
              ),
            ),
        if (log.length > shown)
          Text(
            context.words('Showing the latest $shown.', 'Ultime $shown richieste.'),
            style: theme.textTheme.bodySmall,
          ),
      ],
    );
  }
}

/// `14:05:09`, local time: calls come seconds apart.
String _time(DateTime at) {
  final local = at.toLocal();
  return [local.hour, local.minute, local.second].map((n) => '$n'.padLeft(2, '0')).join(':');
}

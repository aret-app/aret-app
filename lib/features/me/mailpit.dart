/// Dev builds only: a shortcut to Mailpit, the local stack's mail catcher, where the emailed
/// verification and recovery codes arrive.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../app/language.dart';
import '../../app/providers.dart';

/// Mailpit's web page (port 8025) on the same host as the backend in use, so it also works from a
/// phone pointed at a Mac's address.
Uri mailpitUrl(String apiBaseUrl) => Uri.parse(apiBaseUrl).replace(port: 8025, path: '/');

/// "Open Mailpit", shown only in dev builds.
class MailpitButton extends ConsumerWidget {
  const MailpitButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (!ref.watch(appConfigProvider).isDev) return const SizedBox.shrink();
    final url = mailpitUrl(ref.watch(apiBaseUrlProvider));
    return TextButton.icon(
      onPressed: () => launchUrl(url, webOnlyWindowName: '_blank'),
      icon: const Icon(Icons.mark_email_unread_outlined),
      label: Text(
        context.words(
          'Open Mailpit (dev): the code is there',
          'Apri Mailpit (dev) per leggere il codice',
        ),
      ),
    );
  }
}

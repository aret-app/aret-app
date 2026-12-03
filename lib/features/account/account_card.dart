/// The account at the top of "Me": log in or sign up, or the signed-in account and what can be
/// done with it.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/api_errors.dart';
import '../../app/language.dart';
import '../weather/time_format.dart';
import 'account.dart';
import 'account_forms.dart';
import 'kratos.dart';

/// Signed out: log in or create an account. Signed in: the account.
class AccountCard extends ConsumerWidget {
  const AccountCard({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final account = ref.watch(accountProvider);
    return switch (account) {
      AsyncData(value: final session?) => _SignedIn(session: session),
      AsyncData() => const _SignedOut(),
      AsyncError(:final error) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '${context.words('Can\'t reach the accounts service', 'Servizio account irraggiungibile')}: ${describeApiError(error, italian: context.italian)}',
          ),
          TextButton(
            onPressed: () => ref.invalidate(accountProvider),
            child: Text(context.words('Try again', 'Riprova')),
          ),
          const _SignedOut(),
        ],
      ),
      _ => const LinearProgressIndicator(),
    };
  }
}

class _SignedOut extends StatelessWidget {
  const _SignedOut();

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(
        context.words(
          'An account keeps your tracks safe on Aret\'s server and, later, lets you share tours. '
              'The map, tours, planning and weather work without one.',
          'Un account conserva le attività sul server ARET. Mappa, escursioni, pianificazione e meteo funzionano anche senza account.',
        ),
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton(
            onPressed: () => context.go('/me/login'),
            child: Text(context.words('Log in', 'Accedi')),
          ),
          OutlinedButton(
            onPressed: () => context.go('/me/register'),
            child: Text(context.words('Create an account', 'Crea un account')),
          ),
        ],
      ),
    ],
  );
}

class _SignedIn extends ConsumerWidget {
  const _SignedIn({required this.session});

  final KratosSession session;

  Future<void> _delete(BuildContext context, WidgetRef ref) async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(context.words('Delete your account?', 'Vuoi eliminare il tuo account?')),
        content: Text(
          context.words(
            'You are signed out at once and can\'t sign in any more. Your account and all your '
                'tracks are erased after 30 days; until then, only support can restore it.',
            'La sessione viene chiusa subito. Dopo 30 giorni saranno eliminati account e attività. Prima di allora solo l’assistenza può ripristinarli.',
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(context.words('Cancel', 'Annulla')),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(context.words('Delete', 'Elimina')),
          ),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
    final italian = context.italian;
    final messenger = ScaffoldMessenger.of(context);
    final account = ref.read(accountProvider.notifier);
    try {
      DateTime? eraseAfter;
      try {
        eraseAfter = await account.deleteAccount();
      } on NeedsFreshLogin {
        if (!context.mounted || !await confirmPassword(context, ref)) return;
        eraseAfter = await account.deleteAccount();
      }
      messenger.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 10),
          content: Text(
            eraseAfter == null
                ? (italian
                      ? 'Account già eliminato.'
                      : 'Account deleted: it has already been erased.')
                : italian
                ? 'Sessione chiusa. Account e attività saranno eliminati il ${dayAndClock(eraseAfter, italian: true).split(',').first}. Prima di allora puoi chiedere il ripristino all’assistenza.'
                : 'Account deleted: you\'re signed out. It will be erased with all your tracks '
                      'on ${dayAndClock(eraseAfter).split(',').first}; until then, write to '
                      'support to restore it.',
          ),
        ),
      );
    } on Exception catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(describeApiError(error, italian: italian))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          session.username ?? context.words('(no username)', '(nessun nome utente)'),
          style: theme.textTheme.titleLarge,
        ),
        Row(
          children: [
            Flexible(child: Text(session.email)),
            const SizedBox(width: 8),
            if (session.verified)
              Chip(
                visualDensity: VisualDensity.compact,
                avatar: const Icon(Icons.verified, size: 16),
                label: Text(context.words('verified', 'verificata')),
              )
            else
              TextButton(
                onPressed: () => context.go('/me/verify'),
                child: Text(context.words('Verify email', 'Verifica email')),
              ),
          ],
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton(
              onPressed: () => context.go('/me/username'),
              child: Text(context.words('Change username', 'Cambia nome utente')),
            ),
            OutlinedButton(
              onPressed: () => context.go('/me/password'),
              child: Text(context.words('Change password', 'Cambia password')),
            ),
            FilledButton.tonal(
              onPressed: () => ref.read(accountProvider.notifier).logout(),
              child: Text(context.words('Log out', 'Esci')),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
          onPressed: () => _delete(context, ref),
          icon: const Icon(Icons.delete_forever),
          label: Text(context.words('Delete account', 'Elimina account')),
        ),
      ],
    );
  }
}

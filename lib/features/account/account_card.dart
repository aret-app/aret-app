/// The account at the top of "Me": log in or sign up, or the signed-in account and what can be
/// done with it.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/api_errors.dart';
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
          Text('Can\'t reach the accounts service: ${describeApiError(error)}'),
          TextButton(
            onPressed: () => ref.invalidate(accountProvider),
            child: const Text('Try again'),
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
      const Text(
        'An account keeps your tracks safe on Aret\'s server and, later, lets you share tours. '
        'The map, tours, planning and weather work without one.',
      ),
      const SizedBox(height: 12),
      Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          FilledButton(onPressed: () => context.go('/me/login'), child: const Text('Log in')),
          OutlinedButton(
            onPressed: () => context.go('/me/register'),
            child: const Text('Create an account'),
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
        title: const Text('Delete your account?'),
        content: const Text(
          'You are signed out at once and can\'t sign in any more. Your account and all your '
          'tracks are erased after 30 days; until then, only support can restore it.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            style: FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.error),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('Delete'),
          ),
        ],
      ),
    );
    if (sure != true || !context.mounted) return;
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
                ? 'Account deleted: it has already been erased.'
                : 'Account deleted: you\'re signed out. It will be erased with all your tracks '
                      'on ${dayAndClock(eraseAfter).split(',').first}; until then, write to '
                      'support to restore it.',
          ),
        ),
      );
    } on Exception catch (error) {
      messenger.showSnackBar(SnackBar(content: Text(describeApiError(error))));
    }
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(session.username ?? '(no username)', style: theme.textTheme.titleLarge),
        Row(
          children: [
            Flexible(child: Text(session.email)),
            const SizedBox(width: 8),
            if (session.verified)
              const Chip(
                visualDensity: VisualDensity.compact,
                avatar: Icon(Icons.verified, size: 16),
                label: Text('verified'),
              )
            else
              TextButton(
                onPressed: () => context.go('/me/verify'),
                child: const Text('Verify email'),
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
              child: const Text('Change username'),
            ),
            OutlinedButton(
              onPressed: () => context.go('/me/password'),
              child: const Text('Change password'),
            ),
            FilledButton.tonal(
              onPressed: () => ref.read(accountProvider.notifier).logout(),
              child: const Text('Log out'),
            ),
          ],
        ),
        const SizedBox(height: 8),
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: theme.colorScheme.error),
          onPressed: () => _delete(context, ref),
          icon: const Icon(Icons.delete_forever),
          label: const Text('Delete account'),
        ),
      ],
    );
  }
}

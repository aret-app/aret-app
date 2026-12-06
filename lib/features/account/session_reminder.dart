/// A login lasts 30 days (aret-backend `session.lifespan`) and isn't extended by using the app. In
/// its last week a banner asks for the password again: that extends the same login 30 days from now
/// (a Kratos refresh login) without logging out, so it doesn't end on the trail, without signal.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/language.dart';
import 'account.dart';
import 'account_forms.dart';

/// [child], with the banner above it in the login's last week.
class SessionReminder extends ConsumerWidget {
  const SessionReminder({super.key, required this.child});

  final Widget child;

  /// How long before the end the banner shows.
  static const notice = Duration(days: 7);

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final ends = ref.watch(accountProvider).value?.expiresAt;
    final soon = ends != null && ends.difference(DateTime.now()) <= notice;
    // Always the same column, so the page underneath (and any dialog on it) isn't rebuilt when the
    // banner comes or goes
    return Column(
      children: [
        if (soon)
          Material(
            child: SafeArea(
              bottom: false,
              child: MaterialBanner(
                leading: const Icon(Icons.lock_clock),
                content: Text(
                  context.words(
                    'Your login ends on ${_day(context, ends)}. Confirm your password now, while you have signal, '
                        'to keep it 30 more days.',
                    'Il tuo accesso scade il ${_day(context, ends)}. Conferma la password ora, finché hai campo, '
                        'per altri 30 giorni.',
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => confirmPassword(
                      context,
                      ref,
                      reason: context.words(
                        'Your login is extended 30 days from now.',
                        'Il tuo accesso viene esteso di 30 giorni da oggi.',
                      ),
                    ),
                    child: Text(context.words('Confirm password', 'Conferma password')),
                  ),
                ],
              ),
            ),
          ),
        Expanded(child: child),
      ],
    );
  }

  String _day(BuildContext context, DateTime ends) =>
      MaterialLocalizations.of(context).formatMediumDate(ends.toLocal());
}

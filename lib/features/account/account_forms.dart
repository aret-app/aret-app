/// The account screens: log in, sign up, verify the email, forgot password, change username or
/// password. Kratos's messages appear next to their field, or under the form.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../me/mailpit.dart';
import 'account.dart';
import 'kratos.dart';

/// A centred, narrow page with a title, for the account forms.
class AccountPage extends StatelessWidget {
  const AccountPage({super.key, required this.title, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: Text(title)),
    body: SafeArea(
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 440),
          child: ListView(padding: const EdgeInsets.all(16), children: children),
        ),
      ),
    ),
  );
}

/// A line under a form: an error in red, or good news.
class FormMessage extends StatelessWidget {
  const FormMessage(this.text, {super.key, this.good = false});

  final String? text;
  final bool good;

  @override
  Widget build(BuildContext context) {
    final text = this.text;
    if (text == null || text.isEmpty) return const SizedBox.shrink();
    final scheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Text(text, style: TextStyle(color: good ? scheme.primary : scheme.error)),
    );
  }
}

/// Runs a submission: shows progress, and Kratos's messages (or an error) when it fails.
mixin _Submitting<T extends ConsumerStatefulWidget> on ConsumerState<T> {
  bool busy = false;
  String? message;
  bool messageGood = false;
  Map<String, String> fieldErrors = const {};

  Future<void> run(Future<void> Function() task) async {
    setState(() {
      busy = true;
      message = null;
      fieldErrors = const {};
    });
    try {
      await task();
    } on KratosException catch (error) {
      show(error.result);
    } on NeedsFreshLogin {
      setState(() => message = 'For your safety this needs your password again.');
    } on Exception catch (error) {
      setState(() => message = 'Something went wrong: $error');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Shows a failed submission: field messages next to fields, the rest under the form.
  void show(KratosResult result) => setState(() {
    fieldErrors = result.fieldMessages;
    message = result.messages.isEmpty && fieldErrors.isNotEmpty
        ? null
        : result.messages.isEmpty
        ? result.summary
        : result.messages.join(' ');
    messageGood = false;
  });

  void good(String text) => setState(() {
    message = text;
    messageGood = true;
  });
}

/// Log in with email or username.
class LoginScreen extends ConsumerStatefulWidget {
  const LoginScreen({super.key});

  @override
  ConsumerState<LoginScreen> createState() => _LoginScreenState();
}

class _LoginScreenState extends ConsumerState<LoginScreen> with _Submitting {
  final _identifier = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _identifier.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() => run(() async {
    final result = await ref.read(accountProvider.notifier).login(_identifier.text, _password.text);
    if (!result.ok) return show(result);
    if (mounted) context.go('/me');
  });

  @override
  Widget build(BuildContext context) => AccountPage(
    title: 'Log in',
    children: [
      TextField(
        controller: _identifier,
        autofillHints: const [AutofillHints.username, AutofillHints.email],
        decoration: InputDecoration(
          labelText: 'Email or username',
          errorText: fieldErrors['identifier'],
        ),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _password,
        obscureText: true,
        autofillHints: const [AutofillHints.password],
        decoration: InputDecoration(labelText: 'Password', errorText: fieldErrors['password']),
        onSubmitted: (_) => _submit(),
      ),
      FormMessage(message, good: messageGood),
      const SizedBox(height: 8),
      FilledButton(onPressed: busy ? null : _submit, child: const Text('Log in')),
      TextButton(
        onPressed: () => context.push('/me/recover'),
        child: const Text('Forgot your password?'),
      ),
      TextButton(
        onPressed: () => context.pushReplacement('/me/register'),
        child: const Text('No account yet? Create one'),
      ),
    ],
  );
}

/// Create an account: email, username, password. Signs in at once; a code verifies the email.
class RegisterScreen extends ConsumerStatefulWidget {
  const RegisterScreen({super.key});

  @override
  ConsumerState<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends ConsumerState<RegisterScreen> with _Submitting {
  final _email = TextEditingController();
  final _username = TextEditingController();
  final _password = TextEditingController();

  @override
  void dispose() {
    _email.dispose();
    _username.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() => run(() async {
    final result = await ref
        .read(accountProvider.notifier)
        .register(email: _email.text, username: _username.text, password: _password.text);
    if (!result.ok) return show(result);
    if (mounted) context.go('/me/verify');
  });

  @override
  Widget build(BuildContext context) => AccountPage(
    title: 'Create an account',
    children: [
      const Text(
        'An account holds only your email address and a public username (GDPR data '
        'minimisation). Your tracks stay on your phone unless you upload them.',
      ),
      const SizedBox(height: 12),
      TextField(
        controller: _email,
        keyboardType: TextInputType.emailAddress,
        autofillHints: const [AutofillHints.email],
        decoration: InputDecoration(labelText: 'Email', errorText: fieldErrors['traits.email']),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _username,
        autofillHints: const [AutofillHints.newUsername],
        // Usernames are lowercase (ADR-0021): fold as the hiker types
        onChanged: (text) {
          final lower = text.toLowerCase();
          if (lower != text) {
            _username.value = _username.value.copyWith(text: lower);
          }
        },
        decoration: InputDecoration(
          labelText: 'Username',
          helperText: '3–30 lowercase letters, digits, dots and underscores; public',
          errorText: fieldErrors['traits.username'],
        ),
      ),
      const SizedBox(height: 8),
      TextField(
        controller: _password,
        obscureText: true,
        autofillHints: const [AutofillHints.newPassword],
        decoration: InputDecoration(labelText: 'Password', errorText: fieldErrors['password']),
        onSubmitted: (_) => _submit(),
      ),
      FormMessage(message, good: messageGood),
      const SizedBox(height: 8),
      FilledButton(onPressed: busy ? null : _submit, child: const Text('Create account')),
      TextButton(
        onPressed: () => context.pushReplacement('/me/login'),
        child: const Text('Already have an account? Log in'),
      ),
    ],
  );
}

/// Verify the email with the emailed code.
class VerifyScreen extends ConsumerStatefulWidget {
  const VerifyScreen({super.key});

  @override
  ConsumerState<VerifyScreen> createState() => _VerifyScreenState();
}

class _VerifyScreenState extends ConsumerState<VerifyScreen> with _Submitting {
  final _code = TextEditingController();

  @override
  void dispose() {
    _code.dispose();
    super.dispose();
  }

  Future<void> _submit() => run(() async {
    final result = await ref.read(accountProvider.notifier).verify(_code.text);
    if (result.state != 'passed_challenge') return show(result);
    if (mounted) context.go('/me');
  });

  Future<void> _resend() => run(() async {
    final result = await ref.read(accountProvider.notifier).sendVerificationCode();
    if (!result.ok) return show(result);
    good('A new code is on its way.');
  });

  @override
  Widget build(BuildContext context) {
    final email = ref.watch(accountProvider).value?.email ?? 'your address';
    return AccountPage(
      title: 'Verify your email',
      children: [
        Text('We sent a 6-digit code to $email. It is valid for 15 minutes.'),
        const SizedBox(height: 12),
        TextField(
          controller: _code,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          decoration: InputDecoration(labelText: 'Code', errorText: fieldErrors['code']),
          onSubmitted: (_) => _submit(),
        ),
        FormMessage(message, good: messageGood),
        const SizedBox(height: 8),
        FilledButton(onPressed: busy ? null : _submit, child: const Text('Verify')),
        TextButton(onPressed: busy ? null : _resend, child: const Text('Send a new code')),
        const MailpitButton(),
        TextButton(onPressed: () => context.go('/me'), child: const Text('Later')),
      ],
    );
  }
}

/// Forgot password: email → code → new password.
class RecoverScreen extends ConsumerStatefulWidget {
  const RecoverScreen({super.key});

  @override
  ConsumerState<RecoverScreen> createState() => _RecoverScreenState();
}

class _RecoverScreenState extends ConsumerState<RecoverScreen> with _Submitting {
  final _email = TextEditingController();
  final _code = TextEditingController();
  final _password = TextEditingController();
  KratosFlow? _flow;
  String? _settingsFlowId;

  @override
  void dispose() {
    _email.dispose();
    _code.dispose();
    _password.dispose();
    super.dispose();
  }

  Future<void> _sendCode() => run(() async {
    final (result, flow) = await ref.read(accountProvider.notifier).recoverySendCode(_email.text);
    if (flow == null) return show(result);
    setState(() => _flow = flow);
    good('If that address has an account, a code is on its way.');
  });

  Future<void> _checkCode() => run(() async {
    final flow = _flow!;
    final (result, settings) = await ref
        .read(accountProvider.notifier)
        .recoveryCheckCode(flow, _code.text);
    if (settings != null) {
      setState(() => _settingsFlowId = settings);
      return good('Code accepted: choose a new password.');
    }
    // After 5 wrong codes Kratos starts a new flow: a new code is needed
    if (result.ok && result.json['id'] != flow.id) {
      setState(() => _flow = null);
      return setState(() => message = 'Too many wrong codes: ask for a new one.');
    }
    show(result);
  });

  Future<void> _setPassword() => run(() async {
    final result = await ref
        .read(accountProvider.notifier)
        .setPassword(_password.text, settingsFlowId: _settingsFlowId);
    if (result.state != 'success') return show(result);
    if (mounted) context.go('/me');
  });

  @override
  Widget build(BuildContext context) => AccountPage(
    title: 'Forgot your password',
    children: [
      if (_flow == null) ...[
        const Text('Enter your account\'s email: we send a code to set a new password.'),
        const SizedBox(height: 12),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(labelText: 'Email', errorText: fieldErrors['email']),
          onSubmitted: (_) => _sendCode(),
        ),
        FormMessage(message, good: messageGood),
        FilledButton(onPressed: busy ? null : _sendCode, child: const Text('Send code')),
      ] else if (_settingsFlowId == null) ...[
        TextField(
          controller: _code,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          decoration: InputDecoration(labelText: 'Code', errorText: fieldErrors['code']),
          onSubmitted: (_) => _checkCode(),
        ),
        FormMessage(message, good: messageGood),
        FilledButton(onPressed: busy ? null : _checkCode, child: const Text('Check code')),
        const MailpitButton(),
        TextButton(
          onPressed: () => setState(() => _flow = null),
          child: const Text('Use another address'),
        ),
      ] else ...[
        TextField(
          controller: _password,
          obscureText: true,
          autofillHints: const [AutofillHints.newPassword],
          decoration: InputDecoration(
            labelText: 'New password',
            errorText: fieldErrors['password'],
          ),
          onSubmitted: (_) => _setPassword(),
        ),
        FormMessage(message, good: messageGood),
        const Text('Other devices will be signed out.'),
        const SizedBox(height: 8),
        FilledButton(onPressed: busy ? null : _setPassword, child: const Text('Save password')),
      ],
    ],
  );
}

/// Change the username (at most once every 30 days) or the password.
class ChangeScreen extends ConsumerStatefulWidget {
  const ChangeScreen.username({super.key}) : password = false;
  const ChangeScreen.password({super.key}) : password = true;

  /// The password, or the username.
  final bool password;

  @override
  ConsumerState<ChangeScreen> createState() => _ChangeScreenState();
}

class _ChangeScreenState extends ConsumerState<ChangeScreen> with _Submitting {
  final _value = TextEditingController();

  @override
  void dispose() {
    _value.dispose();
    super.dispose();
  }

  Future<void> _save() => run(() async {
    final account = ref.read(accountProvider.notifier);
    Future<KratosResult> attempt() =>
        widget.password ? account.setPassword(_value.text) : account.changeUsername(_value.text);
    KratosResult result;
    try {
      result = await attempt();
    } on NeedsFreshLogin {
      if (!mounted || !await confirmPassword(context, ref)) return;
      result = await attempt();
    }
    if (result.state != 'success') return show(result);
    if (mounted) context.go('/me');
  });

  @override
  Widget build(BuildContext context) => AccountPage(
    title: widget.password ? 'Change password' : 'Change username',
    children: [
      if (!widget.password)
        const Text(
          'You can change your username once every 30 days. Your old name stays reserved '
          'for 30 days, so nobody can take it at once.',
        ),
      const SizedBox(height: 12),
      TextField(
        controller: _value,
        obscureText: widget.password,
        onChanged: widget.password
            ? null
            : (text) {
                final lower = text.toLowerCase();
                if (lower != text) _value.value = _value.value.copyWith(text: lower);
              },
        decoration: InputDecoration(
          labelText: widget.password ? 'New password' : 'New username',
          errorText: fieldErrors[widget.password ? 'password' : 'traits.username'],
        ),
        onSubmitted: (_) => _save(),
      ),
      if (widget.password) const Text('Other devices will be signed out.'),
      FormMessage(message, good: messageGood),
      const SizedBox(height: 8),
      FilledButton(onPressed: busy ? null : _save, child: const Text('Save')),
    ],
  );
}

/// Asks for the password again (a "refresh" login, no logout); true when it was right.
Future<bool> confirmPassword(BuildContext context, WidgetRef ref) async {
  final password = TextEditingController();
  String? error;
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: const Text('Confirm your password'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text(
              'For your safety this needs a recent login: you entered your password more '
              'than 15 minutes ago.',
            ),
            TextField(
              controller: password,
              obscureText: true,
              autofocus: true,
              decoration: InputDecoration(labelText: 'Password', errorText: error),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('Cancel'),
          ),
          FilledButton(
            onPressed: () async {
              final account = ref.read(accountProvider);
              final identifier = account.value?.email ?? '';
              final result = await ref
                  .read(accountProvider.notifier)
                  .login(identifier, password.text, refresh: true);
              if (!context.mounted) return;
              if (result.ok) {
                Navigator.of(context).pop(true);
              } else {
                setState(() => error = result.summary);
              }
            },
            child: const Text('Confirm'),
          ),
        ],
      ),
    ),
  );
  password.dispose();
  return confirmed ?? false;
}

/// The account screens: log in, sign up, verify the email, forgot password, change username or
/// password. Kratos's messages appear next to their field, or under the form.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/api_errors.dart';
import '../../app/aret_mark.dart';
import '../../app/language.dart';
import '../../app/providers.dart';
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
      setState(
        () => message = context.words(
          'For your safety this needs your password again.',
          'Per sicurezza devi inserire di nuovo la password.',
        ),
      );
    } on Exception catch (error) {
      setState(() => message = describeApiError(error, italian: context.italian));
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// Shows a failed submission: field messages next to fields, the rest under the form.
  void show(KratosResult result) => setState(() {
    fieldErrors = result.fieldMessages;
    message = switch (result.errorId) {
      // Sign-up turned off on the server (ARET_SIGNUP_OPEN=false): the closed beta
      'self_service_flow_disabled' => context.words(
        'Aret is in a closed beta: the Aret team creates the accounts. Ask them for one.',
        'Aret è in beta chiusa: gli account li crea il team di Aret. Chiedine uno a loro.',
      ),
      _ =>
        result.messages.isEmpty && fieldErrors.isNotEmpty
            ? null
            : result.messages.isEmpty
            ? result.summary
            : result.messages.join(' '),
    };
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
    if (mounted) context.go('/map');
  });

  @override
  Widget build(BuildContext context) {
    final closedBeta = ref.watch(appConfigProvider).closedBeta;
    return AccountPage(
      title: context.words('Log in', 'Accedi'),
      children: [
        const Center(child: AretMark(size: 64)),
        Text(
          closedBeta
              ? context.words(
                  'Aret is in a closed beta: log in with the username and password you received.',
                  'Aret è in beta chiusa: accedi con il nome utente e la password che hai ricevuto.',
                )
              : context.words(
                  'Aret needs an account: log in, or create one below.',
                  'Per usare Aret serve un account: accedi, oppure creane uno qui sotto.',
                ),
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _identifier,
          autofillHints: const [AutofillHints.username, AutofillHints.email],
          decoration: InputDecoration(
            labelText: context.words('Email or username', 'Email o nome utente'),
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
        FilledButton(
          onPressed: busy ? null : _submit,
          child: Text(context.words('Log in', 'Accedi')),
        ),
        // The closed beta sends no email: the team gives a new password instead
        if (closedBeta)
          Padding(
            padding: const EdgeInsets.only(top: 12),
            child: Text(
              context.words(
                'Forgot your password? Ask the Aret team for a new one.',
                'Password dimenticata? Chiedine una nuova al team di Aret.',
              ),
            ),
          )
        else ...[
          TextButton(
            onPressed: () => context.push('/recover'),
            child: Text(context.words('Forgot your password?', 'Password dimenticata?')),
          ),
          TextButton(
            onPressed: () => context.pushReplacement('/register'),
            child: Text(
              context.words('No account yet? Create one', 'Non hai un account? Creane uno'),
            ),
          ),
        ],
        // A dev build is pointed at its backend (e.g. the home server) before anyone can log in
        if (ref.watch(appConfigProvider).isDev)
          TextButton(
            onPressed: () => context.push('/dev'),
            child: Text(context.words('Developer tools', 'Strumenti per sviluppatori')),
          ),
      ],
    );
  }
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
    if (mounted) context.go('/verify');
  });

  @override
  Widget build(BuildContext context) => AccountPage(
    title: context.words('Create an account', 'Crea un account'),
    children: [
      Text(
        context.words(
          'An account holds only your email address and a public username (GDPR data '
              'minimisation). Your tracks stay on your phone unless you upload them.',
          'Un account contiene solo email e nome utente pubblico. Le attività restano sul telefono finché non le carichi.',
        ),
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
        // Usernames are lowercase: fold as the hiker types
        onChanged: (text) {
          final lower = text.toLowerCase();
          if (lower != text) {
            _username.value = _username.value.copyWith(text: lower);
          }
        },
        decoration: InputDecoration(
          labelText: context.words('Username', 'Nome utente'),
          helperText: context.words(
            '3–30 lowercase letters, digits, dots and underscores; public',
            'Nome pubblico: 3–30 lettere minuscole, cifre, punti o trattini bassi',
          ),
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
      FilledButton(
        onPressed: busy ? null : _submit,
        child: Text(context.words('Create account', 'Crea account')),
      ),
      TextButton(
        onPressed: () => context.pushReplacement('/login'),
        child: Text(context.words('Already have an account? Log in', 'Hai già un account? Accedi')),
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
    if (mounted) context.go('/map');
  });

  Future<void> _resend() => run(() async {
    final result = await ref.read(accountProvider.notifier).sendVerificationCode();
    if (!mounted) return;
    if (!result.ok) return show(result);
    good(context.words('A new code is on its way.', 'È stato inviato un nuovo codice.'));
  });

  @override
  Widget build(BuildContext context) {
    final email =
        ref.watch(accountProvider).value?.email ??
        context.words('your address', 'il tuo indirizzo');
    return AccountPage(
      title: context.words('Verify your email', 'Verifica la tua email'),
      children: [
        Text(
          context.words(
            'We sent a 6-digit code to $email. It is valid for 15 minutes.',
            'Abbiamo inviato a $email un codice di 6 cifre, valido per 15 minuti.',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _code,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          decoration: InputDecoration(
            labelText: context.words('Code', 'Codice'),
            errorText: fieldErrors['code'],
          ),
          onSubmitted: (_) => _submit(),
        ),
        FormMessage(message, good: messageGood),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: busy ? null : _submit,
          child: Text(context.words('Verify', 'Verifica')),
        ),
        TextButton(
          onPressed: busy ? null : _resend,
          child: Text(context.words('Send a new code', 'Invia un nuovo codice')),
        ),
        const MailpitButton(),
        TextButton(
          onPressed: () => context.go('/map'),
          child: Text(context.words('Later', 'Più tardi')),
        ),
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
    good(
      context.words(
        'If that address has an account, a code is on its way.',
        'Se esiste un account con questo indirizzo riceverai un codice.',
      ),
    );
  });

  Future<void> _checkCode() => run(() async {
    final flow = _flow!;
    final (result, settings) = await ref
        .read(accountProvider.notifier)
        .recoveryCheckCode(flow, _code.text);
    if (settings != null) {
      setState(() => _settingsFlowId = settings);
      return good(
        context.words(
          'Code accepted: choose a new password.',
          'Codice accettato. Scegli una nuova password.',
        ),
      );
    }
    // After 5 wrong codes Kratos starts a new flow: a new code is needed
    if (result.ok && result.json['id'] != flow.id) {
      setState(() => _flow = null);
      return setState(
        () => message = context.words(
          'Too many wrong codes: ask for a new one.',
          'Troppi codici errati. Richiedi un nuovo codice.',
        ),
      );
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
    title: context.words('Forgot your password', 'Password dimenticata'),
    children: [
      if (_flow == null) ...[
        Text(
          context.words(
            'Enter your account\'s email: we send a code to set a new password.',
            'Inserisci l’email del tuo account. Riceverai un codice per impostare una nuova password.',
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _email,
          keyboardType: TextInputType.emailAddress,
          decoration: InputDecoration(labelText: 'Email', errorText: fieldErrors['email']),
          onSubmitted: (_) => _sendCode(),
        ),
        FormMessage(message, good: messageGood),
        FilledButton(
          onPressed: busy ? null : _sendCode,
          child: Text(context.words('Send code', 'Invia codice')),
        ),
      ] else if (_settingsFlowId == null) ...[
        TextField(
          controller: _code,
          keyboardType: TextInputType.number,
          autofillHints: const [AutofillHints.oneTimeCode],
          decoration: InputDecoration(
            labelText: context.words('Code', 'Codice'),
            errorText: fieldErrors['code'],
          ),
          onSubmitted: (_) => _checkCode(),
        ),
        FormMessage(message, good: messageGood),
        FilledButton(
          onPressed: busy ? null : _checkCode,
          child: Text(context.words('Check code', 'Verifica codice')),
        ),
        const MailpitButton(),
        TextButton(
          onPressed: () => setState(() => _flow = null),
          child: Text(context.words('Use another address', 'Usa un altro indirizzo')),
        ),
      ] else ...[
        TextField(
          controller: _password,
          obscureText: true,
          autofillHints: const [AutofillHints.newPassword],
          decoration: InputDecoration(
            labelText: context.words('New password', 'Nuova password'),
            errorText: fieldErrors['password'],
          ),
          onSubmitted: (_) => _setPassword(),
        ),
        FormMessage(message, good: messageGood),
        Text(
          context.words(
            'Other devices will be signed out.',
            'La sessione verrà chiusa sugli altri dispositivi.',
          ),
        ),
        const SizedBox(height: 8),
        FilledButton(
          onPressed: busy ? null : _setPassword,
          child: Text(context.words('Save password', 'Salva password')),
        ),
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
    title: widget.password
        ? context.words('Change password', 'Cambia password')
        : context.words('Change username', 'Cambia nome utente'),
    children: [
      if (!widget.password)
        Text(
          context.words(
            'You can change your username once every 30 days. Your old name stays reserved '
                'for 30 days, so nobody can take it at once.',
            'Puoi cambiare il nome utente ogni 30 giorni. Il vecchio nome resta riservato per altri 30 giorni.',
          ),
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
          labelText: widget.password
              ? context.words('New password', 'Nuova password')
              : context.words('New username', 'Nuovo nome utente'),
          errorText: fieldErrors[widget.password ? 'password' : 'traits.username'],
        ),
        onSubmitted: (_) => _save(),
      ),
      if (widget.password)
        Text(
          context.words(
            'Other devices will be signed out.',
            'La sessione verrà chiusa sugli altri dispositivi.',
          ),
        ),
      FormMessage(message, good: messageGood),
      const SizedBox(height: 8),
      FilledButton(onPressed: busy ? null : _save, child: Text(context.words('Save', 'Salva'))),
    ],
  );
}

/// Asks for the password again (a "refresh" login, no logout); true when it was right.
Future<bool> confirmPassword(BuildContext context, WidgetRef ref, {String? reason}) async {
  final confirmed = await showDialog<bool>(
    context: context,
    builder: (_) => _ConfirmPasswordDialog(reason: reason),
  );
  return confirmed ?? false;
}

/// The password dialog: owns its field, so it's cleaned up only once the dialog is gone (its closing
/// animation still draws it).
class _ConfirmPasswordDialog extends ConsumerStatefulWidget {
  const _ConfirmPasswordDialog({this.reason});

  /// Why the password is asked for; by default, a privileged action needs a recent login.
  final String? reason;

  @override
  ConsumerState<_ConfirmPasswordDialog> createState() => _ConfirmPasswordDialogState();
}

class _ConfirmPasswordDialogState extends ConsumerState<_ConfirmPasswordDialog> {
  final _password = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _password.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final identifier = ref.read(accountProvider).value?.email ?? '';
    final result = await ref
        .read(accountProvider.notifier)
        .login(identifier, _password.text, refresh: true);
    if (!mounted) return;
    if (result.ok) {
      Navigator.of(context).pop(true);
    } else {
      setState(() => _error = result.summary);
    }
  }

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text(context.words('Confirm your password', 'Conferma la password')),
    content: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          widget.reason ??
              context.words(
                'For your safety this needs a recent login: you entered your password more '
                    'than 15 minutes ago.',
                'Per sicurezza devi accedere di nuovo: hai inserito la password più di 15 minuti fa.',
              ),
        ),
        TextField(
          controller: _password,
          obscureText: true,
          autofocus: true,
          decoration: InputDecoration(labelText: 'Password', errorText: _error),
          onSubmitted: (_) => _confirm(),
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.of(context).pop(false),
        child: Text(context.words('Cancel', 'Annulla')),
      ),
      FilledButton(onPressed: _confirm, child: Text(context.words('Confirm', 'Conferma'))),
    ],
  );
}

/// The "Me" section: the build, the backend in use and, in dev builds, developer tools.
library;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../app/api_errors.dart';
import '../../app/config.dart';
import '../../app/language.dart';
import '../../app/minimal.dart';
import '../../app/providers.dart';
import '../account/account.dart';
import '../account/account_card.dart';
import '../recording/free_recording.dart';
import '../recording/sync_consent.dart';
import 'appearance_card.dart';
import 'mailpit.dart';
import 'request_log_view.dart';

/// The backend services and their health checks, through the gateway.
const services = <(String, String)>[
  ('aret-identity', '/api/identity/health'),
  ('aret-tracks', '/api/tracks/health'),
  ('aret-places', '/api/places/health'),
  ('aret-weather', '/api/weather/health'),
];

/// The me section.
class MeScreen extends ConsumerWidget {
  const MeScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final config = ref.watch(appConfigProvider);
    final theme = Theme.of(context);
    return MinimalPage(
      children: [
        Text(context.words('Profile', 'Profilo'), style: Minimal.pageTitle),
        const SizedBox(height: 12),
        const AppearanceCard(),
        const SizedBox(height: 10),
        const Disclosure(title: 'Account', child: AccountCard()),
        Disclosure(
          title: context.words('Language', 'Lingua'),
          child: DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: ref.watch(languageProvider) ?? 'system',
            decoration: InputDecoration(labelText: context.words('Language', 'Lingua')),
            items: [
              DropdownMenuItem(value: 'system', child: Text(context.words('System', 'Sistema'))),
              const DropdownMenuItem(value: 'it', child: Text('Italiano')),
              const DropdownMenuItem(value: 'en', child: Text('English')),
            ],
            onChanged: (value) =>
                ref.read(languageProvider.notifier).select(value == 'system' ? null : value),
          ),
        ),
        Disclosure(
          title: context.words('Sync', 'Sincronizzazione'),
          child: ref.watch(freeRecordingSupportedProvider)
              ? SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(
                    context.words(
                      'Save hikes to your account',
                      'Salva le escursioni sul tuo account',
                    ),
                  ),
                  subtitle: Text(
                    context.words(
                      'They sync automatically when there is signal. Off: they stay on this phone.',
                      'Si sincronizzano automaticamente quando c’è segnale. Disattivato: restano sul telefono.',
                    ),
                  ),
                  value: ref.watch(syncTracksProvider) ?? false,
                  onChanged: ref.read(syncTracksProvider.notifier).set,
                )
              : Text(
                  context.words(
                    'Recording sync is unavailable on this device.',
                    'La sincronizzazione delle registrazioni non è disponibile su questo '
                        'dispositivo.',
                  ),
                ),
        ),
        Disclosure(
          title: context.words('Sources and credits', 'Fonti e attribuzioni'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              // Dev builds name the app again with the build below: once is enough
              if (!config.isDev) Text(config.appName, style: theme.textTheme.titleMedium),
              Text(
                context.words(
                  'Map data © OpenStreetMap contributors (ODbL), tiles in the OpenMapTiles schema; '
                      'relief TINITALY/INGV (CC BY 4.0). Aret is open source (MPL-2.0).',
                  'Dati cartografici © OpenStreetMap (ODbL), tasselli nello schema OpenMapTiles. Rilievo TINITALY/INGV (CC BY 4.0). Aret è open source (MPL-2.0).',
                ),
              ),
            ],
          ),
        ),
        if (config.isDev) ...[
          Minimal.rule,
          const SizedBox(height: 12),
          Text(config.appName, style: theme.textTheme.titleMedium),
          const SizedBox(height: 4),
          Text('Build: ${config.flavor.name} · Backend: ${ref.watch(apiBaseUrlProvider)}'),
          const SizedBox(height: 12),
          const DeveloperTools(),
        ],
      ],
    );
  }
}

/// Dev builds only: which backend to use, whether its services answer, and the calls made.
class DeveloperTools extends ConsumerStatefulWidget {
  const DeveloperTools({super.key});

  @override
  ConsumerState<DeveloperTools> createState() => _DeveloperToolsState();
}

class _DeveloperToolsState extends ConsumerState<DeveloperTools> {
  late final _address = TextEditingController(text: ref.read(apiBaseUrlProvider));
  final _status = <String, String>{};
  String? _addressError;
  bool _checking = false;

  @override
  void dispose() {
    _address.dispose();
    super.dispose();
  }

  /// The stored session belongs to the old server: never send it to another one.
  Future<void> _forgetSession() => ref.read(sessionStoreProvider).delete();

  Future<void> _save() async {
    if (normaliseBaseUrl(_address.text) == null) {
      setState(() => _addressError = 'Not an http(s) address');
      return;
    }
    await _forgetSession();
    final saved = await ref.read(apiBaseUrlProvider.notifier).set(_address.text);
    setState(() => _addressError = saved ? null : 'Not an http(s) address');
    if (saved) _address.text = ref.read(apiBaseUrlProvider);
  }

  Future<void> _reset() async {
    await _forgetSession();
    await ref.read(apiBaseUrlProvider.notifier).reset();
    setState(() {
      _address.text = ref.read(apiBaseUrlProvider);
      _addressError = null;
    });
  }

  String? _jwt;

  /// What the services would see: the JWT's expiry and login time (signature checked by them).
  Future<void> _showJwt() async {
    final token = await ref.read(accountProvider.notifier).jwt(fresh: true);
    setState(() {
      if (token == null) {
        _jwt = 'No JWT: log in first.';
        return;
      }
      final expires = jwtExpiry(token);
      _jwt =
          'JWT for aret-api, ${token.length} characters, expires '
          '${expires == null ? '?' : expires.toLocal().toString().substring(11, 19)}.';
    });
  }

  Future<void> _check() async {
    setState(() {
      _checking = true;
      _status.clear();
    });
    final italian = context.italian;
    final dio = ref.read(dioProvider);
    for (final (name, path) in services) {
      String result;
      try {
        final response = await dio.get<Map<String, Object?>>(path);
        result = 'up, v${response.data?['version'] ?? '?'}';
      } on Exception catch (error) {
        result = describeApiError(error, italian: italian);
      }
      if (!mounted) return;
      setState(() => _status[name] = result);
    }
    setState(() => _checking = false);
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          context.words('Developer tools', 'Strumenti sviluppatore'),
          style: theme.textTheme.titleMedium,
        ),
        const SizedBox(height: 8),
        TextField(
          controller: _address,
          keyboardType: TextInputType.url,
          decoration: InputDecoration(
            labelText: context.words('Backend address', 'Indirizzo del backend'),
            helperText: context.words(
              'Production: https://api.aret.dev · local stack: http://127.0.0.1:8080 '
                  '(from a phone: this Mac\'s address)',
              'Produzione: https://api.aret.dev · stack locale: http://127.0.0.1:8080 '
                  '(dal telefono usa l’indirizzo del Mac)',
            ),
            errorText: _addressError == null
                ? null
                : context.words(_addressError!, 'Indirizzo HTTP(S) non valido'),
          ),
          onSubmitted: (_) => _save(),
        ),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          children: [
            FilledButton(
              onPressed: _save,
              child: Text(context.words('Use this address', 'Usa questo indirizzo')),
            ),
            OutlinedButton(
              onPressed: _reset,
              child: Text(
                context.words('Back to the build\'s', 'Ripristina l’indirizzo predefinito'),
              ),
            ),
            OutlinedButton(
              onPressed: _checking ? null : _check,
              child: Text(context.words('Check services', 'Verifica servizi')),
            ),
          ],
        ),
        const SizedBox(height: 8),
        OutlinedButton(
          onPressed: _showJwt,
          child: Text(context.words('Session JWT', 'JWT della sessione')),
        ),
        const MailpitButton(),
        if (_jwt != null) Text(_jwt!, style: theme.textTheme.bodySmall),
        for (final (name, _) in services)
          if (_status[name] != null)
            ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: Icon(
                _status[name]!.startsWith('up') ? Icons.check_circle : Icons.error,
                color: _status[name]!.startsWith('up') ? Colors.green : theme.colorScheme.error,
              ),
              title: Text(name),
              subtitle: Text(_status[name]!),
            ),
        const SizedBox(height: 16),
        const RequestLogView(),
      ],
    );
  }
}

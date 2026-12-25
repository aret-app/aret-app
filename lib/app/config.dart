/// Build configuration: which flavour this is and where the backend lives.
///
/// Set at build time with `--dart-define-from-file=config/dev.json` (or `prod.json`).
library;

/// The two builds of the app.
enum Flavor {
  /// "Aret Dev": local stack or beta server, developer tools.
  dev,

  /// "Aret": the production backend.
  prod,
}

/// What the build was configured with.
class AppConfig {
  /// A configuration; normally [AppConfig.fromEnvironment].
  const AppConfig({
    required this.flavor,
    required this.apiBaseUrl,
    this.closedBeta = false,
    this.weatherAdvice = false,
  });

  /// Reads `ARET_FLAVOR`, `ARET_API_URL`, `ARET_CLOSED_BETA` and `ARET_WEATHER_ADVICE` given at
  /// build time. Without them (e.g. a plain `flutter run`), a dev build against the production
  /// server, sign-up open, no departure suggestion; the local stack is one address change away
  /// (Me → Developer tools).
  factory AppConfig.fromEnvironment() {
    const flavor = String.fromEnvironment('ARET_FLAVOR', defaultValue: 'dev');
    const apiBaseUrl = String.fromEnvironment('ARET_API_URL', defaultValue: production);
    const closedBeta = bool.fromEnvironment('ARET_CLOSED_BETA');
    const weatherAdvice = bool.fromEnvironment('ARET_WEATHER_ADVICE');
    return AppConfig(
      flavor: parseFlavor(flavor),
      apiBaseUrl: apiBaseUrl,
      closedBeta: closedBeta,
      weatherAdvice: weatherAdvice,
    );
  }

  /// The production server (aret-infra; reached through Cloudflare's tunnel).
  static const production = 'https://api.aret.dev';

  /// The local stack's gateway (aret-backend `compose.yaml`).
  static const localStack = 'http://127.0.0.1:8080';

  /// Which build this is.
  final Flavor flavor;

  /// The backend's gateway address, without a trailing slash; in dev builds the default for
  /// the address the developer can change in the app.
  final String apiBaseUrl;

  /// The closed beta (aret-backend README, "Closed beta"): the team creates testers' accounts and
  /// no email is sent yet, so the app offers neither sign-up nor password recovery by email.
  final bool closedBeta;

  /// The experimental departure suggestion on the route weather page
  /// (`lib/features/weather/WEATHER_POLICY.md`). Off unless the build sets it: only
  /// `config/dev.json` does, so a build without a config file never shows it.
  final bool weatherAdvice;

  /// Whether developer tools are shown.
  bool get isDev => flavor == Flavor.dev;

  /// The name shown in the app.
  String get appName => isDev ? 'Aret Dev' : 'Aret';
}

/// `dev` or `prod`; anything else is a build mistake.
Flavor parseFlavor(String name) => switch (name) {
  'dev' => Flavor.dev,
  'prod' => Flavor.prod,
  _ => throw ArgumentError.value(name, 'ARET_FLAVOR', 'expected dev or prod'),
};

/// An address without trailing slashes, or null if it isn't an http(s) URL.
String? normaliseBaseUrl(String text) {
  final trimmed = text.trim().replaceAll(RegExp(r'/+$'), '');
  final uri = Uri.tryParse(trimmed);
  if (uri == null || !uri.hasAuthority || !(uri.scheme == 'http' || uri.scheme == 'https')) {
    return null;
  }
  return trimmed;
}

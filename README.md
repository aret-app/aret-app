# Aret app

Aret's app for **iOS, Android, Wear OS, Apple Watch and the web**, built with Flutter from one codebase
([ADR-0022](https://github.com/aret-app/aret-docs/blob/main/docs/adr/0022-flutter-client.md)). It talks to
the [Aret backend](https://github.com/aret-app/aret-backend) through its gateway. Licence: MPL-2.0.

## Builds: dev and prod
| Build | Name | Backend | Config |
|---|---|---|---|
| **dev** | "Aret Dev", with a DEV ribbon | The production server `https://api.aret.dev`, changeable in **Me → Developer tools** (e.g. the local stack `http://127.0.0.1:8080`, or this Mac's address from a phone) | `config/dev.json` |
| **prod** | "Aret" | The production API, `https://api.aret.dev`, in **closed beta** (`ARET_CLOSED_BETA`): no sign-up and no password recovery by email, as the team creates testers' accounts (aret-backend README, "Closed beta") | `config/prod.json` |

Pass the config at build time: `--dart-define-from-file=config/dev.json`. Without it, a build is a dev
build against the local stack. App ids `app.aret` / `app.aret.dev` are **provisional** until the domain is
chosen; installing both side by side (native flavours) comes with the first phone builds.

## Requirements
- Flutter 3.50 (`brew install --cask flutter`); the web build needs nothing else.
- iOS: Xcode (App Store), then `sudo xcode-select -s /Applications/Xcode.app` and `brew install cocoapods`.
- Android and Wear OS: Android Studio (`brew install --cask android-studio`).
- The backend's local stack (aret-backend `docker compose up -d`) for anything beyond the map.

## Run it
The web app in a browser, against the local stack (port **5600**: the gateway accepts calls with login
cookies only from `http://127.0.0.1:5600`, so open that address, not `localhost`):
```bash
flutter run -d web-server --web-hostname 127.0.0.1 --web-port 5600 --dart-define-from-file=config/dev.json
```
Then open http://127.0.0.1:5600. Or `-d chrome` instead of `-d web-server` (same port and host).

## Run it on an iPhone (against the local stack on your Mac)
Free: a free Apple ID is enough to install on **your own** iPhone (the app stops opening after 7 days;
`flutter run` again reinstalls it). TestFlight and the App Store need the paid Apple Developer Program.

**On the Mac, once**
1. **Xcode.** The App Store only offers the newest Xcode, which may need a newer macOS. On macOS
   Sequoia 15.6+ use **Xcode 26.3** (the newest that runs there):
   ```bash
   brew install xcodesorg/made/xcodes && xcodes install 26.3
   ```
   ```bash
   sudo xcode-select -s /Applications/Xcode-26.3.0.app/Contents/Developer && sudo xcodebuild -runFirstLaunch
   ```
   On macOS Tahoe 26.6+, the App Store's Xcode is fine. Then the iOS platform (a few GB):
   ```bash
   xcodebuild -downloadPlatform iOS
   ```
2. **Signing:** open `ios/Runner.xcworkspace` in Xcode → *Runner* target → *Signing & Capabilities* →
   *Automatically manage signing*, *Team* → *Add Account…* (your Apple ID) → your *Personal Team*.
   **Don't commit** what this changes in `ios/Runner.xcodeproj` (your team ID, and Xcode's upgrade of the
   project format): it is personal to your Mac.

**On the iPhone, once**
3. Connect it by cable, unlock it, tap *Trust*. **Developer Mode** appears only after Xcode has seen the
   phone (*Window → Devices and Simulators*): then *Settings → Privacy & Security* → (bottom)
   *Developer Mode* → on → restart → *Turn On*. Switch it off any time in the same place.

**Every time**
4. The stack listens only on the Mac itself (`127.0.0.1:8080`). Open it to your Wi-Fi **while you test**,
   in its own terminal (stop with Ctrl+C; anyone on the same Wi-Fi can reach your dev stack meanwhile, so
   only on a trusted network):
   ```bash
   socat TCP-LISTEN:8090,fork,reuseaddr TCP:127.0.0.1:8080
   ```
5. Run it (phone connected and unlocked; `flutter devices` lists its id):
   ```bash
   flutter run -d <device id> --dart-define-from-file=config/dev.json
   ```
   This is a **debug** build: on iOS 14 and later it only runs while `flutter run` (or Xcode) launched it,
   and tapping its icon shows *"In iOS 14+, debug mode Flutter apps can only be launched from Flutter
   tooling…"*. To open it from the icon, without the Mac attached, install a **release** build (still the
   dev configuration: DEV ribbon, developer tools; no hot reload):
   ```bash
   flutter run --release -d <device id> --dart-define-from-file=config/dev.json
   ```
6. First launch: *Untrusted Developer* → *Settings → General → VPN & Device Management* → your Apple ID →
   *Trust*, then run again. Allow **local network** when asked.
7. The dev build starts on the production server. To test against the local stack instead: on a phone
   `127.0.0.1` is the phone itself, so in **Me → Developer tools** → backend address
   `http://<your Mac's Wi-Fi address>:8090`
   (`ipconfig getifaddr en0`) → *Use this address* → *Check services*. Read emailed codes in Mailpit on the
   Mac (http://127.0.0.1:8025): the bridge doesn't open Mailpit to the phone.

The dev build's `Info.plist` allows plain HTTP **only to local addresses** (`NSAllowsLocalNetworking`) and
says why it uses the local network; everything on the internet stays HTTPS. On the phone, login uses
Kratos's native flows (session token in the Keychain).

**A Mac with 8 GB of RAM** is tight for Xcode, Docker and a browser together: close the browser during the
first build, and give Colima 3 GB (`colima stop && colima start --memory 3`; the stack uses about 1 GB).

## GPS recording on iPhone

See [free GPS recording](docs/free-recording-ios.md) for permissions, local storage and the device test.

## Apple Watch

[AretWatch setup and device checks](docs/watch-phase1.md) cover the native watchOS 11+
companion, independent recording, HealthKit export and queued transfers to iPhone.

## Android testers
Android APKs are built on GitHub, never on a laptop: **Actions → android-apk → Run workflow**, then
`gh run download <run id> -n aret-apk` and send the `aret-<n>.apk` file. The tester allows "install unknown
apps" for the app they open it with. Each run's number is the version code, so a new APK installs over the
old one. Not yet on Android: GPS recording (Registra, Inizia), which is iOS code only.

Every APK is signed with the same **release key**, made once. Its secrets live in the `android-release`
environment, which only runs on `main` may use: a pushed branch can't read them. Keep the `.p12` file and its password in the
password manager: without them testers can't update, and the key will also sign Google Play uploads.

```bash
openssl req -x509 -newkey rsa:4096 -sha256 -days 10000 -nodes -subj "/CN=Aret" \
  -keyout aret.key -out aret.crt
openssl pkcs12 -export -inkey aret.key -in aret.crt -name aret -out aret-release.p12   # asks a password
base64 -i aret-release.p12 | gh secret set ANDROID_KEYSTORE --env android-release -R aret-app/aret-app
gh secret set ANDROID_KEYSTORE_PASSWORD --env android-release -R aret-app/aret-app  # same password
rm aret.key aret.crt aret-release.p12                                     # after saving the .p12
```

## Everyday commands
```bash
flutter test                  # tests
flutter analyze               # lints (analysis_options.yaml)
dart format lib/app lib/features lib/main.dart test   # format (CI checks it)
flutter build web --wasm --dart-define-from-file=config/prod.json   # production web build (WebAssembly)
```

## The API client is generated
`lib/api/generated/` is generated by [swagger_parser](https://pub.dev/packages/swagger_parser) (Dio, plain
Dart, no build step) from `api/aret.json`, a copy of the backend's OpenAPI contract. **Never edit it by
hand.** When the backend's API changes:
```bash
tool/update_api.sh          # from ../aret-backend (a local checkout)
tool/update_api.sh main     # or from aret-backend's main branch on GitHub
```
CI fails when the generated files don't match `api/aret.json`.

## Layout
```
lib/
  main.dart                 start: settings, then the app
  app/                      config (dev/prod), providers (Riverpod), router (go_router), theme, shared widgets
  features/<section>/       one folder per section: map, plan, record, me
  api/generated/            the API client (generated, never edited)
assets/map/style.json       the map style: our tiles, TINITALY relief, pre-built routes
api/aret.json               the backend's OpenAPI contract
config/                     dev and prod build settings
```

## Status
- **Done:**
  - dev/prod configuration; navigation (bottom bar on phones, side rail on wide screens);
  - the map with our tiles and place search; tap a **pre-built route** (CAI trail) for its details:
    length, difficulty, climb, highest point, times up and down, gaps in OpenStreetMap, a link to it;
  - **tours**: from a place to the tours from car parks and villages, then one tour's card;
  - **plan your own route**: points by search or picked on the map, reorder, round trip, optional
    difficulty limit;
  - the shared **route card**: stats, km per grade, elevation chart coloured by steepness that marks the
    spot on the map, climbs and descents, numbered places along the way, GPX;
  - **map layers**: relief, pre-built routes and the **rain radar** (last two hours, animated, with a
    time slider and the source's credit);
  - **rain along the way** under tour and planner cards: start time and pace, the chance of rain and
    thunderstorms where and when you get there (never a promise of dry weather; DEMO data is labelled);
  - **accounts** (Ory Kratos): sign up (email, username), verify the email with a code, log in with
    email or username, forgot password (code), change username or password, log out, delete the
    account (30-day grace period; asks for the password again when the last login is over 15 minutes
    old). Web: Kratos browser flows (session cookie, CSRF); phones: native flows (session token in the
    Keychain/Keystore). Codes arrive in Mailpit locally (http://127.0.0.1:8025);
  - developer tools (backend address, service health, session JWT, and a log of the latest calls: method,
    address, answer, time; never headers or bodies, and tokens and codes in addresses are hidden).
  - **tracks** (signed in): your hikes on Aret's server, newest first with *Load more*; a track on the
    map with its direction dots and steepness chart.
  - **free GPS recording on iPhone**: start on the map without a route, save on the phone and export
    GPX from Activities. Account sync requires consent.
- **Next:** everything the backend's test console did is here, so the console can go (aret-backend#46).
- **Spikes before relying on them (ADR-0022):** GPS recording in the background that survives the app being
  killed; offline map regions; the Apple Watch with flutter-watchos.

## Contributing
Sign off every commit (`git commit -s`, DCO). Branch and pull request for every change.

# Aret app
Aret's app for **iOS, Android and the web**, one Flutter codebase. It talks to the
[Aret backend](https://github.com/aret-app/aret-backend) through its gateway. Design:
[aret-docs/docs/design.md](https://github.com/aret-app/aret-docs/blob/main/docs/design.md). Rules for
contributors and AI agents: [CLAUDE.md](CLAUDE.md). Licence: MPL-2.0.

## Builds: dev and prod
| Build | Backend | Config |
|---|---|---|
| **dev**: "Aret Dev", DEV ribbon, developer tools, experimental departure suggestion (`ARET_WEATHER_ADVICE`) | `https://api.aret.dev`, changeable in **Me → Developer tools** (e.g. the local stack `http://127.0.0.1:8080`) | `config/dev.json` |
| **prod**: "Aret" | `https://api.aret.dev`, closed beta (`ARET_CLOSED_BETA`: no sign-up, no email recovery) | `config/prod.json` |

Pass one with `--dart-define-from-file=config/<build>.json`; without it a build is dev against the local
stack. App ids `app.aret` / `app.aret.dev` are provisional.

## Requirements
- Flutter 3.50 (`brew install --cask flutter`); the web needs nothing else.
- iOS: Xcode, then `sudo xcode-select -s /Applications/Xcode.app` and `brew install cocoapods`.
- Android: Android Studio (`brew install --cask android-studio`).
- For the local stack: aret-backend's `docker compose up -d`.

## Run it on the web
Port **5600** on `127.0.0.1`, not `localhost`: the gateway accepts login cookies only from that origin.
```bash
flutter run -d web-server --web-hostname 127.0.0.1 --web-port 5600 --dart-define-from-file=config/dev.json
```
Then open http://127.0.0.1:5600 (or `-d chrome`, same host and port).

## Run it on an iPhone
A free Apple ID installs on your own iPhone (the app stops opening after 7 days; `flutter run` again).
TestFlight and the App Store need the paid Apple Developer Program.

**On the Mac, once.**
1. Xcode. On macOS Sequoia 15.6+ the newest that runs is 26.3 (on Tahoe 26.6+ the App Store's is fine):
   ```bash
   brew install xcodesorg/made/xcodes && xcodes install 26.3
   sudo xcode-select -s /Applications/Xcode-26.3.0.app/Contents/Developer && sudo xcodebuild -runFirstLaunch
   xcodebuild -downloadPlatform iOS
   ```
2. Signing: open `ios/Runner.xcworkspace` → *Runner* → *Signing & Capabilities* → *Automatically manage
   signing* → *Team* → *Add Account…* → your *Personal Team*. **Don't commit** what this changes in
   `ios/Runner.xcodeproj`: it's personal to your Mac.

**On the iPhone, once.**
3. Connect by cable, unlock, *Trust*. After Xcode has seen it (*Window → Devices and Simulators*):
   *Settings → Privacy & Security → Developer Mode* → on → restart → *Turn On*.

**Every time.**
4. Run it (`flutter devices` lists the id). A debug build only opens from `flutter run`; a release build
   (still the dev configuration) opens from its icon without the Mac:
   ```bash
   flutter run -d <device id> --dart-define-from-file=config/dev.json
   flutter run --release -d <device id> --dart-define-from-file=config/dev.json
   ```
5. First launch: *Untrusted Developer* → *Settings → General → VPN & Device Management* → your Apple ID →
   *Trust*, then run again. Allow **local network** and location when asked.
6. The dev build starts on the production server. For the local stack, open it to your Wi-Fi while you
   test (trusted networks only; Ctrl+C to stop), then in **Me → Developer tools** set
   `http://<your Mac's Wi-Fi address>:8090` (`ipconfig getifaddr en0`) → *Use this address* → *Check
   services*. Emailed codes are in Mailpit on the Mac, http://127.0.0.1:8025.
   ```bash
   socat TCP-LISTEN:8090,fork,reuseaddr TCP:127.0.0.1:8080
   ```

The dev build's `Info.plist` allows plain HTTP only to local addresses. With 8 GB of RAM, close the browser
during the first build and give Colima 3 GB (`colima stop && colima start --memory 3`).

GPS recording (Registra, Inizia) is iOS only, in `ios/Runner/FreeRecording.swift`; check it on a real
iPhone: signed out and offline, screen locked for a few minutes, force-quit and reopen, then sync with
consent once back online.

## Android testers
APKs are built on GitHub, never on a laptop: **Actions → android-apk → Run workflow** (on `main`), then
```bash
gh run download <run id> -n aret-apk      # send the aret-<n>.apk file
```
The tester allows "install unknown apps". The run number is the version code, so a new APK installs over
the old one. No GPS recording on Android yet.

Every APK is signed with one **release key**, made once; its secrets live in the `android-release`
environment, which only runs on `main` may use. Keep the `.p12` and its password in the password manager:
without them testers can't update, and the key will also sign Google Play uploads.
```bash
openssl req -x509 -newkey rsa:4096 -sha256 -days 10000 -nodes -subj "/CN=Aret" \
  -keyout aret.key -out aret.crt
openssl pkcs12 -export -inkey aret.key -in aret.crt -name aret -out aret-release.p12   # asks a password
base64 -i aret-release.p12 | gh secret set ANDROID_KEYSTORE --env android-release -R aret-app/aret-app
gh secret set ANDROID_KEYSTORE_PASSWORD --env android-release -R aret-app/aret-app  # same password
rm aret.key aret.crt aret-release.p12                                     # after saving the .p12
```

## Checks and builds
CI (`app`, required on `main`) runs the four checks and the production web build:
```bash
dart run swagger_parser --check
dart format --output=none --set-exit-if-changed lib/app lib/features lib/main.dart test
flutter analyze
flutter test                                    # test/layout_test.dart renders every screen at five sizes
flutter build web --wasm --dart-define-from-file=config/prod.json
```

## The API client is generated
`lib/api/generated/` comes from `api/aret.json`, a copy of the backend's OpenAPI contract, through
[swagger_parser](https://pub.dev/packages/swagger_parser). **Never edit it by hand.** After a backend API
change:
```bash
tool/update_api.sh          # from ../aret-backend (a local checkout)
tool/update_api.sh main     # or from aret-backend's main on GitHub
```

## Where the code is
```
lib/main.dart             start: settings, orientation, then the app
lib/app/                  config, providers (Riverpod), router (go_router, login redirect), theme, map_with_panel (breakpoint)
lib/features/<section>/   account, map, plan, recording, route, tracks, weather, me
lib/api/generated/        the API client (generated)
ios/Runner/               native iOS code, the GPS recorder
assets/map/style.json     the map style
```

## Contributing
Branch and pull request for every change, squash merge, commits signed off (`git commit -s`).

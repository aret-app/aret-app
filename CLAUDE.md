# aret-app — rules for Claude Code and other AI assistants

Read [README.md](README.md), ADR-0022 (Flutter client) and the architecture spec
(https://github.com/aret-app/aret-docs/blob/main/docs/architecture.md) before changing code.

## Scope
This repository is the **client**. Backend code belongs in aret-backend, map data and styles in aret-maps,
documentation and ADRs in aret-docs. Never copy frontend code into the backend or the reverse.

## Dart and Flutter
- Follow **Effective Dart**; `flutter analyze` must report no issues (`analysis_options.yaml`), page width 100.
- Material comes from `package:material_ui/material_ui.dart` (Flutter 3.50), not `package:flutter/material.dart`.
- State with **Riverpod** (providers in `lib/app/providers.dart` or next to their feature), navigation with
  **go_router** (`lib/app/router.dart`). One folder per section under `lib/features/`.
- **The API client is generated** (`lib/api/generated/`): never edit it; run `tool/update_api.sh`.
- Show API failures with `describeApiError` (the problem+json `detail`).
- Doc comments (`///`) on public declarations; comments must add information.
- Web: only packages that work with WebAssembly (`package:web`, never `dart:html`).
- **Responsive:** one breakpoint, `wideLayout` (800 px, `lib/app/map_with_panel.dart`). Below it: bottom bar,
  panels in a draggable sheet over the map. From it (tablets, the web): side rail, panels beside the map.
  Phones are portrait-only (product owner, 2026-12-20: iPhone in `Info.plist`, Android phones in
  `main.dart`); iPads, Android tablets and the web rotate freely. Forms and text pages cap their width.
  `test/layout_test.dart` renders every screen at five sizes, small web windows too, with normal and
  doubled text and fails on any overflow: add new screens to it.

## Product rules (from the backend and the ADRs)
- **Numbers and data only** on route and tour cards: no generated text.
- **Weather wording is a safety rule:** "rain likely", "storm risk"; never imply it will stay dry. Rain and
  storm lines stay short ("Pioggia probabile dalle 14:20, al km 6,3"); the forecast's time goes on the
  "no rain likely" line and in the details behind (i) (product owner, 2026-12-19). Always keep the data's
  credit reachable (OpenStreetMap, TINITALY, Radar-DPC, Open-Meteo, Protezione Civile).
- **No springs or drinking water** anywhere.
- **Aret needs an account.** Signed out, every page leads to `/login` (`buildRouter`'s redirect); only
  `openWithoutLogin` (login, register, recover, verify, `/dev`) is reachable. Every API call carries the
  session JWT (`needsLogin`): a new screen needs nothing extra. Map tiles (basemap, routes, relief, radar)
  come from our API too: `AretMap` sends the login with them (a header on phones, renewed every 4 minutes;
  `loadTilesWith` on the web).
- Privacy: personal data leaves the phone only with the user's consent. Recorded hikes sync to the account
  only if the hiker said yes (asked once at the first Start, switch in Profilo). The sync runs by itself in
  the background; its state appears only on the end-of-hike summary (#60), nowhere else. Weather along a
  route uses the standard CAI pace, not a personal one.
- **Hikers are often without signal.** Only Kratos answering 401 ("no valid session") signs the app out;
  no signal, a server error or the rate limit never does. The last known account is kept in secure
  storage, so the app opens signed in without signal (`lib/features/account/account.dart`).

## Interface
The interface (Ossidiana Minimal, aret-app#37) is designed by @lorenzopieri99: layout, colours and controls
follow his merged work. Don't undo his interface choices to match an older design; raise real problems
(lost data, weather wording, privacy, accessibility) in an issue or pull request instead.

## Git
One branch and one pull request per change; **squash merge**; commits signed off (`git commit -s`). Never
force-push `main`. Screenshots for a pull request go in its description as GitHub attachments, not in the
repository.

## Checks before every pull request
```bash
dart run swagger_parser --check
dart format --output=none --set-exit-if-changed lib/app lib/features lib/main.dart test
flutter analyze
flutter test
```
Report honestly which you actually ran. Never commit secrets, signing keys or real personal tracks.

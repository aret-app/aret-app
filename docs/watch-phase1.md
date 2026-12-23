# ARET Watch Minimal · Phase 1

Related work [#56](https://github.com/aret-app/aret-app/issues/56) and [#41](https://github.com/aret-app/aret-app/issues/41).
This is the SwiftUI companion option in [ADR-0022](https://github.com/aret-app/aret-docs/blob/main/docs/adr/0022-flutter-client.md).
The former aret-ios prototype informed the outdoor workout configuration, live builder, location handling and SOS confirmation. Its route packages, mirror manager, timer and old services are outside this target.

## Install and sign

1. Install Xcode with iOS and watchOS support and the Flutter version in the README. Run `flutter pub get` at the repository root and open `ios/Runner.xcworkspace`. Flutter generates the xcconfig supplying both targets' marketing and build versions.
2. Select the same Apple developer team for Runner and AretWatch in Debug, Profile and Release. The app ID is `app.aret.aret`. Its companion is `app.aret.aret.watchkitapp`. Keep the prefix and WKCompanionAppBundleIdentifier in sync if making local changes. Enable HealthKit for the Watch identifier and regenerate provisioning profiles. Check background workout processing and location updates, and localized Health read/write and location prompts. WatchConnectivity uses the pairing. No shared keychain or separate login is needed.
3. Build Runner for the paired iPhone. Check that the archive contains Watch/AretWatch.app and that the bundle versions match. Install the companion, select AretWatch as the run scheme and select the paired Watch. The deployment floor is watchOS 11 (Series 6 and later, SE 2 and later, Ultra family with a compatible OS). Confirm the [Apple compatibility matrix](https://support.apple.com/en-ie/118490). Sensor availability differs by device and region.
4. For layout checks pair a small Watch simulator and an Ultra simulator with an iPhone simulator. Use the same schemes and compare Home, Activity and Emergency to panels 01, 03 and 05. Use only a synthetic location. English and Italian follow the ARET language preference sent from iPhone, falling back to the first supported device language and then English.

## What runs where

- Watch owns the workout started there. Record starts outdoor hiking without an itinerary, a phone connection or a backend request. Pause and resume use session state callbacks. Finish requires a paused session and confirmation. A reachable peer reporting an active session blocks another start. There is no remote start or second recorder launched on the peer. Two independent starts during a partition or before a state update cannot be mutually excluded.
- Workout write authorization is required. Denial blocks starting with an explanation. Location denial still allows the workout clock. No fixes means no ARET GPS activity. A workout may still appear in Health. Sensor read denial yields unavailable values. Only HealthKit receives an optional authorized workout route. The latest oxygen sample in the workout interval is queried once and shown with its time. Calories and step totals come from live statistics when returned. No continuous oximetry or health recommendations.
- One UUID identifies the journal, pending file, received activity and existing tracks requests. HealthKit assigns its own object identifiers. The workout carries the ARET UUID in HKMetadataKeyExternalUUID. The Watch exports once. The phone never writes a second Health workout for that transfer. General import of Apple's workouts and export of iPhone-started workouts remain open under #41.
- A protected append-only journal in Application Support, excluded from backup, checkpoints accepted samples and pause transitions. Only the unfinished tail is truncated after an interrupted write. On launch ARET attempts active HealthKit recovery. If watchOS cannot restore the session, the user can finish the saved GPS portion. A failed write requests a pause. The GPS track does not depend on a successful Health export. A crash during Health export may leave a workout without a route. ARET won't blindly recreate the workout.
- Five-metre location filter, horizontal accuracy up to 50 m, increasing timestamps and valid coordinates. Missing vertical accuracy produces no elevation. Ascent ignores changes below 3 m. Watch distance and ascent skip pause gaps. The phone and server use their existing point-based statistics and break detection, so they can differ from Watch active time and distance. No change to contracts.
- The display clock uses a one-second timeline, reduced to one minute when dimmed or paused. Stale heart rate and GPS altitude expire after 30 and 45 seconds. Background location runs only during recording. Emergency can request a foreground fix even during pause without appending it. No network polling or sample-by-sample transfers.
- The transfer schema in Shared is limited to location, optional elevation and time. Heart rate, step count, energy and oxygen are never sent through WatchConnectivity or ARET. The watch retains a pending file until iPhone acknowledges local persistence. Outstanding files are skipped. Failures retry after 60 seconds with exponential backoff up to one hour while scheduled. Activation, app foreground and reconnection recheck the disk queue. System scheduling controls actual delivery.
- The iPhone validates UUID, count, dates and coordinates, commits to the existing private-recordings directory and keeps a zero-byte receipt per UUID even after deletion. This prevents a delayed retry restoring deleted data. The local list treats tracks without route metadata as completed. Flutter refreshes Activities and runs TrackSync under the existing opt-in. Only iPhone uses authenticated appendPoints and updateTrack. With consent off or undecided the file stays local. Synced to iPhone means local receipt, independent of server upload. No credentials are shared. Health data must be managed separately in Health.
- The Offline label refers to phone-free recording. Routes is explicitly unavailable. Future route packages and alerts should use separate versioned messages alongside hikeV1. Navigation can consume accepted fixes without owning the workout. No map, route simulation, weather, haptics or polling in this phase.

## Emergency

On the Watch, SOS opens coordinates with accuracy and age or an unavailable state after 60 seconds. Only the second confirmation can request the system telephone handler for 112 where applicable. Simulator and Debug builds compile out the handoff. ARET never reports a call as completed or sends coordinates to emergency services. System support, connectivity and local numbers vary. See [Apple Emergency SOS](https://support.apple.com/en-us/108374). Never test a real call.

## Repeatable checks

```sh
xcrun swiftc ios/Shared/Hike.swift ios/WatchTests/main.swift -o "$TMPDIR/aret-watch-tests"
"$TMPDIR/aret-watch-tests"
xcodebuild -workspace ios/Runner.xcworkspace -scheme AretWatch -configuration Release -destination 'generic/platform=watchOS' CODE_SIGNING_ALLOWED=NO build
flutter build ios --release --no-codesign --dart-define-from-file=config/prod.json
```

Also run the Flutter checks in AGENTS.md and the production Wasm build. Host checks use synthetic locations and permission decisions. They exercise time, pause, recovery, offline queueing, invalid payloads, privacy, repeated import and deletion. Flutter tests cover native notification handling, UUID reuse, a missing route and upload consent.

## Physical device acceptance

- [ ] Verify paired installation and independent cold launch. Disconnect iPhone and start outdoors. Check lock, wrist down, interruptions, process recovery and a second workout taking over.
- [ ] Deny each permission independently, then re-enable. Check GPS acquisition, weak accuracy, missing elevation, heart rate expiry and no empty GPS activity. Try a full storage device.
- [ ] Pause, walk, resume and finish twice rapidly. Compare timestamps and active time. Inspect Health and Fitness for a single workout and only an authorized route.
- [ ] Reconnect after several hikes. Restart both apps around receipt. Verify one activity per UUID, no duplicate after deletion, correct language and no API upload without consent. With consent enabled check the route-free payload against a test account.
- [ ] Check VoiceOver, large type, scrolling and fixed controls on two sizes. Open SOS during home, activity and pause in Debug. Cancel and verify no call. Never confirm in Release.
- [ ] Record model, OS, start and end charge, duration, screen state, GPS reception, phone connection and sample gaps. Compare matched walks using Instruments Energy Log. There is no measured battery-life claim.

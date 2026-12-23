# Free GPS recording on iPhone

From **Map → Record**, start a walk without selecting or planning a route. ARET
asks for While Using the App and Precise Location only when starting. Tap **Stop**
on the map, then open **Activities → On this iPhone** to find the recording.
Use the menu on a recording to export GPX or delete it (with confirmation).
No login, backend, or network is needed for recording, storage, or creating GPX.
The tiles on the map are a separate feature and may be unavailable offline.

## Implementation and privacy

- `ios/Runner/FreeRecording.swift` owns the Core Location session, not a Flutter
  widget. It enables background updates during manual recording and disables
  them after Stop. The app uses the system location indicator and does not ask
  for Always permission.
- Each session has a random local id. The native recorder appends timestamped GPS
  fixes as separate JSON lines to the private Application Support directory.
  The directory is excluded from backup; the files remain accessible after
  the first unlock so capture can continue at screen lock. Valid past fixes
  survive an interrupted write. Unknown altitude is omitted, not set to zero.
- Flutter reads local summaries from the native channel and receives saved-point
  counts; it receives coordinates only in an explicitly exported GPX. Nothing is
  sent to the ARET API or uploaded automatically. A file shared by the user
  leaves the app's private storage. Deleting a local recording does not delete
  any GPX copies already shared.
- Android and web do not offer recording in this change. A force quit, OS kill
  or reboot ends the session; already persisted points can be exported on the
  next launch. This change does not add background relaunch, a local route
  preview, Watch support or server synchronization.

## Verification

`flutter test test/free_recording_test.dart` exercises the Flutter/native
contract with a fake channel: route-independent start, point counts, stop,
permission denial, visibility of the saved activity and unsupported platforms.
GitHub's Linux CI does not build the iOS target or verify real GPS behavior.

On a **physical iPhone**, use the developer build described in the README:

1. With the app signed out and Wi-Fi/cellular off, open Map, tap Record, and grant
   precise location. Walk outdoors until the saved-point count increases.
2. Lock the screen and walk for at least five minutes. Unlock, stop, and confirm
   the new activity appears while signed out. Export the GPX to Files and inspect
   timestamps during the locked interval, location points and available altitude.
3. Restart the app and confirm the track is still listed. Repeat with permission
   denied or Precise Location off to check the recovery message. Verify Stop
   ends location updates and Delete removes the local record.
4. Force-quit during a short run, then reopen. Check that the already saved
   portion remains available and that capture does not restart automatically.

## Paired Apple Watch

The device that started a hike keeps the GPS file. For phone-owned recordings,
FreeRecording publishes session revisions and handles confirmed companion actions.
For Watch-owned recordings, Runner displays peer state and imports the final GPS
file once. See [Watch architecture and pairing tests](watch-phase1.md).

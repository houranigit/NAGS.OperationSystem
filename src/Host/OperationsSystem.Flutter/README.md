# NAGS Operations for Flutter

NAGS Operations is the employee app for Android and iOS. It uses the existing Operations, Identity, MasterData, and Notifications APIs. It includes the station flight register, search and My Work, shared flights, operational forms, a durable outbox and Sync Hub. Every workflow and its verification status is tracked in the [parity checklist](PARITY.md).

The development package and bundle ID are both `com.nags.operations.flutter`. This allows side-by-side testing with the [native Android app](../OperationsSystem.Mobile/README.md). Android uses API 26 or later. iOS uses 15 or later.

## Run locally

Use Flutter 3.50.3 with its bundled Dart toolchain. Android requires the Android SDK. iOS requires Xcode on macOS. Start an emulator or simulator, or connect a configured device. See [Flutter installation](https://docs.flutter.dev/install) for platform setup.

From this folder, set `OPERATIONS_API_ORIGIN` to the reachable HTTPS origin of the Operations API, with no path. The TLS certificate must be trusted by the device. Use an active employee account for that API environment.

```sh
flutter pub get
flutter run --dart-define="API_BASE_URL=$OPERATIONS_API_ORIGIN"
```

A build with no valid origin shows a configuration screen.

### Test with the local Main API on macOS

With the [Main Docker stack](../../../docs/architecture/production-runbook.md#local-docker-compose-stack) running, start the development proxy from this folder. It serves `https://127.0.0.1:5215` and forwards requests to the Main API on `127.0.0.1:5214`.

```sh
node tool/local_api.mjs
```

Keep the proxy running while you test. It forwards the mobile sync and foreground Inbox SignalR WebSockets. It writes `local-api.json` and stores the development certificate and keys in `~/Library/Application Support/NAGS Operations Flutter/`. Flutter uses the local certificate only in debug builds targeting the proxy's loopback address.

Start the Android emulator. Use `flutter devices` to find its ID and replace `emulator-5556` below if needed. The iPhone Simulator shares the Mac's loopback connection. Run each `flutter run` command in its own terminal tab to use both at once.

```sh
"$HOME/Library/Android/sdk/platform-tools/adb" -s emulator-5556 reverse tcp:5215 tcp:5215
flutter run -d emulator-5556 --dart-define-from-file="$HOME/Library/Application Support/NAGS Operations Flutter/local-api.json"
```

```sh
flutter run -d 'iPhone 18 Pro' --dart-define-from-file="$HOME/Library/Application Support/NAGS Operations Flutter/local-api.json"
```

Keep Xcode’s default signing enabled for iPhone Simulator runs that exercise sign-in. A build made with `--no-codesign` omits the simulator Keychain entitlements that secure session storage needs.

In Android Studio, add `--dart-define-from-file` with the quoted absolute path to `local-api.json` under **Run → Edit Configurations → Additional run args**. Pick the simulator or emulator in the device selector and run the app. Repeat `adb reverse` if you restart the Android emulator. Sign in with an active employee account from the Main database.

During a debug run, use **Hot Reload** in Android Studio or press `r` in each active `flutter run` terminal after a Dart UI edit. Stop and run again after changing Kotlin, Swift, or the API configuration passed at build time. [Flutter hot reload](https://docs.flutter.dev/tools/hot-reload)

### Diagnose local sign-in

- **Server configuration required** means the build needs the `local-api.json` run argument. After a station design test, run the regular app again before signing in.
- **Could not reach the Operations server** means the app could not complete the HTTPS request. Keep the proxy and Main stack running. On Android, check `"$HOME/Library/Android/sdk/platform-tools/adb" -s "$DEVICE_ID" reverse --list` for `tcp:5215 tcp:5215`. The loopback address works on the iPhone Simulator. A physical iPhone needs an HTTPS address reachable from that phone and a certificate it trusts.
- **The email or password is incorrect** means the API received and rejected the attempt. Check that the employee account is active in the local Main database and use its credentials for this environment.

From the Mac, this checks the proxy and Main API with the same development CA the app uses.

```sh
curl --fail --silent --show-error \
  --cacert "$HOME/Library/Application Support/NAGS Operations Flutter/tls/local-api-ca.pem" \
  https://127.0.0.1:5215/health/ready
```

## Saved work and test accounts

Use a station-linked employee with the role, station, and flight assignments for the workflow you are testing. A successful Identity login does not imply permission to view or operate flights. Use disposable flight records for write and conflict tests.

An operational form reports **Saved on this device** after the outbox commits the request. The workspace and Sync Hub distinguish changes waiting to send, changes that could not sync, and changes that need review. Sync Hub also shows connection and catalog status. Reopen a pending flight or work order from Flights to edit its saved work. If a request may already have reached the server, the editor shows that the earlier save will retry first. When an authorized download is available, **Review downloaded work** lets you edit and save against that version. If the flight changes before upload, Sync Hub keeps the new edits for another review. Use **Sync now** to retry after reconnecting. Confirmed sign-out removes this account's local data, including retained drafts and unsynced work. A password change requires reauthentication and retains that account's local work.

Android WorkManager and iOS Background Tasks can retry saved operations when the OS grants background time and the device has a network connection. A background run can issue a Sync Hub review alert when the account enables it and OS permission is granted. On iOS, a run that cannot access the device-bound session retries later. Timing is managed by the OS. Open the app after force-stopping it to resume foreground synchronization and schedule any work that is still pending. [Android persistent work](https://developer.android.com/develop/background-work/background-tasks/persistent) · [Apple background processing](https://developer.apple.com/documentation/backgroundtasks/bgprocessingtask)

An eligible new AdHoc flight or Non-Flight can save planning and first work in one step. Open **Edit saved details** to correct unsent planning, or **Edit saved work** to revise work that has yet to be sent. When planning is in progress, **Add first work** keeps the original planning request. A grouped planning conflict shows **Review saved details** in Sync Hub. Compare the recorded and saved values, then use **Keep saved planning** when the record is still eligible. The app checks the version shown in the review before it sends the planning or first work.

For a registered AdHoc flight or Non-Flight, use **Open flight** or **Open work order**. The creator can correct planning in the same editor used to record first work while the record is still eligible. One Save keeps both changes on this device. Sync sends the planning change first and checks the recorded version before sending work. **Discard planning** in Sync Hub keeps the saved work. If the recorded flight has changed, the work stays available for review.

When **Compare planning** is available for a registered AdHoc save, review the recorded and saved values. The app keeps independent changes from both sides and asks which value to use when both sides changed a field to different values. **Confirm planning and first work** uses the version shown in the review and keeps the original first-work input.

After a flight's departure is recorded, you can save a new Return to Ramp behind saved work or an earlier closed return. Sync Hub shows **Waiting for earlier work to sync** until the earlier save is confirmed. Open a saved return from the flight editor to make a correction. If an upload is unresolved, the app retries that request first and retains your newer edits. If the recorded timeline or inherited media changed, review the retained return before sending the newer edits.

Credentials use platform secure storage. Drafts, outbox requests, and cached data use device-private, backup-excluded storage scoped to the API origin and account. Keep a test environment and a production environment on distinct HTTPS origins.

## Verify

```sh
flutter analyze
flutter test
flutter build apk --debug --dart-define="API_BASE_URL=$OPERATIONS_API_ORIGIN"
flutter build ios --simulator --debug --dart-define="API_BASE_URL=$OPERATIONS_API_ORIGIN"
```


For a live device smoke check, first sign in to that emulator or simulator with a development station employee who can create AdHoc entries. This check restores the saved session, opens the form, exercises required-field validation without writing a record, and opens Sync Hub. Run it once per platform from this directory.

```sh
flutter test integration_test/development_smoke_test.dart -d "$DEVICE_ID" --no-uninstall \
  --dart-define="API_BASE_URL=$OPERATIONS_API_ORIGIN"
```

The local Main proxy uses `--dart-define-from-file="$HOME/Library/Application Support/NAGS Operations Flutter/local-api.json"` in place of `API_BASE_URL`. Check [the parity checklist](PARITY.md) for coverage and remaining device scenarios.

For a repeatable design check on a dedicated emulator or simulator, run `flutter test integration_test/station_design_test.dart -d "$DEVICE_ID" --no-uninstall`. It uses synthetic station records and runs without API credentials. Add `--dart-define=SMOKE_SCREENSHOTS=true` to capture the reviewed screens in the app's private storage. The command leaves the test entry point installed under the development app ID. Run the regular debug build with the local API configuration again before signing in on that device.

## Production preparation

- Use the approved production HTTPS API origin in the release CI build. The URL is compiled into the app. The debug-only loopback CA and Android emulator port forwarding are development inputs. Keep all private keys and API credentials in the approved signing or secrets system.
- The Android release configuration currently uses the debug signing setup. Provision the Play upload key in release CI and use the existing listing's signing configuration if replacing the native app. The existing listing uses `com.nags.operations`. Check the Play App Signing certificate, package name and a version code greater than the current release before testing an upgrade. Keep the development package ID for the current builds. [Play App Signing](https://support.google.com/googleplay/android-developer/answer/9842756)
- A matching Android package and signing identity can preserve the native app's local data on update. Flutter uses different storage and cannot resume the native Room drafts, pending changes or private media. Before a rollout decision, prove an upgrade with a signed test-track build from the supported native versions. Verify either that the native outbox is drained or that an explicit migration recovers each eligible draft and media file. A fresh install loses local unsynced work. [Android app updates](https://developer.android.com/google/play/app-updates)
- Choose the production iOS bundle ID and Apple team. Provision the distribution signing certificate, profiles, and matching App Store Connect record in CI. A simulator build exercises the app without distribution signing. Smoke-test an archived build on a physical iPhone before rollout.
- Android remote alerts are opt-in at build time. Place the approved Firebase client configuration for `com.nags.operations.flutter` in `android/app/google-services.json`. Set the Gradle properties `nagsRemotePushApiOrigin` and `nagsRemotePushProjectId` to the canonical HTTPS API origin and matching Firebase project ID. CI can set them through `ORG_GRADLE_PROJECT_nagsRemotePushApiOrigin` and `ORG_GRADLE_PROJECT_nagsRemotePushProjectId`. Compile the same origin into Flutter and enable the corresponding Firebase project and credentials on the Notifications API. The app registers the active employee's Firebase Installation ID, checks permissions and account preferences before showing a system alert, and validates the alert's account and flight access before navigation. [Notifications API deployment settings](../../../docs/architecture/production-runbook.md)

### Signed iOS remote alerts

Use a separate approved Firebase project for each API environment. Register the exact iOS bundle ID, add the pinned Firebase Apple SDK 13.2.0 through Xcode Swift Package Manager, and attach the FirebaseCore and FirebaseMessaging products to Runner in the signed build workspace. Supply the matching `GoogleService-Info.plist` as a Runner resource. Set `NAGSRemotePushApiOrigin` to the same canonical HTTPS origin as Flutter's `API_BASE_URL` and `NAGSRemotePushProjectId` to the approved Firebase project. Set `FirebaseMessagingInstallationIdEnabled` to true and `FirebaseMessagingAutoInitEnabled` and `FirebaseAppDelegateProxyEnabled` to false in the signed build's Info.plist. The default Xcode project builds without those settings or Firebase resources. [Firebase Apple setup](https://firebase.google.com/docs/ios/setup) · [Firebase Messaging installation IDs](https://firebase.google.com/docs/cloud-messaging/ios/get-started)

Enable Push Notifications for the Apple App ID and signed Runner target. Use a matching provisioning profile with `aps-environment`, preserve Runner's Keychain access group, enable the **Remote notifications** background mode, and upload the approved APNs key to the corresponding Firebase project. The Notifications API sends silent APNs hints. iOS schedules background delivery and may throttle or discard hints. After a force-quit, reopen the app to resume background reception. If protected credentials are unavailable, a retained hint can be checked after the app next becomes active. The app reads the current account preferences and Inbox record before presenting a system alert. Verify signed delivery, permission changes, recipient isolation, and taps on a physical device. [Register with APNs](https://developer.apple.com/documentation/usernotifications/registering-your-app-with-apns) · [Apple background notifications](https://developer.apple.com/documentation/usernotifications/pushing-background-updates-to-your-app)

Store submission and any migration of the existing listing require a separate rollout.

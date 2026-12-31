# Crimpdeq App

A Flutter app for calibrating, testing and communicating with [Crimpdeq](https://crimpdeq.com). Use it in the browser at [app.crimpdeq.com](https://app.crimpdeq.com).

## Features

- Bluetooth Low Energy (BLE) device scanning and connection, reconnecting to the last device
  at the start, on each scan, when the connection drops and when Bluetooth turns back on,
  until you disconnect it
- Calibration support, with a check of each point's calibration-fit residual against the device calibration
- Selectable linear, quadratic or two-segment piecewise linear calibration, fitted by the firmware
  (see [Calibration models](#calibration-models)), with the calibrated range and readings outside
  it flagged
- Real-time weight measurement with min, peak force and peak rate of force development (RFD)
- Measurement reset, tare and selectable sample rate
- An automatic tare before live force, peak force and benchmarks, once the strap or grip hangs still
- A notice when the connected device stops sending readings, with a button to restart them
- Battery voltage and estimated state of charge, with a low battery warning
- Data visualization with charts
- Live force, on the Measure page: a graph of the last 15 s with the current force and the
  maximum marked, a button to reset the maximum, and the screen kept on until you finish. Each
  pull above the hold threshold is an attempt, ending when the force drops to it for 0.2 s, as
  in Frez, with its peak and time. The finished recording shows its whole graph, with every 0.1 s as its lowest and
  highest force so the peaks stay, and its attempts with the best and average. An attempt can be
  saved as the max of a hand on a grip, or ignored, which keeps its samples. It exports every
  sample as CSV (`time_s,force_kg`) through the share sheet, or as a download in a browser that
  cannot share files. Finished recordings are kept on the device, to open, export or delete
  later; the web keeps only the latest, until the page closes, and asks before a new one
  replaces it unless it was exported
- A warning on a live recording, peak or benchmark outside the calibrated range the device reports
- Training, following [OpenGrips](https://opengrips.xyz) with the Crimpdeq as the weight, on the
  navigation bar:
  - Warm-up: before climbing (Spark, then Photon) or before gripper training (a ramp on one
    tool, with a short 85% hold for heavy sessions, on by itself before a Power/Strength or
    Power workout), both hands alternating at fractions of the
    benchmarks. Each hand rests at least 15 s between its holds, usually during the other hand's
    hold, so the next hold starts when you pull. Each hold ends at its target, never at failure, with the same timer and live
    graph as a workout, and a warning with a low double beep when the force overshoots. A training warm-up ends with a
    2 min rest countdown before the workout, which the Workout page keeps counting. After a
    climbing warm-up, an optional readiness
    check pulls Photon as hard as possible with each hand; its best 5 s against the benchmark is
    stored as a readiness history, apart from benchmarks and workouts. The Readiness card also
    runs one on its own, such as after warming up on the wall
  - Workout: the next workout with its targets and a Start button, on the tool and hands of the last
    one and the suggested type, which Change Workout edits, and a full-screen timer with sound cues and the screen kept on. Each hold waits for a pull above a
    threshold (2 kg by default, set in Settings), even once its rest is over, and a live graph
    shows the last 15 s of force with the current reading and a Tare button. A workout trains one
    hand or both, each at its own benchmark: in turn (every rep of one hand, then the other) or
    alternating after each rep, where the other hand holds during each rest. Alternating needs a
    rest between reps longer than the longest hold plus 5 s to change hands each way, so each hand
    still rests as planned. Each hand saves its own workout. A rep more than 3 s short of its
    target, such as a pull ended by accident, can be redone during the rest after it, so a
    short first hold does not scale down the later targets. A lost connection does not end a
    workout or warm-up: its rests go on, and its holds count again once the Crimpdeq
    reconnects. Stopping a workout saves or discards the reps done and the current pull, if any was held, and
    results not saved yet, with their effort and notes, are still there when the app reopens.
    So are the reps done when the system closed the app during a workout, to save or discard
  - Custom workouts, beside the OpenGrips ones on the Workout page: ordered blocks, each with a
    grip, a hand, its sets, reps, hold and rest times, and a target: a percentage of that hand's
    max on that grip, a force in kg, or none, as one value or a range. After each set, the timer
    shows how much of the time was in range. The percentages follow a new max from the next
    workout on. The
    same timer runs them, with fixed times: a hold ends at its time or a second after you let go,
    and the next one waits for a release. Results keep the grips, maxes and targets the workout
    ran with. Without a Crimpdeq, a custom workout can run on its timer only, with a countdown
    before each hold, and is saved as not measured. A workout exports as a file of its own, with
    its grips but without maxes or history, for someone else to import
  - Measure: live force, peak force, the 5-second benchmark and the force tests, each on its own page,
    then your grips. Peak force measures your hardest pull, with or without a grip, and saves it as the max of
    a hand on a grip
  - Endurance test, from the Measure page: pull as hard as you can hold for 10, 20, 30 or 60 s,
    from when the force passes the hold threshold. It gives the mean and highest force, and the drop
    from the first 2 s to the last 2 s, and is saved for a hand on a grip, next to the earlier
    ones of the same grip, hand and time. Letting go for half a second, or lost samples, gives no result
  - Critical Force test, from the Measure page: 24 pulls of 7 s as hard as you can, with 3 s of rest,
    as in Frez and Tindeq. The first pull starts the clock, which waits for none of the others. The
    result is the mean of the last 6 pulls, each over its whole 7 s, with the force of every pull on
    a graph. A test stopped early, or with a pull missed, keeps its pulls but gives no Critical Force,
    and is not compared
  - Rate of force test, from the Measure page: how fast a pull builds force (RFD), over its first 100,
    150 and 200 ms, with a dash for a time it did not last, and from 20% to 80% of its peak. The pull
    starts where the force last passes its mean at rest plus 5 standard deviations, or plus 0.2 kg if
    more, so it needs a second at rest first. It refuses fewer than 60 samples a second, as Frez
    does, and compares only results with the same start rule and a similar sample rate, which
    are saved with each
  - My grips, on the Measure page and from the custom workouts: a name, active or passive, open hand, half
    crimp or full crimp if one fits, and any of the five fingers, with a max for each hand. A max
    is the highest reading of a max test, or entered by hand; the latest one counts, and the
    earlier ones stay in its history. Both hands show side by side, the weaker one as a
    percentage of the stronger, as for the benchmarks. These maxes are apart from the 5-second benchmarks
  - 5 s benchmark, from the Measure page: 5-second-max pulls, with the same live graph, which stop once released, or held
    weights; each tool shows the personal best of each hand, their progress over time and the
    history
  - History: the latest workout first, with both hands together, each hand's force, holds and
    change since its previous workout of the same type. Its details have the time, time under
    load, effort, workload (force × time held), and every rep's target, time held and force,
    stored on the device. The force curve of each tool, with its workouts, opens from the same
    page. Custom workouts have their own filter, and stay out of the force curves and the workout
    suggestions
- Schedule, in the app bar menu: the rest between gripper workouts (1 h by default, as HoG
  Academy sets for the first 30 sessions on each gripper), which the Workout page counts down
  before a workout with the other gripper, optionally with a notification when it is over; and
  weekly reminders per gripper, such as Spark at 10:00 and Photon at 15:00 on Monday, Wednesday
  and Friday (Android, iOS and macOS)
- Body weight, in the app bar menu: an optional log, one weight per day, stored on the device.
  Benchmarks and workout details show their force as a share of the latest body weight on or
  before their day, such as 64% BW
- Settings, in the app bar menu: the theme (system, light or dark), the hold threshold, optional
  sounds when a workout pull stays above its target (a rising tone) or below it (a falling one), and
  your data: an export of the benchmarks, grips, force tests, workouts, readiness checks and body
  weights as a JSON file, through the share sheet or as a download, and its import, which adds what the
  device does not have yet, such as on a new phone or in the web app, and nothing from a
  damaged file
- Device tools, in the app bar menu: calibration and measurements
- Compatible with Tindeq Progressor API
- Cross-platform support (Android, macOS, Windows, Linux, Web)

## Calibration models

The firmware fits and applies the calibration; the app selects the model, waits for the device to
confirm it, and shows what the device reports: the model in use, the calibrated range, each point's
fitted load and residual, and the RMS and largest residual. Residuals show how well the curve
follows the calibration points, not the accuracy at other loads.

| Model            | Use                                      | Needs                                        |
| ---------------- | ---------------------------------------- | -------------------------------------------- |
| Linear           | Same sensitivity at every load (default) | 2 loads; a third checks the fit              |
| Quadratic        | Sensitivity that changes gradually       | 4 loads, one in the middle half of the range |
| Piecewise linear | Sensitivity that changes around one load | 6 loads, 3 on each side of the break         |

Points that the selected model cannot fit yet are stored on the device, which keeps the previous
calibration and reports why. **Tare** subtracts an attached load; **Set Unloaded Zero** re-anchors
the curve at the unloaded reading to follow drift, and the device rejects it when a load is
attached. Readings whose absolute load, the reading plus the load at the tare, lies outside the
calibrated range are flagged as extrapolated in the Measurements tab.

The app reads the calibration from the device on each connection. Firmware without calibration
models does not answer the details request, so the app falls back to the linear factor and offers
only the linear model. The BLE commands are documented in the firmware's
[`calibration/README.md`](https://github.com/crimpdeq/crimpdeq-firmware/blob/main/calibration/README.md).

## Released Apps

The web app at [app.crimpdeq.com](https://app.crimpdeq.com) needs no installation. [GitHub Releases](https://github.com/crimpdeq/crimpdeq-app/releases) also include Android, Windows, Linux and macOS builds, so you don't need to build the app yourself.

Since v4.1.0 the app is `com.crimpdeq.app`, signed with one key, so each release installs over
the previous one and keeps its data. Up to v4.0.0 it was `com.example.crimpdeq`, each APK
signed with a different throwaway key, so v4.1.0 installs beside it with no data. v4.0.0 cannot
export its data: re-enter each benchmark under Measure > 5 s benchmark, "Enter a held weight instead", with
its weight held for 5 s, then uninstall v4.0.0. The desktop apps of v4.1.0 also start with no
data. To move your data later, such as to another device, export it in Settings and import the
file there.

## App Development
This section is for app developers; you don't need it to use the app.

### Prerequisites

- Flutter SDK (3.50.3 or higher, as CI uses)
- Dart SDK (3.14.3 or higher, bundled with Flutter)
- Android Studio or Xcode (for mobile development)
- A physical device with Bluetooth capability

### Setup & Installation

#### 1. Clone the Repository

```bash
git clone https://github.com/crimpdeq/crimpdeq-app.git
cd crimpdeq-app
```

#### 2. Install Dependencies

```bash
flutter pub get
```

#### 3. Generate Code (after changing models or providers)

```bash
dart run build_runner build --delete-conflicting-outputs
```

#### 4. Platform-specific Setup

##### Android

- Minimum SDK version: 24
- Target SDK version: 36
- Compile SDK version: 37 (Android SDK Platform 37 must be installed)
- Required permissions are automatically handled. Notifications, and exact alarms so they
  arrive on time, are requested when you add a reminder or turn on the rest notification

##### Web

- Modern web browser with WebBluetooth support (Chrome, Edge)
- HTTPS connection required for Bluetooth access
- Some browsers may have limited BLE support

#### 5. Run the App

```bash
flutter run
```

For specific target:

```bash
flutter run -t lib/main.dart
```

For web:

```bash
flutter run -d web-server --web-port 8080
```

or

```bash
flutter run -d chrome
```

#### Project Structure

```
lib/
├── main.dart          # App entry point
├── app.dart           # MaterialApp
├── theme.dart         # Light and dark themes, bundled fonts
├── protocol/          # Progressor BLE protocol: frames, messages, commands
├── analysis/          # Force stats and RFD, steady load, calibration check, battery, OpenGrips
│                      # force curve, hold timing and the live force trace
├── constants/         # App constants
├── models/            # State models
├── providers/         # State management (Riverpod)
├── screens/           # Training pages with the app bar, and the device tools
└── widgets/           # Connection, measurement, calibration, training and chart widgets
test/                  # Unit and widget tests
```

#### Key Dependencies

- `flutter_blue_plus`: BLE communication and permission requests
- `flutter_riverpod`: State management
- `fl_chart`: Data visualization
- `share_plus`: Exporting a live force recording as CSV, and the training data
- `file_selector`: Choosing the training data file to import
- `path_provider`: Keeping the live force recordings on the device
- `permission_handler`: Opening the app settings
- `shared_preferences`: Storing the training benchmarks, workouts, readiness checks and body
  weights
- `audioplayers`: Workout sound cues (needs GStreamer to build for Linux)
- `wakelock_plus`: Keeping the screen on during a workout
- `flutter_local_notifications`, `timezone`, `flutter_timezone`: Training reminders and the end
  of the rest between grippers, at local time
- `freezed`: Code generation for immutable classes

The Inter and Space Grotesk fonts are bundled in `assets/fonts/` (SIL Open Font License), so the
app renders the same offline.

#### Checks

CI runs these on every pull request:

```bash
dart format --output=none --set-exit-if-changed lib test
flutter analyze
flutter test
```

`integration_test/board_test.dart` runs the app against a device in range: it connects, measures,
records a benchmark, and runs workouts, including tares, a disconnect and the 1000 SPS sample rate,
which it restores. The macOS build migrates the project files in `macos/`; do not commit them. It expects the simulated pulls of the
[firmware](https://github.com/crimpdeq/crimpdeq-firmware) built with `--features esp-rust-board`:

```bash
flutter test integration_test/board_test.dart -d macos --dart-define=DEVICE_NAME=Progressor_7125
```

#### Android release signing

Android installs an update only when it is signed with the key of the installed app, so every
released APK must be signed with the same release key. Losing the key means users have to
uninstall the app to update it; keep a backup of the keystore and its passwords outside the
repository.

Android also installs an update only when its version code, the build number after `+` in
`pubspec.yaml`, is not lower than the installed one: bump it with the version, as
`major * 10000 + minor * 100 + patch`, such as `4.1.0+40100`.

`android/app/build.gradle.kts` signs release builds with the key described in
`android/key.properties` (ignored by Git):

```properties
storeFile=/absolute/path/to/crimpdeq-release.jks
storePassword=...
keyAlias=crimpdeq
keyPassword=...
```

Without that file, release builds use this machine's debug key, which is fine for
`flutter run --release` but cannot update an installed release.

The release workflow writes `key.properties` from these repository settings and fails when one
is missing:

| Name                          | Kind     | Value                                                                |
| ----------------------------- | -------- | -------------------------------------------------------------------- |
| `ANDROID_KEYSTORE_BASE64`     | Secret   | `base64 < crimpdeq-release.jks`                                      |
| `ANDROID_KEYSTORE_PASSWORD`   | Secret   | Keystore password                                                    |
| `ANDROID_KEY_ALIAS`           | Secret   | Key alias, such as `crimpdeq`                                        |
| `ANDROID_KEY_PASSWORD`        | Secret   | Key password (the keystore password for a PKCS12 keystore)           |
| `ANDROID_RELEASE_CERT_SHA256` | Variable | SHA-256 of the signing certificate, which the released APK must have |

To create the key once (avoid backslashes in the passwords, which `key.properties` treats as
escapes):

```bash
keytool -genkeypair -keystore crimpdeq-release.jks -storetype PKCS12 -alias crimpdeq \
  -keyalg RSA -keysize 4096 -validity 10000 -dname "CN=Crimpdeq"
keytool -list -v -keystore crimpdeq-release.jks -alias crimpdeq | grep SHA256
```

`scripts/check-apk.sh` checks an APK: zip integrity, 16 KB alignment, a verified signature,
the package name and the native libraries of each ABI. The Build Android workflow runs it on
every build; the release workflow also checks the release key and that the versionName
matches the tag before it uploads the APK. To run it locally (needs Java and `ANDROID_HOME`):

```bash
EXPECTED_CERT_SHA256=<sha256> EXPECTED_VERSION_NAME=4.1.0 \
  scripts/check-apk.sh build/app/outputs/flutter-apk/app-release.apk
```

#### Update App Icon

To change the app/launcher icons (including web favicons):

1. Replace the source image at `assets/Logo_app_512x512.png` (recommended: 512×512 PNG with transparency).
2. Regenerate icons for all platforms using the configured tool:

```bash
flutter pub get
dart run flutter_launcher_icons
```

This uses the `flutter_launcher_icons` configuration in `pubspec.yaml` to update Android, iOS, macOS, Windows, Linux, and Web assets.

## Web Deployment

Creating a GitHub Release runs `.github/workflows/release.yml`, which builds the native apps
and publishes the web app to [app.crimpdeq.com](https://app.crimpdeq.com) on Cloudflare Pages
(project `crimpdeq-app`). Web Bluetooth needs HTTPS, which Cloudflare Pages provides.

To build and serve the web app locally:

```bash
make install       # Install dependencies and generate code
make dev           # Run in Chrome
make serve         # Build into dist/ and serve it on http://localhost:8000
```

## Troubleshooting

### Common Issues

1. **Bluetooth not working**: Ensure Bluetooth is enabled and necessary permissions are granted
2. **Device not found**: Make sure the Crimpdeq device is powered on and advertising (blue status LED), and verify that the service UUID in the app matches the Crimpdeq firmware configuration
   - ServiceUUID: `7e4e1701-1ea6-40c9-9dcc-13d34ffead57`
3. **Connection issues**: Try restarting both the app and the device

### Permissions

- **Android 12+**: Nearby devices permission (Bluetooth scan and connect), requested on the first scan
- **Android 11 and older**: Location permission is required for BLE scanning
- **iOS**: Bluetooth permission is automatically requested
- **Web**: Browser must support WebBluetooth API (requires HTTPS)

## Contributing

Contributions are welcome. Feel free to:

- Report bugs and issues
- Suggest improvements
- Submit pull requests

## Related Projects

- [Crimpdeq Firmware](https://github.com/crimpdeq/crimpdeq-firmware) - Rust firmware for the device
- [Crimpdeq Book](https://book.crimpdeq.com) - Complete documentation

## License

The app code is licensed under either of [Apache License, Version 2.0](LICENSE-APACHE2) or [MIT license](LICENSE-MIT), at your option.

This README and its code examples keep the software licenses. For the
[Crimpdeq book](https://github.com/crimpdeq/crimpdeq-book) and
[project media](https://github.com/crimpdeq/crimpdeq-promo#license),
check the license notices in the version you use. Third-party material
retains its own terms.

The [PCB](https://github.com/crimpdeq/crimpdeq-pcb/blob/main/LICENSE) and
[case](https://github.com/crimpdeq/crimpdeq-case/blob/main/LICENSE) have separate
hardware licenses. Before placing an order, check the license shipped with
each revision. Fabricators need prior written permission unless that license
expressly allows the service. Check the terms separately before selling parts
or assembled devices.

// Runs the app against a device advertising as DEVICE_NAME, such as the
// crimpdeq-firmware `esp-rust-board` build with its simulated pulls:
//
//   flutter test integration_test/board_test.dart -d macos
//
// The simulated load cell repeats 8.5 s cycles from each start: 2 s unloaded,
// then a pull above 2 kg for about 6 s, peaking at 18, 30, 24, 12 and 27 kg.
import 'dart:math';

import 'package:crimpdeq/analysis/opengrips_curve.dart';
import 'package:crimpdeq/app.dart';
import 'package:crimpdeq/models/training_models.dart';
import 'package:crimpdeq/models/progressor_models.dart';
import 'package:crimpdeq/providers/progressor_provider.dart';
import 'package:crimpdeq/providers/training_provider.dart';
import 'package:crimpdeq/screens/crimpdeq_screen.dart';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

const _deviceName = String.fromEnvironment(
  'DEVICE_NAME',
  defaultValue: 'Progressor_7125',
);

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('trains with a real device', (tester) async {
    // Keeps the training log of this computer untouched.
    SharedPreferences.setMockInitialValues({});
    await tester.pumpWidget(const ProviderScope(child: CrimpdeqApp()));
    final container = ProviderScope.containerOf(
      tester.element(find.byType(CrimpdeqScreen)),
    );
    ProgressorState device() => container.read(progressorProvider);
    WorkoutState workout() => container.read(workoutProvider);

    /// Waits in real time, rendering, until [done] or the [timeout].
    Future<void> waitUntil(
      bool Function() done,
      String what, {
      Duration timeout = const Duration(seconds: 30),
    }) async {
      final deadline = DateTime.now().add(timeout);
      while (!done()) {
        if (DateTime.now().isAfter(deadline)) {
          fail('Timed out waiting for $what (${device().connection.status})');
        }
        await Future<void>.delayed(const Duration(milliseconds: 100));
        await tester.pump();
      }
    }

    double force() => device().measurement.currentKg ?? 0;

    /// Waits for the simulated rest, when the reading holds still, and
    /// returns it. Ramps and the tiring holds keep changing.
    Future<double> waitForRest(String what) async {
      final readings = <(DateTime, double)>[];
      await waitUntil(() {
        final now = DateTime.now();
        readings
          ..add((now, force()))
          // Wider than the 400 ms held, so polls of any interval span them.
          ..removeWhere(
            (reading) =>
                now.difference(reading.$1) > const Duration(milliseconds: 700),
          );
        final values = readings.map((reading) => reading.$2);
        return now.difference(readings.first.$1) >=
                const Duration(milliseconds: 400) &&
            values.reduce(max) - values.reduce(min) < 0.05;
      }, what);
      return force();
    }

    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.pump();
      await tester.tap(finder);
      await tester.pump();
    }

    Future<void> openDeviceTools() async {
      await tap(find.byTooltip('More'));
      await tester.pumpAndSettle();
      await tap(find.text('Device tools'));
      await tester.pumpAndSettle();
    }

    Future<void> openPage(String label) async {
      await tap(find.widgetWithText(NavigationDestination, label));
      await tester.pumpAndSettle();
    }

    /// Discards the results of a workout, which asks first.
    Future<void> discardWorkout() async {
      await tap(find.widgetWithText(OutlinedButton, 'Discard'));
      await tester.pumpAndSettle();
      await tap(find.widgetWithText(TextButton, 'Discard'));
      await tester.pumpAndSettle();
    }

    Future<void> connect() async {
      await waitUntil(
        () => device().connection.bluetoothReady,
        'Bluetooth to be ready',
      );
      await tap(find.text('Scan'));
      await waitUntil(
        () => find.text(_deviceName).evaluate().isNotEmpty,
        '$_deviceName to be found',
      );
      final row = find
          .ancestor(of: find.text(_deviceName), matching: find.byType(Row))
          .first;
      await tap(
        find.descendant(
          of: row,
          matching: find.widgetWithText(FilledButton, 'Connect'),
        ),
      );
      await waitUntil(
        () => device().deviceInfo.firmwareVersion.isNotEmpty,
        'the device info',
      );
    }

    // Training is reachable without a device, and connects from the workout.
    await waitUntil(
      () => find.text('Connect your Crimpdeq').evaluate().isNotEmpty,
      'the training part',
    );
    await connect();
    debugPrint('Connected: firmware ${device().deviceInfo.firmwareVersion}');
    await waitUntil(
      () => device().calibration.factor != null,
      'the calibration factor',
    );
    await waitUntil(
      () => device().deviceInfo.batteryMillivolts != null,
      'the battery',
    );

    // Device tools: the measurement reaches the simulated peaks.
    await openDeviceTools();
    expect(find.text('Calibration Model'), findsOne);
    await tap(find.text('Measurements'));
    await tester.pumpAndSettle();
    await tap(find.widgetWithText(ElevatedButton, 'Start'));
    // A tare at the simulated rest clears an offset left by an earlier run.
    await waitForRest('the first simulated rest');
    await tap(find.widgetWithText(ElevatedButton, 'Tare'));
    await waitUntil(
      () => (device().measurement.peakKg ?? 0) > 15,
      'a simulated pull',
      timeout: const Duration(seconds: 15),
    );
    debugPrint('Measured peak ${device().measurement.peakKg} kg');
    // The simulated charge drops 1% every 45 s and the app polls the fuel
    // gauge every minute, also while measuring.
    final batteryPercent = device().deviceInfo.batteryPercent;
    container.listen(
      progressorProvider.select((state) => state.deviceInfo.batteryPercent),
      (_, percent) => debugPrint(
        'Battery $percent% (measuring: ${device().measurement.isMeasuring})',
      ),
    );
    await waitUntil(
      () => device().deviceInfo.batteryPercent != batteryPercent,
      'the battery to update while measuring',
      timeout: const Duration(seconds: 150),
    );
    expect(device().measurement.isMeasuring, isTrue);
    await tap(find.widgetWithText(ElevatedButton, 'Stop'));
    await waitUntil(
      () => !device().measurement.isMeasuring,
      'the measurement to stop',
    );

    // Benchmark: simulated pulls, each stopped once released, until one
    // reaches the higher peaks.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await openPage('Benchmarks');
    Future<void> select(String option) async {
      await tap(find.text(option).first);
      await tester.pumpAndSettle();
    }

    await select('Photon');
    await select('Right');
    bool recording() => container.read(benchmarkRecorderProvider).recording;
    double? bestKg;
    // The cycle of five peaks from 12 to 30 kg, held for 4 s each.
    for (var pull = 1; (bestKg ?? 0) < 15; pull++) {
      expect(pull, lessThanOrEqualTo(5), reason: 'a pull of 15 kg or more');
      final start = find.widgetWithText(FilledButton, 'Start Pull');
      await tap(
        start.evaluate().isEmpty
            ? find.widgetWithText(OutlinedButton, 'Pull Again')
            : start,
      );
      await waitUntil(recording, 'the pull to start');
      await waitUntil(
        () => !recording(),
        'the pull to stop once released',
        timeout: const Duration(seconds: 20),
      );
      bestKg = container.read(benchmarkRecorderProvider).bestKg;
      debugPrint('Best 5 s: $bestKg kg');
    }
    expect(bestKg, lessThanOrEqualTo(30));
    await tap(find.widgetWithText(FilledButton, 'Save Benchmark'));
    await tester.pumpAndSettle();
    await tap(find.text('Open Workout'));
    await tester.pumpAndSettle();

    // Workout: two reps, each ended by the simulated release.
    // Each hold waits for the next simulated pull, so it lasts up to the 6 s
    // a pull stays above 2 kg.
    void expectSimulatedHolds() {
      expect(workout().actualSeconds, hasLength(2));
      for (final seconds in workout().actualSeconds) {
        expect(seconds, inExclusiveRange(0, 6.5));
      }
    }

    Future<void> startWorkout(int reps, {int restSeconds = 5}) async {
      final setup = container.read(workoutSetupProvider.notifier);
      final benchmark = bestBenchmark(
        container.read(trainingLogProvider).value!.benchmarks,
        'Photon',
        Hand.right,
      )!;
      setup.updatePlan(
        WorkoutPlan.forSection(
          tool: 'Photon',
          hand: Hand.right,
          section: CurveSection.values.first,
          benchmarkKg: benchmark.forceKg,
        ).copyWith(reps: reps, restSeconds: restSeconds),
      );
      await tester.pumpAndSettle();
      await tap(find.widgetWithText(FilledButton, 'Start Workout'));
      await waitUntil(
        () => workout().phase == WorkoutPhase.hold,
        'the first hold',
      );
    }

    await startWorkout(2);
    await waitUntil(
      () => workout().phase == WorkoutPhase.done,
      'the workout to end',
      timeout: const Duration(seconds: 45),
    );
    debugPrint(
      'Holds: ${workout().actualSeconds}, ${workout().meanForceKgOf(0)} kg',
    );
    expectSimulatedHolds();
    expect(workout().meanForceKgOf(0), isNotNull);
    // The workout started the measurement, so it stops it.
    await waitUntil(
      () => !device().measurement.isMeasuring,
      'the workout to stop the measurement',
      timeout: const Duration(seconds: 5),
    );
    await tap(find.widgetWithText(FilledButton, 'Save Results'));
    await waitUntil(() => workout().saved, 'the workout to save');
    await openPage('History');
    expect(find.text('Photon · Right hand'), findsOne);

    // Disconnecting mid-workout ends it, keeping the reps done.
    await openPage('Workout');
    await tap(find.widgetWithText(FilledButton, 'New Workout'));
    await tester.pumpAndSettle();
    await startWorkout(3);
    await waitUntil(
      () => workout().actualSeconds.length == 1,
      'the first rep',
      timeout: const Duration(seconds: 20),
    );
    await tap(find.text(_deviceName));
    await tester.pumpAndSettle();
    await tap(find.text('Disconnect'));
    await waitUntil(
      () => workout().phase == WorkoutPhase.done,
      'the workout to end on the disconnect',
    );
    expect(workout().endedEarly, WorkoutEnd.disconnected);
    expect(
      find.textContaining('disconnected the Crimpdeq after rep 1'),
      findsOne,
    );
    await discardWorkout();

    // And the device connects again.
    await connect();
    debugPrint('Reconnected');

    // Taring during a rest: the simulated pulls keep coming, so the rest
    // warns of a load, and a tare mid-pull leaves an offset to tare away.
    await startWorkout(2, restSeconds: 60);
    await waitUntil(
      () => workout().phase == WorkoutPhase.rest,
      'the rest after the first rep',
      // The first simulated pull and its release.
      timeout: const Duration(seconds: 20),
    );
    await waitUntil(() => force() > 10, 'a pull during the rest');
    expect(find.textContaining('more than 2.0 kg at rest'), findsOne);
    await tap(find.widgetWithText(OutlinedButton, 'Tare'));
    final offsetKg = await waitForRest('the rest after the tare mid-pull');
    expect(offsetKg, lessThan(-5));
    expect(find.textContaining('unloaded: tare it'), findsOne);
    // Tared unloaded, the next rest reads zero again.
    await tap(find.widgetWithText(OutlinedButton, 'Tare'));
    await waitUntil(() => force() > 5, 'the next pull');
    expect(
      await waitForRest('the rest after the tare at rest'),
      closeTo(0, 0.05),
    );
    expect(find.textContaining('unloaded: tare it'), findsNothing);
    debugPrint('Tared at rest: ${force()} kg');
    await tap(find.widgetWithText(OutlinedButton, 'Stop'));
    await tester.pumpAndSettle();
    await tap(find.widgetWithText(TextButton, 'Stop'));
    await waitUntil(
      () => workout().phase == WorkoutPhase.idle,
      'the workout to stop',
    );

    // The holds time alike at the highest sample rate, whose stored setting
    // the test restores.
    Future<void> setSampleRate(int samplesPerSecond) async {
      await openDeviceTools();
      await tap(find.text('Measurements'));
      await tester.pumpAndSettle();
      await tap(find.byType(DropdownButton<int>));
      await tester.pumpAndSettle();
      await tester.tap(find.textContaining('· $samplesPerSecond SPS').last);
      await waitUntil(
        () => device().deviceInfo.sampleRate == samplesPerSecond,
        'the $samplesPerSecond SPS sample rate',
      );
      await tester.pageBack();
      await tester.pumpAndSettle();
      await openPage('Workout');
    }

    // Read last after connecting.
    await waitUntil(
      () => device().deviceInfo.sampleRate != null,
      'the sample rate',
    );
    final sampleRate = device().deviceInfo.sampleRate!;
    // Restores the stored setting also when a check fails.
    try {
      await setSampleRate(1000);
      await startWorkout(2);
      // The rate of the samples received, which drops when the link cannot
      // carry them and the device discards them.
      final receivedHz = <double>[];
      await waitUntil(
        () {
          final performance = device().performance;
          if (performance.dataPacketCount > 0) {
            receivedHz.add(performance.currentHz);
          }
          return workout().phase == WorkoutPhase.done;
        },
        'the workout at 1000 SPS to end',
        timeout: const Duration(seconds: 45),
      );
      receivedHz.sort();
      final medianHz = receivedHz[receivedHz.length ~/ 2];
      debugPrint(
        'Holds at 1000 SPS: ${workout().actualSeconds}, received '
        '${receivedHz.first.round()}-${receivedHz.last.round()} Hz, '
        'median ${medianHz.round()} Hz',
      );
      expect(medianHz, greaterThan(900));
      expectSimulatedHolds();
      await discardWorkout();
    } finally {
      await setSampleRate(sampleRate);
    }
    debugPrint('Restored $sampleRate SPS');
  });
}

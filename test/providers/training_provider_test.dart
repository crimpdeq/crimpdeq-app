import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crimpdeq/analysis/calibration_curve.dart';
import 'package:crimpdeq/analysis/opengrips_curve.dart';
import 'package:crimpdeq/analysis/warmup.dart';
import 'package:crimpdeq/models/live_models.dart';
import 'package:crimpdeq/models/progressor_models.dart';
import 'package:crimpdeq/models/training_models.dart';
import 'package:crimpdeq/protocol/progressor_protocol.dart';
import 'package:crimpdeq/providers/live_provider.dart';
import 'package:crimpdeq/providers/progressor_provider.dart';
import 'package:crimpdeq/providers/recordings_provider.dart';
import 'package:crimpdeq/providers/schedule_provider.dart';
import 'package:crimpdeq/providers/storage.dart';
import 'package:crimpdeq/providers/training_provider.dart';
import 'package:crimpdeq/providers/warmup_provider.dart';
import 'package:crimpdeq/providers/workout_feedback_provider.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/calibration_details.dart';
import '../support/declining_store.dart';
import '../support/fake_notifications.dart';
import '../support/suspension.dart';

/// Measures without Bluetooth; the test feeds the samples to the workout.
class _MeasuringProgressor extends ProgressorNotifier {
  final samples = StreamController<List<WeightMeasurement>>.broadcast();

  @override
  ProgressorState build() =>
      const ProgressorState(measurement: MeasurementState(isMeasuring: true));

  @override
  Stream<List<WeightMeasurement>> get sampleBatches => samples.stream;

  int starts = 0;

  /// Like a failed write: marked measuring, then not.
  bool failStarts = false;

  @override
  Future<void> startMeasurement() async {
    starts++;
    setMeasuring(true);
    if (failStarts) {
      await Future<void>.value();
      setMeasuring(false);
    }
  }

  @override
  Future<void> stopMeasurement() async => setMeasuring(false);

  void setMeasuring(bool isMeasuring) =>
      state = state.copyWith.measurement(isMeasuring: isMeasuring);

  void setCalibration(CalibrationDetails? details) =>
      state = state.copyWith.calibration(details: details);

  void link() => state = state.copyWith.connection(
    lost: false,
    device: BluetoothDevice.fromId('00:11:22:33:44:55'),
    writeCharacteristic: BluetoothCharacteristic(
      remoteId: const DeviceIdentifier('00:11:22:33:44:55'),
      serviceUuid: Guid(progressorServiceUuid),
      characteristicUuid: Guid(progressorWriteCharUuid),
    ),
  );

  /// Like the user disconnecting: the connection and the measurement end
  /// together.
  void drop() => state = const ProgressorState();

  /// Like a connection lost out of range, which the app looks for again.
  void lose() =>
      state = const ProgressorState(connection: DeviceConnection(lost: true));
}

/// Holds the current rep for a moment, then skips the rest of the workout.
void _holdOnceThenSkip(ProviderContainer container) {
  final workout = container.read(workoutProvider.notifier);
  workout.addSamples([..._pull(0, 1, 0), ..._pull(12, 2, 1000)]);
  workout.finishRep();
  while (container.read(workoutProvider).isRunning) {
    workout.skip();
  }
}

/// Samples every 100 ms.
List<WeightMeasurement> _pull(double weightKg, double seconds, int startMs) => [
  for (var i = 0; i < seconds * 10; i++)
    WeightMeasurement(
      weightKg: weightKg,
      timestampUs: (startMs + i * 100) * 1000,
    ),
];

/// A training warm-up done, resting before the workout.
class _RestingWarmup extends WarmupNotifier {
  @override
  WarmupState build() => const WarmupState(
    kind: WarmupKind.training,
    phase: WorkoutPhase.done,
    restRemainingSeconds: 60,
  );
}

/// Records the cues and the screen instead of using the platform.
class _Feedback extends WorkoutFeedback {
  final events = <String>[];

  @override
  Future<void> play(WorkoutCue cue) async => events.add(cue.name);

  @override
  Future<void> keepScreenOn(bool on) async => events.add('screen $on');
}

/// A platform that fails to schedule or cancel the rest notice.
class _FailingNotifications extends FakeNotifications {
  @override
  Future<void> cancelRestOver() async =>
      throw PlatformException(code: 'unavailable');
}

/// Kept alive like the screen keeps the device state. Live recordings are
/// kept in [recordings], or not at all, as on the web.
ProviderContainer _measuring({
  _Feedback? feedback,
  FakeNotifications? notifications,
  Directory? recordings,
}) => ProviderContainer(
  overrides: [
    progressorProvider.overrideWith(_MeasuringProgressor.new),
    recordingsDirectoryProvider.overrideWith((ref) async => recordings),
    workoutFeedbackProvider.overrideWithValue(feedback ?? _Feedback()),
    trainingNotificationsProvider.overrideWithValue(
      notifications ?? FakeNotifications(),
    ),
  ],
)..listen(progressorProvider, (_, _) {});

void main() {
  const plan = WorkoutPlan(
    tool: 'Photon',
    hand: Hand.right,
    section: CurveSection.strength,
    benchmarkKg: 30,
    firstHangSeconds: 10,
    reps: 3,
    restSeconds: 6,
  );

  testWidgets('runs and saves a workout', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);

    // The first hold, without a rest before it.
    await workout.start([plan]);
    expect(state().phase, WorkoutPhase.hold);
    expect(state().rep, 1);

    // The hold starts with a pull of more than 2 kg.
    workout.addSamples(_pull(1.5, 1, 0));
    expect(state().holding, isFalse);
    workout.addSamples([..._pull(12, 15, 1000), ..._pull(0, 1.1, 16000)]);
    expect(state().phase, WorkoutPhase.rest);
    expect(state().actualSeconds.single, closeTo(14.9, 1e-9));
    // 4.9 s over the 10 s target, so the later targets scale.
    expect(state().targetsOf(0), [10, 5, 4]);

    await tester.pump(const Duration(seconds: 5));
    expect(state().restRemainingSeconds, 1);
    workout.togglePause();
    await tester.pump(const Duration(seconds: 3));
    expect(state().restRemainingSeconds, 1);
    workout.togglePause();
    await tester.pump(const Duration(seconds: 1));
    expect(state().phase, WorkoutPhase.hold);
    expect(state().rep, 2);

    workout.addSamples(_pull(14, 3, 20000));
    // One trace through the holds and rests: a point every 0.1 s of the
    // latest 15 s, here one per sample.
    final trace = state().forceTrace;
    expect(trace.first.x, inInclusiveRange(7.7, 7.9));
    expect(trace.last.x, closeTo(22.9, 1e-9));
    expect(trace.last.y, 14);
    workout.finishRep();
    workout.skip();
    expect(state().rep, 3);
    workout.skip();
    expect(state().phase, WorkoutPhase.done);
    expect(state().actualSeconds, [closeTo(14.9, 1e-9), closeTo(2.9, 1e-9), 0]);
    expect(state().meanForceKgOf(0), closeTo(12 + 2 * 2.9 / 17.8, 1e-9));

    await workout.save(perceivedExertion: 7, notes: 'Felt good');
    expect(state().saved, isTrue);
    final saved = (await container.read(trainingLogProvider.future)).workouts;
    // The planned targets, as shown on the results, and the first one the
    // force curve expects at the force held.
    expect(saved.single.targetSeconds, [10, 5, 4]);
    expect(
      saved.single.expectedFirstSeconds,
      idealFirstHangSeconds(state().meanForceKgOf(0)!, 30),
    );
    expect(saved.single.perceivedExertion, 7);
    expect(saved.single.repForcesKg, [
      closeTo(12, 1e-9),
      closeTo(14, 1e-9),
      null,
    ]);
    // From the start to the last rep, in real time: the test fakes the timers.
    expect(
      saved.single.durationSeconds,
      state().endedAt!.difference(state().startedAt!).inSeconds,
    );

    // A new container reads the workout back from the storage.
    final reloaded = ProviderContainer();
    addTearDown(reloaded.dispose);
    final workouts = (await reloaded.read(trainingLogProvider.future)).workouts;
    expect(workouts.single.toJson(), saved.single.toJson());
  });

  testWidgets('keeps the reps done when the app closes during a workout', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);
    final prefs = await SharedPreferences.getInstance();
    Future<List<Object?>?> stored() async {
      await tester.pump();
      final json = prefs.getString('training.unsavedWorkout');
      return json == null ? null : (jsonDecode(json) as Map)['actualSeconds'];
    }

    void hold(int startMs) => workout.addSamples([
      ..._pull(0, 0.5, startMs),
      ..._pull(12, 10, startMs + 500),
      ..._pull(0, 1.1, startMs + 10500),
    ]);

    await workout.start([plan]);
    expect(await stored(), isNull);
    // A skipped rep alone is nothing to save.
    workout.skip();
    expect(await stored(), isNull);
    workout.redoRep();
    hold(0);
    expect(await stored(), hasLength(1));
    // Taken back, then held again.
    workout.redoRep();
    expect(await stored(), isNull);
    hold(20000);
    expect(await stored(), hasLength(1));
    workout.skip();
    workout.skip();
    expect(await stored(), [closeTo(9.9, 1e-9), 0]);
    expect(state().isRunning, isTrue);

    // The next start shows the reps done, without running the workout.
    final reopened = _measuring()..listen(workoutProvider, (_, _) {});
    addTearDown(reopened.dispose);
    await tester.pump();
    WorkoutState restored() => reopened.read(workoutProvider);
    expect(restored().phase, WorkoutPhase.done);
    expect(restored().endedEarly, WorkoutEnd.appClosed);
    expect(restored().plans, [plan]);
    expect(restored().actualSeconds, state().actualSeconds);
    expect(restored().startedAt, state().startedAt);
    await tester.pump(const Duration(minutes: 1));
    expect(restored().actualSeconds, hasLength(2));
    await reopened
        .read(workoutProvider.notifier)
        .save(perceivedExertion: 6, notes: '');
    expect(await stored(), isNull);
    final log = await reopened.read(trainingLogProvider.future);
    expect(log.workouts.single.actualSeconds, hasLength(2));

    // Discarded by the user, nothing is left.
    hold(40000);
    expect(state().phase, WorkoutPhase.done);
    expect(await stored(), hasLength(3));
    workout.reset();
    await workout.start([plan]);
    hold(60000);
    expect(await stored(), hasLength(1));
    await workout.stop();
    expect(await stored(), isNull);
  });

  testWidgets('counts the rest while the app is suspended', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final app = Suspension();
    await app.run(() async {
      final feedback = _Feedback();
      final container = _measuring(feedback: feedback);
      addTearDown(container.dispose);
      final workout = container.read(workoutProvider.notifier);
      WorkoutState state() => container.read(workoutProvider);

      await workout.start([plan.copyWith(restSeconds: 20)]);
      workout.addSamples([
        ..._pull(0, 1, 0),
        ..._pull(12, 10, 1000),
        ..._pull(0, 1.1, 11000),
      ]);
      expect(state().restRemainingSeconds, 20);
      feedback.events.clear();
      await tester.pump(const Duration(seconds: 2));
      expect(state().restRemainingSeconds, 18);

      // Past the warning at 5 s: only the cues from now on.
      app.suspend(const Duration(seconds: 14));
      await tester.pump(const Duration(seconds: 1));
      expect(state().restRemainingSeconds, 3);
      expect(feedback.events, isEmpty);

      // A pause does not count, suspended or not.
      workout.togglePause();
      app.suspend(const Duration(minutes: 1));
      await tester.pump(const Duration(seconds: 3));
      workout.togglePause();
      expect(state().restRemainingSeconds, 3);
      await tester.pump(const Duration(seconds: 1));
      expect(state().restRemainingSeconds, 2);

      // Over meanwhile: the next hold waits for its pull.
      app.suspend(const Duration(minutes: 5));
      await tester.pump(const Duration(seconds: 1));
      expect(state().phase, WorkoutPhase.hold);
      expect(state().rep, 2);
      expect(state().holding, isFalse);
      expect(feedback.events, ['countdown', 'go']);
      await workout.stop();
    });
  });

  testWidgets('redoes a rep ended by accident', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);

    await workout.start([plan]);
    // A bump of 1 s ends the first rep, and the later targets scale to it.
    workout.addSamples([..._pull(0, 1, 0), ..._pull(12, 1, 1000)]);
    workout.addSamples(_pull(0, 1.1, 2000));
    expect(state().phase, WorkoutPhase.rest);
    expect(state().targetsOf(0), [10, 1, 1]);

    workout.redoRep();
    expect(state().phase, WorkoutPhase.hold);
    expect(state().rep, 1);
    expect(state().actualSeconds, isEmpty);
    expect(state().targetsOf(0), plan.targets());

    // The rep holds again once unloaded, and the later targets follow it.
    workout.addSamples([
      ..._pull(0, 1, 3000),
      ..._pull(12, 10, 4000),
      ..._pull(0, 1.1, 14000),
    ]);
    expect(state().phase, WorkoutPhase.rest);
    expect(state().actualSeconds.single, closeTo(9.9, 1e-9));
    expect(state().repForcesKg.single, closeTo(12, 1e-9));
    expect(state().targetsOf(0), plan.targets());
    await workout.stop();
  });

  testWidgets('keeps the pull of a workout stopped during it', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);

    // Not before a pull.
    await workout.start([plan]);
    workout.addSamples(_pull(0, 1, 0));
    await workout.stopKeepingReps();
    expect(state().phase, WorkoutPhase.hold);

    workout.addSamples(_pull(12, 10, 1000));
    await workout.stopKeepingReps();
    expect(state().phase, WorkoutPhase.done);
    expect(state().endedEarly, WorkoutEnd.stopped);
    expect(state().actualSeconds.single, closeTo(9.9, 1e-9));
    expect(state().repForcesKg.single, closeTo(12, 1e-9));

    // A pull that starts as the user skips the rep is kept.
    workout.reset();
    await workout.start([plan]);
    workout
      ..addSamples([..._pull(0, 1, 20000), ..._pull(12, 1, 21000)])
      ..skip();
    expect(state().actualSeconds.single, closeTo(0.9, 1e-9));
    await workout.stop();
  });

  testWidgets('keeps the reps done of a stopped workout until saved', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);

    await workout.start([plan]);
    workout.addSamples([
      ..._pull(0, 1, 0),
      ..._pull(12, 10, 1000),
      ..._pull(0, 1.1, 11000),
    ]);
    expect(state().phase, WorkoutPhase.rest);
    await workout.stopKeepingReps();
    expect(state().phase, WorkoutPhase.done);
    expect(state().endedEarly, WorkoutEnd.stopped);
    expect(state().actualSeconds.single, closeTo(9.9, 1e-9));
    await tester.pump();

    // The app closes before the results are saved: its next start shows
    // them.
    final reopened = _measuring();
    addTearDown(reopened.dispose);
    reopened.listen(workoutProvider, (_, _) {});
    await tester.pump();
    final restored = reopened.read(workoutProvider);
    expect(restored.phase, WorkoutPhase.done);
    expect(restored.plans, [plan]);
    expect(restored.actualSeconds, state().actualSeconds);
    expect(restored.repForcesKg, state().repForcesKg);
    expect(restored.endedEarly, WorkoutEnd.stopped);
    expect(restored.startedAt, state().startedAt);
    expect(restored.endedAt, state().endedAt);

    await reopened
        .read(workoutProvider.notifier)
        .save(perceivedExertion: 6, notes: '');
    await tester.pump();
    final saved = _measuring();
    addTearDown(saved.dispose);
    saved.listen(workoutProvider, (_, _) {});
    await tester.pump();
    expect(saved.read(workoutProvider).phase, WorkoutPhase.idle);
    final log = await saved.read(trainingLogProvider.future);
    expect(log.workouts.single.actualSeconds, state().actualSeconds);
    // At its end, however late it is saved.
    expect(log.workouts.single.date, state().endedAt);
  });

  testWidgets('ends the rest after a warm-up once the workout starts', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(
      overrides: [
        progressorProvider.overrideWith(_MeasuringProgressor.new),
        workoutFeedbackProvider.overrideWithValue(_Feedback()),
        trainingNotificationsProvider.overrideWithValue(FakeNotifications()),
        warmupProvider.overrideWith(_RestingWarmup.new),
      ],
    )..listen(progressorProvider, (_, _) {});
    addTearDown(container.dispose);

    await container.read(workoutProvider.notifier).start([plan]);
    expect(container.read(warmupProvider).phase, WorkoutPhase.idle);
    await container.read(workoutProvider.notifier).stop();
  });

  testWidgets('alternates the hands, each resting while the other holds', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);
    // The longest hold, 10 s, and 10 s to change hands fit in the rest.
    final right = plan.copyWith(restSeconds: 20);
    final left = right.copyWith(hand: Hand.left, benchmarkKg: 28);
    (Hand, int, WorkoutPhase) now() =>
        (state().plan.hand, state().rep, state().phase);

    // A rest a second shorter would be over before the other hand's hold.
    await expectLater(
      () => workout.start([
        right.copyWith(restSeconds: 19),
        left,
      ], alternating: true),
      throwsArgumentError,
    );
    await workout.start([right, left], alternating: true);
    expect(now(), (Hand.right, 1, WorkoutPhase.hold));
    workout.addSamples([
      ..._pull(0, 1, 0),
      ..._pull(12, 10, 1000),
      ..._pull(0, 1.1, 11000),
    ]);
    // The left hand has rested since the start, so it holds at once.
    expect(now(), (Hand.left, 1, WorkoutPhase.hold));

    // The left hold covers 4 s of the right hand's 20 s rest.
    await tester.pump(const Duration(seconds: 4));
    workout.addSamples([
      ..._pull(0, 1, 12100),
      ..._pull(11, 4, 13100),
      ..._pull(0, 1.1, 17100),
    ]);
    expect(now(), (Hand.right, 2, WorkoutPhase.rest));
    expect(state().restRemainingSeconds, 16);
    await tester.pump(const Duration(seconds: 16));
    expect(now(), (Hand.right, 2, WorkoutPhase.hold));

    final order = <(Hand, int)>[];
    while (state().isRunning) {
      if (state().phase == WorkoutPhase.hold) {
        order.add((state().plan.hand, state().rep));
      }
      workout.skip();
    }
    expect(order, [
      (Hand.right, 2),
      (Hand.left, 2),
      (Hand.right, 3),
      (Hand.left, 3),
    ]);
    expect(state().actualSecondsOf(0), [closeTo(9.9, 1e-9), 0, 0]);
    expect(state().actualSecondsOf(1), [closeTo(3.9, 1e-9), 0, 0]);

    // One record per hand, at its own benchmark.
    await workout.save(perceivedExertion: 6, notes: '');
    final saved = (await container.read(trainingLogProvider.future)).workouts;
    expect([for (final record in saved) record.hand], [Hand.right, Hand.left]);
    expect(saved.last.forceKg, closeTo(11, 1e-9));
    expect(saved.last.targetForceKg, left.targetForceKg);
    expect(saved.last.targetSeconds.first, left.targets(null).first);
    expect(saved.last.expectedFirstSeconds, idealFirstHangSeconds(11, 28));
  });

  testWidgets('trains the other hand once the first is done', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);
    final left = plan.copyWith(hand: Hand.left, reps: 2);

    await workout.start([plan.copyWith(reps: 2), left]);
    for (var i = 0; i < 2; i++) {
      workout.skip();
    }
    expect((state().plan.hand, state().rep), (Hand.right, 2));

    // Ended while still pulling: the left hold waits for the release.
    workout.addSamples([..._pull(0, 1, 0), ..._pull(12, 2, 1000)]);
    workout.finishRep();
    expect((state().plan.hand, state().rep), (Hand.left, 1));
    expect(state().phase, WorkoutPhase.hold);
    workout.addSamples(_pull(12, 1, 3000));
    expect(state().waitingForRelease, isTrue);
    expect(state().holding, isFalse);
    workout.addSamples([..._pull(0, 0.5, 4000), ..._pull(12, 1, 4500)]);
    expect(state().holding, isTrue);

    await workout.stop();
    expect(state().phase, WorkoutPhase.idle);
  });

  testWidgets('saves only the hands with reps done', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;

    await workout.start([plan, plan.copyWith(hand: Hand.left)]);
    device.link();
    workout.addSamples([..._pull(0, 1, 0), ..._pull(12, 2, 1000)]);
    workout.finishRep();
    device.drop();
    expect(container.read(workoutProvider).endedEarly, WorkoutEnd.disconnected);
    await workout.save(perceivedExertion: 5, notes: '');
    final saved = (await container.read(trainingLogProvider.future)).workouts;
    expect(saved.single.hand, Hand.right);
  });

  testWidgets('saves nothing of a workout without a rep held', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);

    await workout.start([plan.copyWith(reps: 2)]);
    while (container.read(workoutProvider).isRunning) {
      workout.skip();
    }
    expect(container.read(workoutProvider).anyRepHeld, isFalse);
    await workout.save(perceivedExertion: 5, notes: '');
    expect(container.read(workoutProvider).saved, isFalse);
    final saved = (await container.read(trainingLogProvider.future)).workouts;
    expect(saved, isEmpty);
  });

  testWidgets('stores every one of overlapping log updates', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final log = container.read(trainingLogProvider.notifier);
    Benchmark benchmark(double forceKg) => Benchmark(
      date: DateTime(2026, 10, 26),
      tool: 'Photon',
      hand: Hand.right,
      forceKg: forceKg,
    );

    await Future.wait([
      log.addBenchmark(benchmark(30)),
      log.addBenchmark(benchmark(31)),
    ]);
    final reloaded = ProviderContainer();
    addTearDown(reloaded.dispose);
    for (final container in [container, reloaded]) {
      final benchmarks = (await container.read(trainingLogProvider.future))
          .benchmarks;
      expect([for (final entry in benchmarks) entry.forceKg], [30, 31]);
    }
  });

  testWidgets('saves a workout once for a second tap', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);

    // Both holds and the rest between them.
    await workout.start([plan.copyWith(reps: 2)]);
    _holdOnceThenSkip(container);
    expect(container.read(workoutProvider).phase, WorkoutPhase.done);
    await Future.wait([
      workout.save(perceivedExertion: 5, notes: ''),
      workout.save(perceivedExertion: 5, notes: ''),
    ]);
    final saved = (await container.read(trainingLogProvider.future)).workouts;
    expect(saved, hasLength(1));

    // Leaving before the save is stored keeps the next workout unsaved.
    workout.reset();
    await workout.start([plan.copyWith(reps: 2)]);
    _holdOnceThenSkip(container);
    final save = workout.save(perceivedExertion: 5, notes: '');
    workout.reset();
    await save;
    expect(container.read(workoutProvider).saved, isFalse);
  });

  testWidgets('saves a workout once when the rest notice fails', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring(notifications: _FailingNotifications());
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    await workout.start([plan.copyWith(reps: 2)]);
    _holdOnceThenSkip(container);

    await workout.save(perceivedExertion: 5, notes: '');
    expect(container.read(workoutProvider).saved, isTrue);
    await workout.save(perceivedExertion: 5, notes: '');
    final saved = (await container.read(trainingLogProvider.future)).workouts;
    expect(saved, hasLength(1));
  });

  testWidgets('keeps the results to save again when the storage declines', (
    tester,
  ) async {
    final store = DecliningStore.install()..declined.add('training.workouts');
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    await workout.start([plan.copyWith(reps: 2)]);
    _holdOnceThenSkip(container);
    await tester.pump();

    await expectLater(
      workout.save(perceivedExertion: 5, notes: ''),
      throwsA(isA<StorageException>()),
    );
    await tester.pump();
    expect(container.read(workoutProvider).saved, isFalse);
    expect(await store.stored('training.unsavedWorkout'), isNotNull);
    expect(container.read(trainingLogProvider).value!.workouts, isEmpty);

    store.declined.clear();
    await workout.save(perceivedExertion: 5, notes: '');
    await tester.pump();
    expect(container.read(workoutProvider).saved, isTrue);
    expect(await store.stored('training.unsavedWorkout'), isNull);
    expect(container.read(trainingLogProvider).value!.workouts, hasLength(1));
  });

  testWidgets('keeps the effort and notes when the app closes', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    await workout.start([plan.copyWith(reps: 2)]);
    _holdOnceThenSkip(container);
    workout
      ..rateExertion(8)
      ..writeNotes('Felt')
      ..writeNotes('Felt strong');
    await tester.pump();

    Future<WorkoutState> reopen() async {
      final reopened = _measuring()..listen(workoutProvider, (_, _) {});
      addTearDown(reopened.dispose);
      await tester.pump();
      return reopened.read(workoutProvider);
    }

    final restored = await reopen();
    expect((restored.perceivedExertion, restored.notes), (8, 'Felt strong'));
    expect(
      restored.actualSeconds,
      container.read(workoutProvider).actualSeconds,
    );

    // The results left by app 4.1.0 have neither.
    final prefs = await SharedPreferences.getInstance();
    const key = 'training.unsavedWorkout';
    final json = jsonDecode(prefs.getString(key)!) as Map<String, Object?>
      ..remove('perceivedExertion')
      ..remove('notes');
    await prefs.setString(key, jsonEncode(json));
    final older = await reopen();
    expect(older.phase, WorkoutPhase.done);
    expect((older.perceivedExertion, older.notes), (null, ''));

    // Notes still written while it saves do not leave it unsaved.
    final save = workout.save(perceivedExertion: 8, notes: 'Felt strong');
    workout.writeNotes('Felt strong!');
    await save;
    await tester.pump();
    expect(container.read(workoutProvider).saved, isTrue);
    expect(prefs.getString(key), isNull);
  });

  testWidgets('saves once when the app closes before it drops the results', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    await container.read(workoutProvider.notifier).start([
      plan.copyWith(reps: 2),
      plan.copyWith(hand: Hand.left, reps: 2),
    ]);
    _holdOnceThenSkip(container);
    await tester.pump();
    final prefs = await SharedPreferences.getInstance();
    final unsaved = prefs.getString('training.unsavedWorkout')!;
    await container
        .read(workoutProvider.notifier)
        .save(perceivedExertion: 5, notes: '');
    await tester.pump();
    // As left by an app closed right after the log was stored.
    await prefs.setString('training.unsavedWorkout', unsaved);

    final reopened = _measuring()..listen(workoutProvider, (_, _) {});
    addTearDown(reopened.dispose);
    await tester.pump();
    expect(reopened.read(workoutProvider).phase, WorkoutPhase.done);
    await reopened
        .read(workoutProvider.notifier)
        .save(perceivedExertion: 6, notes: '');
    final saved = (await reopened.read(trainingLogProvider.future)).workouts;
    expect(saved.single.perceivedExertion, 6);
  });

  testWidgets('notifies when the rest before the other gripper is over', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': jsonEncode([
        for (final tool in trainingTools)
          Benchmark(
            date: DateTime(2026, 10, 26),
            tool: tool,
            hand: Hand.right,
            forceKg: 30,
          ),
      ]),
      'training.gripperRestNotify': true,
    });
    final notifications = FakeNotifications();
    final container = _measuring(notifications: notifications);
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    Future<void> train(String tool) async {
      workout.reset();
      await workout.start([plan.copyWith(tool: tool, reps: 2)]);
      _holdOnceThenSkip(container);
      await workout.save(perceivedExertion: 5, notes: '');
    }

    await train('Photon');
    final saved = (await container.read(trainingLogProvider.future)).workouts;
    expect(notifications.calls, [
      'rest ${saved.single.date.add(const Duration(hours: 1))} Time for '
          'Spark: 60 min since your Photon workout.',
    ]);

    // Deleting the workout cancels its notice.
    notifications.calls.clear();
    await container.read(trainingLogProvider.notifier).deleteWorkouts(saved);
    expect(notifications.calls, ['cancel rest']);

    // Both grippers are trained today.
    await train('Photon');
    await train('Spark');
    expect(notifications.calls.last, 'cancel rest');

    // Turning it off cancels the notice.
    notifications.calls.clear();
    await container.read(gripperRestProvider.notifier).setNotify(false);
    expect(notifications.calls, ['cancel rest']);
  });

  testWidgets('stores the reminders and schedules them', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final notifications = FakeNotifications();
    final container = _measuring(notifications: notifications);
    addTearDown(container.dispose);
    const reminder = Reminder(
      tool: 'Spark',
      weekdays: [DateTime.monday, DateTime.friday],
      hour: 10,
      minute: 30,
    );

    await container.read(remindersProvider.notifier).set([reminder]);
    expect(notifications.calls, ['reminders Spark [1, 5] 10:30']);
    final reloaded = ProviderContainer();
    addTearDown(reloaded.dispose);
    final stored = await reloaded.read(remindersProvider.future);
    expect(stored.single.toJson(), reminder.toJson());
  });

  testWidgets('records the best 5 s of a benchmark pull', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final recorder = container.read(benchmarkRecorderProvider.notifier);

    await recorder.start();
    expect(container.read(benchmarkRecorderProvider).recording, isTrue);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    device.samples.add([..._pull(10, 1, 0), ..._pull(25, 6, 1000)]);
    await tester.pump();
    await recorder.stop();
    device.samples.add(_pull(40, 6, 7000));
    await tester.pump();

    final recording = container.read(benchmarkRecorderProvider);
    expect(recording.recording, isFalse);
    expect(recording.elapsedSeconds, 6.9);
    expect(recording.bestKg, closeTo(25, 1e-9));
    // The force until the stop, one point per sample.
    expect(recording.trace, hasLength(70));
    expect(recording.trace.last.x, closeTo(6.9, 1e-9));
    expect(recording.trace.last.y, 25);
  });

  testWidgets('makes no benchmark of a pull held for less than 5 s', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    BenchmarkRecording recording() => container.read(benchmarkRecorderProvider);

    await container.read(benchmarkRecorderProvider.notifier).start();
    // The wait before the pull is neither its time nor a part of its mean.
    device.samples.add(_pull(0, 6, 0));
    await tester.pump();
    expect(recording().recording, isTrue);
    expect((recording().elapsedSeconds, recording().bestKg), (0, null));
    for (final (kg, seconds, startMs) in [
      (40.0, 1.0, 6000),
      (0.0, 1.1, 7000),
    ]) {
      device.samples.add(_pull(kg, seconds, startMs));
      await tester.pump();
    }
    expect(recording().recording, isFalse);
    expect((recording().elapsedSeconds, recording().bestKg), (0.9, null));

    // A full pull, whose best 5 s starts with it.
    await container.read(benchmarkRecorderProvider.notifier).start();
    device.samples.add([
      ..._pull(0, 6, 0),
      ..._pull(30, 5.1, 6000),
      ..._pull(0, 1.1, 11100),
    ]);
    await tester.pump();
    expect(recording().recording, isFalse);
    expect(recording().elapsedSeconds, 5);
    expect(recording().bestKg, closeTo(30, 1e-9));
  });

  testWidgets('stops a benchmark pull once it is released', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final recorder = container.read(benchmarkRecorderProvider.notifier);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    BenchmarkRecording recording() => container.read(benchmarkRecorderProvider);

    await recorder.start();
    // Before the pull and briefly under the threshold, it goes on.
    device.samples.add([
      ..._pull(0, 2, 0),
      ..._pull(25, 3, 2000),
      ..._pull(1, 0.5, 5000),
      ..._pull(25, 3, 5500),
    ]);
    await tester.pump();
    expect(recording().recording, isTrue);

    device.samples.add(_pull(1, 1.1, 8500));
    await tester.pump();
    expect(recording().recording, isFalse);
    expect(recording().bestKg, isNotNull);
    expect(
      container.read(progressorProvider).measurement.isMeasuring,
      isTrue,
      reason: 'the benchmark did not start the measurement',
    );
  });

  testWidgets('records the live force, its max, attempts and every sample', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final feedback = _Feedback();
    final container = _measuring(feedback: feedback);
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    final recorder = container.read(liveRecorderProvider.notifier);
    LiveState live() => container.read(liveRecorderProvider);
    LiveRecording current() => live().current!;

    device
      ..link()
      ..setMeasuring(false);
    final starting = recorder.start();
    expect(live().starting, isTrue);
    await starting;
    expect(live().recording, isTrue);
    expect(live().starting, isFalse);
    expect(current().thresholdKg, 2);
    expect(device.starts, 1);
    // Timed from the first sample.
    device.samples.add([..._pull(10, 1, 500), ..._pull(30, 1, 1500)]);
    await tester.pump();
    expect(current().peak, const FlSpot(1, 30));
    expect(current().attempt?.peakKg, 30);

    recorder.resetPeak();
    expect(current().peak, isNull);
    // A tare moves the timeline back: the recording and the pull continue.
    device.samples.add(_pull(20, 1, 0));
    await tester.pump();
    expect(current().peak, const FlSpot(1.9, 20));
    // Released, the pull is an attempt.
    device.samples.add(_pull(0, 1.5, 1000));
    await tester.pump();
    expect(current().attempt, isNull);
    expect(current().attempts, [
      (startSeconds: 0.0, seconds: 2.8, peakKg: 30.0),
    ]);
    device.samples.add(_pull(25, 0.5, 2500));
    await tester.pump();
    expect(current().attempt, (startSeconds: 4.4, seconds: 0.4, peakKg: 25.0));
    expect(current().samples, isEmpty);

    await recorder.finish();
    device.samples.add(_pull(40, 1, 3000));
    await tester.pump();
    final finished = current();
    expect(live().recording, isFalse);
    expect(device.state.measurement.isMeasuring, isFalse);
    expect(finished.samples, hasLength(50));
    expect(finished.samples.first.timestampUs, 0);
    expect(finished.samples.last.timestampSec, closeTo(4.8, 1e-9));
    expect(finished.trace.first.x, 0);
    expect(finished.trace.last.x, closeTo(4.8, 1e-9));
    expect(finished.peak, const FlSpot(4.4, 25));
    // The finish ends the attempt still pulling.
    expect(finished.attempt, isNull);
    expect(finished.attempts.last.peakKg, 25);
    expect(finished.attempts, hasLength(2));
    // Not saved without a place to keep it, as on the web.
    expect(finished.id, isNull);
    expect(live().missedRange, isNull);
    expect(live().saveError, isNull);
    expect(feedback.events, ['screen true', 'screen false']);

    // A disconnect finishes the recording with the samples so far.
    await recorder.start();
    device.samples.add(_pull(15, 0.5, 0));
    await tester.pump();
    device.drop();
    await tester.pump();
    expect(live().recording, isFalse);
    expect(current().samples, hasLength(5));
    expect(current().peak, const FlSpot(0, 15));

    // A peak beyond the heaviest calibration point is flagged, until the next,
    // also when the device disconnects, which forgets the calibration.
    device
      ..link()
      ..setCalibration(heavyCalibration());
    await recorder.start();
    device.samples.add(_pull(90, 0.5, 0));
    await tester.pump();
    device
      ..setCalibration(null)
      ..drop();
    await tester.pump();
    expect(live().recording, isFalse);
    expect(live().missedRange, (min: 0.0, max: 82.0));
    device
      ..link()
      ..setCalibration(heavyCalibration());
    await recorder.start();
    expect(live().missedRange, isNull);

    // Resetting the maximum drops the warning with it.
    device.samples.add(_pull(90, 0.5, 0));
    await tester.pump();
    recorder.resetPeak();
    await recorder.finish();
    expect(live().missedRange, isNull);
  });

  testWidgets('checks a peak against the calibration it was pulled with', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer(
      overrides: [progressorProvider.overrideWith(_MeasuringProgressor.new)],
    );
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor
          ..setCalibration(heavyCalibration());
    final recorder = container.read(gripMaxRecorderProvider.notifier);
    BenchmarkRecording peak() => container.read(gripMaxRecorderProvider);

    await recorder.start();
    device.samples.add(_pull(80, 0.5, 0));
    await tester.pump();
    expect(peak().missedRange, isNull);
    device.samples.add(_pull(90, 0.5, 500));
    await tester.pump();
    await recorder.stop();
    expect(peak().missedRange, (min: 0.0, max: 82.0));
    // Such as after another tare.
    device.setCalibration(null);
    expect(peak().missedRange, (min: 0.0, max: 82.0));
    recorder.clear();
    expect(peak().missedRange, isNull);
  });

  testWidgets('shows a peak at the very end of a live recording', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    device.link();
    final recorder = container.read(liveRecorderProvider.notifier);
    await recorder.start();
    device.samples.add([
      ..._pull(5, 1.1, 0),
      const WeightMeasurement(weightKg: 30, timestampUs: 1050000),
    ]);
    await tester.pump();
    await recorder.finish();
    final finished = container.read(liveRecorderProvider).current!;
    expect(finished.peak, const FlSpot(1.05, 30));
    expect(finished.trace.last, finished.peak);
  });

  testWidgets('publishes a live recording with each point, not each batch', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    device.link();
    await container.read(liveRecorderProvider.notifier).start();
    var published = 0;
    container.listen(liveRecorderProvider, (_, _) => published++);

    // A batch every 10 ms: a point, then none until 0.1 s later.
    for (var ms = 0; ms <= 100; ms += 10) {
      device.samples.add([
        WeightMeasurement(weightKg: 5, timestampUs: ms * 1000),
      ]);
      await tester.pump();
    }
    expect(published, 2);
    expect(container.read(liveRecorderProvider).current!.trace, hasLength(2));
  });

  test('keeps finished live recordings to open and delete', () async {
    SharedPreferences.setMockInitialValues({});
    final directory = Directory.systemTemp.createTempSync('crimpdeq_test');
    addTearDown(() => directory.deleteSync(recursive: true));
    final container = _measuring(recordings: directory);
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    final recorder = container.read(liveRecorderProvider.notifier);
    device.link();

    await recorder.start();
    device.samples.add([
      ..._pull(1, 0.5, 0),
      ..._pull(12, 1.5, 500),
      ..._pull(1, 1.5, 2000),
      // Above the threshold by less than a gram.
      ..._pull(2.0004, 0.5, 3500),
    ]);
    await Future<void>.delayed(Duration.zero);
    final finishing = recorder.finish();
    // Started while the device stops: the finished recording is saved, with
    // the attempt ignored meanwhile.
    unawaited(recorder.ignoreAttempt(1, ignored: true));
    final next = recorder.start();
    await finishing;
    await next;
    expect(container.read(liveRecorderProvider).recording, isTrue);
    final saved = (await container.read(savedRecordingsProvider.future)).single;
    expect(saved.seconds, closeTo(3.9, 1e-9));
    expect(saved.peak, const FlSpot(0.5, 12));
    expect(saved.ignored, {1});
    expect(
      File('${directory.path}/${saved.id}.csv').readAsLinesSync()[36],
      '3.500000,2.0004',
    );
    expect(
      {for (final file in directory.listSync()) file.uri.pathSegments.last},
      {'${saved.id}.csv', '${saved.id}.json'},
    );
    await recorder.finish();

    // Read back, as after a restart: the same recording.
    final reloaded = _measuring(recordings: directory);
    addTearDown(reloaded.dispose);
    final listed = (await reloaded.read(savedRecordingsProvider.future)).single;
    expect(
      (listed.id, listed.startedAt, listed.thresholdKg, listed.seconds),
      (saved.id, saved.startedAt, saved.thresholdKg, saved.seconds),
    );
    expect(listed.peak, saved.peak);
    final reopened = reloaded.read(liveRecorderProvider.notifier);
    await reopened.open(listed);
    final opened = reloaded.read(liveRecorderProvider).current!;
    expect(opened.id, saved.id);
    expect(opened.samples, hasLength(40));
    expect(opened.peak, saved.peak);
    expect(opened.attempts.map((attempt) => attempt.peakKg), [12, 2.0004]);

    // An ignored attempt stays so, with its samples.
    await reopened.ignoreAttempt(0, ignored: true);
    await reopened.ignoreAttempt(1, ignored: true);
    await reopened.ignoreAttempt(1, ignored: false);
    final again = _measuring(recordings: directory);
    addTearDown(again.dispose);
    await again
        .read(liveRecorderProvider.notifier)
        .open((await again.read(savedRecordingsProvider.future)).single);
    final kept = again.read(liveRecorderProvider).current!;
    expect(kept.ignored, {0});
    expect(kept.attempts, hasLength(2));
    expect(kept.samples, hasLength(40));

    // Nor does the storage mix two changes at once: the last one stays.
    await Future.wait([
      reopened.ignoreAttempt(1, ignored: true),
      reopened.ignoreAttempt(0, ignored: false),
    ]);
    Future<Set<int>> stored() async {
      final container = _measuring(recordings: directory);
      addTearDown(container.dispose);
      return (await container.read(savedRecordingsProvider.future))
          .single
          .ignored;
    }

    expect(await stored(), {1});

    // One that is not stored goes back: a folder is where its file goes.
    final blocked = Directory('${directory.path}/${listed.id}.json.tmp')
      ..createSync();
    await expectLater(
      reopened.ignoreAttempt(0, ignored: true),
      throwsA(isA<FileSystemException>()),
    );
    expect(reloaded.read(liveRecorderProvider).current!.ignored, {1});
    blocked.deleteSync();

    // An opening that ends after a start leaves the recording.
    final opening = reopened.open(listed);
    await reopened.start();
    await opening;
    expect(reloaded.read(liveRecorderProvider).recording, isTrue);
    await reopened.finish();

    // Deleting the recording shown closes it.
    await reopened.open(listed);
    await reopened.delete(listed);
    expect(reloaded.read(liveRecorderProvider).current, isNull);
    expect(await reloaded.read(savedRecordingsProvider.future), isEmpty);
    expect(directory.listSync(), isEmpty);
  });

  test('keeps every sample of a long live recording', () async {
    SharedPreferences.setMockInitialValues({});
    final directory = Directory.systemTemp.createTempSync('crimpdeq_test');
    addTearDown(() => directory.deleteSync(recursive: true));
    final container = _measuring(recordings: directory);
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    final recorder = container.read(liveRecorderProvider.notifier);
    LiveRecording current() => container.read(liveRecorderProvider).current!;
    device.link();
    await recorder.start();
    // 40 s at 1000 samples/s, longer than a part of the file, written or
    // read, whose ends fall within a line.
    final samples = [
      for (var ms = 0; ms < 40000; ms++)
        WeightMeasurement(weightKg: ms % 997 / 7, timestampUs: ms * 1000),
    ];
    for (var i = 0; i < samples.length; i += 20) {
      device.samples.add(samples.sublist(i, i + 20));
      await Future<void>.delayed(Duration.zero);
    }
    // Two points every 0.1 s, only of the latest 15 s.
    expect(current().trace.length, lessThan(310));
    await recorder.finish();
    final finished = current();
    expect(finished.trace.length, closeTo(800, 3));

    final saved = (await container.read(savedRecordingsProvider.future)).single;
    await recorder.open(saved);
    expect(current().samples, samples);
    expect(current().trace, finished.trace);
    expect(current().attempts, finished.attempts);
    expect(utf8.decode(await forceCsvBytes(samples)), forceCsv(samples).join());

    // Deleted while its file is read, it does not open.
    final opening = recorder.open(saved);
    await recorder.delete(saved);
    await opening;
    expect(container.read(liveRecorderProvider).current, isNull);
  });

  test('lists the other live recordings when one is damaged', () async {
    final directory = Directory.systemTemp.createTempSync('crimpdeq_test');
    addTearDown(() => directory.deleteSync(recursive: true));
    const good =
        '{"id":"2","startedAt":"2026-10-27T07:20:00.000","thresholdKg":2,'
        '"seconds":107,"peak":[95,5.3]}';
    final files = {
      '1.json': good.substring(0, 40),
      '2.json': good,
      '3.json': '{"id":"3"}',
      '4.json': '',
    };
    for (final MapEntry(key: name, value: json) in files.entries) {
      File('${directory.path}/$name').writeAsStringSync(json);
    }
    final container = _measuring(recordings: directory);
    addTearDown(container.dispose);
    final saved = await container.read(savedRecordingsProvider.future);
    expect(saved.single.id, '2');
    expect(container.read(savedRecordingsProvider.notifier).unreadable, 3);
    expect(directory.listSync(), hasLength(4));
  });

  testWidgets('measures again when the measurement stops mid-recording', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    final recorder = container.read(liveRecorderProvider.notifier);
    device.link();

    await recorder.start();
    // Like a start that gave way to the recording, which stops the device.
    device.setMeasuring(false);
    await tester.pump();
    expect(device.starts, 1);
    expect(container.read(liveRecorderProvider).recording, isTrue);
    expect(device.state.measurement.isMeasuring, isTrue);

    // A restart that fails finishes the recording instead of retrying.
    device.failStarts = true;
    device.setMeasuring(false);
    await tester.pump();
    await tester.pump();
    expect(device.starts, 2);
    expect(container.read(liveRecorderProvider).recording, isFalse);
  });

  test('exports the samples as CSV in seconds and kg', () {
    expect(
      forceCsv(const [
        WeightMeasurement(weightKg: 0.5, timestampUs: 0),
        WeightMeasurement(weightKg: 12.34567, timestampUs: 1001500),
      ]).join(),
      'time_s,force_kg\n'
      '0.000000,0.500\n'
      '1.001500,12.346\n',
    );
  });

  testWidgets('keeps the reps done when the user disconnects', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    WorkoutState state() => container.read(workoutProvider);

    await workout.start([plan]);
    device.link();
    workout.addSamples([
      ..._pull(0, 1, 0),
      ..._pull(12, 5, 1000),
      ..._pull(0, 1.1, 6000),
    ]);
    expect(state().phase, WorkoutPhase.rest);

    device.drop();
    expect(state().phase, WorkoutPhase.done);
    expect(state().endedEarly, WorkoutEnd.disconnected);
    expect(state().actualSeconds, [closeTo(4.9, 1e-9)]);
    // The rest timer stopped with it.
    await tester.pump(const Duration(seconds: 10));
    expect(state().phase, WorkoutPhase.done);

    await workout.save(perceivedExertion: 5, notes: '');
    final saved = (await container.read(trainingLogProvider.future)).workouts;
    // The averages cover the rep done.
    expect(saved.single.targetSeconds, hasLength(3));
    expect(saved.single.meanTargetSeconds, 10);
    expect(saved.single.expectedFirstSeconds, idealFirstHangSeconds(12, 30));
  });

  testWidgets('abandons a workout disconnected before the first rep', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;

    await container.read(workoutProvider.notifier).start([plan]);
    device.link();
    device.drop();
    expect(container.read(workoutProvider).phase, WorkoutPhase.idle);
  });

  testWidgets('waits for a lost connection to come back', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    WorkoutState state() => container.read(workoutProvider);

    await workout.start([plan]);
    device.link();
    workout.addSamples([
      ..._pull(0, 1, 0),
      ..._pull(12, 5, 1000),
      ..._pull(0, 1.1, 6000),
    ]);
    expect(state().phase, WorkoutPhase.rest);

    // The rest goes on without the device, and the hold waits for it.
    device.lose();
    await tester.pump(const Duration(seconds: 10));
    expect(state().phase, WorkoutPhase.hold);
    expect(state().endedEarly, isNull);
    expect(device.starts, 0);

    // Back, it measures again, and the hold counts the samples.
    device.link();
    await tester.pump();
    expect(device.starts, 1);
    expect(container.read(progressorProvider).measurement.isMeasuring, isTrue);
    workout.addSamples(_pull(12, 2, 0));
    expect(state().holding, isTrue);

    await workout.stop();
    // The workout measured again, so it stops the measurement.
    expect(container.read(progressorProvider).measurement.isMeasuring, isFalse);
  });

  testWidgets('measures again when the measurement stops mid-workout', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;

    await container.read(workoutProvider.notifier).start([plan]);
    device.link();
    device.setMeasuring(false);
    expect(device.starts, 1);
    await container.read(workoutProvider.notifier).stop();
    // Stopping the workout does not restart the measurement.
    expect(device.starts, 1);
  });

  testWidgets('ends a workout and a pull when measuring cannot restart', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    final workout = container.read(workoutProvider.notifier);
    final recorder = container.read(benchmarkRecorderProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);

    await workout.start([plan]);
    device.link();
    workout.addSamples([
      ..._pull(0, 1, 0),
      ..._pull(12, 5, 1000),
      ..._pull(0, 1.1, 6000),
    ]);
    device.failStarts = true;
    device.setMeasuring(false);
    await tester.pump();
    // One restart, not one per failure, then the reps done stay to save.
    expect(device.starts, 1);
    expect(state().phase, WorkoutPhase.done);
    expect(state().endedEarly, WorkoutEnd.measurementFailed);

    device.failStarts = false;
    await recorder.start();
    expect(device.starts, 2);
    device.failStarts = true;
    device.setMeasuring(false);
    await tester.pump();
    expect(device.starts, 3);
    expect(container.read(benchmarkRecorderProvider).recording, isFalse);
  });

  testWidgets('cues the rests and holds and keeps the screen on', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final feedback = _Feedback();
    final container = _measuring(feedback: feedback);
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    final events = feedback.events;

    await workout.start([plan.copyWith(restSeconds: 6, reps: 2)]);
    expect(events, ['screen true', 'go']);
    events.clear();

    // The 10 s target, reached once.
    workout.addSamples([..._pull(0, 1, 0), ..._pull(12, 10.2, 1000)]);
    workout.addSamples(_pull(12, 1, 11200));
    expect(events, ['go']);
    workout.addSamples(_pull(0, 1.1, 12200));
    // The 6 s rest: 5 s left, then 2 and 1 s.
    await tester.pump(const Duration(seconds: 6));
    expect(events.sublist(1), ['restWarning', 'countdown', 'countdown', 'go']);
    events.clear();

    workout.skip();
    expect(events, ['screen false']);

    await container.read(soundsMutedProvider.notifier).toggle();
    events.clear();
    await workout.start([plan]);
    workout.skip();
    await tester.pump(const Duration(seconds: 6));
    expect(events, ['screen true']);
    await workout.stop();
    expect(events, ['screen true', 'screen false']);
  });

  testWidgets('keeps a stored mute from the first cue', (tester) async {
    SharedPreferences.setMockInitialValues({'training.muted': true});
    final feedback = _Feedback();
    final container = _measuring(feedback: feedback);
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);

    await workout.start([plan]);
    expect(container.read(workoutProvider).phase, WorkoutPhase.hold);
    expect(feedback.events, ['screen true']);
    await workout.stop();
  });

  testWidgets('measures again when the measurement stops mid-pull', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    final recorder = container.read(benchmarkRecorderProvider.notifier);

    device.setMeasuring(false);
    await recorder.start();
    device.link();
    expect(device.starts, 1);
    device.setMeasuring(false);
    expect(device.starts, 2);
    await recorder.stop();
    // Stopping the pull stops the measurement without restarting it.
    expect(device.starts, 2);
    expect(container.read(progressorProvider).measurement.isMeasuring, isFalse);
  });

  testWidgets('starts a workout and a pull once for a second tap', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    final workout = container.read(workoutProvider.notifier);
    final recorder = container.read(benchmarkRecorderProvider.notifier);

    // A tap while the measurement starts must not subscribe again, or the
    // stop leaves a subscription behind.
    device.setMeasuring(false);
    await Future.wait([
      workout.start([plan]),
      workout.start([plan]),
    ]);
    await workout.stop();
    expect(device.samples.hasListener, isFalse);

    device.setMeasuring(false);
    await Future.wait([recorder.start(), recorder.start()]);
    await recorder.stop();
    expect(device.samples.hasListener, isFalse);
  });

  for (final (name, loadedSeconds, waits) in [
    ('waits for a load left on through the rest to drop', 4.0, true),
    ('starts with a pull begun in the last seconds of rest', 2.0, false),
  ]) {
    testWidgets(name, (tester) async {
      SharedPreferences.setMockInitialValues({});
      final container = _measuring();
      addTearDown(container.dispose);
      final workout = container.read(workoutProvider.notifier);
      WorkoutState state() => container.read(workoutProvider);

      // The 10 s rest after the first rep, loaded for its last seconds.
      await workout.start([plan.copyWith(restSeconds: 10)]);
      workout.skip();
      final loadedFromMs = ((10 - loadedSeconds) * 1000).round();
      workout.addSamples([
        ..._pull(0, loadedFromMs / 1000, 0),
        ..._pull(5, loadedSeconds, loadedFromMs),
      ]);
      await tester.pump(const Duration(seconds: 10));
      expect(state().phase, WorkoutPhase.hold);
      expect(state().waitingForRelease, waits);

      workout.addSamples(_pull(5, 1, 10000));
      expect(state().holding, !waits);
      await workout.stop();
    });
  }

  testWidgets('waits for a load on at the start to drop', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);

    await workout.start([plan]);
    // Until a sample shows the load, nothing is reported.
    expect(state().waitingForRelease, isFalse);
    workout.addSamples(_pull(5, 2, 0));
    expect(state().waitingForRelease, isTrue);
    expect(state().holding, isFalse);

    workout.addSamples([..._pull(0, 0.5, 2000), ..._pull(5, 1, 2500)]);
    expect(state().waitingForRelease, isFalse);
    expect(state().holding, isTrue);
    await workout.stop();
  });

  testWidgets('waits after the rest for a pull above the stored threshold', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'training.holdThresholdKg': 5.0});
    final container = _measuring();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);

    await workout.start([plan.copyWith(restSeconds: 6)]);
    workout.skip();
    await tester.pump(const Duration(seconds: 6));
    expect(state().phase, WorkoutPhase.hold);
    expect(state().rep, 2);

    // 10 s at 5 kg or less, as time passes.
    for (var second = 0; second < 10; second++) {
      workout.addSamples(_pull(second.isEven ? 5 : 0.5, 1, second * 1000));
      await tester.pump(const Duration(seconds: 1));
    }
    expect(state().holding, isFalse);
    expect(state().heldSeconds, 0);
    expect(state().phase, WorkoutPhase.hold);

    // The first sample above 5 kg starts the hold, so 2 s of samples hold
    // 1.9 s.
    workout.addSamples(_pull(12, 2, 10000));
    expect(state().holding, isTrue);
    expect(state().heldSeconds, 1.9);
    await workout.stop();
  });

  testWidgets('stores the hold threshold', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    expect(await container.read(holdThresholdProvider.future), 2);
    await container.read(holdThresholdProvider.notifier).set(3.5);

    final reloaded = ProviderContainer();
    addTearDown(reloaded.dispose);
    expect(await reloaded.read(holdThresholdProvider.future), 3.5);
  });

  testWidgets('stores one body weight per day, in day order', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(bodyWeightsProvider.notifier);
    final later = BodyWeight(day: DateTime(2026, 10, 26), kg: 68);
    // Overlapping, so neither drops the other.
    await Future.wait([
      notifier.add(later),
      notifier.add(BodyWeight(day: DateTime(2026, 10, 20), kg: 70)),
    ]);
    await notifier.add(BodyWeight(day: DateTime(2026, 10, 20), kg: 71));
    await notifier.delete(later);
    await notifier.add(later);

    final reloaded = ProviderContainer();
    addTearDown(reloaded.dispose);
    expect(
      [
        for (final weight in await reloaded.read(bodyWeightsProvider.future))
          (weight.day, weight.kg),
      ],
      [(DateTime(2026, 10, 20), 71.0), (DateTime(2026, 10, 26), 68.0)],
    );
  });
  testWidgets('keeps the body weights when the storage declines', (
    tester,
  ) async {
    final store = DecliningStore.install()
      ..declined.add('training.bodyWeights');
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(bodyWeightsProvider.notifier);
    final weight = BodyWeight(day: DateTime(2026, 10, 26), kg: 68);
    await expectLater(notifier.add(weight), throwsA(isA<StorageException>()));
    expect(await container.read(bodyWeightsProvider.future), isEmpty);

    store.declined.clear();
    await notifier.add(weight);
    expect(await container.read(bodyWeightsProvider.future), hasLength(1));
  });

  testWidgets('saves a readiness check again after the storage declines', (
    tester,
  ) async {
    final store = DecliningStore.install()..declined.add('training.readiness');
    final container = _measuring();
    addTearDown(container.dispose);
    final warmup = container.read(warmupProvider.notifier);
    await warmup.start(
      WarmupKind.readiness,
      readinessCheck([
        for (final hand in Hand.values)
          Benchmark(
            date: DateTime(2026, 10, 26),
            tool: 'Photon',
            hand: hand,
            forceKg: 20,
          ),
      ]),
    );
    warmup.skip();
    warmup.addSamples([
      ..._pull(0, 1, 0),
      ..._pull(18, 6, 1000),
      ..._pull(0, 1.1, 7000),
    ]);
    warmup.addSamples([
      ..._pull(0, 0.5, 19500),
      ..._pull(18, 6, 20000),
      ..._pull(0, 1.1, 26000),
    ]);
    await tester.pump();
    WarmupState state() => container.read(warmupProvider);
    expect(state().phase, WorkoutPhase.done);
    expect((state().saved, state().saveFailed), (false, true));

    store.declined.clear();
    // Once for a second tap.
    await Future.wait([warmup.saveReadiness(), warmup.saveReadiness()]);
    expect((state().saved, state().saveFailed), (true, false));
    final log = await container.read(trainingLogProvider.future);
    expect(log.readiness, hasLength(1));
  });

  testWidgets('ends each warm-up hold at its target or release', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final feedback = _Feedback();
    final container = _measuring(feedback: feedback);
    addTearDown(container.dispose);
    final warmup = container.read(warmupProvider.notifier);
    WarmupState state() => container.read(warmupProvider);
    const steps = <WarmupStep>[
      (
        tool: 'Spark',
        hand: Hand.left,
        benchmarkKg: 40,
        forceKg: 16,
        seconds: 3,
        restSeconds: 0,
      ),
      (
        tool: 'Spark',
        hand: Hand.right,
        benchmarkKg: 50,
        forceKg: 20,
        seconds: 2,
        restSeconds: 4,
      ),
    ];

    // The first hold, without a rest before it.
    await warmup.start(WarmupKind.climbing, steps);
    expect(state().phase, WorkoutPhase.hold);
    expect(feedback.events, ['screen true', 'go']);

    // 3 s held, so the rest starts without waiting for the release.
    warmup.addSamples([..._pull(0, 0.5, 0), ..._pull(16, 4, 500)]);
    expect(state().phase, WorkoutPhase.rest);
    expect(state().step, 1);
    expect(state().restRemainingSeconds, 4);
    expect(state().bestKg, [null]);

    await tester.pump(const Duration(seconds: 4));
    expect(state().phase, WorkoutPhase.hold);
    warmup.addSamples(_pull(20, 1, 10000));
    expect(state().holding, isTrue);
    expect(state().heldSeconds, 0.9);
    // Released before the target, the last hold ends the warm-up.
    warmup.addSamples(_pull(0, 1.1, 11000));
    expect(state().phase, WorkoutPhase.done);
    expect(state().bestKg, [null, null]);
    // Each hold's end cues, released early too.
    expect(feedback.events, [
      'screen true',
      'go',
      'go',
      'countdown',
      'countdown',
      'go',
      'go',
      'screen false',
    ]);

    // A warm-up stores nothing.
    await tester.pump();
    expect(state().saved, isFalse);
    expect((await container.read(trainingLogProvider.future)).readiness, []);
  });

  testWidgets('rests each hand between its own holds', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final feedback = _Feedback();
    final container = _measuring(feedback: feedback);
    addTearDown(container.dispose);
    final warmup = container.read(warmupProvider.notifier);
    WarmupState state() => container.read(warmupProvider);
    WarmupStep step(Hand hand, int restSeconds) => (
      tool: 'Photon',
      hand: hand,
      benchmarkKg: 20.0,
      forceKg: 6.0,
      seconds: 2,
      restSeconds: restSeconds,
    );

    await warmup.start(WarmupKind.training, [
      step(Hand.left, 0),
      step(Hand.right, 0),
      step(Hand.left, 15),
    ]);
    warmup.addSamples([..._pull(0, 0.5, 0), ..._pull(6, 2.5, 500)]);
    // The right hand has rested since the start: its hold follows at once,
    // and waits for the left pull, still on, to drop.
    expect(state().phase, WorkoutPhase.hold);
    expect(state().step, 1);
    warmup.addSamples(_pull(6, 1, 3000));
    expect(state().waitingForRelease, isTrue);
    expect(state().holding, isFalse);

    // The left hand rests 10 s of its 15 s through the right hold.
    await tester.pump(const Duration(seconds: 10));
    warmup.addSamples([..._pull(0, 0.5, 4000), ..._pull(6, 2.5, 4500)]);
    expect(state().phase, WorkoutPhase.rest);
    expect(state().step, 2);
    expect(state().restRemainingSeconds, 5);
    await tester.pump(const Duration(seconds: 4));
    expect(state().restRemainingSeconds, 1);
    await tester.pump(const Duration(seconds: 1));
    expect(state().phase, WorkoutPhase.hold);
    // Each hold's end cues the next, and the rest its own.
    expect(feedback.events, [
      'screen true',
      'go',
      'go',
      'go',
      'restWarning',
      'countdown',
      'countdown',
      'go',
    ]);
    await warmup.stop();
  });

  testWidgets('warns once when a hold pulls well over its target', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final feedback = _Feedback();
    final container = _measuring(feedback: feedback);
    addTearDown(container.dispose);
    final warmup = container.read(warmupProvider.notifier);
    WarmupState state() => container.read(warmupProvider);

    await warmup.start(WarmupKind.training, const [
      (
        tool: 'Spark',
        hand: Hand.right,
        benchmarkKg: 30.0,
        forceKg: 12.0,
        seconds: 20,
        restSeconds: 0,
      ),
    ]);
    feedback.events.clear();
    warmup.addSamples([..._pull(0, 0.5, 0), ..._pull(12, 2, 500)]);
    expect(state().overshooting, isFalse);

    // More than 15% over 12 kg warns once, and stays on above 10% over.
    warmup.addSamples(_pull(14, 1, 2500));
    expect(state().overshooting, isTrue);
    warmup.addSamples([..._pull(13.5, 0.5, 3500), ..._pull(14, 0.5, 4000)]);
    expect(state().overshooting, isTrue);
    expect(feedback.events, ['easeOff']);

    // Back near the target, a new overshoot warns again.
    warmup.addSamples(_pull(12.5, 1, 4500));
    expect(state().overshooting, isFalse);
    warmup.addSamples(_pull(14, 1, 5500));
    expect(feedback.events, ['easeOff', 'easeOff']);
    await warmup.stop();
  });

  testWidgets('counts the warm-up rest while the app is suspended', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final app = Suspension();
    await app.run(() async {
      final container = _measuring();
      addTearDown(container.dispose);
      final warmup = container.read(warmupProvider.notifier);
      WarmupState state() => container.read(warmupProvider);
      await warmup.start(WarmupKind.training, const [
        (
          tool: 'Photon',
          hand: Hand.left,
          benchmarkKg: 20.0,
          forceKg: 6.0,
          seconds: 2,
          restSeconds: 30,
        ),
      ]);
      app.suspend(const Duration(seconds: 10));
      await tester.pump(const Duration(seconds: 1));
      expect(state().restRemainingSeconds, 19);
      warmup.togglePause();
      app.suspend(const Duration(minutes: 1));
      warmup.togglePause();
      await tester.pump(const Duration(seconds: 1));
      expect(state().restRemainingSeconds, 18);
      await warmup.stop();
    });
  });

  testWidgets('rests a warm-up hand from its hold, not from a suspension', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final app = Suspension();
    await app.run(() async {
      final container = _measuring();
      addTearDown(container.dispose);
      final warmup = container.read(warmupProvider.notifier);
      WarmupState state() => container.read(warmupProvider);
      await warmup.start(WarmupKind.training, [
        for (final restSeconds in [0, 30])
          (
            tool: 'Photon',
            hand: Hand.left,
            benchmarkKg: 20.0,
            forceKg: 6.0,
            seconds: 2,
            restSeconds: restSeconds,
          ),
      ]);
      // The samples that end the hold come before the first tick after it.
      app.suspend(const Duration(minutes: 1));
      warmup.addSamples([..._pull(0, 0.5, 0), ..._pull(6, 3, 500)]);
      expect(state().phase, WorkoutPhase.rest);
      expect(state().restRemainingSeconds, 30);
      await tester.pump(const Duration(seconds: 1));
      expect(state().restRemainingSeconds, 29);
      await warmup.stop();
    });
  });

  testWidgets('counts the rest down after a training warm-up', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final feedback = _Feedback();
    final container = _measuring(feedback: feedback);
    addTearDown(container.dispose);
    final warmup = container.read(warmupProvider.notifier);
    WarmupState state() => container.read(warmupProvider);
    const step = (
      tool: 'Photon',
      hand: Hand.left,
      benchmarkKg: 20.0,
      forceKg: 6.0,
      seconds: 2,
      restSeconds: 0,
    );

    await warmup.start(WarmupKind.training, const [step]);
    warmup.addSamples([..._pull(0, 0.5, 0), ..._pull(6, 3, 500)]);
    expect(state().phase, WorkoutPhase.done);
    expect(state().restRemainingSeconds, workoutRestSeconds);
    feedback.events.clear();

    // The rest cues, then the workout's.
    await tester.pump(const Duration(seconds: workoutRestSeconds - 5));
    expect(state().restRemainingSeconds, 5);
    await tester.pump(const Duration(seconds: 10));
    expect(state().restRemainingSeconds, 0);
    expect(feedback.events, ['restWarning', 'countdown', 'countdown', 'go']);

    // A rest that ended while the app was suspended is over without a cue.
    final app = Suspension();
    await app.run(() async {
      await warmup.start(WarmupKind.training, const [step]);
      warmup.addSamples([..._pull(0, 0.5, 5000), ..._pull(6, 3, 5500)]);
      feedback.events.clear();
      app.suspend(const Duration(seconds: 30));
      await tester.pump(const Duration(seconds: 1));
      expect(state().restRemainingSeconds, workoutRestSeconds - 31);
      app.suspend(const Duration(hours: 1));
      await tester.pump(const Duration(seconds: 3));
      expect(state().restRemainingSeconds, 0);
      expect(feedback.events, isEmpty);
    });

    // Leaving the results ends the countdown.
    await warmup.start(WarmupKind.training, const [step]);
    warmup.addSamples([..._pull(0, 0.5, 10000), ..._pull(6, 3, 10500)]);
    warmup.reset();
    await tester.pump(const Duration(seconds: 5));
    expect(state().restRemainingSeconds, 0);
  });

  testWidgets('stores the readiness pulls of at least 5 s', (tester) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final warmup = container.read(warmupProvider.notifier);
    WarmupState state() => container.read(warmupProvider);
    final steps = readinessCheck([
      for (final (hand, forceKg) in [(Hand.left, 20.0), (Hand.right, 30.0)])
        Benchmark(
          date: DateTime(2026, 10, 26),
          tool: 'Photon',
          hand: hand,
          forceKg: forceKg,
        ),
    ]);

    await warmup.start(WarmupKind.readiness, steps);
    expect(state().phase, WorkoutPhase.rest);
    expect(state().restRemainingSeconds, 180);
    warmup.skip();
    // The best 5 s of a 6 s pull, after its start.
    warmup.addSamples([
      ..._pull(0, 0.5, 0),
      ..._pull(15, 1, 500),
      ..._pull(18, 6, 1500),
    ]);
    expect(state().bestKg, [18]);

    // The right hand rests through the left rest and pull, so its pull
    // follows at once. Under 5 s held, it is not measured.
    expect(state().phase, WorkoutPhase.hold);
    expect(state().step, 1);
    warmup.addSamples([
      ..._pull(0, 0.5, 20000),
      ..._pull(25, 3, 20500),
      ..._pull(0, 1.1, 23500),
    ]);
    expect(state().phase, WorkoutPhase.done);
    expect(state().bestKg, [18, null]);

    await tester.pump();
    expect(state().saved, isTrue);
    final reloaded = ProviderContainer();
    addTearDown(reloaded.dispose);
    final check = (await reloaded.read(trainingLogProvider.future)).readiness;
    expect(check.single.tool, 'Photon');
    expect(check.single.pulls, [
      (hand: Hand.left, forceKg: 18.0, benchmarkKg: 20.0),
    ]);
  });

  testWidgets('gives way to a session started while waiting for the device', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    final workout = container.read(workoutProvider.notifier);
    final warmup = container.read(warmupProvider.notifier);
    final recorder = container.read(benchmarkRecorderProvider.notifier);
    final live = container.read(liveRecorderProvider.notifier);
    final steps = trainingWarmup(
      [
        for (final hand in Hand.values)
          Benchmark(
            date: DateTime(2026, 10, 26),
            tool: 'Photon',
            hand: hand,
            forceKg: 30,
          ),
      ],
      'Photon',
      heavy: false,
    );

    // Each starts before the other has the device: one runs.
    device.link();
    for (final workoutFirst in [true, false]) {
      device.setMeasuring(false);
      final starts = [
        () => workout.start([plan]),
        () => warmup.start(WarmupKind.training, steps),
      ];
      await Future.wait([
        for (final start in workoutFirst ? starts : starts.reversed) start(),
      ]);
      await tester.pump();
      final workoutRunning = container.read(workoutProvider).isRunning;
      expect(container.read(warmupProvider).isRunning, !workoutRunning);
      // Measuring, whichever started the measurement, until the end.
      expect(
        container.read(progressorProvider).measurement.isMeasuring,
        isTrue,
      );
      await recorder.start();
      expect(container.read(benchmarkRecorderProvider).recording, isFalse);
      await live.start();
      expect(container.read(liveRecorderProvider).recording, isFalse);
      expect(container.read(liveRecorderProvider).starting, isFalse);
      await (workoutRunning ? workout.stop() : warmup.stop());
      expect(
        container.read(progressorProvider).measurement.isMeasuring,
        isFalse,
      );
      expect(device.samples.hasListener, isFalse);
    }

    // A running warm-up keeps the workout and the pull from starting.
    await warmup.start(WarmupKind.training, steps);
    await workout.start([plan]);
    await recorder.start();
    await live.start();
    expect(container.read(workoutProvider).phase, WorkoutPhase.idle);
    expect(container.read(benchmarkRecorderProvider).recording, isFalse);
    expect(container.read(liveRecorderProvider).recording, isFalse);
    await warmup.stop();

    // A live recording keeps the others from starting.
    await live.start();
    await workout.start([plan]);
    await warmup.start(WarmupKind.training, steps);
    await recorder.start();
    expect(container.read(workoutProvider).phase, WorkoutPhase.idle);
    expect(container.read(warmupProvider).isRunning, isFalse);
    expect(container.read(benchmarkRecorderProvider).recording, isFalse);
    await live.finish();
  });

  testWidgets('leaves a load left on out of the readiness maximum', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final warmup = container.read(warmupProvider.notifier);
    WarmupState state() => container.read(warmupProvider);
    final steps = readinessCheck([
      for (final hand in Hand.values)
        Benchmark(
          date: DateTime(2026, 10, 26),
          tool: 'Photon',
          hand: hand,
          forceKg: 30,
        ),
    ]);

    // 40 kg left on through the end of the rest, and 5 s more after it.
    await warmup.start(WarmupKind.readiness, steps);
    warmup.addSamples(_pull(40, 4, 0));
    await tester.pump(const Duration(seconds: readinessRestSeconds));
    expect(state().phase, WorkoutPhase.hold);
    expect(state().waitingForRelease, isTrue);
    warmup.addSamples([
      ..._pull(40, 5, 4000),
      ..._pull(0, 0.5, 9000),
      ..._pull(20, 7, 9500),
    ]);
    expect(state().bestKg, [20]);
    await warmup.stop();
  });

  testWidgets('keeps the readiness pulls done when the device disconnects', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    final container = _measuring();
    addTearDown(container.dispose);
    final warmup = container.read(warmupProvider.notifier);
    final device =
        container.read(progressorProvider.notifier) as _MeasuringProgressor;
    WarmupState state() => container.read(warmupProvider);
    final steps = readinessCheck([
      for (final hand in Hand.values)
        Benchmark(
          date: DateTime(2026, 10, 26),
          tool: 'Photon',
          hand: hand,
          forceKg: 30,
        ),
    ]);

    await warmup.start(WarmupKind.readiness, steps);
    device.link();
    warmup.skip();
    warmup.addSamples([..._pull(0, 0.5, 0), ..._pull(27, 6.5, 500)]);
    device.drop();
    expect(state().phase, WorkoutPhase.done);
    expect(state().endedEarly, WorkoutEnd.disconnected);
    // The rest timer stopped with it.
    await tester.pump(const Duration(seconds: 20));
    expect(state().phase, WorkoutPhase.done);
    expect(state().saved, isTrue);
    final readiness = (await container.read(trainingLogProvider.future))
        .readiness;
    expect(readiness.single.pulls.single.forceKg, 27);

    // Stopping a running check stores nothing more.
    warmup.reset();
    await warmup.start(WarmupKind.readiness, steps);
    await warmup.stop();
    expect(state().phase, WorkoutPhase.idle);
    expect(
      (await container.read(trainingLogProvider.future)).readiness,
      hasLength(1),
    );
  });
}

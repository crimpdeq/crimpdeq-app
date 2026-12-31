import 'dart:async';
import 'dart:convert';

import 'package:crimpdeq/models/backup.dart';
import 'package:crimpdeq/models/custom_models.dart';
import 'package:crimpdeq/models/progressor_models.dart';
import 'package:crimpdeq/models/training_models.dart';
import 'package:crimpdeq/providers/custom_provider.dart';
import 'package:crimpdeq/providers/progressor_provider.dart';
import 'package:crimpdeq/providers/schedule_provider.dart';
import 'package:crimpdeq/providers/storage.dart';
import 'package:crimpdeq/providers/training_provider.dart';
import 'package:crimpdeq/providers/workout_feedback_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/custom_training.dart';
import '../support/declining_store.dart';
import '../support/fake_notifications.dart';

/// Measures without Bluetooth; the test feeds the samples.
class _Progressor extends ProgressorNotifier {
  final samples = StreamController<List<WeightMeasurement>>.broadcast(
    sync: true,
  );

  @override
  ProgressorState build() =>
      const ProgressorState(measurement: MeasurementState(isMeasuring: true));

  @override
  Stream<List<WeightMeasurement>> get sampleBatches => samples.stream;

  @override
  Future<void> startMeasurement() async =>
      state = state.copyWith.measurement(isMeasuring: true);

  @override
  Future<void> stopMeasurement() async =>
      state = state.copyWith.measurement(isMeasuring: false);

  /// Like the user disconnecting.
  void drop() => state = const ProgressorState();

  /// Like a connection lost out of range, which the app looks for again.
  void lose() =>
      state = const ProgressorState(connection: DeviceConnection(lost: true));
}

class _Feedback extends WorkoutFeedback {
  final cues = <WorkoutCue>[];

  @override
  Future<void> play(WorkoutCue cue) async => cues.add(cue);

  @override
  Future<void> keepScreenOn(bool on) async {}
}

ProviderContainer _container([_Feedback? feedback]) => ProviderContainer(
  overrides: [
    progressorProvider.overrideWith(_Progressor.new),
    workoutFeedbackProvider.overrideWithValue(feedback ?? _Feedback()),
    trainingNotificationsProvider.overrideWithValue(FakeNotifications()),
  ],
)..listen(progressorProvider, (_, _) {});

/// Feeds samples every 100 ms on one timeline.
class _Device {
  _Device(this.workout);

  final WorkoutNotifier workout;
  int _ms = 0;

  void pull(double kg, double seconds) {
    for (var i = 0; i < (seconds * 10).round(); i++) {
      workout.addSamples([
        WeightMeasurement(weightKg: kg, timestampUs: _ms * 1000),
      ]);
      _ms += 100;
    }
  }

  /// A release, then a pull of [seconds] past its first sample.
  void rep(double kg, int seconds) {
    pull(0, 0.2);
    pull(kg, seconds + 0.1);
  }
}

WorkoutBlock _block({int reps = 2, int rest = 3, int sets = 1, int hold = 2}) =>
    WorkoutBlock(
      gripId: 'edge',
      hand: Hand.left,
      sets: sets,
      reps: reps,
      holdSeconds: hold,
      repRestSeconds: rest,
      setRestSeconds: 5,
      changeoverSeconds: 4,
      percent: 70,
    );

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('keeps the training when the storage declines', () async {
    final store = DecliningStore.install();
    final container = _container();
    addTearDown(container.dispose);
    final notifier = container.read(customTrainingProvider.notifier);
    await notifier.saveGrip(edge);
    store.declined.add('custom.gripMaxes');
    await expectLater(
      notifier.addMax(gripMax('edge', Hand.left, 40)),
      throwsA(isA<StorageException>()),
    );
    expect(container.read(customTrainingProvider).value!.maxes, isEmpty);

    store.declined.clear();
    await notifier.addMax(gripMax('edge', Hand.left, 40));
    expect(container.read(customTrainingProvider).value!.maxes, hasLength(1));
  });

  test('keeps the maxes in date order', () async {
    final container = _container();
    addTearDown(container.dispose);
    final notifier = container.read(customTrainingProvider.notifier);
    await notifier.addMax(gripMax('edge', Hand.left, 40, day: 9));
    // An older pull, such as an attempt of a saved recording.
    await notifier.addMax(gripMax('edge', Hand.left, 45, day: 3));
    final maxes = container.read(customTrainingProvider).value!.maxes;
    expect(maxes.map((max) => max.kg), [45, 40]);
    expect(currentMax(maxes, 'edge', Hand.left)!.kg, 40);
  });

  test('stores only the lists that changed', () async {
    final store = DecliningStore.install();
    final container = _container();
    addTearDown(container.dispose);
    final notifier = container.read(customTrainingProvider.notifier);
    final session = CustomSession(
      run: runOf(template.blocks),
      startedAt: DateTime(2026, 12, 29, 10),
      endedAt: DateTime(2026, 12, 29, 10, 5),
      endedEarly: null,
      heldSeconds: const [7],
      forcesKg: const [28],
      perceivedExertion: 7,
      notes: '',
    );
    final max = gripMax('edge', Hand.left, 42, day: 2);
    Future<void> writes(Future<void> update, List<String> keys) async {
      await update;
      expect(store.written, keys);
      store.written.clear();
    }

    await writes(notifier.merge(training), [
      'custom.grips',
      'custom.gripMaxes',
      'custom.workouts',
    ]);
    await writes(notifier.merge(training), []);
    await writes(notifier.saveGrip(edge.copyWith(name: 'My edge')), [
      'custom.grips',
    ]);
    await writes(notifier.addMax(max), ['custom.gripMaxes']);
    await writes(notifier.deleteMax(max), ['custom.gripMaxes']);
    await writes(notifier.addSession(session), ['custom.sessions']);
    await writes(notifier.deleteSession(session), ['custom.sessions']);
    await writes(notifier.archiveGrip(edge), ['custom.grips']);
    await writes(notifier.archiveGrip(edge, replacement: pocket), [
      'custom.grips',
      'custom.workouts',
    ]);
    await writes(notifier.deleteTemplate(template), ['custom.workouts']);
    await writes(notifier.saveTemplate(template), ['custom.workouts']);

    // What is stored is what the app has.
    final reloaded = _container();
    addTearDown(reloaded.dispose);
    final stored = await reloaded.read(customTrainingProvider.future);
    final kept = await container.read(customTrainingProvider.future);
    expect(jsonEncode(stored.grips), jsonEncode(kept.grips));
    expect(jsonEncode(stored.maxes), jsonEncode(kept.maxes));
    expect(jsonEncode(stored.templates), jsonEncode(kept.templates));
    expect(stored.sessions, isEmpty);
  });

  testWidgets('runs the blocks in order at fixed times and saves once', (
    tester,
  ) async {
    final container = _container();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);
    final device = _Device(workout);
    await container.read(customTrainingProvider.notifier).merge(training);

    final run = runOf(template.blocks);
    await workout.startCustom(run);
    final rests = <int>[];
    for (var i = 0; i < run.schedule.length; i++) {
      final hold = state().customHold;
      if (state().phase == WorkoutPhase.rest) {
        rests.add(state().restRemainingSeconds);
        expect(state().restBefore, hold.restSeconds);
        device.pull(0, 0.2);
        await tester.pump(Duration(seconds: hold.restSeconds));
      }
      expect(state().phase, WorkoutPhase.hold);
      expect(state().target, hold.block == 0 ? 7 : 5);
      device.rep(hold.block == 0 ? 28 : 15, state().target);
    }
    expect(rests, [3, 3, 60, 3, 3, 30, 10, 60, 10]);
    expect(state().phase, WorkoutPhase.done);
    expect(state().endedEarly, isNull);
    // Each hold ends at its time, still pulling.
    expect(state().actualSeconds, [
      for (var i = 0; i < 6; i++) closeTo(7, 1e-9),
      for (var i = 0; i < 4; i++) closeTo(5, 1e-9),
    ]);

    // A new max and a deleted workout leave the results as they were.
    final notifier = container.read(customTrainingProvider.notifier);
    await notifier.addMax(gripMax('edge', Hand.left, 42, day: 9));
    await notifier.deleteTemplate(template);
    await workout.save(perceivedExertion: 7, notes: 'Good');
    expect(state().saved, isTrue);

    // A new container reads the session back from the storage.
    final reloaded = _container();
    addTearDown(reloaded.dispose);
    final stored = await reloaded.read(customTrainingProvider.future);
    expect(stored.templates, isEmpty);
    expect(stored.maxes.last.kg, 42);
    final session = stored.sessions.single;
    expect(session.run.blocks.first.target!.kg, closeTo(28, 1e-9));
    expect(session.run.blocks.last.target!.kg, closeTo(15, 1e-9));
    expect(session.reps, hasLength(10));
    // It stays out of the OpenGrips log.
    final log = await reloaded.read(trainingLogProvider.future);
    expect(log.workouts, isEmpty);
  });

  testWidgets('waits for a release before each pull', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);
    final device = _Device(workout);

    for (final rest in [0, 2, 3]) {
      await workout.startCustom(runOf([_block(rest: rest)]));
      device.rep(28, 2);
      expect(state().actualSeconds, hasLength(1));
      // The load stays on through the rest, and well into the next rep.
      device.pull(28, rest * 0.9);
      await tester.pump(Duration(seconds: rest));
      expect(state().phase, WorkoutPhase.hold);
      device.pull(28, 5);
      expect(state().holding, isFalse, reason: '$rest s rest');
      expect(state().waitingForRelease, isTrue);
      device.rep(28, 2);
      expect(state().phase, WorkoutPhase.done);
      workout.reset();
    }

    // Released during the rest, a pull just before its end counts.
    await workout.startCustom(runOf([_block()]));
    device.rep(28, 2);
    device
      ..pull(0, 1)
      ..pull(28, 1);
    await tester.pump(const Duration(seconds: 3));
    device.pull(28, 1);
    expect(state().holding, isTrue);
    await workout.stop();
  });

  testWidgets('sees a release in the batch that ends a hold', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);
    var ms = 0;
    List<WeightMeasurement> samples(double kg, int count) => [
      for (var i = 0; i < count; i++)
        WeightMeasurement(weightKg: kg, timestampUs: (ms += 100) * 1000),
    ];

    for (final rest in [0, 3]) {
      await workout.startCustom(runOf([_block(rest: rest)]));
      // The 2 s hold ends within the batch, which also has the release.
      workout.addSamples([
        ...samples(0, 1),
        ...samples(28, 21),
        ...samples(0, 2),
      ]);
      expect(state().actualSeconds.single, closeTo(2, 1e-9));
      // Pulling again from the next batch on.
      if (rest > 0) {
        workout.addSamples(samples(28, 1));
        await tester.pump(Duration(seconds: rest));
      }
      workout.addSamples(samples(28, 10));
      expect(state().holding, isTrue, reason: '$rest s rest');
      await workout.stop();

      // Released early: the rep ends with the last sample of the batch, a
      // second below the threshold.
      await workout.startCustom(runOf([_block(rest: rest)]));
      workout.addSamples([
        ...samples(0, 1),
        ...samples(28, 11),
        ...samples(0, 10),
      ]);
      expect(state().actualSeconds.single, closeTo(1, 1e-9));
      if (rest > 0) {
        workout.addSamples(samples(28, 1));
        await tester.pump(Duration(seconds: rest));
      }
      workout.addSamples(samples(28, 10));
      expect(state().holding, isTrue, reason: 'early, $rest s rest');
      await workout.stop();
    }
  });

  testWidgets('keeps short, skipped and redone reps in their place', (
    tester,
  ) async {
    final container = _container();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);
    final device = _Device(workout);

    await workout.startCustom(runOf([_block(sets: 2), _block(reps: 1)]));
    // Released early: a second later the rep ends, and the times stay.
    device
      ..pull(0, 0.2)
      ..pull(28, 1.1)
      ..pull(0, 1.1);
    expect(state().phase, WorkoutPhase.rest);
    expect(state().actualSeconds.single, closeTo(1, 1e-9));
    expect(state().target, 2);

    // Redone, it replaces the short one.
    workout.redoRep();
    expect(state().customHold.rep, 1);
    device.rep(28, 2);
    expect(state().actualSeconds.single, closeTo(2, 1e-9));

    // The rest pauses, and a skipped one starts the next rep.
    workout.togglePause();
    await tester.pump(const Duration(seconds: 10));
    expect(state().restRemainingSeconds, 3);
    workout.skip();
    workout.skip();
    expect(state().actualSeconds.last, 0);
    expect(state().customHold.set, 2);
    expect(state().restRemainingSeconds, 5);

    await workout.stopKeepingReps();
    expect(state().endedEarly, WorkoutEnd.stopped);
    await tester.pump();

    // Unsaved, the results outlast the app, and save once.
    final reopened = _container();
    addTearDown(reopened.dispose);
    reopened.listen(workoutProvider, (_, _) {});
    await tester.pump();
    final restored = reopened.read(workoutProvider);
    expect(jsonEncode(restored.custom), jsonEncode(state().custom));
    expect(restored.actualSeconds, state().actualSeconds);
    for (final from in [container, reopened]) {
      await from
          .read(workoutProvider.notifier)
          .save(perceivedExertion: 5, notes: '');
    }
    final saved = await reopened.read(customTrainingProvider.future);
    expect(saved.sessions, hasLength(1));
    expect(saved.sessions.single.endedEarly, WorkoutEnd.stopped);
  });

  testWidgets('keeps the reps done when the app closes during a workout', (
    tester,
  ) async {
    final container = _container();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    final run = runOf([_block()]);
    await workout.startCustom(run);
    _Device(workout).rep(28, 2);
    expect(container.read(workoutProvider).phase, WorkoutPhase.rest);
    await tester.pump();

    final reopened = _container()..listen(workoutProvider, (_, _) {});
    addTearDown(reopened.dispose);
    await tester.pump();
    final restored = reopened.read(workoutProvider);
    expect(restored.endedEarly, WorkoutEnd.appClosed);
    expect(jsonEncode(restored.custom), jsonEncode(run));
    await reopened
        .read(workoutProvider.notifier)
        .save(perceivedExertion: 5, notes: '');
    final saved = await reopened.read(customTrainingProvider.future);
    expect(saved.sessions.single.heldSeconds, hasLength(1));
    // A reason that the apps before this one read from a backup.
    expect(saved.sessions.single.endedEarly, WorkoutEnd.stopped);
    await workout.stop();
  });

  testWidgets('goes on after a lost connection, and ends on a disconnect', (
    tester,
  ) async {
    final container = _container();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);
    final progressor =
        container.read(progressorProvider.notifier) as _Progressor;
    final device = _Device(workout);

    await workout.startCustom(runOf([_block()]));
    device
      ..pull(0, 0.2)
      ..pull(28, 1.1);
    progressor.lose();
    await tester.pump(const Duration(seconds: 30));
    expect(state().phase, WorkoutPhase.hold);
    // The time without samples does not count: the timeline starts over.
    device
      .._ms = 0
      ..pull(28, 0.5);
    expect(state().heldSeconds, closeTo(1.4, 1e-9));
    device.pull(28, 1);
    expect(state().actualSeconds, hasLength(1));

    progressor.drop();
    await tester.pump();
    expect(state().phase, WorkoutPhase.done);
    expect(state().endedEarly, WorkoutEnd.disconnected);
    expect(state().actualSeconds, hasLength(1));
  });

  testWidgets('runs on the clock alone, saved as not measured', (tester) async {
    final feedback = _Feedback();
    final container = _container(feedback);
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);
    final progressor =
        container.read(progressorProvider.notifier) as _Progressor;
    // Neither a device nor a max.
    progressor.drop();
    final run = runOf(
      [_block(reps: 3, rest: 0)],
      from: (
        grips: training.grips,
        maxes: const [],
        templates: const [],
        sessions: const [],
        forceTests: const [],
      ),
      measured: false,
    );
    expect(run.blocks.single.target, isNull);
    await workout.startCustom(run);
    expect(state().phase, WorkoutPhase.rest);
    expect(state().restRemainingSeconds, 10);
    expect(container.read(progressorProvider).measurement.isMeasuring, isFalse);
    await tester.pump(const Duration(seconds: 10));
    expect(state().phase, WorkoutPhase.hold);
    expect(feedback.cues, [
      WorkoutCue.restWarning,
      WorkoutCue.countdown,
      WorkoutCue.countdown,
      WorkoutCue.go,
    ]);
    await tester.pump(const Duration(seconds: 2));
    expect(state().actualSeconds, [2]);

    // A device that comes and goes changes nothing.
    await progressor.startMeasurement();
    progressor.drop();
    await tester.pump();
    // Without a rest, still a countdown.
    expect(state().phase, WorkoutPhase.rest);
    expect(state().restRemainingSeconds, 3);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    workout.finishRep();
    expect(state().actualSeconds, [2, 1]);

    // A rep ended by accident holds again after a countdown.
    workout.redoRep();
    expect(state().actualSeconds, [2]);
    expect(state().restRemainingSeconds, 3);
    await tester.pump(const Duration(seconds: 3));
    await tester.pump(const Duration(seconds: 1));
    await workout.stopKeepingReps();
    expect(state().actualSeconds, [2, 1]);
    expect(state().repForcesKg, [null, null]);

    await workout.save(perceivedExertion: 5, notes: '');
    final saved = (await container.read(customTrainingProvider.future))
        .sessions
        .single;
    final session = CustomSession.fromJson(
      jsonDecode(jsonEncode(saved)) as Map<String, Object?>,
    );
    expect(session.run.measured, isFalse);
    expect(session.isValid, isTrue);
  });

  testWidgets('counts the time in range, apart from the hold', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);
    final device = _Device(workout);
    await workout.startCustom(
      runOf([
        const WorkoutBlock(
          gripId: 'edge',
          hand: Hand.left,
          sets: 1,
          reps: 3,
          holdSeconds: 2,
          repRestSeconds: 0,
          setRestSeconds: 0,
          changeoverSeconds: 0,
          percent: null,
          kg: 10,
          kgTo: 12,
        ),
      ]),
    );
    device
      ..pull(0, 0.2)
      ..pull(11, 1.1)
      ..pull(15, 1);
    expect(state().actualSeconds, [closeTo(2, 1e-9)]);
    expect(state().repInRangeSeconds, [closeTo(1, 1e-9)]);
    // A rep held again counts again.
    device.rep(11, 2);
    workout.redoRep();
    expect(state().repInRangeSeconds, hasLength(state().actualSeconds.length));
    await workout.stopKeepingReps();
    await workout.save(perceivedExertion: 5, notes: '');
    final saved = (await container.read(customTrainingProvider.future))
        .sessions
        .single;
    final session = CustomSession.fromJson(
      jsonDecode(jsonEncode(saved)) as Map<String, Object?>,
    );
    expect(session.isValid, isTrue);
    expect(inRangeSecondsOf(session.reps), greaterThan(0.9));
  });

  testWidgets('cuts a rest on the clock to its countdown', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    WorkoutState state() => container.read(workoutProvider);
    await workout.startCustom(runOf([_block(rest: 60)], measured: false));
    workout
      ..togglePause()
      ..skip();
    expect(state().paused, isFalse);
    expect(state().restRemainingSeconds, 3);
    workout.skip();
    expect(state().phase, WorkoutPhase.hold);
    await tester.pump(const Duration(seconds: 2));
    expect(state().restRemainingSeconds, 60);
    await workout.stop();
  });

  testWidgets('cues the start and end of each hold once', (tester) async {
    final feedback = _Feedback();
    final container = _container(feedback);
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    final device = _Device(workout);
    await workout.startCustom(runOf([_block(rest: 0)]));
    device
      ..rep(28, 2)
      ..rep(28, 2);
    // The end of the first hold starts the second one.
    expect(feedback.cues, [WorkoutCue.go, WorkoutCue.go, WorkoutCue.go]);
  });

  testWidgets('sounds when a pull stays off its target', (tester) async {
    final feedback = _Feedback();
    final container = _container(feedback);
    addTearDown(container.dispose);
    final workout = container.read(workoutProvider.notifier);
    final device = _Device(workout);
    // 28 kg, with a band of 26.6 to 29.4 kg.
    final run = runOf([_block(reps: 1, hold: 20)]);
    Future<List<WorkoutCue>> hold() async {
      feedback.cues.clear();
      await workout.startCustom(run);
      device
        ..pull(0, 0.2)
        // Settling, then on target.
        ..pull(34, 1)
        ..pull(28, 2)
        // Within the margin, then above twice, with a pause.
        ..pull(29.8, 1)
        ..pull(34, 3)
        ..pull(28, 1)
        ..pull(20, 1)
        // The release passes below the target.
        ..pull(10, 0.3)
        ..pull(0, 1.2);
      final cues = [...feedback.cues];
      await workout.stop();
      return cues;
    }

    expect(await hold(), isNot(contains(WorkoutCue.aboveTarget)));
    await container.read(targetSoundsProvider.notifier).set(true);
    expect(await hold(), [
      WorkoutCue.go,
      WorkoutCue.aboveTarget,
      WorkoutCue.aboveTarget,
      WorkoutCue.belowTarget,
      WorkoutCue.go,
    ]);

    // Turned off, then on, during a hold.
    feedback.cues.clear();
    await workout.startCustom(run);
    device
      ..pull(0, 0.2)
      ..pull(34, 1);
    await container.read(targetSoundsProvider.notifier).set(false);
    device.pull(34, 3);
    expect(feedback.cues, [WorkoutCue.go]);
    await container.read(targetSoundsProvider.notifier).set(true);
    device.pull(34, 2);
    expect(feedback.cues, [WorkoutCue.go, WorkoutCue.aboveTarget]);
    await workout.stop();

    await container.read(soundsMutedProvider.notifier).toggle();
    expect(await hold(), isEmpty);
  });

  testWidgets('measures the highest reading until stopped', (tester) async {
    final container = _container();
    addTearDown(container.dispose);
    final recorder = container.read(gripMaxRecorderProvider.notifier);
    BenchmarkRecording state() => container.read(gripMaxRecorderProvider);
    final progressor =
        container.read(progressorProvider.notifier) as _Progressor;
    var ms = 0;
    void feed(List<double> kgs) => progressor.samples.add([
      for (final kg in kgs)
        WeightMeasurement(weightKg: kg, timestampUs: (ms += 10) * 1000),
    ]);

    await recorder.start();
    // A single reading between two graph points.
    feed([0, 10, 20, 40, 22, 20, 18]);
    // A release does not stop it.
    feed(List.filled(200, 0));
    expect(state().recording, isTrue);
    feed([30]);
    // It takes the samples, so nothing else starts.
    await container
        .read(workoutProvider.notifier)
        .startCustom(runOf([_block()]));
    expect(container.read(workoutProvider).isRunning, isFalse);
    await container.read(benchmarkRecorderProvider.notifier).start();
    expect(container.read(benchmarkRecorderProvider).recording, isFalse);
    await recorder.stop();
    expect(state().bestKg, 40);

    // Another test starts over, and nothing is saved until confirmed.
    recorder.clear();
    await recorder.start();
    feed(List.filled(20, 12));
    await recorder.stop();
    expect(state().bestKg, 12);
    final stored = await container.read(customTrainingProvider.future);
    expect(stored.maxes, isEmpty);
  });

  test('archives a grip and moves its blocks to another one', () async {
    final container = _container();
    addTearDown(container.dispose);
    final notifier = container.read(customTrainingProvider.notifier);
    await notifier.merge(training);
    await notifier.archiveGrip(edge, replacement: pocket);
    final stored = await container.read(customTrainingProvider.future);
    expect(stored.grips.first.archived, isTrue);
    expect(
      [for (final block in stored.templates.single.blocks) block.gripId],
      ['pocket', 'pocket'],
    );
    expect(stored.maxes, hasLength(2));
  });

  test('moves the custom training in a backup, keeping local edits', () async {
    final session = CustomSession(
      run: runOf(template.blocks),
      startedAt: DateTime(2026, 12, 29, 10),
      endedAt: DateTime(2026, 12, 29, 10, 5),
      endedEarly: null,
      heldSeconds: const [7],
      forcesKg: const [28],
      perceivedExertion: 7,
      notes: '',
    );
    final CustomTraining custom = (
      grips: training.grips,
      maxes: training.maxes,
      templates: training.templates,
      sessions: [session],
      forceTests: [
        enduranceTest(20),
        criticalForceTest(List.filled(24, 12)),
        rfdTest,
      ],
    );
    final text = encodeBackup((
      benchmarks: [],
      workouts: [],
      readiness: [],
      bodyWeights: [],
      custom: custom,
    ), exportedAt: DateTime(2026, 12, 29));
    final read = decodeBackup(text).custom;
    expect(jsonEncode(read.templates), jsonEncode(custom.templates));
    expect(jsonEncode(read.sessions), jsonEncode(custom.sessions));
    expect(jsonEncode(read.forceTests), jsonEncode(custom.forceTests));

    final container = _container();
    addTearDown(container.dispose);
    final notifier = container.read(customTrainingProvider.notifier);
    await notifier.saveGrip(edge.copyWith(name: 'My edge'));
    expect(await notifier.merge(read), 8);
    expect(await notifier.merge(read), 0);
    final stored = await container.read(customTrainingProvider.future);
    expect(stored.grips.first.name, 'My edge');
    expect(stored.sessions, hasLength(1));

    final json = jsonDecode(text) as Map<String, Object?>;
    // Nor the force tests, in one of an earlier app.
    final before = {...json}..remove('forceTests');
    expect(decodeBackup(jsonEncode(before)).custom.forceTests, isEmpty);
    // A version 1 backup has no custom training.
    final old = {...json, 'version': 1}
      ..removeWhere(
        (key, _) => key.startsWith('grip') || key.startsWith('custom'),
      );
    expect(decodeBackup(jsonEncode(old)).custom, noCustomTraining);

    // Values that would break the timer are refused.
    ((((json['customWorkouts']! as List).first as Map)['blocks'] as List).first
            as Map)['reps'] =
        0;
    expect(
      () => decodeBackup(jsonEncode(json)),
      throwsA(isA<FormatException>()),
    );
  });
}

import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analysis/calibration_curve.dart';
import '../analysis/force_target.dart';
import '../analysis/force_trace.dart';
import '../analysis/hold_tracker.dart';
import '../analysis/opengrips_curve.dart';
import '../analysis/second_ticker.dart';
import '../analysis/target_alert.dart';
import '../models/backup.dart';
import '../models/custom_models.dart';
import '../models/progressor_models.dart';
import '../models/training_models.dart';
import 'custom_provider.dart';
import 'force_test_provider.dart';
import 'live_provider.dart';
import 'progressor_provider.dart';
import 'schedule_provider.dart';
import 'storage.dart';
import 'warmup_provider.dart';
import 'workout_feedback_provider.dart';

typedef TrainingLog = ({
  List<Benchmark> benchmarks,
  List<WorkoutRecord> workouts,
  List<ReadinessCheck> readiness,
});

/// Benchmarks, workouts and readiness checks, stored on this device.
final trainingLogProvider =
    AsyncNotifierProvider<TrainingLogNotifier, TrainingLog>(
      TrainingLogNotifier.new,
    );

class TrainingLogNotifier extends AsyncNotifier<TrainingLog> {
  static const _benchmarksKey = 'training.benchmarks';
  static const _workoutsKey = 'training.workouts';
  static const _readinessKey = 'training.readiness';

  @override
  Future<TrainingLog> build() async {
    final prefs = await SharedPreferences.getInstance();
    _unreadable.clear();
    List<T> read<T>(
      String key,
      T Function(Map<String, Object?>) fromJson,
      bool Function(T entry) isValid,
    ) {
      final entries = <T>[];
      for (final json in jsonDecode(prefs.getString(key) ?? '[]') as List) {
        if (readEntry(json, fromJson, isValid) case final entry?) {
          entries.add(entry);
        } else {
          (_unreadable[key] ??= []).add(json);
        }
      }
      return entries;
    }

    return (
      benchmarks: read(
        _benchmarksKey,
        Benchmark.fromJson,
        (benchmark) => benchmark.isValid,
      ),
      workouts: read(
        _workoutsKey,
        WorkoutRecord.fromJson,
        (workout) => workout.isValid,
      ),
      readiness: read(
        _readinessKey,
        ReadinessCheck.fromJson,
        (check) => check.isValid,
      ),
    );
  }

  // The stored entries left out of the log, such as from a damaged backup
  // that an earlier app imported, by their key. They stay stored.
  final _unreadable = <String, List<Object?>>{};

  /// How many stored entries the log leaves out, since they would break a
  /// page.
  int get unreadable =>
      _unreadable.values.fold(0, (count, entries) => count + entries.length);

  Future<void> addBenchmark(Benchmark benchmark) => _update(
    (log) => (
      benchmarks: [...log.benchmarks, benchmark],
      workouts: log.workouts,
      readiness: log.readiness,
    ),
  );

  Future<void> deleteBenchmark(Benchmark benchmark) => _update(
    (log) => (
      benchmarks: [...log.benchmarks]..remove(benchmark),
      workouts: log.workouts,
      readiness: log.readiness,
    ),
  );

  /// Adds [workouts], the hands of one workout, once, however often its
  /// results are saved: the app can close after it stored them and before it
  /// dropped the results left to save.
  Future<void> addWorkouts(List<WorkoutRecord> workouts) => _update(
    (log) => (
      benchmarks: log.benchmarks,
      workouts: [
        for (final other in log.workouts)
          if (!workouts.any(
            (workout) =>
                workout.date == other.date &&
                workout.tool == other.tool &&
                workout.hand == other.hand,
          ))
            other,
        ...workouts,
      ],
      readiness: log.readiness,
    ),
  );

  /// Deletes [workouts], such as the hands of one workout.
  Future<void> deleteWorkouts(List<WorkoutRecord> workouts) => _update(
    (log) => (
      benchmarks: log.benchmarks,
      workouts: [
        for (final workout in log.workouts)
          if (!workouts.contains(workout)) workout,
      ],
      readiness: log.readiness,
    ),
  );

  Future<void> addReadiness(ReadinessCheck check) => _update(
    (log) => (
      benchmarks: log.benchmarks,
      workouts: log.workouts,
      readiness: [...log.readiness, check],
    ),
  );

  Future<void> deleteReadiness(ReadinessCheck check) => _update(
    (log) => (
      benchmarks: log.benchmarks,
      workouts: log.workouts,
      readiness: [...log.readiness]..remove(check),
    ),
  );

  /// Adds the entries of [imported], such as from a backup, that the log
  /// does not have, keeping each list in date order. Returns how many it
  /// added.
  Future<int> merge(TrainingLog imported) async {
    var added = 0;
    List<T> merged<T>(
      List<T> entries,
      List<T> incoming,
      DateTime Function(T entry) date, [
      Object Function(T entry) id = jsonEncode,
    ]) {
      final known = {for (final entry in entries) id(entry)};
      final fresh = [
        for (final entry in incoming)
          if (known.add(id(entry))) entry,
      ];
      if (fresh.isEmpty) return entries;
      added += fresh.length;
      return inDateOrder([...entries, ...fresh], date);
    }

    await _update(
      (log) => (
        benchmarks: merged(
          log.benchmarks,
          imported.benchmarks,
          (benchmark) => benchmark.date,
        ),
        workouts: merged(
          log.workouts,
          imported.workouts,
          (workout) => workout.date,
          // Like [addWorkouts]: a backup of an older app misses the values
          // it does not know, but it is the same workout.
          (workout) => (workout.date, workout.tool, workout.hand),
        ),
        readiness: merged(
          log.readiness,
          imported.readiness,
          (check) => check.date,
        ),
      ),
    );
    return added;
  }

  /// Takes out what [merge] added of [imported], such as when the rest of a
  /// backup is not stored. The entries here before, and those saved since,
  /// stay: they are other objects, even when equal.
  Future<void> undoMerge(TrainingLog imported) {
    final added = Set<Object>.identity()
      ..addAll(imported.benchmarks)
      ..addAll(imported.workouts)
      ..addAll(imported.readiness);
    List<T> without<T extends Object>(List<T> entries) =>
        entries.any(added.contains)
        ? [
            for (final entry in entries)
              if (!added.contains(entry)) entry,
          ]
        : entries;
    return _update(
      (log) => (
        benchmarks: without(log.benchmarks),
        workouts: without(log.workouts),
        readiness: without(log.readiness),
      ),
    );
  }

  // The last update, so the next one reads the log after it is stored.
  Future<void> _updated = Future.value();

  /// Applies [change] to the log and stores the lists it replaced, after the
  /// pending updates, so overlapping updates cannot read the same log and drop
  /// each other. A list [change] returns as it was is not written again, so it
  /// must never edit one in place. Throws when it is not stored, and the log
  /// stays as it was. The rest notice then follows the stored log, such as a
  /// deleted workout.
  Future<void> _update(TrainingLog Function(TrainingLog log) change) {
    final update = _updated.then((_) async {
      final previous = await future;
      final log = change(previous);
      String json(String key, List<Object> entries) =>
          jsonEncode([...entries, ...?_unreadable[key]]);
      await storeStrings({
        if (!identical(log.benchmarks, previous.benchmarks))
          _benchmarksKey: json(_benchmarksKey, log.benchmarks),
        if (!identical(log.workouts, previous.workouts))
          _workoutsKey: json(_workoutsKey, log.workouts),
        if (!identical(log.readiness, previous.readiness))
          _readinessKey: json(_readinessKey, log.readiness),
      });
      state = AsyncData(log);
      try {
        await ref.read(gripperRestProvider.notifier).notifyRestOver();
      } on Exception catch (error) {
        // The log is stored, so the update succeeds: only the notice is off.
        debugPrint('The rest notice did not follow the log: $error');
      }
    });
    // A failed update fails its caller, not the later updates.
    _updated = update.catchError((_) {});
    return update;
  }
}

/// [entries] in the order of their [date], the same dates in their order.
List<T> inDateOrder<T>(List<T> entries, DateTime Function(T entry) date) {
  final indexed = entries.indexed.toList()
    ..sort((a, b) {
      final byDate = date(a.$2).compareTo(date(b.$2));
      return byDate != 0 ? byDate : a.$1.compareTo(b.$1);
    });
  return [for (final (_, entry) in indexed) entry];
}

/// Body weights, one per day in day order, stored on this device.
final bodyWeightsProvider =
    AsyncNotifierProvider<BodyWeightsNotifier, List<BodyWeight>>(
      BodyWeightsNotifier.new,
    );

class BodyWeightsNotifier extends AsyncNotifier<List<BodyWeight>> {
  static const _key = 'training.bodyWeights';

  @override
  Future<List<BodyWeight>> build() async => [
    for (final json in jsonDecode(
      (await SharedPreferences.getInstance()).getString(_key) ?? '[]',
    ) as List)
      BodyWeight.fromJson(json as Map<String, Object?>),
  ];

  /// Logs [weight], replacing the one of its day.
  Future<void> add(BodyWeight weight) => _update(
    (weights) => [
      for (final other in weights)
        if (other.day != weight.day) other,
      weight,
    ]..sort((a, b) => a.day.compareTo(b.day)),
  );

  Future<void> delete(BodyWeight weight) =>
      _update((weights) => [...weights]..remove(weight));

  /// Adds the weights of [imported], such as from a backup, for the days
  /// without one. Returns how many it added.
  Future<int> merge(List<BodyWeight> imported) async {
    var added = 0;
    await _update((weights) {
      final days = {for (final weight in weights) weight.day};
      final fresh = [
        for (final weight in imported)
          if (days.add(weight.day)) weight,
      ];
      added = fresh.length;
      return inDateOrder([...weights, ...fresh], (weight) => weight.day);
    });
    return added;
  }

  /// Takes out what [merge] added of [imported], such as when the rest of a
  /// backup is not stored. The weights here before, and those saved since,
  /// stay.
  Future<void> undoMerge(List<BodyWeight> imported) {
    final added = Set<Object>.identity()..addAll(imported);
    return _update(
      (weights) => [
        for (final weight in weights)
          if (!added.contains(weight)) weight,
      ],
    );
  }

  // The last update, so the next one reads the weights after it is stored.
  Future<void> _updated = Future.value();

  /// Applies [change] and stores it, after the pending updates, so
  /// overlapping updates cannot drop each other. Throws when it is not
  /// stored, and the weights stay as they were.
  Future<void> _update(
    List<BodyWeight> Function(List<BodyWeight> weights) change,
  ) {
    final update = _updated.then((_) async {
      final weights = change(await future);
      await storeStrings({_key: jsonEncode(weights)});
      state = AsyncData(weights);
    });
    // A failed update fails its caller, not the later updates.
    _updated = update.catchError((_) {});
    return update;
  }
}

/// Force a hold counts above, stored on this device. Above it the hold timer
/// starts, and it ends once the force stays at or below it.
final holdThresholdProvider =
    AsyncNotifierProvider<HoldThresholdNotifier, double>(
      HoldThresholdNotifier.new,
    );

class HoldThresholdNotifier extends AsyncNotifier<double> {
  static const _key = 'training.holdThresholdKg';

  @override
  Future<double> build() async =>
      (await SharedPreferences.getInstance()).getDouble(_key) ??
      HoldTracker.defaultThresholdKg;

  Future<void> set(double kg) async {
    state = AsyncData(kg);
    await (await SharedPreferences.getInstance()).setDouble(_key, kg);
  }
}

final workoutSetupProvider =
    NotifierProvider<WorkoutSetupNotifier, WorkoutSetup>(
      WorkoutSetupNotifier.new,
    );

class WorkoutSetupNotifier extends Notifier<WorkoutSetup> {
  @override
  WorkoutSetup build() => const WorkoutSetup();

  /// Another tool or hand has its own suggestion and template.
  void selectTool(String? tool) =>
      state = WorkoutSetup(tool: tool, hand: state.hand, hands: state.hands);

  void selectHand(Hand? hand) =>
      state = WorkoutSetup(tool: state.tool, hand: hand, hands: state.hands);

  void selectHands(WorkoutHands hands) => state = state.copyWith(hands: hands);

  void selectSection(CurveSection section) =>
      state = state.copyWith(section: section, plan: null);

  void updatePlan(WorkoutPlan plan) => state = state.copyWith(plan: plan);
}

/// The workout that starts next, from the choices of the user and their
/// defaults.
class NextWorkout {
  NextWorkout._({
    required this.tools,
    required this.tool,
    required this.hand,
    required this.hands,
    required this.benchmark,
    required this.otherBenchmark,
    required this.suggested,
    required this.section,
    required this.plan,
    required this.defaults,
  });

  /// Null without a benchmark.
  static NextWorkout? of(TrainingLog log, WorkoutSetup setup) {
    final tools = [
      for (final tool in trainingTools)
        if (log.benchmarks.any((benchmark) => benchmark.tool == tool)) tool,
    ];
    if (tools.isEmpty) return null;

    // Repeats the last workout, unless a later benchmark unlocked another.
    // Deleting the last benchmark of the selected tool removes it.
    final latest = log.benchmarks.last;
    final session = workoutSessions(log.workouts).lastOrNull;
    final repeats =
        session != null &&
        session.first.date.isAfter(latest.date) &&
        tools.contains(session.first.tool);
    final tool = tools.contains(setup.tool)
        ? setup.tool!
        : repeats
        ? session.first.tool
        : latest.tool;
    final hand = setup.hand ?? (repeats ? session.first.hand : latest.hand);
    final otherHand = Hand.values.firstWhere((other) => other != hand);
    final benchmark = bestBenchmark(log.benchmarks, tool, hand);
    final otherBenchmark = bestBenchmark(log.benchmarks, tool, otherHand);
    final suggested = benchmark == null
        ? null
        : suggestedSection(log.benchmarks, log.workouts, tool, hand);
    final section = setup.section ?? suggested ?? CurveSection.endurance;
    // An edited plan follows the current best benchmark. A new benchmark or
    // workout can move the default tool, hand or section away from it.
    final edited = setup.plan;
    final defaults = WorkoutPlan.forSection(
      tool: tool,
      hand: hand,
      section: section,
      benchmarkKg: benchmark?.forceKg ?? 0,
    );
    return NextWorkout._(
      tools: tools,
      tool: tool,
      hand: hand,
      hands:
          setup.hands ??
          (repeats && session.length > 1 && otherBenchmark != null
              ? WorkoutHands.inTurn
              : WorkoutHands.one),
      benchmark: benchmark,
      otherBenchmark: otherBenchmark,
      suggested: suggested,
      section: section,
      plan:
          edited != null &&
              edited.tool == tool &&
              edited.hand == hand &&
              edited.section == section
          ? edited.copyWith(benchmarkKg: defaults.benchmarkKg)
          : defaults,
      defaults: defaults,
    );
  }

  /// Those with a benchmark of any hand.
  final List<String> tools;
  final String tool;
  final Hand hand;
  final WorkoutHands hands;

  /// Null when [hand] has none on [tool], so there is nothing to start.
  final Benchmark? benchmark;
  final Benchmark? otherBenchmark;
  final CurveSection? suggested;
  final CurveSection section;
  final WorkoutPlan plan;

  /// The [plan] without the changes of the user.
  final WorkoutPlan defaults;

  Hand get otherHand => Hand.values.firstWhere((other) => other != hand);

  bool get bothHands => hands != WorkoutHands.one;
  bool get alternating => hands == WorkoutHands.alternating;
  bool get missesOtherHand => bothHands && otherBenchmark == null;

  /// Both hands train the plan, each at its own benchmark.
  late final List<WorkoutPlan> plans = [
    plan,
    if (bothHands)
      if (otherBenchmark case final benchmark?)
        plan.copyWith(hand: otherHand, benchmarkKg: benchmark.forceKg),
  ];

  /// Both hands share the targets and the rest.
  late final int alternateRest = alternateRestSeconds(plan);
  bool get canAlternate => plan.restSeconds >= alternateRest;

  double get lightestKg =>
      plans.map((plan) => plan.targetForceKg).reduce((a, b) => a < b ? a : b);
}

/// Measures for a workout, warm-up or benchmark pull, which take the same
/// samples, then calls [begin] with whether this call started the
/// measurement, so the session stops it again. Nothing begins when the
/// device does not measure or [otherRunning] does, such as a workout started
/// on another page while this start awaited the device: checked right
/// before [begin], so no other start can come between them.
Future<void> startSession(
  Ref ref, {
  required bool Function() otherRunning,
  required void Function(bool started) begin,
}) async {
  final started = !ref.read(progressorProvider).measurement.isMeasuring;
  if (started) await ref.read(progressorProvider.notifier).startMeasurement();
  if (!ref.read(progressorProvider).measurement.isMeasuring) return;
  if (!otherRunning()) {
    begin(started);
    return;
  }
  // The other session measures again once this stop reaches it.
  if (started) await ref.read(progressorProvider.notifier).stopMeasurement();
}

/// The benchmark form's tool and hand, kept while switching parts, so a
/// recorded pull saves under the ones it was recorded with. Null follows the
/// latest benchmark.
typedef BenchmarkSelection = ({String? tool, Hand? hand});

final benchmarkSelectionProvider =
    NotifierProvider<BenchmarkSelectionNotifier, BenchmarkSelection>(
      BenchmarkSelectionNotifier.new,
    );

class BenchmarkSelectionNotifier extends Notifier<BenchmarkSelection> {
  @override
  BenchmarkSelection build() => (tool: null, hand: null);

  void selectTool(String? tool) => state = (tool: tool, hand: state.hand);

  void selectHand(Hand? hand) => state = (tool: state.tool, hand: hand);

  /// Back to the defaults, such as the next benchmark after a save.
  void clear() => state = (tool: null, hand: null);
}

typedef BenchmarkRecording = ({
  bool recording,

  /// The time held above the threshold, or since the start of a max test.
  double elapsedSeconds,

  /// The best 5 s, or the highest reading of a max test.
  double? bestKg,

  /// The calibrated range in kg, when [bestKg] is outside it.
  ({double min, double max})? missedRange,

  /// The latest force of the pull.
  List<FlSpot> trace,
});

const BenchmarkRecording _noRecording = (
  recording: false,
  elapsedSeconds: 0,
  bestKg: null,
  missedRange: null,
  trace: [],
);

/// Records a benchmark pull: the highest mean force over 5 s, from the start
/// of the pull, once held for 5 s above the hold threshold. It stops once
/// the pull ends, when the force stays at or below the hold threshold for
/// [HoldTracker.failureUs].
final benchmarkRecorderProvider =
    NotifierProvider<BenchmarkRecorder, BenchmarkRecording>(
      BenchmarkRecorder.new,
    );

/// Records a max test of a grip: the highest single reading, however short,
/// from the start until it is stopped.
final gripMaxRecorderProvider =
    NotifierProvider<BenchmarkRecorder, BenchmarkRecording>(
      () => BenchmarkRecorder(maxTest: true),
    );

class BenchmarkRecorder extends Notifier<BenchmarkRecording> {
  BenchmarkRecorder({this.maxTest = false});

  final bool maxTest;

  StreamSubscription<List<WeightMeasurement>>? _samples;
  bool _startedMeasurement = false;
  // Recording starts after the measurement does: a second tap meanwhile
  // would subscribe twice.
  bool _starting = false;
  // A failed restart sets the measurement off again, which would restart it.
  bool _restarting = false;

  @override
  BenchmarkRecording build() {
    ref.onDispose(() => _samples?.cancel());
    ref.listen(
      progressorProvider.select(
        (state) => (
          isConnected: state.connection.isConnected,
          isMeasuring: state.measurement.isMeasuring,
        ),
      ),
      (_, device) {
        if (!state.recording) return;
        if (!device.isConnected) {
          // The measurement ended with the connection.
          _startedMeasurement = false;
          stop();
        } else if (!device.isMeasuring) {
          // Stopped elsewhere, such as in the Measurements tab.
          _restartMeasurement();
        }
      },
    );
    return _noRecording;
  }

  /// Ends the pull when the measurement does not start again, instead of
  /// retrying on every failure.
  Future<void> _restartMeasurement() async {
    if (_restarting) return;
    _restarting = true;
    _startedMeasurement = true;
    await ref.read(progressorProvider.notifier).startMeasurement();
    _restarting = false;
    if (!state.recording ||
        ref.read(progressorProvider).measurement.isMeasuring) {
      return;
    }
    _startedMeasurement = false;
    await stop();
  }

  Future<void> start() async {
    if (state.recording || _starting) return;
    _starting = true;
    try {
      final thresholdKg = await ref.read(holdThresholdProvider.future);
      await startSession(
        ref,
        otherRunning: () =>
            ref.read(workoutProvider).isRunning ||
            ref.read(warmupProvider).isRunning ||
            ref.read(liveRecorderProvider).recording ||
            ref.read(forceTestProvider).recording ||
            ref
                .read(
                  maxTest ? benchmarkRecorderProvider : gripMaxRecorderProvider,
                )
                .recording,
        begin: (started) {
          _startedMeasurement = started;
          double? highestKg;
          final fiveSecondMax = FiveSecondMax();
          final range = RangeCheck();
          final trace = ForceTrace();
          final pull = HoldTracker(thresholdKg: thresholdKg);
          state = (
            recording: true,
            elapsedSeconds: 0,
            bestKg: null,
            missedRange: null,
            trace: const [],
          );
          _samples = ref.read(progressorProvider.notifier).sampleBatches.listen(
            (samples) {
              for (final sample in samples) {
                pull.add(sample);
                // Without the wait before a benchmark pull, which a mean over
                // 5 s would take for a part of a shorter pull.
                if (maxTest || pull.started) fiveSecondMax.add(sample);
                highestKg = max(highestKg ?? sample.weightKg, sample.weightKg);
              }
              trace.addAll(samples);
              final bestKg = maxTest
                  ? highestKg
                  : pull.heldUs >= FiveSecondMax.windowUs
                  ? fiveSecondMax.bestKg
                  : null;
              range.add(
                bestKg,
                ref.read(progressorProvider).calibration.details,
              );
              // Publish at the displayed resolution, a tenth of a second.
              final next = (
                recording: true,
                elapsedSeconds:
                    ((maxTest ? fiveSecondMax.elapsedUs : pull.heldUs) ~/
                        100000) /
                    10,
                bestKg: bestKg,
                missedRange: range.missedRange,
                trace: trace.points,
              );
              if (next != state) state = next;
              if (pull.failed && !maxTest) unawaited(stop());
            },
          );
        },
      );
    } finally {
      _starting = false;
    }
  }

  Future<void> stop() async {
    _samples?.cancel();
    _samples = null;
    // Not recording first, so stopping the measurement does not restart it.
    state = (
      recording: false,
      elapsedSeconds: state.elapsedSeconds,
      bestKg: state.bestKg,
      missedRange: state.missedRange,
      trace: state.trace,
    );
    if (_startedMeasurement) {
      _startedMeasurement = false;
      await ref.read(progressorProvider.notifier).stopMeasurement();
    }
  }

  void clear() => state = _noRecording;
}

/// The OpenGrips workout timer, with the Crimpdeq as the weight: holds at the
/// target force separated by rests. Each hold waits for the pull above the
/// threshold, and the rests count down. With both hands, each hand rests
/// since its own previous hold, so alternating holds the other hand during
/// the rest.
///
/// A custom workout runs its own schedule instead, with one rest after each
/// hold, and its holds end at their target. It can run on the clock alone,
/// without the Crimpdeq: each hold then follows its countdown.
final workoutProvider = NotifierProvider<WorkoutNotifier, WorkoutState>(
  WorkoutNotifier.new,
);

class WorkoutNotifier extends Notifier<WorkoutState> {
  late WorkoutFeedback _feedback;
  bool _screenKeptOn = false;
  // Counts each hand's rest through the workout.
  late final _ticker = SecondTicker(_tick);
  // Since each hand's previous hold, or the start.
  final _restedSeconds = {for (final hand in Hand.values) hand: 0};
  StreamSubscription<List<WeightMeasurement>>? _samples;
  HoldTracker? _hold;
  // Null without a target.
  TargetAlert? _alert;
  ForceTrace _trace = ForceTrace();
  double _thresholdKg = HoldTracker.defaultThresholdKg;
  bool _startedMeasurement = false;
  // The workout runs after the measurement starts: a second tap meanwhile
  // would subscribe twice.
  bool _starting = false;
  // A failed restart sets the measurement off again, which would restart it.
  bool _restarting = false;
  // The workout is saved once stored: a second tap meanwhile would store it
  // twice.
  bool _saving = false;
  RestLoad? _restLoad;

  @override
  WorkoutState build() {
    _feedback = ref.read(workoutFeedbackProvider);
    ref.onDispose(() {
      _cancel();
      if (_screenKeptOn) _feedback.keepScreenOn(false);
    });
    listenSelf((previous, next) {
      final unsaved = _isUnsaved(next);
      final wasUnsaved = previous != null && _isUnsaved(previous);
      // Each rep, redo and change of the results, not each reading.
      if (unsaved &&
          (!wasUnsaved ||
              previous.actualSeconds.length != next.actualSeconds.length ||
              previous.isRunning != next.isRunning ||
              previous.notes != next.notes ||
              previous.perceivedExertion != next.perceivedExertion)) {
        unawaited(_storeUnsaved(next));
      }
      if (wasUnsaved && !unsaved) unawaited(_clearUnsaved());
      if (next.isRunning == _screenKeptOn) return;
      _screenKeptOn = next.isRunning;
      _feedback.keepScreenOn(_screenKeptOn);
    });
    unawaited(_restoreUnsaved());
    ref.listen(
      progressorProvider.select(
        (state) => (
          isConnected: state.connection.isConnected,
          lost: state.connection.lost,
          isMeasuring: state.measurement.isMeasuring,
        ),
      ),
      (_, device) {
        if (!state.isRunning || !state.measured) return;
        if (!device.isConnected) {
          // A lost connection comes back: the rests go on, and the holds wait
          // for the samples, which follow the measurement started again.
          if (!device.lost) _endEarly(WorkoutEnd.disconnected);
        } else if (!device.isMeasuring) {
          // Stopped elsewhere, such as in the Measurements tab: the holds need
          // the samples, so measure again until the workout ends.
          _restartMeasurement();
        }
      },
    );
    return const WorkoutState();
  }

  /// Ends the workout when the measurement does not start again, instead of
  /// retrying on every failure.
  Future<void> _restartMeasurement() async {
    if (_restarting) return;
    _restarting = true;
    _startedMeasurement = true;
    await ref.read(progressorProvider.notifier).startMeasurement();
    _restarting = false;
    if (!state.isRunning ||
        ref.read(progressorProvider).measurement.isMeasuring) {
      return;
    }
    _endEarly(WorkoutEnd.measurementFailed);
  }

  /// Starts a custom workout.
  Future<void> startCustom(CustomRun run) => _start(
    () => WorkoutState(custom: run, startedAt: DateTime.now()),
    measured: run.measured,
  );

  /// Starts a workout of [plans], one per hand.
  Future<void> start(
    List<WorkoutPlan> plans, {
    bool alternating = false,
  }) async {
    final hands = {for (final plan in plans) plan.hand};
    if (plans.isEmpty || hands.length != plans.length) {
      throw ArgumentError('A workout needs one plan per hand, not $plans.');
    }
    // Alternating fits the other hand's holds in each hand's rests.
    if (alternating) {
      for (final plan in plans) {
        for (final other in plans.where((other) => other.hand != plan.hand)) {
          final needed = alternateRestSeconds(other);
          if (plan.restSeconds < needed) {
            throw ArgumentError(
              'Alternating needs ${plan.hand.label} hand rests of at least '
              '$needed s, not ${plan.restSeconds} s.',
            );
          }
        }
      }
    }
    await _start(
      () => WorkoutState(
        plans: plans,
        alternating: alternating,
        startedAt: DateTime.now(),
      ),
    );
  }

  Future<void> _start(
    WorkoutState Function() initial, {
    bool measured = true,
  }) async {
    if (state.isRunning || _starting) return;
    _starting = true;
    try {
      // Loaded before the first cue and hold, which read them.
      await ref.read(soundsMutedProvider.future);
      await ref.read(targetSoundsProvider.future);
      final thresholdKg = await ref.read(holdThresholdProvider.future);
      bool otherRunning() =>
          ref.read(warmupProvider).isRunning ||
          ref.read(benchmarkRecorderProvider).recording ||
          ref.read(gripMaxRecorderProvider).recording ||
          ref.read(liveRecorderProvider).recording ||
          ref.read(forceTestProvider).recording;
      void begin(bool started) {
        _startedMeasurement = started;
        _thresholdKg = thresholdKg;
        // The warm-up's results and rest give way to the workout.
        if (ref.read(warmupProvider).phase == WorkoutPhase.done) {
          ref.read(warmupProvider.notifier).reset();
        }
        _trace = ForceTrace();
        _restLoad = null;
        if (measured) {
          _samples = ref
              .read(progressorProvider.notifier)
              .sampleBatches
              .listen(addSamples);
        }
        state = initial();
        _restedSeconds.updateAll((_, _) => 0);
        _ticker.start();
        _next();
      }

      if (measured) {
        await startSession(ref, otherRunning: otherRunning, begin: begin);
      } else if (!otherRunning()) {
        begin(false);
      }
    } finally {
      _starting = false;
    }
  }

  /// Traces the force, and times the current hold with the samples.
  void addSamples(List<WeightMeasurement> samples) {
    if (!state.isRunning) return;
    _trace.addAll(samples);
    if (!identical(_trace.points, state.forceTrace)) {
      state = state.copyWith(forceTrace: _trace.points);
    }
    _track(samples);
  }

  void _track(List<WeightMeasurement> samples) {
    switch (state.phase) {
      case WorkoutPhase.hold:
        _trackHold(samples);
      case WorkoutPhase.rest:
        samples.forEach(_restLoad!.add);
      case WorkoutPhase.idle || WorkoutPhase.done:
        return;
    }
  }

  void _trackHold(List<WeightMeasurement> samples) {
    final hold = _hold!;
    final target = state.target;
    final endsAtTarget = state.custom != null;
    for (final (index, sample) in samples.indexed) {
      hold.add(sample);
      if (hold.started && sample.weightKg > _thresholdKg) {
        final side = _alert?.add(sample.weightKg, hold.heldUs);
        // Can be turned on or off during the hold.
        if (side != null && (ref.read(targetSoundsProvider).value ?? false)) {
          _cue(switch (side) {
            TargetSide.above => WorkoutCue.aboveTarget,
            TargetSide.below => WorkoutCue.belowTarget,
          });
        }
      }
      if (endsAtTarget && (hold.failed || hold.heldSeconds >= target)) {
        finishRep();
        // The next hold waits for a release: the sample that ended a released
        // hold shows it, or the rest of the batch can have it.
        _track(samples.sublist(hold.failed ? index : index + 1));
        return;
      }
    }
    if (hold.failed) {
      finishRep();
      return;
    }
    // Publish at the displayed resolution, a tenth of a second.
    final heldSeconds = (hold.heldSeconds * 10).floor() / 10;
    if (state.heldSeconds < target && heldSeconds >= target) {
      _cue(WorkoutCue.go);
    }
    if (hold.started != state.holding ||
        hold.waitForRelease != state.waitingForRelease ||
        heldSeconds != state.heldSeconds) {
      state = state.copyWith(
        holding: hold.started,
        waitingForRelease: hold.waitForRelease,
        heldSeconds: heldSeconds,
      );
    }
  }

  /// Ends the current hold with the time held so far.
  void finishRep() =>
      _endRep(_heldSeconds, _hold?.meanKg, _hold?.inRangeSeconds);

  /// The time held so far in the current hold.
  double get _heldSeconds =>
      state.measured ? _hold?.heldSeconds ?? 0 : state.heldSeconds;

  /// Skips the current hold, which counts as not held, or the current rest.
  /// A pull that started meanwhile ends with its time held. On the clock, a
  /// rest is cut to its countdown first.
  void skip() {
    switch (state.phase) {
      case WorkoutPhase.hold:
        finishRep();
      case WorkoutPhase.rest:
        if (!state.measured && _restLeft > CustomRun.countdownSeconds) {
          _countDown();
        } else {
          _startHold(afterRest: true);
        }
      case WorkoutPhase.idle || WorkoutPhase.done:
        return;
    }
  }

  /// Leaves only the countdown of the rest before a hold on the clock.
  void _countDown() {
    _restedSeconds.updateAll(
      (_, _) => state.restBefore - CustomRun.countdownSeconds,
    );
    _ticker.start();
    state = state.copyWith(paused: false);
    _next();
  }

  /// Takes back the rep just done, such as a pull ended by accident, during
  /// the rest after it: the rep holds again at once, and a first rep scales
  /// the later targets to its new hold instead.
  void redoRep() {
    if (state.phase != WorkoutPhase.rest || state.actualSeconds.isEmpty) {
      return;
    }
    final done = state.actualSeconds.length - 1;
    state = state.copyWith(
      actualSeconds: state.actualSeconds.sublist(0, done),
      repForcesKg: state.repForcesKg.sublist(0, done),
      repInRangeSeconds: state.repInRangeSeconds.sublist(0, done),
    );
    if (state.measured) {
      _startHold(afterRest: false);
    } else {
      _countDown();
    }
  }

  /// Pauses or resumes the rests. Holds follow the force.
  void togglePause() {
    // Without the time paused.
    if (state.paused) _ticker.start();
    state = state.copyWith(paused: !state.paused);
  }

  /// Abandons the workout.
  Future<void> stop() async {
    // Idle first, so stopping the measurement does not restart it.
    state = const WorkoutState();
    await _release();
  }

  /// Ends the workout with the reps done so far, and the current pull, to
  /// save.
  Future<void> stopKeepingReps() async {
    final heldSeconds = state.phase == WorkoutPhase.hold ? _heldSeconds : 0.0;
    final pulled = heldSeconds > 0;
    if (!state.isRunning || (state.actualSeconds.isEmpty && !pulled)) return;
    final actualSeconds = [...state.actualSeconds, if (pulled) heldSeconds];
    // Done first, so stopping the measurement does not restart it.
    state = state.copyWith(
      phase: WorkoutPhase.done,
      actualSeconds: actualSeconds,
      repForcesKg: [...state.repForcesKg, if (pulled) _hold?.meanKg],
      repInRangeSeconds: [
        ...state.repInRangeSeconds,
        if (pulled) _hold?.inRangeSeconds,
      ],
      endedEarly: actualSeconds.length == state.totalReps
          ? null
          : WorkoutEnd.stopped,
      endedAt: DateTime.now(),
    );
    await _release();
  }

  static const _unsavedKey = 'training.unsavedWorkout';

  /// Whether [workout] has results to keep: finished ones, or the reps done
  /// so far of a running one, once a rep is held.
  static bool _isUnsaved(WorkoutState workout) =>
      workout.phase == WorkoutPhase.done
      ? !workout.saved
      : workout.isRunning && workout.anyRepHeld;

  /// Keeps results that are not saved yet, so they outlast the app, which the
  /// system can close meanwhile. Those of a running workout are kept as if
  /// the app closed now, after the last rep.
  Future<void> _storeUnsaved(
    WorkoutState workout,
  ) async => (await SharedPreferences.getInstance()).setString(
    _unsavedKey,
    jsonEncode({
      'plans': [for (final plan in workout.plans) _planToJson(plan)],
      'alternating': workout.alternating,
      'custom': workout.custom,
      'actualSeconds': workout.actualSeconds,
      'repForcesKg': workout.repForcesKg,
      'repInRangeSeconds': workout.repInRangeSeconds,
      'endedEarly':
          (workout.isRunning ? WorkoutEnd.appClosed : workout.endedEarly)?.name,
      'startedAt': workout.startedAt!.toIso8601String(),
      'endedAt': (workout.endedAt ?? DateTime.now()).toIso8601String(),
      'perceivedExertion': workout.perceivedExertion,
      'notes': workout.notes,
    }),
  );

  Future<void> _clearUnsaved() async =>
      (await SharedPreferences.getInstance()).remove(_unsavedKey);

  /// Shows the results left unsaved when the app closed, unless a workout
  /// started meanwhile.
  Future<void> _restoreUnsaved() async {
    final stored = (await SharedPreferences.getInstance()).getString(
      _unsavedKey,
    );
    if (stored == null || state.phase != WorkoutPhase.idle || _starting) {
      return;
    }
    final json = jsonDecode(stored) as Map<String, Object?>;
    state = WorkoutState(
      plans: [
        for (final plan in json['plans']! as List)
          _planFromJson(plan as Map<String, Object?>),
      ],
      alternating: json['alternating']! as bool,
      custom: switch (json['custom'] as Map<String, Object?>?) {
        final run? => CustomRun.fromJson(run),
        null => null,
      },
      phase: WorkoutPhase.done,
      actualSeconds: [
        for (final seconds in json['actualSeconds']! as List)
          (seconds as num).toDouble(),
      ],
      repForcesKg: [
        for (final kg in json['repForcesKg']! as List) (kg as num?)?.toDouble(),
      ],
      repInRangeSeconds: [
        // Not kept up to app 4.2.
        for (final seconds
            in json['repInRangeSeconds'] as List? ??
                List<Object?>.filled(
                  (json['repForcesKg']! as List).length,
                  null,
                ))
          (seconds as num?)?.toDouble(),
      ],
      endedEarly: switch (json['endedEarly'] as String?) {
        final name? => WorkoutEnd.values.byName(name),
        null => null,
      },
      startedAt: DateTime.parse(json['startedAt']! as String),
      endedAt: DateTime.parse(json['endedAt']! as String),
      // Not kept by app 4.1.0.
      perceivedExertion: json['perceivedExertion'] as int?,
      notes: json['notes'] as String? ?? '',
    );
  }

  static Map<String, Object?> _planToJson(WorkoutPlan plan) => {
    'tool': plan.tool,
    'hand': plan.hand.name,
    'section': plan.section.name,
    'benchmarkKg': plan.benchmarkKg,
    'firstHangSeconds': plan.firstHangSeconds,
    'reps': plan.reps,
    'restSeconds': plan.restSeconds,
    'energySystems': switch (plan.energySystems) {
      final systems? => {
        'power': systems.power,
        'powerEndurance': systems.powerEndurance,
        'endurance': systems.endurance,
      },
      null => null,
    },
  };

  static WorkoutPlan _planFromJson(Map<String, Object?> json) => WorkoutPlan(
    tool: json['tool']! as String,
    hand: Hand.values.byName(json['hand']! as String),
    section: CurveSection.values.byName(json['section']! as String),
    benchmarkKg: (json['benchmarkKg']! as num).toDouble(),
    firstHangSeconds: json['firstHangSeconds']! as int,
    reps: json['reps']! as int,
    restSeconds: json['restSeconds']! as int,
    energySystems: switch (json['energySystems'] as Map<String, Object?>?) {
      final systems? => (
        power: (systems['power']! as num).toDouble(),
        powerEndurance: (systems['powerEndurance']! as num).toDouble(),
        endurance: (systems['endurance']! as num).toDouble(),
      ),
      null => null,
    },
  );

  /// Ends the workout without the device's samples, with the reps done so far
  /// to save, or abandons it before the first rep.
  void _endEarly(WorkoutEnd reason) {
    _cancel();
    // The measurement ended with the connection, or did not start again.
    _startedMeasurement = false;
    state = state.actualSeconds.isEmpty
        ? const WorkoutState()
        : state.copyWith(
            phase: WorkoutPhase.done,
            endedEarly: reason,
            endedAt: DateTime.now(),
          );
  }

  /// Rates the effort of the results, kept with them until saved.
  void rateExertion(int exertion) {
    if (state.phase != WorkoutPhase.done || state.saved) return;
    state = state.copyWith(perceivedExertion: exertion);
  }

  /// Writes the notes of the results, kept with them until saved.
  void writeNotes(String notes) {
    if (state.phase != WorkoutPhase.done || state.saved) return;
    state = state.copyWith(notes: notes);
  }

  /// Saves the finished workout, one record per hand with a rep held. Throws
  /// when it is not stored: the results stay to save again.
  Future<void> save({
    required int perceivedExertion,
    required String notes,
  }) async {
    if (state.saved || _saving || !state.anyRepHeld) return;
    _saving = true;
    final workout = state;
    // When the last rep ended, not when saved: results restored on a later
    // day belong to their own day and rest.
    final date = workout.endedAt!;
    try {
      if (workout.custom case final run?) {
        await ref
            .read(customTrainingProvider.notifier)
            .addSession(
              CustomSession(
                run: run,
                startedAt: workout.startedAt!,
                endedAt: date,
                // Only whether it ended early shows, and a backup with a
                // reason it does not know would be damaged for an older app.
                endedEarly: workout.endedEarly == WorkoutEnd.appClosed
                    ? WorkoutEnd.stopped
                    : workout.endedEarly,
                heldSeconds: workout.actualSeconds,
                forcesKg: workout.repForcesKg,
                inRangeSeconds: workout.repInRangeSeconds,
                perceivedExertion: perceivedExertion,
                notes: notes,
              ),
            );
      } else {
        await ref.read(trainingLogProvider.notifier).addWorkouts([
          for (final (index, plan) in workout.plans.indexed)
            if (workout.actualSecondsOf(index).any((seconds) => seconds > 0))
              WorkoutRecord(
                date: date,
                tool: plan.tool,
                hand: plan.hand,
                section: plan.section,
                targetForceKg: plan.targetForceKg,
                forceKg: workout.meanForceKgOf(index),
                restSeconds: plan.restSeconds,
                targetSeconds: workout.targetsOf(index),
                expectedFirstSeconds: workout.expectedFirstSecondsOf(index),
                actualSeconds: workout.actualSecondsOf(index),
                repForcesKg: workout.repForcesKgOf(index),
                durationSeconds: workout.endedAt!
                    .difference(workout.startedAt!)
                    .inSeconds,
                perceivedExertion: perceivedExertion,
                notes: notes,
              ),
        ]);
      }
      // Leaving the results meanwhile starts over with another workout.
      if (state.phase == WorkoutPhase.done &&
          state.startedAt == workout.startedAt) {
        state = state.copyWith(saved: true);
      }
    } finally {
      _saving = false;
    }
  }

  /// Returns to the setup after the results.
  void reset() => state = const WorkoutState();

  /// The rest the current rep's hand still needs.
  int get _restLeft =>
      state.restBefore -
      // A custom workout rests since its previous hold, of either hand.
      (state.custom == null
          ? _restedSeconds[state.plan.hand]!
          : _restedSeconds.values.reduce(min));

  /// Counts each hand's rest, and the current rest down to its hold, or a
  /// hold on the clock up to its target. After the app was suspended, it is
  /// only cued where it is now.
  void _tick(int seconds) {
    if (state.paused) return;
    if (!state.measured && state.phase == WorkoutPhase.hold) {
      final heldSeconds = min(state.heldSeconds + seconds, state.target * 1.0);
      state = state.copyWith(heldSeconds: heldSeconds);
      if (heldSeconds >= state.target) finishRep();
      return;
    }
    _restedSeconds.updateAll((_, rested) => rested + seconds);
    if (state.phase != WorkoutPhase.rest) return;
    final remaining = _restLeft;
    if (remaining <= 0) {
      _startHold(afterRest: true);
      return;
    }
    state = state.copyWith(restRemainingSeconds: remaining);
    _restCue(remaining);
  }

  /// Rests before the current rep until its hand has rested enough, or with
  /// both hands, holds at once when the other hand's holds covered it.
  void _next() {
    _hold = null;
    final remaining = _restLeft;
    if (remaining <= 0) {
      // The end cue of a custom hold starts the one straight after it.
      _startHold(
        afterRest: false,
        cue: state.custom == null || state.actualSeconds.isEmpty,
      );
      return;
    }
    _restLoad = RestLoad(thresholdKg: _thresholdKg);
    state = state.copyWith(
      phase: WorkoutPhase.rest,
      restRemainingSeconds: remaining,
    );
    _restCue(remaining);
  }

  /// Warns at 5 s of rest left, then counts the last 2 s down.
  void _restCue(int remaining) {
    if (remaining == 5) _cue(WorkoutCue.restWarning);
    if (remaining <= 2) _cue(WorkoutCue.countdown);
  }

  void _cue(WorkoutCue cue) {
    if (ref.read(soundsMutedProvider).value ?? false) return;
    _feedback.play(cue);
  }

  /// Starts the current rep's hold, which waits for the pull above the
  /// threshold however long the rest was. At the start or straight after
  /// the previous hold, whose pull may still be on, it waits for any load,
  /// such as an offset, to drop first. Its first sample shows whether there
  /// is one. A custom hold ends while pulling, so the next one also waits for
  /// a release that did not come during a short or skipped rest.
  void _startHold({required bool afterRest, bool cue = true}) {
    final load = _restLoad;
    final leftOn = load?.leftOn ?? false;
    final released = state.custom == null || (load?.released ?? false);
    _restLoad = null;
    if (state.measured) {
      final target = switch (state.custom) {
        final run? => run.blockOf(state.customHold).target,
        null => null,
      };
      _hold = HoldTracker(
        thresholdKg: _thresholdKg,
        waitForRelease: !afterRest || leftOn || !released,
        target: target,
      );
      final alertTarget = state.custom == null
          ? ForceTarget(state.plan.targetForceKg)
          : target;
      _alert = alertTarget == null ? null : TargetAlert(alertTarget);
    } else {
      // Its seconds count from now.
      _ticker.start();
    }
    state = state.copyWith(
      phase: WorkoutPhase.hold,
      paused: false,
      // The clock starts the hold, not the pull.
      holding: !state.measured,
      waitingForRelease: leftOn,
      heldSeconds: 0,
    );
    if (cue) _cue(WorkoutCue.go);
  }

  void _endRep(double heldSeconds, double? forceKg, double? inRangeSeconds) {
    if (state.phase != WorkoutPhase.hold) return;
    if (state.custom == null) {
      _restedSeconds[state.plan.hand] = 0;
    } else {
      _restedSeconds.updateAll((_, _) => 0);
      _cue(WorkoutCue.go);
    }
    // From now, so the hand that just held rests its full seconds, the other
    // one up to a second more.
    _ticker.start();
    final last = state.actualSeconds.length + 1 == state.totalReps;
    state = state.copyWith(
      phase: last ? WorkoutPhase.done : WorkoutPhase.hold,
      actualSeconds: [...state.actualSeconds, heldSeconds],
      repForcesKg: [...state.repForcesKg, forceKg],
      repInRangeSeconds: [...state.repInRangeSeconds, inRangeSeconds],
      endedAt: last ? DateTime.now() : null,
    );
    if (!last) {
      _next();
      return;
    }
    _hold = null;
    unawaited(_release());
  }

  void _cancel() {
    _ticker.stop();
    _hold = null;
    _samples?.cancel();
    _samples = null;
  }

  /// Stops timing, and the measurement if the workout started it.
  Future<void> _release() async {
    _cancel();
    if (_startedMeasurement) {
      _startedMeasurement = false;
      await ref.read(progressorProvider.notifier).stopMeasurement();
    }
  }
}

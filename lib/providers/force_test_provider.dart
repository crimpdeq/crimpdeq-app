import 'dart:async';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analysis/calibration_curve.dart';
import '../analysis/force_test_run.dart';
import '../analysis/force_trace.dart';
import '../models/force_test.dart';
import '../models/progressor_models.dart';
import 'live_provider.dart';
import 'progressor_provider.dart';
import 'training_provider.dart';
import 'warmup_provider.dart';
import 'workout_feedback_provider.dart';

/// A force test under way or just done, at the resolution shown.
@immutable
class ForceTestState {
  const ForceTestState({
    this.phase,
    this.rep = 1,
    this.reps = 1,
    this.secondsLeft,
    this.stop,
    this.result,
    this.missedRange,
    this.trace = const [],
  });

  /// Null before a test.
  final ForceTestPhase? phase;
  final int rep;
  final int reps;

  /// Whole seconds, rounded up, as a countdown shows them. Null for a pull
  /// without an end.
  final int? secondsLeft;
  final ForceTestStop? stop;
  final ForceTestResult? result;

  /// The calibrated range, when the highest force is outside it.
  final ({double min, double max})? missedRange;
  final List<FlSpot> trace;

  bool get recording => phase != null && phase != ForceTestPhase.done;
}

/// Runs a force test, whose clock starts with the first pull, with the cues
/// of a workout.
final forceTestProvider = NotifierProvider<ForceTestRecorder, ForceTestState>(
  ForceTestRecorder.new,
);

class ForceTestRecorder extends Notifier<ForceTestState> {
  late WorkoutFeedback _feedback;
  bool _screenKeptOn = false;
  StreamSubscription<List<WeightMeasurement>>? _samples;
  ForceTestRun? _run;
  ForceTrace _trace = ForceTrace();
  RangeCheck _range = RangeCheck();
  double? _highestKg;
  bool _startedMeasurement = false;
  // The test starts after the measurement does: a second tap meanwhile would
  // subscribe twice.
  bool _starting = false;

  @override
  ForceTestState build() {
    _feedback = ref.read(workoutFeedbackProvider);
    ref.onDispose(() {
      _samples?.cancel();
      if (_screenKeptOn) _feedback.keepScreenOn(false);
    });
    listenSelf((_, next) {
      if (next.recording == _screenKeptOn) return;
      _screenKeptOn = next.recording;
      _feedback.keepScreenOn(_screenKeptOn);
    });
    ref.listen(
      progressorProvider.select(
        (state) => (
          isConnected: state.connection.isConnected,
          isMeasuring: state.measurement.isMeasuring,
          stalled: state.measurement.stalled,
        ),
      ),
      (_, device) {
        if (!state.recording) return;
        // The measurement ended with the connection, or elsewhere: the time
        // it misses cannot be made up.
        if (!device.isConnected) {
          _startedMeasurement = false;
          stop(ForceTestStop.disconnected);
        } else if (!device.isMeasuring) {
          _startedMeasurement = false;
          stop(ForceTestStop.samplesLost);
        } else if (device.stalled) {
          stop(ForceTestStop.samplesLost);
        }
      },
    );
    return const ForceTestState();
  }

  /// Runs the test that [create] makes for the hold threshold.
  Future<void> start(ForceTestRun Function(double thresholdKg) create) async {
    if (state.recording || _starting) return;
    _starting = true;
    try {
      // Loaded before the first cue, which reads it.
      await ref.read(soundsMutedProvider.future);
      final thresholdKg = await ref.read(holdThresholdProvider.future);
      await startSession(
        ref,
        otherRunning: () =>
            ref.read(workoutProvider).isRunning ||
            ref.read(warmupProvider).isRunning ||
            ref.read(benchmarkRecorderProvider).recording ||
            ref.read(gripMaxRecorderProvider).recording ||
            ref.read(liveRecorderProvider).recording,
        begin: (started) {
          _startedMeasurement = started;
          _run = create(thresholdKg);
          _trace = ForceTrace();
          _range = RangeCheck();
          _highestKg = null;
          _publish();
          _samples = ref
              .read(progressorProvider.notifier)
              .sampleBatches
              .listen(addSamples);
        },
      );
    } finally {
      _starting = false;
    }
  }

  void addSamples(List<WeightMeasurement> samples) {
    final run = _run;
    if (run == null) return;
    samples.forEach(run.add);
    for (final WeightMeasurement(:weightKg) in samples) {
      if (weightKg > (_highestKg ?? 0)) _highestKg = weightKg;
    }
    _range.add(_highestKg, ref.read(progressorProvider).calibration.details);
    _trace.addAll(samples);
    final previous = state;
    _publish();
    _cueFrom(previous);
    if (run.phase == ForceTestPhase.done) unawaited(_finish());
  }

  void _publish() {
    final run = _run!;
    final secondsLeft = run.secondsLeft?.ceil();
    final missedRange = _range.missedRange;
    if (run.phase == state.phase &&
        run.phase != ForceTestPhase.done &&
        run.rep == state.rep &&
        secondsLeft == state.secondsLeft &&
        missedRange == state.missedRange &&
        identical(_trace.points, state.trace)) {
      return;
    }
    state = ForceTestState(
      phase: run.phase,
      rep: run.rep,
      reps: run.reps,
      secondsLeft: secondsLeft,
      stop: run.stop,
      result: run.result,
      missedRange: missedRange,
      trace: _trace.points,
    );
  }

  /// Cues the end of each pull, and the last seconds and the end of each
  /// rest. The first pull starts the clock, without one.
  void _cueFrom(ForceTestState previous) {
    if (state.stop != null) return;
    if (state.phase != previous.phase &&
        previous.phase != ForceTestPhase.ready) {
      _cue(WorkoutCue.go);
    } else if (state.phase == ForceTestPhase.rest &&
        state.secondsLeft != previous.secondsLeft &&
        state.secondsLeft! <= 2) {
      _cue(WorkoutCue.countdown);
    }
  }

  void _cue(WorkoutCue cue) {
    if (ref.read(soundsMutedProvider).value ?? false) return;
    _feedback.play(cue);
  }

  /// Ends the test before its end.
  Future<void> stop([ForceTestStop reason = ForceTestStop.stopped]) async {
    final run = _run;
    if (run == null) return;
    run.end(reason);
    _publish();
    await _finish();
  }

  Future<void> _finish() async {
    _run = null;
    _samples?.cancel();
    _samples = null;
    if (_startedMeasurement) {
      _startedMeasurement = false;
      await ref.read(progressorProvider.notifier).stopMeasurement();
    }
  }

  /// Closes the result of the test.
  void clear() {
    if (!state.recording) state = const ForceTestState();
  }
}

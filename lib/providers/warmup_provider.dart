import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analysis/force_trace.dart';
import '../analysis/hold_tracker.dart';
import '../analysis/second_ticker.dart';
import '../analysis/warmup.dart';
import '../models/progressor_models.dart';
import '../models/training_models.dart';
import 'force_test_provider.dart';
import 'live_provider.dart';
import 'progressor_provider.dart';
import 'training_provider.dart';
import 'workout_feedback_provider.dart';

/// The warm-up timer, with the Crimpdeq as the weight. Like a workout, each
/// hold waits for the pull above the threshold, but it ends at its target:
/// a warm-up never goes to failure. A readiness check is stored once done.
final warmupProvider = NotifierProvider<WarmupNotifier, WarmupState>(
  WarmupNotifier.new,
);

class WarmupNotifier extends Notifier<WarmupState> {
  late WorkoutFeedback _feedback;
  bool _screenKeptOn = false;
  // Counts each hand's rest through the warm-up.
  late final _ticker = SecondTicker(_tick);
  // Counts the rest down after a training warm-up.
  late final _restTicker = SecondTicker(_tickRestBeforeWorkout);
  // Since each hand's previous hold, or the start.
  final _restedSeconds = {for (final hand in Hand.values) hand: 0};
  StreamSubscription<List<WeightMeasurement>>? _samples;
  HoldTracker? _hold;
  FiveSecondMax? _max;
  RestLoad? _restLoad;
  ForceTrace _trace = ForceTrace();
  double _thresholdKg = HoldTracker.defaultThresholdKg;
  bool _startedMeasurement = false;
  // The warm-up runs after the measurement starts: a second tap meanwhile
  // would subscribe twice.
  bool _starting = false;
  // A failed restart sets the measurement off again, which would restart it.
  bool _restarting = false;
  // The results being stored: a second tap meanwhile would store them twice.
  WarmupState? _saving;

  @override
  WarmupState build() {
    _feedback = ref.read(workoutFeedbackProvider);
    ref.onDispose(() {
      _cancel();
      if (_screenKeptOn) _feedback.keepScreenOn(false);
    });
    listenSelf((_, next) {
      if (next.isRunning == _screenKeptOn) return;
      _screenKeptOn = next.isRunning;
      _feedback.keepScreenOn(_screenKeptOn);
    });
    ref.listen(
      progressorProvider.select(
        (state) => (
          isConnected: state.connection.isConnected,
          lost: state.connection.lost,
          isMeasuring: state.measurement.isMeasuring,
        ),
      ),
      (_, device) {
        if (!state.isRunning) return;
        if (!device.isConnected) {
          // A lost connection comes back, like in a workout.
          if (!device.lost) _endEarly(WorkoutEnd.disconnected);
        } else if (!device.isMeasuring) {
          // Stopped elsewhere: the holds need the samples.
          _restartMeasurement();
        }
      },
    );
    return const WarmupState();
  }

  /// Ends the warm-up when the measurement does not start again, instead of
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

  Future<void> start(WarmupKind kind, List<WarmupStep> steps) async {
    if (state.isRunning || _starting) return;
    _starting = true;
    try {
      // Loaded before the first cue and hold, which read them.
      await ref.read(soundsMutedProvider.future);
      final thresholdKg = await ref.read(holdThresholdProvider.future);
      await startSession(
        ref,
        otherRunning: () =>
            ref.read(workoutProvider).isRunning ||
            ref.read(benchmarkRecorderProvider).recording ||
            ref.read(gripMaxRecorderProvider).recording ||
            ref.read(liveRecorderProvider).recording ||
            ref.read(forceTestProvider).recording,
        begin: (started) {
          _startedMeasurement = started;
          _thresholdKg = thresholdKg;
          _trace = ForceTrace();
          _samples = ref
              .read(progressorProvider.notifier)
              .sampleBatches
              .listen(addSamples);
          state = WarmupState(kind: kind, steps: steps);
          _restedSeconds.updateAll((_, _) => 0);
          _ticker.start();
          _next(0);
        },
      );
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
    final target = state.current.seconds;
    for (final sample in samples) {
      hold.add(sample);
      // From the pull on: a load left on before it is not the pull.
      if (hold.started) _max?.add(sample);
      if (hold.failed || hold.heldSeconds >= target) break;
    }
    if (hold.failed) {
      _endStep();
      return;
    }
    if (hold.heldSeconds >= target) {
      _endStep();
      return;
    }
    final forceKg = state.current.forceKg;
    final latestKg = samples.lastOrNull?.weightKg ?? 0;
    final overshooting =
        hold.started &&
        forceKg != null &&
        latestKg >
            forceKg * (state.overshooting ? overshootEndRatio : overshootRatio);
    if (overshooting && !state.overshooting) _cue(WorkoutCue.easeOff);
    // Publish at the displayed resolution, a tenth of a second.
    final heldSeconds = (hold.heldSeconds * 10).floor() / 10;
    if (hold.started != state.holding ||
        hold.waitForRelease != state.waitingForRelease ||
        heldSeconds != state.heldSeconds ||
        overshooting != state.overshooting) {
      state = state.copyWith(
        holding: hold.started,
        waitingForRelease: hold.waitForRelease,
        heldSeconds: heldSeconds,
        overshooting: overshooting,
      );
    }
  }

  /// Skips the current hold or rest.
  void skip() {
    switch (state.phase) {
      case WorkoutPhase.hold:
        _endStep();
      case WorkoutPhase.rest:
        _startHold(afterRest: true);
      case WorkoutPhase.idle || WorkoutPhase.done:
        return;
    }
  }

  /// Pauses or resumes the rests. Holds follow the force.
  void togglePause() {
    // Without the time paused.
    if (state.paused) _ticker.start();
    state = state.copyWith(paused: !state.paused);
  }

  /// Abandons the warm-up, without storing a readiness check.
  Future<void> stop() async {
    // Idle first, so stopping the measurement does not restart it.
    state = const WarmupState();
    await _release();
  }

  /// Returns to the setup after the results.
  void reset() {
    _restTicker.stop();
    state = const WarmupState();
  }

  /// The rest the current step's hand still needs.
  int get _restLeft =>
      state.current.restSeconds - _restedSeconds[state.current.hand]!;

  /// Counts each hand's rest, and the current rest down to its hold. After
  /// the app was suspended, it is only cued where it is now.
  void _tick(int seconds) {
    if (state.paused) return;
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

  /// Rests before step [index] until its hand has rested enough, often
  /// during the other hand's hold, then holds.
  void _next(int index) {
    _hold = null;
    _max = null;
    state = state.copyWith(step: index, paused: false);
    final remaining = _restLeft;
    if (remaining <= 0) {
      _startHold(afterRest: false);
      return;
    }
    _restLoad = RestLoad(thresholdKg: _thresholdKg);
    state = state.copyWith(
      phase: WorkoutPhase.rest,
      restRemainingSeconds: remaining,
    );
    _restCue(remaining);
  }

  /// Starts the current step's hold, which waits for the pull however long
  /// the rest was. Straight after the previous hold, whose pull may still be
  /// on, or at the start, it waits for the load to drop first.
  void _startHold({required bool afterRest}) {
    final leftOn = _restLoad?.leftOn ?? false;
    _restLoad = null;
    _hold = HoldTracker(
      thresholdKg: _thresholdKg,
      waitForRelease: !afterRest || leftOn,
    );
    _max = state.current.forceKg == null ? FiveSecondMax() : null;
    state = state.copyWith(
      phase: WorkoutPhase.hold,
      paused: false,
      holding: false,
      waitingForRelease: leftOn,
      heldSeconds: 0,
      overshooting: false,
    );
    // Straight after a hold, its end cue starts this one.
    if (afterRest || state.step == 0) _cue(WorkoutCue.go);
  }

  /// Ends the current hold, at its target, released or skipped, with the
  /// cue that also starts a hold straight after it.
  void _endStep() {
    if (state.phase != WorkoutPhase.hold) return;
    _cue(WorkoutCue.go);
    final hold = _hold!;
    final fullWindow = hold.heldUs >= FiveSecondMax.windowUs;
    state = state.copyWith(
      bestKg: [...state.bestKg, fullWindow ? _max?.bestKg : null],
    );
    // The samples can come before the tick held back by a suspension.
    _ticker.catchUp();
    _restedSeconds[state.current.hand] = 0;
    if (state.step + 1 < state.steps.length) {
      _next(state.step + 1);
      return;
    }
    _hold = null;
    state = state.copyWith(phase: WorkoutPhase.done);
    unawaited(_release());
    unawaited(saveReadiness());
    if (state.kind == WarmupKind.training) _restBeforeWorkout();
  }

  /// Counts the rest down after a training warm-up, with the rest cues, and
  /// cues the workout once it is over.
  void _restBeforeWorkout() {
    state = state.copyWith(restRemainingSeconds: workoutRestSeconds);
    _restTicker.start();
  }

  void _tickRestBeforeWorkout(int seconds) {
    final remaining = state.restRemainingSeconds - seconds;
    state = state.copyWith(restRemainingSeconds: max(remaining, 0));
    if (remaining > 0) {
      _restCue(remaining);
      return;
    }
    _restTicker.stop();
    // Not for a rest that ended while the app was suspended.
    if (remaining > -2) _cue(WorkoutCue.go);
  }

  /// Ends the warm-up without the device's samples. A readiness check keeps
  /// the pulls done.
  void _endEarly(WorkoutEnd reason) {
    _cancel();
    // The measurement ended with the connection, or did not start again.
    _startedMeasurement = false;
    state = state.copyWith(phase: WorkoutPhase.done, endedEarly: reason);
    unawaited(saveReadiness());
  }

  /// Stores the readiness pulls of at least 5 s, if any, also again after it
  /// failed.
  Future<void> saveReadiness() async {
    if (state.kind != WarmupKind.readiness ||
        state.saved ||
        identical(state, _saving)) {
      return;
    }
    final done = state = state.copyWith(saveFailed: false);
    final pulls = [
      for (final (index, forceKg) in done.bestKg.indexed)
        if (forceKg != null)
          (
            hand: done.steps[index].hand,
            forceKg: forceKg,
            benchmarkKg: done.steps[index].benchmarkKg,
          ),
    ];
    if (pulls.isEmpty) return;
    _saving = done;
    var saved = true;
    try {
      await ref
          .read(trainingLogProvider.notifier)
          .addReadiness(
            ReadinessCheck(
              date: DateTime.now(),
              tool: readinessTool,
              pulls: pulls,
            ),
          );
    } catch (error) {
      debugPrint('Could not save the readiness check: $error');
      saved = false;
    }
    // Leaving the results meanwhile starts over with another warm-up.
    if (!identical(state, done)) return;
    state = state.copyWith(saved: saved, saveFailed: !saved);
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

  void _cancel() {
    _ticker.stop();
    _restTicker.stop();
    _hold = null;
    _max = null;
    _samples?.cancel();
    _samples = null;
  }

  /// Stops timing, and the measurement if the warm-up started it.
  Future<void> _release() async {
    _cancel();
    if (_startedMeasurement) {
      _startedMeasurement = false;
      await ref.read(progressorProvider.notifier).stopMeasurement();
    }
  }
}

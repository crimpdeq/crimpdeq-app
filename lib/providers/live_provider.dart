import 'dart:async';
import 'dart:collection';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analysis/calibration_curve.dart';
import '../analysis/force_recording.dart';
import '../models/live_models.dart';
import '../models/progressor_models.dart';
import 'force_test_provider.dart';
import 'progressor_provider.dart';
import 'recordings_provider.dart';
import 'training_provider.dart';
import 'warmup_provider.dart';
import 'workout_feedback_provider.dart';

/// Records the force as it is applied, without a workout, for as long as
/// the user wants, splitting it into attempts, then saves it to export.
final liveRecorderProvider = NotifierProvider<LiveRecorder, LiveState>(
  LiveRecorder.new,
);

class LiveRecorder extends Notifier<LiveState> {
  late WorkoutFeedback _feedback;
  bool _screenKeptOn = false;
  StreamSubscription<List<WeightMeasurement>>? _subscription;
  ForceRecording? _recording;
  // The trace last published: the state's lists are copies, which compare
  // element by element.
  List<FlSpot> _publishedTrace = const [];
  RangeCheck _range = RangeCheck();
  bool _startedMeasurement = false;
  // The id of the saved recording to open, while its file is read.
  String? _opening;
  // A failed restart sets the measurement off again, which would restart it.
  bool _restarting = false;
  // The attempts ignored in the recordings still being saved, by their start,
  // which have no id to store them with yet and can be replaced meanwhile.
  final _savingIgnored = <DateTime, Set<int>>{};
  // How many changes to the ignored attempts are being stored.
  int _storingIgnored = 0;

  @override
  LiveState build() {
    _feedback = ref.read(workoutFeedbackProvider);
    ref.onDispose(() {
      _subscription?.cancel();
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
        ),
      ),
      (_, device) {
        if (!state.recording) return;
        if (!device.isConnected) {
          // The measurement ended with the connection.
          _startedMeasurement = false;
          finish();
        } else if (!device.isMeasuring) {
          // Stopped by a start that gave way to this recording, which
          // measures again, as startSession expects.
          _restartMeasurement();
        }
      },
    );
    return const LiveState();
  }

  /// Finishes the recording when the measurement does not start again,
  /// instead of retrying on every failure.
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
    await finish();
  }

  /// Starts a new recording, replacing the one shown.
  Future<void> start() async {
    // Recording starts after the measurement does: a second tap meanwhile
    // would subscribe twice, and leaving the screen would hide it.
    if (state.recording || state.starting) return;
    _opening = null;
    state = state.copyWith(starting: true);
    try {
      final thresholdKg = await ref.read(holdThresholdProvider.future);
      await startSession(
        ref,
        otherRunning: () =>
            ref.read(workoutProvider).isRunning ||
            ref.read(warmupProvider).isRunning ||
            ref.read(benchmarkRecorderProvider).recording ||
            ref.read(gripMaxRecorderProvider).recording ||
            ref.read(forceTestProvider).recording,
        begin: (started) {
          _startedMeasurement = started;
          _recording = ForceRecording(thresholdKg: thresholdKg);
          _range = RangeCheck();
          state = LiveState(
            recording: true,
            current: LiveRecording(
              startedAt: DateTime.now(),
              thresholdKg: thresholdKg,
            ),
          );
          _subscription = ref
              .read(progressorProvider.notifier)
              .sampleBatches
              .listen(_add);
        },
      );
    } finally {
      // The start gave way, or the measurement did not start.
      if (state.starting) state = state.copyWith(starting: false);
    }
  }

  void _add(List<WeightMeasurement> batch) {
    final recording = _recording!;
    recording.addAll(batch);
    _range.add(
      recording.peak?.y,
      ref.read(progressorProvider).calibration.details,
    );
    // With each point of the trace, ten times a second.
    if (!identical(recording.trace.points, _publishedTrace)) _publish();
  }

  void _publish() {
    final recording = _recording!;
    _publishedTrace = recording.trace.points;
    state = state.copyWith(
      current: state.current!.copyWith(
        trace: recording.trace.points,
        peak: recording.peak,
        attempts: recording.attempts.attempts,
        attempt: recording.attempts.current,
      ),
    );
  }

  /// Marks the highest force from now on.
  void resetPeak() {
    if (!state.recording) return;
    _recording!.resetPeak();
    _range = RangeCheck();
    _publish();
  }

  /// Ends the recording, then saves it.
  Future<void> finish() async {
    if (!state.recording) return;
    _subscription?.cancel();
    _subscription = null;
    final recording = _recording!..end();
    _recording = null;
    // Not recording first, so stopping the measurement does not restart it.
    state = LiveState(
      missedRange: _range.missedRange,
      current: state.current!.copyWith(
        trace: recording.trace.points,
        peak: recording.peak,
        attempts: recording.attempts.attempts,
        attempt: null,
        samples: UnmodifiableListView(recording.samples),
      ),
    );
    // Before the stop, during which another recording may replace it.
    final finished = state.current!;
    if (finished.samples.isNotEmpty) {
      _savingIgnored[finished.startedAt] = finished.ignored;
    }
    if (_startedMeasurement) {
      _startedMeasurement = false;
      await ref.read(progressorProvider.notifier).stopMeasurement();
    }
    await _save(finished);
  }

  Future<void> _save(LiveRecording finished) async {
    if (finished.samples.isEmpty) return;
    try {
      final id = await ref
          .read(savedRecordingsProvider.notifier)
          .save(finished);
      if (id == null) return;
      // Unless another recording replaced it meanwhile.
      final current = state.current;
      if (current?.startedAt == finished.startedAt) {
        state = state.copyWith(current: current!.copyWith(id: id));
      }
      // An attempt can be ignored while it saves.
      final ignored = _savingIgnored[finished.startedAt]!;
      if (!setEquals(ignored, finished.ignored)) {
        await _storeIgnored(id, ignored);
      }
    } catch (e) {
      if (state.current?.startedAt == finished.startedAt) {
        state = state.copyWith(saveError: '$e');
      }
    } finally {
      _savingIgnored.remove(finished.startedAt);
    }
  }

  /// Leaves the attempt at [index] of the finished recording out of its best
  /// and average, or counts it again. Its samples stay. Throws when it is not
  /// stored, and the attempt stays as it was.
  Future<void> ignoreAttempt(int index, {required bool ignored}) async {
    final current = state.current;
    if (state.recording || current == null) return;
    final changed = current.copyWith(
      ignored: {
        for (final other in current.ignored)
          if (other != index) other,
        if (ignored) index,
      },
    );
    state = state.copyWith(current: changed);
    if (changed.id case final id?) {
      await _storeIgnored(id, changed.ignored);
    } else if (_savingIgnored.containsKey(changed.startedAt)) {
      _savingIgnored[changed.startedAt] = changed.ignored;
    }
  }

  Future<void> _storeIgnored(String id, Set<int> ignored) async {
    _storingIgnored++;
    try {
      await ref.read(savedRecordingsProvider.notifier).setIgnored(id, ignored);
    } finally {
      _storingIgnored--;
      final stored = ref
          .read(savedRecordingsProvider)
          .value
          ?.where((saved) => saved.id == id)
          .firstOrNull;
      final current = state.current;
      // After the last change: an earlier one can fail before a later one.
      if (_storingIgnored == 0 && stored != null && current?.id == id) {
        state = state.copyWith(
          current: current!.copyWith(ignored: stored.ignored),
        );
      }
    }
  }

  /// Notes that [recording] was exported, unless another one replaced it
  /// meanwhile.
  void markExported(LiveRecording recording) {
    if (state.current?.startedAt == recording.startedAt) {
      state = state.copyWith(exported: true);
    }
  }

  /// Shows a saved recording, with its samples, attempts and highest force.
  Future<void> open(SavedRecording saved) async {
    if (state.recording || state.starting) return;
    final recording = ForceRecording(thresholdKg: saved.thresholdKg);
    _opening = saved.id;
    await for (final samples
        in ref.read(savedRecordingsProvider.notifier).samples(saved.id)) {
      recording.addAll(samples);
    }
    // Another one was started or opened meanwhile, or this one deleted.
    if (_opening != saved.id) return;
    _opening = null;
    recording.end();
    state = LiveState(
      current: LiveRecording(
        id: saved.id,
        startedAt: saved.startedAt,
        thresholdKg: saved.thresholdKg,
        trace: recording.trace.points,
        // As it was at the finish, after any reset.
        peak: saved.peak,
        attempts: recording.attempts.attempts,
        ignored: saved.ignored,
        samples: UnmodifiableListView(recording.samples),
      ),
    );
  }

  /// Deletes a saved recording, and closes it when shown.
  Future<void> delete(SavedRecording saved) async {
    if (_opening == saved.id) _opening = null;
    await ref.read(savedRecordingsProvider.notifier).delete(saved.id);
    if (!state.recording && state.current?.id == saved.id) {
      state = const LiveState();
    }
  }
}

import 'dart:async';
import 'dart:collection';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analysis/force_trace.dart';
import '../models/progressor_models.dart';
import 'progressor_provider.dart';
import 'training_provider.dart';
import 'warmup_provider.dart';
import 'workout_feedback_provider.dart';

typedef LiveRecording = ({
  bool recording,

  /// Waiting for the device to measure, before recording.
  bool starting,

  /// Null before the first recording.
  DateTime? startedAt,

  /// The force, a mean point every 0.1 s since the start.
  List<FlSpot> trace,

  /// The highest force since the start or the last reset, and when.
  FlSpot? peak,

  /// Every sample, timed since the start, once the recording is finished.
  List<WeightMeasurement> samples,
});

const LiveRecording _noRecording = (
  recording: false,
  starting: false,
  startedAt: null,
  trace: [],
  peak: null,
  samples: [],
);

/// Records the force as it is applied, without a workout, for as long as
/// the user wants, then exports it.
final liveRecorderProvider = NotifierProvider<LiveRecorder, LiveRecording>(
  LiveRecorder.new,
);

class LiveRecorder extends Notifier<LiveRecording> {
  late WorkoutFeedback _feedback;
  bool _screenKeptOn = false;
  StreamSubscription<List<WeightMeasurement>>? _subscription;
  ForceTrace _trace = ForceTrace(keepAll: true);
  // Handed to the state at the finish, so a new recording starts another.
  var _samples = <WeightMeasurement>[];
  FlSpot? _peak;
  bool _startedMeasurement = false;
  // A failed restart sets the measurement off again, which would restart it.
  bool _restarting = false;

  @override
  LiveRecording build() {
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
    return _noRecording;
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

  /// Starts a new recording, replacing the previous one.
  Future<void> start() async {
    // Recording starts after the measurement does: a second tap meanwhile
    // would subscribe twice, and leaving the screen would hide it.
    if (state.recording || state.starting) return;
    state = _withStarting(true);
    try {
      await startSession(
        ref,
        otherRunning: () =>
            ref.read(workoutProvider).isRunning ||
            ref.read(warmupProvider).isRunning ||
            ref.read(benchmarkRecorderProvider).recording,
        begin: (started) {
          _startedMeasurement = started;
          _trace = ForceTrace(keepAll: true);
          _samples = [];
          _peak = null;
          state = (
            recording: true,
            starting: false,
            startedAt: DateTime.now(),
            trace: const [],
            peak: null,
            samples: const [],
          );
          _subscription = ref
              .read(progressorProvider.notifier)
              .sampleBatches
              .listen(_add);
        },
      );
    } finally {
      // The start gave way, or the measurement did not start.
      if (state.starting) state = _withStarting(false);
    }
  }

  LiveRecording _withStarting(bool starting) => (
    recording: state.recording,
    starting: starting,
    startedAt: state.startedAt,
    trace: state.trace,
    peak: state.peak,
    samples: state.samples,
  );

  void _add(List<WeightMeasurement> batch) {
    for (final sample in _trace.addAll(batch)) {
      _samples.add(sample);
      final peak = _peak;
      if (peak == null || sample.weightKg > peak.y) {
        _peak = FlSpot(sample.timestampSec, sample.weightKg);
      }
    }
    // With each point of the trace, ten times a second.
    if (!identical(_trace.points, state.trace)) _publish();
  }

  void _publish() => state = (
    recording: true,
    starting: false,
    startedAt: state.startedAt,
    trace: _trace.points,
    peak: _peak,
    samples: const [],
  );

  /// Marks the highest force from now on.
  void resetPeak() {
    if (!state.recording) return;
    _peak = null;
    _publish();
  }

  Future<void> finish() async {
    if (!state.recording) return;
    _subscription?.cancel();
    _subscription = null;
    // Not recording first, so stopping the measurement does not restart it.
    state = (
      recording: false,
      starting: false,
      startedAt: state.startedAt,
      trace: _trace.points,
      peak: _peak,
      samples: UnmodifiableListView(_samples),
    );
    if (_startedMeasurement) {
      _startedMeasurement = false;
      await ref.read(progressorProvider.notifier).stopMeasurement();
    }
  }
}

/// [samples] as CSV: the time since the start, in seconds, and the force.
String forceCsv(List<WeightMeasurement> samples) {
  final csv = StringBuffer('time_s,force_kg\n');
  for (final sample in samples) {
    csv
      ..write(sample.timestampSec.toStringAsFixed(6))
      ..write(',')
      ..writeln(sample.weightKg.toStringAsFixed(3));
  }
  return csv.toString();
}

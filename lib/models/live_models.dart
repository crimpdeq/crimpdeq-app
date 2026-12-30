import 'package:fl_chart/fl_chart.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

import '../analysis/attempts.dart';
import 'progressor_models.dart';

part 'live_models.freezed.dart';

/// A live recording, running or finished.
@freezed
sealed class LiveRecording with _$LiveRecording {
  const factory LiveRecording({
    /// Null until saved, and on the web, which does not save.
    String? id,
    required DateTime startedAt,

    /// The force an attempt starts above.
    required double thresholdKg,

    /// Every 0.1 s as its lowest and highest force: the latest seconds while
    /// recording, and since the start once finished.
    @Default([]) List<FlSpot> trace,

    /// The highest force since the start or the last reset, and when.
    FlSpot? peak,

    /// The ended attempts, in order.
    @Default([]) List<Attempt> attempts,

    /// Indexes of the [attempts] the user left out, whose samples stay.
    @Default({}) Set<int> ignored,

    /// The attempt still pulling, while recording.
    Attempt? attempt,

    /// Every sample, timed since the start, once finished.
    @Default([]) List<WeightMeasurement> samples,
  }) = _LiveRecording;
}

@freezed
sealed class LiveState with _$LiveState {
  const factory LiveState({
    /// Waiting for the device to measure, before recording.
    @Default(false) bool starting,
    @Default(false) bool recording,

    /// The running recording, or the finished one shown: the latest, or a
    /// saved one opened.
    LiveRecording? current,

    /// Why the latest recording could not be saved.
    String? saveError,

    /// The calibrated range in kg, when the peak of the recording just
    /// finished is outside it.
    ({double min, double max})? missedRange,

    /// Whether [current] was exported since it finished.
    @Default(false) bool exported,
  }) = _LiveState;
}

/// A finished recording kept on the device, without its samples.
typedef SavedRecording = ({
  String id,
  DateTime startedAt,
  double thresholdKg,
  double seconds,
  FlSpot? peak,

  /// Indexes of its attempts left out.
  Set<int> ignored,
});

import 'package:fl_chart/fl_chart.dart';

import '../models/progressor_models.dart';
import 'attempts.dart';
import 'force_trace.dart';

/// A recording's samples as they arrive: every one timed since the start,
/// the trace, the highest force since the start or [resetPeak], and the
/// attempts above [thresholdKg].
class ForceRecording {
  ForceRecording({required double thresholdKg})
    : attempts = AttemptTracker(thresholdKg: thresholdKg);

  final trace = ForceTrace.recording();
  final AttemptTracker attempts;
  final samples = <WeightMeasurement>[];

  /// The highest force since the start or the last reset, and when.
  FlSpot? peak;

  void addAll(List<WeightMeasurement> batch) {
    for (final sample in trace.addAll(batch)) {
      samples.add(sample);
      attempts.add(sample);
      final peak = this.peak;
      if (peak == null || sample.weightKg > peak.y) {
        this.peak = FlSpot(sample.timestampSec, sample.weightKg);
      }
    }
  }

  void resetPeak() => peak = null;

  /// Ends the trace at the last sample, and the attempt still pulling.
  void end() {
    trace.end();
    attempts.end();
  }
}

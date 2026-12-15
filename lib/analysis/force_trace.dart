import 'package:fl_chart/fl_chart.dart';

import '../models/progressor_models.dart';

/// The force the live force graphs show: a mean point every 0.1 s, over the
/// seconds since the first sample. Keeps the latest [windowSeconds], or every
/// point with [keepAll], such as for a recording.
class ForceTrace {
  ForceTrace({this.keepAll = false});

  static const windowSeconds = 15;
  static const _intervalUs = 100000;

  final bool keepAll;

  int? _startUs;
  int? _lastUs;
  // Time of the last point since the first sample.
  int? _pointAtUs;
  double _kg = 0;
  int _samples = 0;

  /// Replaced, not changed, when points are added, so a state holding it
  /// changes only then.
  List<FlSpot> points = const [];

  /// Adds [samples], and returns them timed since the first sample.
  List<WeightMeasurement> addAll(List<WeightMeasurement> samples) {
    final added = <FlSpot>[];
    final timed = <WeightMeasurement>[];
    for (final sample in samples) {
      final lastUs = _lastUs;
      // A tare or restart moves the timeline back: continue the trace.
      if (lastUs != null && sample.timestampUs < lastUs) {
        _startUs = _startUs! + sample.timestampUs - lastUs;
      }
      final startUs = _startUs ??= sample.timestampUs;
      _lastUs = sample.timestampUs;
      _kg += sample.weightKg;
      _samples++;
      final sinceStartUs = sample.timestampUs - startUs;
      timed.add(sample.copyWith(timestampUs: sinceStartUs));
      final pointAtUs = _pointAtUs;
      if (pointAtUs == null || sinceStartUs - pointAtUs >= _intervalUs) {
        added.add(
          FlSpot(sinceStartUs / Duration.microsecondsPerSecond, _kg / _samples),
        );
        _pointAtUs = sinceStartUs;
        _kg = 0;
        _samples = 0;
      }
    }
    if (added.isNotEmpty) {
      final all = [...points, ...added];
      points = keepAll ? all : latestWindow(all);
    }
    return timed;
  }

  /// The points of the latest [windowSeconds], from the last one before it,
  /// so the line reaches the window's edge.
  static List<FlSpot> latestWindow(List<FlSpot> points) {
    if (points.isEmpty) return points;
    final fromX = points.last.x - windowSeconds;
    final before = points.lastIndexWhere((point) => point.x <= fromX);
    return before > 0 ? points.sublist(before) : points;
  }
}

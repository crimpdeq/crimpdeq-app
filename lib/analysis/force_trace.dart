import 'package:fl_chart/fl_chart.dart';

import '../models/progressor_models.dart';

/// The force the force graphs show, over the seconds since the first sample:
/// for the live graphs, the mean of every 0.1 s over the latest
/// [windowSeconds]; for a [ForceTrace.recording], every 0.1 s as its lowest
/// and highest force, in time order, so its peaks stay where they were.
class ForceTrace {
  ForceTrace() : _recording = false;

  ForceTrace.recording() : _recording = true;

  static const windowSeconds = 15;
  static const _intervalUs = 100000;

  final bool _recording;

  int? _startUs;
  int? _lastUs;
  // Time of the last point since the first sample.
  int? _pointAtUs;
  double _kg = 0;
  int _samples = 0;
  // The lowest and highest samples since the last point, timed since the
  // first sample.
  WeightMeasurement? _lowest;
  WeightMeasurement? _highest;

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
      final sinceStartUs = sample.timestampUs - startUs;
      final sinceStart = sample.copyWith(timestampUs: sinceStartUs);
      timed.add(sinceStart);
      _kg += sample.weightKg;
      _samples++;
      final lowest = _lowest;
      if (lowest == null || sample.weightKg < lowest.weightKg) {
        _lowest = sinceStart;
      }
      final highest = _highest;
      if (highest == null || sample.weightKg > highest.weightKg) {
        _highest = sinceStart;
      }
      final pointAtUs = _pointAtUs;
      if (pointAtUs == null || sinceStartUs - pointAtUs >= _intervalUs) {
        added.addAll(_recording ? _extremes() : [_mean(sinceStartUs)]);
        _pointAtUs = sinceStartUs;
        _kg = 0;
        _samples = 0;
        _lowest = null;
        _highest = null;
      }
    }
    if (added.isNotEmpty) {
      final all = [...points, ...added];
      points = _recording ? all : latestWindow(all);
    }
    return timed;
  }

  FlSpot _mean(int atUs) =>
      FlSpot(atUs / Duration.microsecondsPerSecond, _kg / _samples);

  /// The lowest and highest samples, in time order, once when the same.
  List<FlSpot> _extremes() {
    final lowest = _lowest!;
    final highest = _highest!;
    FlSpot spot(WeightMeasurement sample) =>
        FlSpot(sample.timestampSec, sample.weightKg);
    if (identical(lowest, highest)) return [spot(lowest)];
    return lowest.timestampUs <= highest.timestampUs
        ? [spot(lowest), spot(highest)]
        : [spot(highest), spot(lowest)];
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

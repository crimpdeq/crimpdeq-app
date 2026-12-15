import 'dart:math';

import '../models/progressor_models.dart';
import 'hold_tracker.dart';

/// A pull above the threshold: when it rose above it, how long until it last
/// was, and its highest force.
typedef Attempt = ({double startSeconds, double seconds, double peakKg});

/// Splits a recording into attempts. Each starts when the force rises above
/// [thresholdKg], and ends once it stays at or below it for a second, as a
/// workout hold does, so a slip does not split a pull in two.
class AttemptTracker {
  AttemptTracker({required this.thresholdKg});

  final double thresholdKg;

  /// The ended attempts, in order. Replaced, not changed, when one ends.
  List<Attempt> attempts = const [];

  int? _startUs;
  int _lastAboveUs = 0;
  double _peakKg = 0;

  /// The attempt still pulling, or released for less than a second.
  Attempt? get current {
    final startUs = _startUs;
    if (startUs == null) return null;
    return (
      startSeconds: startUs / Duration.microsecondsPerSecond,
      seconds: (_lastAboveUs - startUs) / Duration.microsecondsPerSecond,
      peakKg: _peakKg,
    );
  }

  /// Adds a sample timed since the start of the recording.
  void add(WeightMeasurement sample) {
    if (sample.weightKg > thresholdKg) {
      if (_startUs == null) {
        _startUs = sample.timestampUs;
        _peakKg = sample.weightKg;
      }
      _peakKg = max(_peakKg, sample.weightKg);
      _lastAboveUs = sample.timestampUs;
    } else if (_startUs != null &&
        sample.timestampUs - _lastAboveUs >= HoldTracker.failureUs) {
      end();
    }
  }

  /// Ends the current attempt, such as when the recording finishes.
  void end() {
    final attempt = current;
    if (attempt == null) return;
    attempts = [...attempts, attempt];
    _startUs = null;
  }
}

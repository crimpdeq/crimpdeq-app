import 'dart:math';

import '../models/progressor_models.dart';

/// A pull above the threshold: when it rose above it, how long until it last
/// was, and its highest force.
typedef Attempt = ({double startSeconds, double seconds, double peakKg});

/// Splits a recording into attempts, as Frez does: each starts when the
/// force rises above [thresholdKg], and ends when it drops to it or below.
class AttemptTracker {
  AttemptTracker({required this.thresholdKg});

  final double thresholdKg;

  /// The ended attempts, in order. Replaced, not changed, when one ends.
  List<Attempt> attempts = const [];

  int? _startUs;
  int _lastAboveUs = 0;
  double _peakKg = 0;

  /// The attempt still pulling.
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
    } else {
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

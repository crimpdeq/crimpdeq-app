import 'dart:math';

import '../models/force_test.dart';
import '../models/progressor_models.dart';
import 'hold_tracker.dart';

enum ForceTestPhase {
  /// Waits for the first pull, after any load drops.
  ready,
  pull,
  rest,
  done,
}

/// Why a force test ended without all its pulls.
enum ForceTestStop {
  released('You let go before the end.'),
  samplesLost('Some samples were lost.'),
  disconnected('The Crimpdeq disconnected.'),
  stopped('You stopped it.');

  const ForceTestStop(this.reason);

  final String reason;
}

/// Times a force test by the samples of the device.
abstract class ForceTestRun {
  ForceTestPhase phase = ForceTestPhase.ready;

  /// Null while it runs, and once all of it is done.
  ForceTestStop? stop;

  /// The rep under way, 1-based, of [reps].
  int get rep => 1;
  int get reps => 1;

  /// The time the pull or rest under way has left.
  double get secondsLeft;

  /// Null until the test is [ForceTestPhase.done], and for one that ended
  /// too early to give one.
  ForceTestResult? get result;

  /// Takes the next sample, until the test is done.
  void add(WeightMeasurement sample);

  /// Ends the test before its end.
  void end(ForceTestStop reason) {
    if (phase == ForceTestPhase.done) return;
    stop = reason;
    phase = ForceTestPhase.done;
  }
}

/// Finds the first sample of a pull, above [thresholdKg] after a load at or
/// below it: one already there is not the pull.
class PullStart {
  PullStart({required this.thresholdKg});

  final double thresholdKg;

  bool _unloaded = false;

  bool add(double kg) {
    final pulling = kg > thresholdKg;
    if (!pulling) _unloaded = true;
    return pulling && _unloaded;
  }
}

/// The mean force from [fromUs] to [toUs].
class WindowMean {
  WindowMean(this.fromUs, this.toUs);

  final int fromUs;
  final int toUs;

  double _kgUs = 0;

  double get kg => _kgUs / (toUs - fromUs);

  /// Takes the force of [kg] measured from [startUs] to [endUs].
  void add(double kg, int startUs, int endUs) {
    final us = min(endUs, toUs) - max(startUs, fromUs);
    if (us > 0) _kgUs += kg * us;
  }
}

/// A pull held as hard as it can be for [seconds], from when it passes
/// [thresholdKg]. Letting go before the end gives no result.
class EnduranceRun extends ForceTestRun {
  EnduranceRun({required this.seconds, required double thresholdKg})
    : _pullStart = PullStart(thresholdKg: thresholdKg);

  /// Under the threshold for this long is letting go, not a slip.
  static const releasedUs = 500000;

  final int seconds;

  final PullStart _pullStart;
  int? _startUs;
  int _lastUs = 0;
  int _elapsedUs = 0;
  int _belowUs = 0;
  double _highestKg = 0;

  late final _endUs = seconds * Duration.microsecondsPerSecond;
  late final _whole = WindowMean(0, _endUs);
  late final _first = WindowMean(0, EnduranceResult.edgeUs);
  late final _last = WindowMean(_endUs - EnduranceResult.edgeUs, _endUs);

  @override
  double get secondsLeft =>
      (_endUs - _elapsedUs) / Duration.microsecondsPerSecond;

  @override
  ForceTestResult? get result => phase != ForceTestPhase.done || stop != null
      ? null
      : EnduranceResult(
          seconds: seconds,
          meanKg: _whole.kg,
          firstKg: _first.kg,
          lastKg: _last.kg,
          highestKg: _highestKg,
        );

  @override
  void add(WeightMeasurement sample) {
    if (phase == ForceTestPhase.done) return;
    final kg = sample.weightKg;
    final startUs = _startUs;
    if (startUs == null) {
      if (_pullStart.add(kg)) {
        _startUs = _lastUs = sample.timestampUs;
        _highestKg = kg;
        phase = ForceTestPhase.pull;
      }
      return;
    }
    final sampleUs = sample.timestampUs - _lastUs;
    if (sampleUs < 0 || sampleUs > maxSampleGapUs) {
      end(ForceTestStop.samplesLost);
      return;
    }
    _lastUs = sample.timestampUs;
    final elapsedUs = sample.timestampUs - startUs;
    for (final mean in [_whole, _first, _last]) {
      mean.add(kg, _elapsedUs, elapsedUs);
    }
    _elapsedUs = min(elapsedUs, _endUs);
    _highestKg = max(_highestKg, kg);
    _belowUs = kg > _pullStart.thresholdKg ? 0 : _belowUs + sampleUs;
    if (_belowUs >= releasedUs) {
      end(ForceTestStop.released);
    } else if (_elapsedUs == _endUs) {
      phase = ForceTestPhase.done;
    }
  }
}

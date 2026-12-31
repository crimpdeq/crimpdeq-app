import 'dart:collection';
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
  stopped('You stopped it.'),
  tooFewSamples(
    'The Crimpdeq measures fewer than ${RfdResult.minSampleHz} times a second, '
    'too few for this test.',
  ),
  notStill('The force was not steady for a second before the pull.');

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

  /// The time the pull or rest under way has left, null for one without an
  /// end.
  double? get secondsLeft;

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

/// A pull as fast and hard as possible, until it is let go or for [pullUs],
/// after a rest that shows the force at rest and its noise.
class RfdRun extends ForceTestRun {
  RfdRun({required double thresholdKg})
    : _pullStart = PullStart(thresholdKg: thresholdKg);

  /// The longest pull: the peak comes before.
  static const pullUs = 3000000;

  /// The rest measured, which ends [restGapUs] before the threshold, when a
  /// fast pull has not started yet.
  static const restUs = 500000;
  static const restGapUs = 250000;

  /// Under the threshold for this long is letting go.
  static const releasedUs = 200000;

  /// Samples are missing after this many times the usual time between two,
  /// unless it is under [_minGapUs], which is too short to change a rate.
  static const _gapIntervals = 1.5;
  static const _minGapUs = 10000;

  /// A start under this much over the force at rest could be noise.
  static const _minStartKg = 0.2;

  /// Over this much it was not a rest, or the pull was already starting.
  static const _maxStartKg = 0.5;

  final PullStart _pullStart;

  // The latest second before the pull, then all of it.
  final _samples = ListQueue<WeightMeasurement>();
  // Of the sample over the threshold, and of the first one under it since.
  int? _triggerUs;
  int? _releasedUs;
  RfdResult? _result;

  @override
  double? get secondsLeft => null;

  @override
  ForceTestResult? get result => _result;

  @override
  void add(WeightMeasurement sample) {
    if (phase == ForceTestPhase.done) return;
    final timeUs = sample.timestampUs;
    final triggerUs = _triggerUs;
    if (_samples.isNotEmpty) {
      final sampleUs = timeUs - _samples.last.timestampUs;
      if (sampleUs < 0 || sampleUs > maxSampleGapUs) {
        if (triggerUs != null) {
          end(ForceTestStop.samplesLost);
          return;
        }
        // The rest starts over.
        _samples.clear();
      }
    }
    _samples.add(sample);
    if (triggerUs == null) {
      while (timeUs - _samples.first.timestampUs >
          Duration.microsecondsPerSecond) {
        _samples.removeFirst();
      }
      if (_restedUs >= restUs && _sampleHz < RfdResult.minSampleHz) {
        end(ForceTestStop.tooFewSamples);
      } else if (_pullStart.add(sample.weightKg)) {
        if (_restedUs < restUs + restGapUs) {
          end(ForceTestStop.notStill);
          return;
        }
        _triggerUs = timeUs;
        phase = ForceTestPhase.pull;
      }
      return;
    }
    if (sample.weightKg > _pullStart.thresholdKg) {
      _releasedUs = null;
    } else {
      _releasedUs ??= timeUs;
    }
    final releasedUs = _releasedUs;
    if (timeUs - triggerUs >= pullUs ||
        (releasedUs != null && timeUs - releasedUs >= RfdRun.releasedUs)) {
      _measure(triggerUs, releasedUs ?? timeUs);
    }
  }

  int get _restedUs => _samples.last.timestampUs - _samples.first.timestampUs;

  double get _sampleHz =>
      (_samples.length - 1) * Duration.microsecondsPerSecond / _restedUs;

  /// Ends the test with the rates of the pull that passed the threshold at
  /// [triggerUs] and was let go at [endUs].
  void _measure(int triggerUs, int endUs) {
    final samples = [..._samples];
    final restEndUs = triggerUs - restGapUs;
    final rest = [
      for (final WeightMeasurement(:timestampUs, :weightKg) in samples)
        if (timestampUs <= restEndUs && timestampUs > restEndUs - restUs)
          weightKg,
    ];
    final restKg = rest.reduce((a, b) => a + b) / rest.length;
    final variance =
        rest.fold(0.0, (sum, kg) => sum + (kg - restKg) * (kg - restKg)) /
        rest.length;
    final overRestKg = max(_minStartKg, 5 * sqrt(variance));
    final startKg = restKg + overRestKg;

    // Back from the threshold to the last sample at or below the start.
    var before = samples.indexWhere(
      (sample) => sample.timestampUs >= triggerUs,
    );
    while (before >= 0 && samples[before].weightKg > startKg) {
      before--;
    }
    if (overRestKg > _maxStartKg ||
        startKg >= _pullStart.thresholdKg ||
        before < 0 ||
        samples[before].timestampUs < restEndUs) {
      end(ForceTestStop.notStill);
      return;
    }
    final startUs = _crossingUs(samples[before], samples[before + 1], startKg);

    final pull = [
      for (final sample in samples.skip(before))
        if (sample.timestampUs <= endUs) sample,
    ];
    var peak = pull.first;
    for (final sample in pull) {
      if (sample.weightKg > peak.weightKg) peak = sample;
    }
    // Only what the rates use has to be whole, with the rest before them.
    final usedUs = max(
      peak.timestampUs.toDouble(),
      startUs + RfdResult.timesMs.last * 1000,
    );
    final gapUs = max(
      _minGapUs,
      _gapIntervals * Duration.microsecondsPerSecond / _sampleHz,
    );
    for (final (index, sample) in samples.indexed.skip(1)) {
      final previousUs = samples[index - 1].timestampUs;
      if (previousUs < usedUs && sample.timestampUs - previousUs > gapUs) {
        end(ForceTestStop.samplesLost);
        return;
      }
    }

    double risesTo(double kg) {
      var index = samples.indexWhere((sample) => sample.weightKg >= kg, before);
      // 20% of a light peak can be under the start, so before it.
      while (index > 1 && samples[index - 1].weightKg >= kg) {
        index--;
      }
      return _crossingUs(samples[index - 1], samples[index], kg);
    }

    final riseKg = peak.weightKg - restKg;
    final midUs =
        risesTo(restKg + riseKg * 0.8) - risesTo(restKg + riseKg * 0.2);
    _result = RfdResult(
      peakKg: peak.weightKg,
      rates: [
        for (final ms in RfdResult.timesMs)
          startUs + ms * 1000 > pull.last.timestampUs
              ? null
              : (_kgAt(pull, startUs + ms * 1000) - startKg) / (ms / 1000),
      ],
      midRate: riseKg * 0.6 / (midUs / Duration.microsecondsPerSecond),
      sampleHz: _sampleHz,
    );
    phase = ForceTestPhase.done;
  }

  /// When the force passes [kg] between two samples.
  static double _crossingUs(
    WeightMeasurement from,
    WeightMeasurement to,
    double kg,
  ) =>
      from.timestampUs +
      (to.timestampUs - from.timestampUs) *
          (kg - from.weightKg) /
          (to.weightKg - from.weightKg);

  /// The force at [timeUs], between the samples around it.
  static double _kgAt(List<WeightMeasurement> samples, double timeUs) {
    final index = samples.indexWhere((sample) => sample.timestampUs >= timeUs);
    final to = samples[index];
    final from = samples[index - 1];
    return from.weightKg +
        (to.weightKg - from.weightKg) *
            (timeUs - from.timestampUs) /
            (to.timestampUs - from.timestampUs);
  }
}

/// The reps of a Critical Force test, on a clock that the first pull starts,
/// above [thresholdKg], and that waits for none of the others.
class CriticalForceRun extends ForceTestRun {
  CriticalForceRun({required double thresholdKg})
    : _pullStart = PullStart(thresholdKg: thresholdKg);

  static const _pullUs =
      CriticalForceResult.pullSeconds * Duration.microsecondsPerSecond;
  static const _periodUs =
      CriticalForceResult.periodSeconds * Duration.microsecondsPerSecond;

  /// The test ends with its last pull.
  static const _endUs = (CriticalForceResult.reps - 1) * _periodUs + _pullUs;

  final PullStart _pullStart;
  int? _startUs;
  int _elapsedUs = 0;
  final _means = [
    for (var rep = 0; rep < CriticalForceResult.reps; rep++)
      WindowMean(rep * _periodUs, rep * _periodUs + _pullUs),
  ];
  // The reps with a pull.
  final _pulled = <int>{};

  int get _index => min(_elapsedUs ~/ _periodUs, reps - 1);
  int get _inPeriodUs => _elapsedUs - _index * _periodUs;

  /// During a rest, the next one.
  @override
  int get rep => _index + (_inPeriodUs < _pullUs ? 1 : 2);

  @override
  int get reps => CriticalForceResult.reps;

  @override
  double get secondsLeft {
    final endUs = _inPeriodUs < _pullUs ? _pullUs : _periodUs;
    return (endUs - _inPeriodUs) / Duration.microsecondsPerSecond;
  }

  /// With the reps done so far, once it ended early.
  @override
  ForceTestResult? get result {
    if (phase != ForceTestPhase.done) return null;
    final done = [
      for (final mean in _means)
        if (mean.toUs <= _elapsedUs) mean.kg,
    ];
    return done.isEmpty
        ? null
        : CriticalForceResult(
            repForcesKg: done,
            missedReps: [
              for (var rep = 0; rep < done.length; rep++)
                if (!_pulled.contains(rep)) rep,
            ].length,
          );
  }

  @override
  void add(WeightMeasurement sample) {
    if (phase == ForceTestPhase.done) return;
    final kg = sample.weightKg;
    final startUs = _startUs;
    if (startUs == null) {
      if (_pullStart.add(kg)) {
        _startUs = sample.timestampUs;
        _pulled.add(0);
        phase = ForceTestPhase.pull;
      }
      return;
    }
    final elapsedUs = sample.timestampUs - startUs;
    final sampleUs = elapsedUs - _elapsedUs;
    if (sampleUs < 0 || sampleUs > maxSampleGapUs) {
      end(ForceTestStop.samplesLost);
      return;
    }
    // A sample reaches two periods at most.
    for (final index in {_index, min(elapsedUs ~/ _periodUs, reps - 1)}) {
      _means[index].add(kg, _elapsedUs, elapsedUs);
    }
    _elapsedUs = min(elapsedUs, _endUs);
    final pulling = _inPeriodUs < _pullUs;
    if (pulling && kg > _pullStart.thresholdKg) _pulled.add(_index);
    phase = _elapsedUs == _endUs
        ? ForceTestPhase.done
        : pulling
        ? ForceTestPhase.pull
        : ForceTestPhase.rest;
  }
}

import 'dart:math';

import 'package:crimpdeq/analysis/force_test_run.dart';
import 'package:crimpdeq/models/force_test.dart';
import 'package:crimpdeq/models/progressor_models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Feeds samples at [hz] on one timeline.
class _Pulls {
  _Pulls(this.run, {this.hz = 100});

  final ForceTestRun run;
  final double hz;
  double us = 0;

  /// The force at the seconds since this call.
  void force(double seconds, double Function(double t) kg) {
    for (var i = 0; i < (seconds * hz).round(); i++) {
      run.add(WeightMeasurement(weightKg: kg(i / hz), timestampUs: us.round()));
      us += Duration.microsecondsPerSecond / hz;
    }
  }

  void pull(double kg, double seconds) => force(seconds, (_) => kg);
}

void main() {
  group('EnduranceRun', () {
    test('means the whole time, its start and its end', () {
      final run = EnduranceRun(seconds: 10, thresholdKg: 2);
      final pulls = _Pulls(run)
        // A load already there is not the pull.
        ..pull(5, 3);
      expect(run.phase, ForceTestPhase.ready);
      pulls
        ..pull(0, 1)
        ..force(9, (t) => 20 - t);
      expect(run.phase, ForceTestPhase.pull);
      expect(run.secondsLeft, closeTo(1, 0.02));
      expect(run.result, isNull);
      pulls.pull(11, 3);
      expect(run.phase, ForceTestPhase.done);
      expect(run.stop, isNull);
      final result = run.result! as EnduranceResult;
      expect(result.seconds, 10);
      expect(result.firstKg, closeTo(19, 0.02));
      expect(result.lastKg, closeTo(11.25, 0.02));
      expect(result.meanKg, closeTo((15.5 * 9 + 11) / 10, 0.02));
      expect(result.highestKg, 20);
      expect(result.drop, closeTo(0.408, 0.002));
    });

    test('gives no result once let go, but goes on after a slip', () {
      final run = EnduranceRun(seconds: 10, thresholdKg: 2);
      final pulls = _Pulls(run)
        ..pull(0, 0.1)
        ..pull(20, 4)
        ..pull(1, 0.4)
        ..pull(20, 1);
      expect(run.phase, ForceTestPhase.pull);
      pulls.pull(1, 0.6);
      expect(run.stop, ForceTestStop.released);
      expect(run.result, isNull);
    });

    test('gives no result with samples lost', () {
      final run = EnduranceRun(seconds: 10, thresholdKg: 2);
      final pulls = _Pulls(run)
        ..pull(0, 0.1)
        ..pull(20, 4);
      pulls
        ..us += 600000
        ..pull(20, 8);
      expect(run.stop, ForceTestStop.samplesLost);
      expect(run.result, isNull);
    });
  });

  group('CriticalForceRun', () {
    /// The reps of [kg], each on the clock that the first one started.
    void reps(_Pulls pulls, Iterable<double> kg) {
      for (final force in kg) {
        pulls
          ..pull(force, 7)
          ..pull(0, 3);
      }
    }

    test('means the last six reps on a fixed clock', () {
      final run = CriticalForceRun(thresholdKg: 2);
      final pulls = _Pulls(run)..pull(0, 5);
      expect(run.phase, ForceTestPhase.ready);
      expect(run.secondsLeft, 7);
      pulls.pull(30, 2);
      expect((run.phase, run.rep), (ForceTestPhase.pull, 1));
      expect(run.secondsLeft, closeTo(5, 0.02));
      pulls
        ..pull(30, 5)
        ..pull(0, 1);
      expect((run.phase, run.rep), (ForceTestPhase.rest, 2));
      expect(run.secondsLeft, closeTo(2, 0.02));
      pulls.pull(0, 2);
      reps(pulls, [
        for (var rep = 2; rep <= 18; rep++) 30.0 - rep,
        for (var rep = 19; rep <= 23; rep++) 10,
      ]);
      // Late, and let go early: the clock does not wait.
      pulls
        ..pull(0, 1)
        ..pull(10, 5)
        ..pull(0, 0.9);
      expect(run.phase, ForceTestPhase.pull);
      pulls.pull(0, 0.2);
      expect(run.phase, ForceTestPhase.done);
      expect(run.stop, isNull);
      final result = run.result! as CriticalForceResult;
      expect(result.repForcesKg, hasLength(24));
      expect(result.repForcesKg.first, closeTo(30, 0.1));
      expect(result.repForcesKg[9], closeTo(20, 0.1));
      expect(result.missedReps, 0);
      expect(result.criticalKg, closeTo((50 + 50 / 7) / 6, 0.05));
      expect(result.isValid, isTrue);
    });

    test('keeps the reps of one ended early, without a Critical Force', () {
      final run = CriticalForceRun(thresholdKg: 2);
      final pulls = _Pulls(run)..pull(0, 0.1);
      reps(pulls, [30, 0, 28]);
      pulls.pull(28, 3);
      run.end(ForceTestStop.stopped);
      final result = run.result! as CriticalForceResult;
      expect(result.repForcesKg, hasLength(3));
      expect(result.missedReps, 1);
      expect(result.criticalKg, isNull);
      expect(result.comparesWith(result), isFalse);

      // Nor any result within the first rep.
      final short = CriticalForceRun(thresholdKg: 2);
      _Pulls(short)
        ..pull(0, 0.1)
        ..pull(30, 5);
      short.end(ForceTestStop.stopped);
      expect(short.result, isNull);
    });
  });

  group('RfdRun', () {
    /// A pull that nears 40 kg as fast as a real one, over noise of 0.02 kg.
    double fast(double t) => 40 * (1 - exp(-t / 0.08));
    double noise(double t) => (t * 100).round().isEven ? 0.02 : -0.02;

    RfdResult measured(double hz) {
      final run = RfdRun(thresholdKg: 2);
      _Pulls(run, hz: hz)
        ..force(1.5, noise)
        ..force(1, fast)
        ..pull(0, 0.3);
      expect(run.phase, ForceTestPhase.done);
      expect(run.stop, isNull);
      return run.result! as RfdResult;
    }

    test('measures the rates of a pull from its start', () {
      for (final hz in [80.0, 1000.0]) {
        final result = measured(hz);
        expect(result.sampleHz, closeTo(hz, 1));
        expect(result.peakKg, closeTo(40, 0.01));
        // The start is where the force passes 0.2 kg.
        double rate(double t) => (fast(t + 0.0004) - 0.2) / t;
        expect(result.rates, [
          closeTo(rate(0.1), 6),
          closeTo(rate(0.15), 6),
          closeTo(rate(0.2), 6),
        ]);
        // From 0.2 to 0.8 of an exponential rise: ln 4 time constants.
        expect(result.midRate, closeTo(24 / (0.08 * log(4)), 5));
        expect(result.isValid, isTrue);
      }
      expect(measured(80).comparesWith(measured(1000)), isFalse);
      expect(measured(80).comparesWith(measured(82)), isTrue);
    });

    test('finds 20% of a light peak before the start', () {
      final run = RfdRun(thresholdKg: 0.5);
      _Pulls(run)
        ..pull(0, 1.5)
        ..pull(0.15, 0.01)
        ..pull(0.19, 0.09)
        ..pull(0.3, 0.01)
        ..pull(0.6, 0.5)
        ..pull(0, 0.3);
      // 0.36 kg in 109 ms.
      expect((run.result! as RfdResult).midRate, closeTo(3.3, 0.1));
    });

    test('has no rate for a time the pull did not last', () {
      final run = RfdRun(thresholdKg: 2);
      _Pulls(run)
        ..pull(0, 1.5)
        ..force(0.12, fast)
        ..pull(0, 0.3);
      final result = run.result! as RfdResult;
      expect(result.rates.first, isNotNull);
      expect(result.rates.skip(1), [null, null]);
    });

    test('ends by itself while the pull stays on', () {
      final run = RfdRun(thresholdKg: 2);
      _Pulls(run)
        ..pull(0, 1.5)
        ..force(3.2, fast);
      expect(run.result, isNotNull);
    });

    test('needs a steady rest, enough samples and all of the start', () {
      ForceTestStop? stopOf(
        void Function(_Pulls pulls) pull, {
        double hz = 100,
      }) {
        final run = RfdRun(thresholdKg: 2);
        pull(_Pulls(run, hz: hz));
        expect(run.result, isNull);
        return run.stop;
      }

      // A slow pull has no clear start.
      expect(
        stopOf(
          (pulls) => pulls
            ..pull(0, 1.5)
            ..force(4, (t) => 5 * t),
        ),
        ForceTestStop.notStill,
      );
      expect(
        stopOf(
          (pulls) => pulls
            ..pull(0, 0.4)
            ..force(1, fast),
        ),
        ForceTestStop.notStill,
      );
      expect(
        stopOf((pulls) => pulls.pull(0, 1), hz: 50),
        ForceTestStop.tooFewSamples,
      );
      for (final (hz, lostUs) in [(80.0, 12500), (1000.0, 15000)]) {
        expect(
          stopOf((pulls) {
            pulls
              ..pull(0, 1.5)
              ..force(0.05, fast)
              ..us += lostUs
              ..pull(40, 1)
              ..pull(0, 0.3);
          }, hz: hz),
          ForceTestStop.samplesLost,
        );
      }
      // Before the start, which 20% of a light peak can be under.
      final light = RfdRun(thresholdKg: 0.5);
      _Pulls(light)
        ..pull(0, 1.5)
        ..us += 50000
        ..pull(0.15, 0.01)
        ..pull(0.6, 0.5)
        ..pull(0, 0.3);
      expect(light.stop, ForceTestStop.samplesLost);
    });
  });
}

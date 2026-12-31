import 'package:crimpdeq/analysis/force_test_run.dart';
import 'package:crimpdeq/models/force_test.dart';
import 'package:crimpdeq/models/progressor_models.dart';
import 'package:flutter_test/flutter_test.dart';

/// Feeds samples every 10 ms on one timeline.
class _Pulls {
  _Pulls(this.run);

  final ForceTestRun run;
  int ms = 0;

  /// The force at the seconds since this call.
  void force(double seconds, double Function(double t) kg) {
    for (var i = 0; i < (seconds * 100).round(); i++) {
      run.add(WeightMeasurement(weightKg: kg(i / 100), timestampUs: ms * 1000));
      ms += 10;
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
        ..ms += 600
        ..pull(20, 8);
      expect(run.stop, ForceTestStop.samplesLost);
      expect(run.result, isNull);
    });
  });
}

/// Prints what the app's Dart code computes for generated inputs, so the Blood
/// port can be compared with it byte for byte. `replay.blood` is its twin: the
/// generator, the scenarios and the output format must stay the same.
///
/// Usage: reference SCENARIO SEED
library;

import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crimpdeq/analysis/battery.dart';
import 'package:crimpdeq/analysis/calibration_check.dart';
import 'package:crimpdeq/analysis/calibration_curve.dart';
import 'package:crimpdeq/analysis/force_recording.dart';
import 'package:crimpdeq/analysis/force_stats.dart';
import 'package:crimpdeq/analysis/force_trace.dart';
import 'package:crimpdeq/analysis/hold_tracker.dart';
import 'package:crimpdeq/analysis/opengrips_curve.dart';
import 'package:crimpdeq/analysis/steady_load.dart';
import 'package:crimpdeq/analysis/timestamp_unwrapper.dart';
import 'package:crimpdeq/analysis/warmup.dart';
import 'package:crimpdeq/models/progressor_models.dart';
import 'package:crimpdeq/models/training_models.dart';
import 'package:crimpdeq/protocol/progressor_protocol.dart';

import 'rng.dart';

final _out = StringBuffer();

/// The exact bits, so a difference in the last place shows.
String bits(double? value) {
  if (value == null) return '-';
  final data = ByteData(8)..setFloat64(0, value);
  String hex(int word) => word.toRadixString(16).padLeft(8, '0');
  return hex(data.getUint32(0)) + hex(data.getUint32(4));
}

/// For results of exp, log and pow, which each language's math library may
/// round differently in the last place.
String nano(double value) => (value * 1e9).round().toString();

void line(List<Object?> fields) => _out.writeln(fields.join(' '));

int flag(bool? value) => value == null ? 2 : (value ? 1 : 0);

double f32(double value) => (Float32List(1)..[0] = value)[0];

// Protocol

String describe(Frame frame) {
  final ProgressorMessage message;
  try {
    message = decodeMessage(frame);
  } on FormatException {
    return 'malformed';
  }
  return switch (message) {
    CommandResponse(:final payload) => 'response ${payload.join(',')}',
    WeightSamples(:final samples) => [
      'samples',
      for (final s in samples) '${bits(s.weightKg)}@${s.timestampUs}',
    ].join(' '),
    LowPowerWarning() => 'low',
    CalibrationFactor(:final factor) =>
      'factor ${factor.isNaN ? 'nan' : bits(factor)}',
    CalibrationPointMessage(:final raw, :final weightKg) =>
      'point ${raw.isNaN ? 'nan' : bits(raw)} ${weightKg.isNaN ? 'nan' : bits(weightKg)}',
    SampleRate(:final samplesPerSecond) => 'rate $samplesPerSecond',
    CalibrationPointRemoved(:final removed) => 'removed ${flag(removed)}',
    BatteryStatus(:final percent, :final charging) =>
      'battery $percent ${flag(charging)}',
    CalibrationInfo() => [
      'info',
      message.version,
      message.supportedModels.fold(0, (mask, m) => mask | 1 << m.code),
      message.model.code,
      message.pointCount,
      flag(message.hasFit),
      message.pending?.code ?? 0,
      if (message.lastCommand case final command?) ...[
        command.opCode,
        command.disposition.index,
        command.error?.code ?? 0,
      ] else
        '-',
    ].join(' '),
    CalibrationCurveDetail(:final model, :final coefficients) => [
      'curve',
      model.code,
      for (final c in coefficients) c.isNaN ? 'nan' : bits(c),
    ].join(' '),
    CalibrationCoordinates() =>
      'coordinates ${bits(message.referenceRaw)} ${bits(message.scale)} '
          '${bits(message.xMin)} ${bits(message.xMax)}',
    CalibrationFitSummary() =>
      'fit ${bits(message.rmsKg)} ${bits(message.maxAbsKg)} '
          '${bits(message.loadMinKg)} ${bits(message.loadMaxKg)}',
    CalibrationTare() =>
      'tare ${bits(message.tareLoadKg)} ${bits(message.zeroShift)}',
    CalibrationFittedPoint() =>
      'fitted ${message.index} ${message.raw.isNaN ? 'nan' : bits(message.raw)} '
          '${message.weightKg.isNaN ? 'nan' : bits(message.weightKg)} ${bits(message.fittedKg)}',
    CalibrationDetailsEnd(:final pointCount) => 'end $pointCount',
  };
}

/// A frame of any code, usually with a length the code can have.
List<int> randomFrame(Rng rng) {
  const lengths = {4: 0, 5: 4, 6: 8, 7: 2, 8: 2, 9: 1};
  const detailLengths = [10, 18, 17, 17, 9, 14, 2];
  final pick = rng.below(24);
  // Half of them calibration details, which have the most kinds.
  final code = pick < 13 ? pick : 10;
  final kind = rng.below(8);
  var length = switch (code) {
    1 => 8 * rng.below(4),
    10 => kind < 7 ? detailLengths[kind] : 1 + rng.below(18),
    _ => lengths[code] ?? rng.below(12),
  };
  if (rng.below(40) == 0) length++;
  final payload = [for (var i = 0; i < length; i++) rng.below(256)];
  if (code == 10 && length > 0) {
    payload[0] = kind;
    // Mostly codes that exist.
    if (kind == 0 && length == 10) {
      payload[3] = rng.below(4);
      payload[6] = rng.below(17);
      payload[7] = rng.below(3);
      payload[8] = rng.below(4);
      payload[9] = rng.below(17);
    }
    if (kind == 1) payload[1] = rng.below(4);
  }
  // Non-finite floats.
  if (length >= 4 && rng.below(8) == 0) {
    payload[length - 1] = 0x7f;
    payload[length - 2] = 0x80 + rng.below(2) * 0x40;
  }
  return [code, length, ...payload];
}

void protocol(Rng rng) {
  final reader = FrameReader();
  for (var round = 0; round < 400; round++) {
    final stream = [
      for (var i = rng.below(4); i >= 0; i--) ...randomFrame(rng),
    ];
    final whole = parseFrame(stream);
    line(['parse', whole == null ? '-' : describe(whole)]);
    // Chunks like the ones Web Bluetooth may deliver.
    for (var at = 0; at < stream.length;) {
      final end = min(stream.length, at + 1 + rng.below(20));
      final frames = reader.add(stream.sublist(at, end));
      line(['chunk', frames.length]);
      for (final frame in frames) {
        line([frame.code, describe(frame)]);
      }
      at = end;
    }
  }
  for (final value in [0.0, 1.5, -20.25, 1e-3, 123456.789]) {
    line([encodeFloat32(value).join(',')]);
  }
  for (final value in [0, 20, 1000, 65535]) {
    line([encodeUint16(value).join(',')]);
  }
  line([
    decodeBatteryMillivolts(Uint8List.fromList([0x74, 0x0e, 0, 0])),
  ]);
}

// Force

String spots(Iterable<dynamic> points) => points
    .map((p) => '${bits(p.x as double)},${bits(p.y as double)}')
    .join(' ');

/// Pulls with noise, rests, pauses, a wrapping clock, and tares that restart
/// the timeline.
void force(Rng rng) {
  final unwrapper = TimestampUnwrapper();
  final stats = ForceStats();
  final trace = ForceTrace();
  final recording = ForceRecording(thresholdKg: 2);
  final steady = SteadyLoadDetector();
  var hold = HoldTracker(thresholdKg: 2, waitForRelease: rng.below(2) == 1);
  final rest = RestLoad(thresholdKg: 2);
  final five = FiveSecondMax();
  const rates = [20, 45, 90, 175, 330, 600, 1000];
  final stepUs = 1000000 ~/ rates[rng.below(rates.length)];
  // Close to the wrap of the 32-bit clock.
  var clock = 4294967296 - 6000000 - rng.below(4000000);
  var targetKg = 0.0;
  var kg = 0.0;
  for (var batch = 0; batch < 600; batch++) {
    if (rng.below(40) == 0) {
      targetKg = rng.below(3) == 0 ? 0 : rng.between(1, 60);
    }
    final noise = rng.below(6) == 0 ? 0.8 : 0.004;
    if (rng.below(150) == 0) clock = 0; // A tare restarts the timeline.
    if (rng.below(100) == 0) clock += rng.below(400000); // Lost samples.
    if (hold.failed && rng.below(10) == 0) {
      hold = HoldTracker(thresholdKg: 2, waitForRelease: rng.below(2) == 1);
    }
    final samples = <WeightMeasurement>[];
    for (var i = 1 + rng.below(15); i > 0; i--) {
      kg += (targetKg - kg) * 0.2;
      clock = (clock + stepUs) & 0xffffffff;
      final noisy = f32(kg + rng.between(-noise, noise));
      samples.add(
        WeightMeasurement(
          // Some exactly at the threshold of the holds and attempts.
          weightKg: rng.below(25) == 0 ? 2 : noisy,
          timestampUs: unwrapper.unwrap(clock),
        ),
      );
    }
    for (final sample in samples) {
      stats.add(sample);
      hold.add(sample);
      rest.add(sample);
      five.add(sample);
    }
    trace.addAll(samples);
    recording.addAll(samples);
    if (rng.below(200) == 0) recording.resetPeak();
    final isSteady = steady.add(samples);
    line([
      samples.last.timestampUs,
      bits(stats.minKg),
      bits(stats.peakKg),
      bits(stats.peakRfdKgPerS),
      flag(isSteady),
      bits(steady.steadyLoadKg),
      flag(hold.started),
      flag(hold.failed),
      bits(hold.heldSeconds),
      bits(hold.meanKg),
      flag(rest.leftOn),
      bits(five.bestKg),
      five.elapsedUs,
      trace.points.length,
      recording.trace.points.length,
      recording.samples.length,
      recording.attempts.attempts.length,
      bits(recording.peak?.x),
      bits(recording.peak?.y),
      bits(recording.attempts.current?.seconds),
      bits(recording.attempts.current?.peakKg),
    ]);
  }
  recording.attempts.end();
  line(['trace', spots(trace.points)]);
  line(['recording', spots(recording.trace.points)]);
  for (final a in recording.attempts.attempts) {
    line(['attempt', bits(a.startSeconds), bits(a.seconds), bits(a.peakKg)]);
  }
}

// Calibration

void calibration(Rng rng) {
  for (var mv = 3250; mv <= 4250; mv++) {
    line([batteryStateOfCharge(mv)]);
  }
  for (var round = 0; round < 200; round++) {
    final points = [
      for (var i = rng.below(8); i > 0; i--)
        (
          raw: rng.between(-200000, 900000),
          weightKg: rng.below(3) == 0 ? 0.0 : 5.0 * rng.below(12),
        ),
    ];
    final check = CalibrationCheck.of(points, rng.between(0.01, 0.2));
    if (check == null) {
      line(['-']);
    } else {
      line([
        bits(check.maxErrorKg),
        bits(check.rmsErrorKg),
        flag(check.verifiesFit),
        bits(check.maxErrorPercentOfSpan),
        for (final r in check.residuals) ...[bits(r.fittedKg), bits(r.errorKg)],
      ]);
    }
    line([
      flag(
        isReadingUnchanged(
          previousWeightKg: 5.0 * rng.below(4),
          previousCounts: rng.between(0, 100000),
          weightKg: 5.0 * rng.below(4),
          counts: rng.between(0, 100000),
          factor: rng.between(-0.1, 0.1),
        ),
      ),
    ]);
  }
  final reader = CalibrationDetailsReader();
  for (var round = 0; round < 300; round++) {
    double? maybe(double value) => rng.below(12) == 0 ? null : value;
    final model = CalibrationModel.values[rng.below(3)];
    final count = rng.below(5);
    final parts = <CalibrationDetail>[
      CalibrationInfo(
        version: 1,
        supportedModels: CalibrationModel.values.toSet(),
        model: model,
        pointCount: count,
        hasFit: rng.below(5) != 0,
        pending: null,
        lastCommand: null,
      ),
      CalibrationCurveDetail(model, [
        for (var i = 0; i < 4; i++) rng.between(-50, 50),
      ]),
      CalibrationCoordinates(
        maybe(rng.between(-1000, 1000)),
        maybe(rng.between(1000, 500000)),
        maybe(rng.between(-1, 0)),
        maybe(rng.between(0, 2)),
      ),
      CalibrationFitSummary(
        maybe(rng.between(0, 1)),
        maybe(rng.between(0, 1)),
        maybe(rng.between(0, 5)),
        maybe(rng.between(5, 90)),
      ),
      CalibrationTare(maybe(rng.between(0, 20)), rng.between(-1, 1)),
      for (var i = 0; i < count; i++)
        CalibrationFittedPoint(
          i,
          rng.between(0, 1000),
          rng.between(0, 90),
          maybe(rng.between(0, 90)),
        ),
      CalibrationDetailsEnd(count),
    ];
    // A dropped notification.
    if (rng.below(6) == 0) parts.removeAt(rng.below(parts.length));
    CalibrationDetails? details;
    for (final part in parts) {
      details = reader.add(part) ?? details;
    }
    if (details == null) {
      line(['incomplete']);
      continue;
    }
    line([
      'details',
      details.points.length,
      for (final p in details.points) bits(p.fittedKg),
      bits(details.linearFactor),
      bits(details.gramsPerCount),
      flag(details.isOutsideRange(rng.between(-10, 100))),
      flag(details.withUnknownTareLoad().isOutsideRange(1)),
    ]);
    if (details.curve case final curve?) {
      final (low, high) = curve.rawRange;
      line([
        'curve',
        bits(low),
        bits(high),
        bits(curve.breakpointRaw),
        for (var i = 0; i < 8; i++) ...[
          bits(curve.kg(rng.between(-600000, 1500000))),
          bits(curve.kgAt(rng.between(-2, 3))),
        ],
      ]);
    }
  }
}

// Training

void training(Rng rng) {
  for (var round = 0; round < 300; round++) {
    final benchmarkKg = rng.below(20) == 0 ? 0.0 : rng.between(1, 90);
    final forceKg = rng.between(0.5, 90);
    line([
      CurveSection.of(forceKg, benchmarkKg).index,
      bits(curveFloorKg(benchmarkKg)),
      nano(idealForceKg(rng.between(0, 250), benchmarkKg)),
      idealFirstHangSeconds(forceKg, benchmarkKg),
      nano(deriveBenchmarkKg(forceKg, rng.between(0, 200))),
    ]);
    for (final section in CurveSection.values) {
      if (benchmarkKg < 1) continue; // Dart's clamp throws below the floor.
      final range = section.rangeKg(benchmarkKg);
      line([
        bits(section.targetForceKg(benchmarkKg)),
        bits(range.min),
        bits(range.max),
      ]);
    }
    final section = CurveSection.values[rng.below(5)];
    final reps = 1 + rng.below(9);
    final firstHang = 5 + rng.below(200);
    final actual = rng.below(3) == 0 ? null : rng.between(0, 220);
    final systems = clampEnergySystems((
      power: rng.between(0, 1),
      powerEndurance: rng.between(0, 0.5),
      endurance: rng.between(0, 0.3),
    ));
    line([
      bits(systems.power),
      bits(systems.powerEndurance),
      bits(systems.endurance),
    ]);
    for (final config in [null, systems, section.energySystems]) {
      line(
        repTargetSeconds(
          section,
          reps: reps,
          firstHangSeconds: firstHang,
          firstHangActualSeconds: actual,
          energySystems: config,
        ),
      );
    }
    final history = [
      for (var i = rng.below(14); i > 0; i--)
        (
          forceKg: rng.between(1, max(2, benchmarkKg)),
          firstHangSeconds: rng.between(1, 220),
        ),
    ];
    final axis = forceAxisKg(benchmarkKg, [for (final p in history) p.forceKg]);
    line([
      suggestSection(history, benchmarkKg).index,
      bits(axis.min),
      bits(axis.max),
    ]);
  }
  for (var round = 0; round < 100; round++) {
    final benchmarks = [
      for (var i = rng.below(10); i > 0; i--)
        Benchmark(
          date: DateTime.fromMicrosecondsSinceEpoch(rng.below(4), isUtc: true),
          tool: trainingTools[rng.below(2)],
          hand: Hand.values[rng.below(2)],
          forceKg: 0.5 * (20 + rng.below(8)),
        ),
    ];
    line([
      'best',
      for (final tool in trainingTools)
        for (final hand in Hand.values)
          bestBenchmark(benchmarks, tool, hand)?.date.microsecondsSinceEpoch ??
              '-',
    ]);
    line([
      'missing',
      for (final (tool, hand) in missingBenchmarks(benchmarks, trainingTools))
        '${trainingTools.indexOf(tool)}${hand.index}',
    ]);
    void steps(List<WarmupStep> Function() make) {
      try {
        final steps = make();
        line([
          warmupSeconds(steps),
          for (final s in steps)
            '${trainingTools.indexOf(s.tool)}${s.hand.index}:'
                '${bits(s.benchmarkKg)}:${bits(s.forceKg)}:${s.seconds}:${s.restSeconds}',
        ]);
      } on StateError {
        line(['no benchmark']);
      }
    }

    steps(() => trainingWarmup(benchmarks, 'Photon', heavy: round.isOdd));
    steps(() => climbingWarmup(benchmarks));
    steps(() => readinessCheck(benchmarks));
  }
}

void main(List<String> args) {
  final rng = Rng(int.parse(args[1]));
  switch (args[0]) {
    case 'protocol':
      protocol(rng);
    case 'force':
      force(rng);
    case 'calibration':
      calibration(rng);
    case 'training':
      training(rng);
    default:
      stderr.writeln('Unknown scenario ${args[0]}');
      exitCode = 2;
  }
  stdout.write(_out);
}

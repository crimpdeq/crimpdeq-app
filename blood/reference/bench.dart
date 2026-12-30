/// Twin of `bench.blood`: the app's Dart code from BLE notifications to the
/// live state, over a recording at 1000 SPS. Usage: bench [MINUTES]
library;

import 'dart:typed_data';

import 'package:crimpdeq/analysis/force_recording.dart';
import 'package:crimpdeq/analysis/force_stats.dart';
import 'package:crimpdeq/analysis/force_trace.dart';
import 'package:crimpdeq/analysis/hold_tracker.dart';
import 'package:crimpdeq/analysis/steady_load.dart';
import 'package:crimpdeq/analysis/timestamp_unwrapper.dart';
import 'package:crimpdeq/models/progressor_models.dart';
import 'package:crimpdeq/protocol/progressor_protocol.dart';

import 'rng.dart';

const _batch = 15;
const _frameBytes = 2 + _batch * 8;

Uint8List _stream(int minutes) {
  final bytes = Uint8List(minutes * 60000 ~/ _batch * _frameBytes);
  final data = ByteData.sublistView(bytes);
  final rng = Rng(7);
  var us = 0;
  var kg = 0.0;
  var target = 0.0;
  for (var at = 0; at < bytes.length; at += _frameBytes) {
    bytes[at] = 1;
    bytes[at + 1] = _batch * 8;
    if (rng.below(150) == 0) {
      target = rng.below(3) == 0 ? 0 : rng.between(5, 60);
    }
    for (var i = 0; i < _batch; i++) {
      kg += (target - kg) * 0.02;
      us += 1000;
      final sample = at + 2 + i * 8;
      data
        ..setFloat32(sample, kg + rng.between(-0.01, 0.01), Endian.little)
        ..setUint32(sample + 4, us, Endian.little);
    }
  }
  return bytes;
}

/// The samples of each notification, on the continuous timeline.
Iterable<List<WeightMeasurement>> _batches(Uint8List stream) sync* {
  final reader = FrameReader();
  final unwrapper = TimestampUnwrapper();
  for (var at = 0; at < stream.length; at += _frameBytes) {
    for (final frame in reader.add(
      Uint8List.sublistView(stream, at, at + _frameBytes),
    )) {
      final message = decodeMessage(frame);
      if (message is! WeightSamples) continue;
      yield [
        for (final raw in message.samples)
          WeightMeasurement(
            weightKg: raw.weightKg,
            timestampUs: unwrapper.unwrap(raw.timestampUs),
          ),
      ];
    }
  }
}

double _live(Uint8List stream) {
  final stats = ForceStats();
  final trace = ForceTrace();
  final recording = ForceRecording(thresholdKg: 2);
  final hold = HoldTracker(thresholdKg: 2);
  final five = FiveSecondMax();
  for (final samples in _batches(stream)) {
    for (final sample in samples) {
      stats.add(sample);
      hold.add(sample);
      five.add(sample);
    }
    trace.addAll(samples);
    recording.addAll(samples);
  }
  return stats.peakKg! +
      stats.peakRfdKgPerS! +
      five.bestKg! +
      hold.heldSeconds +
      trace.points.length +
      recording.trace.points.length +
      recording.samples.length +
      recording.attempts.attempts.length;
}

double _steady(Uint8List stream) {
  final steady = SteadyLoadDetector();
  var result = 0.0;
  for (final samples in _batches(stream)) {
    if (steady.add(samples)) result++;
  }
  return result + (steady.steadyLoadKg ?? 0);
}

void _report(String name, double Function() run) {
  var best = double.infinity;
  var result = 0.0;
  for (var i = 0; i < 5; i++) {
    final watch = Stopwatch()..start();
    result = run();
    final ms = watch.elapsedMicroseconds / 1000;
    if (ms < best) best = ms;
  }
  // ignore: avoid_print
  print(
    '$name ${best.toStringAsFixed(2)} ms, result ${result.toStringAsFixed(6)}',
  );
}

void main(List<String> args) {
  final stream = _stream(args.isEmpty ? 10 : int.parse(args[0]));
  _report('live  ', () => _live(stream));
  _report('steady', () => _steady(stream));
}

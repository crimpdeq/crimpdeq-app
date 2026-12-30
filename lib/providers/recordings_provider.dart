import 'dart:convert';
import 'dart:io';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';

import '../models/live_models.dart';
import '../models/progressor_models.dart';

/// Where finished live recordings are kept, null on the web, which has no
/// files: there only the latest one stays, until the page closes.
final recordingsDirectoryProvider = FutureProvider<Directory?>((ref) async {
  if (kIsWeb) return null;
  final documents = await getApplicationDocumentsDirectory();
  return Directory('${documents.path}/recordings').create(recursive: true);
});

/// The finished live recordings kept on the device, newest first. Each is
/// its samples as CSV, `<id>.csv`, and the rest as JSON, `<id>.json`.
final savedRecordingsProvider =
    AsyncNotifierProvider<SavedRecordingsNotifier, List<SavedRecording>>(
      SavedRecordingsNotifier.new,
    );

class SavedRecordingsNotifier extends AsyncNotifier<List<SavedRecording>> {
  @override
  Future<List<SavedRecording>> build() async {
    final directory = await ref.watch(recordingsDirectoryProvider.future);
    _unreadable = 0;
    if (directory == null) return const [];
    final saved = <SavedRecording>[];
    await for (final file in directory.list()) {
      if (file is! File || !file.path.endsWith('.json')) continue;
      try {
        saved.add(_fromJson(jsonDecode(await file.readAsString()) as Map));
        // A missing or mistyped value throws an error, not only exceptions.
      } catch (error) {
        debugPrint('Could not read the recording ${file.path}: $error');
        _unreadable++;
      }
    }
    return saved..sort((a, b) => b.startedAt.compareTo(a.startedAt));
  }

  int _unreadable = 0;

  /// How many recordings the list leaves out, since their file is damaged.
  /// They stay on the device.
  int get unreadable => _unreadable;

  /// Keeps [recording], finished, and returns its id, or null on the web.
  Future<String?> save(LiveRecording recording) async {
    final directory = await ref.read(recordingsDirectoryProvider.future);
    if (directory == null) return null;
    final id = recording.startedAt.millisecondsSinceEpoch.toString();
    final saved = (
      id: id,
      startedAt: recording.startedAt,
      thresholdKg: recording.thresholdKg,
      seconds: recording.samples.last.timestampSec,
      peak: recording.peak,
    );
    await File('${directory.path}/$id.csv')
        .writeAsString(forceCsv(recording.samples, exact: true));
    // Last, so a recording is listed only once its samples are written, and
    // renamed, so a save cut short leaves no partial JSON to list.
    final json = await File('${directory.path}/$id.json.tmp')
        .writeAsString(jsonEncode(_toJson(saved)), flush: true);
    await json.rename('${directory.path}/$id.json');
    final previous = await future;
    state = AsyncData([saved, ...previous]);
    return id;
  }

  /// The samples of the saved recording [id].
  Future<List<WeightMeasurement>> samples(String id) async {
    final directory = await ref.read(recordingsDirectoryProvider.future);
    final lines = await File('${directory!.path}/$id.csv').readAsLines();
    return [
      for (final line in lines.skip(1))
        if (line.split(',') case [final seconds, final kg])
          WeightMeasurement(
            weightKg: double.parse(kg),
            timestampUs:
                (double.parse(seconds) * Duration.microsecondsPerSecond)
                    .round(),
          ),
    ];
  }

  Future<void> delete(String id) async {
    final directory = await ref.read(recordingsDirectoryProvider.future);
    // The JSON first, so a recording is never listed without its samples.
    await File('${directory!.path}/$id.json').delete();
    await File('${directory.path}/$id.csv').delete();
    state = AsyncData([
      for (final saved in await future)
        if (saved.id != id) saved,
    ]);
  }

  static Map<String, Object?> _toJson(SavedRecording saved) => {
    'id': saved.id,
    'startedAt': saved.startedAt.toIso8601String(),
    'thresholdKg': saved.thresholdKg,
    'seconds': saved.seconds,
    'peak': switch (saved.peak) {
      final peak? => [peak.x, peak.y],
      null => null,
    },
  };

  static SavedRecording _fromJson(Map<Object?, Object?> json) => (
    id: json['id']! as String,
    startedAt: DateTime.parse(json['startedAt']! as String),
    thresholdKg: (json['thresholdKg']! as num).toDouble(),
    seconds: (json['seconds']! as num).toDouble(),
    peak: switch (json['peak']) {
      [final num x, final num y] => FlSpot(x.toDouble(), y.toDouble()),
      _ => null,
    },
  );
}

/// [samples] as CSV: the time since the start, in seconds, and the force, to
/// the gram, or [exact], so a saved recording reads back the same, such as
/// a pull just above the threshold.
String forceCsv(List<WeightMeasurement> samples, {bool exact = false}) {
  final csv = StringBuffer('time_s,force_kg\n');
  for (final sample in samples) {
    csv
      ..write(sample.timestampSec.toStringAsFixed(6))
      ..write(',')
      ..writeln(
        exact ? sample.weightKg.toString() : sample.weightKg.toStringAsFixed(3),
      );
  }
  return csv.toString();
}

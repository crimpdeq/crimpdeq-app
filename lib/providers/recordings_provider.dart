import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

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

  Future<void> _lastChange = Future.value();

  /// Changes the list and its JSON files one at a time, each from the result
  /// of the one before.
  Future<T> _inTurn<T>(Future<T> Function() change) {
    final done = _lastChange.then((_) => change());
    _lastChange = done.then((_) {}, onError: (_) {});
    return done;
  }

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
      ignored: recording.ignored,
    );
    final csv = await File('${directory.path}/$id.csv')
        .open(mode: FileMode.write);
    try {
      for (final part in forceCsv(recording.samples, exact: true)) {
        await csv.writeString(part);
      }
    } finally {
      await csv.close();
    }
    // Last, so a recording is listed only once its samples are written.
    await _inTurn(() async {
      await _writeJson(directory, saved);
      final previous = await future;
      state = AsyncData([saved, ...previous]);
    });
    return id;
  }

  /// Renamed, so a write cut short leaves no partial JSON to list.
  static Future<void> _writeJson(
    Directory directory,
    SavedRecording saved,
  ) async {
    final json = await File('${directory.path}/${saved.id}.json.tmp')
        .writeAsString(jsonEncode(_toJson(saved)), flush: true);
    await json.rename('${directory.path}/${saved.id}.json');
  }

  /// Leaves out the attempts [ignored] of the saved recording [id].
  Future<void> setIgnored(String id, Set<int> ignored) => _inTurn(() async {
    final directory = await ref.read(recordingsDirectoryProvider.future);
    final recordings = [
      for (final saved in await future)
        if (saved.id == id)
          (
            id: saved.id,
            startedAt: saved.startedAt,
            thresholdKg: saved.thresholdKg,
            seconds: saved.seconds,
            peak: saved.peak,
            ignored: ignored,
          )
        else
          saved,
    ];
    final changed = recordings.where((saved) => saved.id == id).firstOrNull;
    // Deleted meanwhile.
    if (changed == null) return;
    await _writeJson(directory!, changed);
    state = AsyncData(recordings);
  });

  /// The samples of the saved recording [id], in parts, as they are read: a
  /// long one at once would freeze the app.
  Stream<List<WeightMeasurement>> samples(String id) async* {
    final directory = await ref.read(recordingsDirectoryProvider.future);
    // The line a part of the file ends in goes on in the next one.
    var rest = '';
    var header = true;
    await for (final text in File(
      '${directory!.path}/$id.csv',
    ).openRead().transform(utf8.decoder)) {
      final lines = '$rest$text'.split('\n');
      rest = lines.removeLast();
      yield _parse(header ? lines.skip(1) : lines);
      if (lines.isNotEmpty) header = false;
    }
    // Without a line break after it, such as in a file cut short.
    if (!header) yield _parse([rest]);
  }

  static List<WeightMeasurement> _parse(Iterable<String> lines) => [
    for (final line in lines)
      if (line.split(',') case [final seconds, final kg])
        WeightMeasurement(
          weightKg: double.parse(kg),
          timestampUs: (double.parse(seconds) * Duration.microsecondsPerSecond)
              .round(),
        ),
  ];

  Future<void> delete(String id) => _inTurn(() async {
    final directory = await ref.read(recordingsDirectoryProvider.future);
    // The JSON first, so a recording is never listed without its samples.
    await File('${directory!.path}/$id.json').delete();
    await File('${directory.path}/$id.csv').delete();
    state = AsyncData([
      for (final saved in await future)
        if (saved.id != id) saved,
    ]);
  });

  static Map<String, Object?> _toJson(SavedRecording saved) => {
    'id': saved.id,
    'startedAt': saved.startedAt.toIso8601String(),
    'thresholdKg': saved.thresholdKg,
    'seconds': saved.seconds,
    'peak': switch (saved.peak) {
      final peak? => [peak.x, peak.y],
      null => null,
    },
    if (saved.ignored.isNotEmpty) 'ignored': [...saved.ignored],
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
    ignored: {...?(json['ignored'] as List?)?.cast<int>()},
  );
}

/// Samples in each part of a CSV: a few milliseconds of work on a phone, less
/// than a frame.
const _csvPartSamples = 4096;

/// [samples] as CSV: the time since the start, in seconds, and the force, to
/// the gram, or [exact], so a saved recording reads back the same, such as
/// a pull just above the threshold. In parts, each made when it is asked for,
/// so a long recording can leave the app time between them.
Iterable<String> forceCsv(
  List<WeightMeasurement> samples, {
  bool exact = false,
}) sync* {
  yield 'time_s,force_kg\n';
  for (var first = 0; first < samples.length; first += _csvPartSamples) {
    final csv = StringBuffer();
    final end = min(first + _csvPartSamples, samples.length);
    for (var i = first; i < end; i++) {
      final sample = samples[i];
      csv
        ..write(sample.timestampSec.toStringAsFixed(6))
        ..write(',')
        ..writeln(
          exact
              ? sample.weightKg.toString()
              : sample.weightKg.toStringAsFixed(3),
        );
    }
    yield csv.toString();
  }
}

/// The bytes of [forceCsv], to export, made between frames.
Future<Uint8List> forceCsvBytes(List<WeightMeasurement> samples) async {
  final bytes = BytesBuilder(copy: false);
  for (final part in forceCsv(samples)) {
    bytes.add(utf8.encode(part));
    await Future<void>.delayed(Duration.zero);
  }
  return bytes.takeBytes();
}

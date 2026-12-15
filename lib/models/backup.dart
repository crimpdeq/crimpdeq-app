import 'dart:convert';

import 'training_models.dart';

/// The training data a backup file carries, to keep it or move it to
/// another device or app.
typedef Backup = ({
  List<Benchmark> benchmarks,
  List<WorkoutRecord> workouts,
  List<ReadinessCheck> readiness,
  List<BodyWeight> bodyWeights,
});

/// Format of the backups this app writes. A later app reads the older ones.
const backupVersion = 1;

/// [backup] as the JSON of a backup file.
String encodeBackup(Backup backup, {required DateTime exportedAt}) =>
    const JsonEncoder.withIndent('  ').convert({
      'app': 'crimpdeq',
      'version': backupVersion,
      'exportedAt': exportedAt.toIso8601String(),
      'benchmarks': backup.benchmarks,
      'workouts': backup.workouts,
      'readiness': backup.readiness,
      'bodyWeights': backup.bodyWeights,
    });

/// The backup in a backup file's [text]. Throws a [FormatException] that
/// tells the user why, such as for another file or a newer app's backup.
Backup decodeBackup(String text) {
  const notBackup = FormatException('The file is not a Crimpdeq backup.');
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    throw notBackup;
  }
  if (json is! Map<String, Object?> || json['app'] != 'crimpdeq') {
    throw notBackup;
  }
  final backup = json;
  final version = backup['version'];
  if (version is! int || version > backupVersion) {
    throw const FormatException(
      'The backup is from a newer Crimpdeq app. Update this one to import it.',
    );
  }
  List<T> read<T>(String key, T Function(Map<String, Object?>) fromJson) => [
    for (final entry in backup[key]! as List)
      fromJson(entry as Map<String, Object?>),
  ];
  try {
    return (
      benchmarks: read('benchmarks', Benchmark.fromJson),
      workouts: read('workouts', WorkoutRecord.fromJson),
      readiness: read('readiness', ReadinessCheck.fromJson),
      bodyWeights: read('bodyWeights', BodyWeight.fromJson),
    );
    // A missing or mistyped value throws an error, not only exceptions.
  } catch (e) {
    throw FormatException('The backup is damaged: $e');
  }
}

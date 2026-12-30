import 'dart:convert';

import 'custom_models.dart';
import 'training_models.dart';

/// The training data a backup file carries, to keep it or move it to
/// another device or app.
typedef Backup = ({
  List<Benchmark> benchmarks,
  List<WorkoutRecord> workouts,
  List<ReadinessCheck> readiness,
  List<BodyWeight> bodyWeights,
  CustomTraining custom,
});

/// Format of the backups this app writes. A later app reads the older ones:
/// version 2 added the grips and custom workouts.
const backupVersion = 2;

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
      'grips': backup.custom.grips,
      'gripMaxes': backup.custom.maxes,
      'customWorkouts': backup.custom.templates,
      'customSessions': backup.custom.sessions,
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
      custom: version < 2
          ? noCustomTraining
          : _checked((
              grips: read('grips', Grip.fromJson),
              maxes: read('gripMaxes', GripMax.fromJson),
              templates: read('customWorkouts', WorkoutTemplate.fromJson),
              sessions: read('customSessions', CustomSession.fromJson),
            )),
    );
    // A missing or mistyped value throws an error, not only exceptions.
  } catch (e) {
    throw FormatException('The backup is damaged: $e');
  }
}

/// [custom], unless a value would break the timer or a page.
CustomTraining _checked(CustomTraining custom) {
  final valid =
      custom.grips.every((grip) => grip.fingers.isNotEmpty) &&
      custom.maxes.every((entry) => entry.kg > 0 && entry.kg.isFinite) &&
      custom.templates.every(
        (template) =>
            template.blocks.isNotEmpty &&
            template.blocks.every((block) => block.isValid),
      ) &&
      custom.sessions.every((session) => session.isValid);
  if (!valid) throw const FormatException('a custom workout has wrong values');
  return custom;
}

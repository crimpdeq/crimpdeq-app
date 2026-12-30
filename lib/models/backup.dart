import 'dart:convert';

import 'custom_models.dart';
import 'force_test.dart';
import 'training_models.dart';
import 'workout_file.dart';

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
      'forceTests': backup.custom.forceTests,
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
  if (json['type'] == workoutFileType) {
    throw const FormatException(
      'The file is one custom workout, not a backup. Import it on the Workout '
      'page.',
    );
  }
  final backup = json;
  final version = backup['version'];
  if (version is! int || version > backupVersion) {
    throw const FormatException(
      'The backup is from a newer Crimpdeq app. Update this one to import it.',
    );
  }

  /// The entries of the list [key], each a [name] that the pages can show.
  List<T> read<T>(
    String key,
    String name,
    T Function(Map<String, Object?>) fromJson,
    bool Function(T entry) isValid,
  ) {
    final entries = backup[key];
    if (entries is! List) {
      throw FormatException(
        'The backup is damaged: its $name list is missing.',
      );
    }
    return [
      for (final (index, json) in entries.indexed)
        readEntry(json, fromJson, isValid) ??
            (throw FormatException(
              'The backup is damaged: $name ${index + 1} of ${entries.length} '
              'has missing or wrong values. Nothing was imported.',
            )),
    ];
  }

  return (
    benchmarks: read(
      'benchmarks',
      'benchmark',
      Benchmark.fromJson,
      (benchmark) => benchmark.isValid,
    ),
    workouts: read(
      'workouts',
      'workout',
      WorkoutRecord.fromJson,
      (workout) => workout.isValid,
    ),
    readiness: read(
      'readiness',
      'readiness check',
      ReadinessCheck.fromJson,
      (check) => check.isValid,
    ),
    bodyWeights: read(
      'bodyWeights',
      'body weight',
      BodyWeight.fromJson,
      (weight) => weight.isValid,
    ),
    custom: version < 2
        ? noCustomTraining
        : (
            grips: read(
              'grips',
              'grip',
              Grip.fromJson,
              (grip) => grip.fingers.isNotEmpty,
            ),
            maxes: read(
              'gripMaxes',
              'grip max',
              GripMax.fromJson,
              (max) => max.kg > 0 && max.kg.isFinite,
            ),
            templates: read(
              'customWorkouts',
              'custom workout',
              WorkoutTemplate.fromJson,
              (template) =>
                  template.blocks.isNotEmpty &&
                  template.blocks.every((block) => block.isValid),
            ),
            sessions: read(
              'customSessions',
              'custom workout result',
              CustomSession.fromJson,
              (session) => session.isValid,
            ),
            // Not in the backups of apps up to 4.2.
            forceTests: backup['forceTests'] == null
                ? const []
                : read(
                    'forceTests',
                    'force test',
                    ForceTest.fromJson,
                    (test) => test.result.isValid,
                  ),
          ),
  );
}

/// The entry of [json], or null when a value is missing, mistyped or not
/// [isValid].
T? readEntry<T>(
  Object? json,
  T Function(Map<String, Object?>) fromJson,
  bool Function(T entry) isValid,
) {
  try {
    final entry = fromJson(json! as Map<String, Object?>);
    return isValid(entry) ? entry : null;
    // A missing or mistyped value throws an error, not only exceptions.
  } catch (_) {
    return null;
  }
}

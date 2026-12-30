import 'dart:convert';

import 'package:flutter/foundation.dart';

import 'backup.dart';
import 'custom_models.dart';

/// One custom workout with the grips of its blocks, to share. It carries
/// nothing of its user: no maxes, history or body weight.
typedef WorkoutFile = ({WorkoutTemplate template, List<Grip> grips});

/// Format of the workout files this app writes.
const workoutFileVersion = 1;

/// The `type` of a workout file, which a backup does not have.
const workoutFileType = 'workout';

/// [template] and the grips of its blocks, out of [grips], as the JSON of a
/// workout file.
String encodeWorkoutFile(WorkoutTemplate template, List<Grip> grips) {
  final used = {for (final block in template.blocks) block.gripId};
  return const JsonEncoder.withIndent('  ').convert({
    'app': 'crimpdeq',
    'type': workoutFileType,
    'version': workoutFileVersion,
    'workout': template,
    'grips': [
      for (final grip in grips)
        if (used.contains(grip.id)) grip.copyWith(archived: false),
    ],
  });
}

/// The workout in a workout file's [text]. Throws a [FormatException] that
/// tells the user why, such as for a backup or a newer app's file.
WorkoutFile decodeWorkoutFile(String text) {
  const notWorkout = FormatException('The file is not a Crimpdeq workout.');
  final Object? json;
  try {
    json = jsonDecode(text);
  } on FormatException {
    throw notWorkout;
  }
  if (json is! Map<String, Object?> || json['app'] != 'crimpdeq') {
    throw notWorkout;
  }
  if (json['type'] != workoutFileType) {
    throw json.containsKey('benchmarks')
        ? const FormatException(
            'The file is a backup, not one workout. Import it in Settings.',
          )
        : notWorkout;
  }
  final version = json['version'];
  if (version is! int || version > workoutFileVersion) {
    throw const FormatException(
      'The workout is from a newer Crimpdeq app. Update this one to import it.',
    );
  }
  const damaged = FormatException(
    'The workout file is damaged: it has missing or wrong values.',
  );
  final template = readEntry(
    json['workout'],
    WorkoutTemplate.fromJson,
    (template) =>
        template.name.trim().isNotEmpty &&
        template.blocks.isNotEmpty &&
        template.blocks.every((block) => block.isValid),
  );
  final entries = json['grips'];
  if (template == null || entries is! List) throw damaged;
  final grips = [
    for (final entry in entries)
      readEntry(
            entry,
            Grip.fromJson,
            (grip) => grip.name.trim().isNotEmpty && grip.fingers.isNotEmpty,
          ) ??
          (throw damaged),
  ];
  final ids = {for (final grip in grips) grip.id};
  if (ids.length != grips.length ||
      !setEquals(ids, {for (final block in template.blocks) block.gripId})) {
    throw damaged;
  }
  return (template: template, grips: grips);
}

/// The grip of [own] that [grip], from another device, stands for: the same
/// one, or one with its name, mode, position and fingers. Null without one.
Grip? matchingGrip(Grip grip, List<Grip> own) {
  final usable = own.where((other) => !other.archived);
  String name(Grip grip) => grip.name.trim().toLowerCase();
  return usable.where((other) => other.id == grip.id).firstOrNull ??
      usable
          .where(
            (other) =>
                name(other) == name(grip) &&
                other.mode == grip.mode &&
                other.position == grip.position &&
                setEquals(other.fingers, grip.fingers),
          )
          .firstOrNull;
}

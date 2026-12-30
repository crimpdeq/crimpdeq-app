import 'dart:async';
import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../models/custom_models.dart';
import '../models/force_test.dart';
import '../models/workout_file.dart';
import 'storage.dart';
import 'training_provider.dart';

/// What the Workout page trains.
enum WorkoutMode {
  /// The workouts suggested on the force curve.
  openGrips('OpenGrips'),

  /// The workouts the user built.
  custom('Custom');

  const WorkoutMode(this.label);

  final String label;
}

/// The Workout page's mode, stored on this device.
final workoutModeProvider = NotifierProvider<WorkoutModeNotifier, WorkoutMode>(
  WorkoutModeNotifier.new,
);

class WorkoutModeNotifier extends Notifier<WorkoutMode> {
  static const _key = 'training.workoutMode';

  /// The user chose, which the stored mode does not undo.
  bool _selected = false;

  @override
  WorkoutMode build() {
    unawaited(_restore());
    return WorkoutMode.openGrips;
  }

  Future<void> _restore() async {
    final stored = (await SharedPreferences.getInstance()).getString(_key);
    if (stored == WorkoutMode.custom.name && !_selected && ref.mounted) {
      state = WorkoutMode.custom;
    }
  }

  Future<void> select(WorkoutMode mode) async {
    _selected = true;
    state = mode;
    await (await SharedPreferences.getInstance()).setString(_key, mode.name);
  }
}

/// The grips, their maxes, the custom workouts with their sessions, and the
/// force tests, stored on this device apart from the OpenGrips training log.
final customTrainingProvider =
    AsyncNotifierProvider<CustomTrainingNotifier, CustomTraining>(
      CustomTrainingNotifier.new,
    );

class CustomTrainingNotifier extends AsyncNotifier<CustomTraining> {
  static const _gripsKey = 'custom.grips';
  static const _maxesKey = 'custom.gripMaxes';
  static const _templatesKey = 'custom.workouts';
  static const _sessionsKey = 'custom.sessions';
  static const _forceTestsKey = 'custom.forceTests';

  @override
  Future<CustomTraining> build() async {
    final prefs = await SharedPreferences.getInstance();
    List<T> read<T>(String key, T Function(Map<String, Object?>) fromJson) => [
      for (final json in jsonDecode(prefs.getString(key) ?? '[]') as List)
        fromJson(json as Map<String, Object?>),
    ];
    return (
      grips: read(_gripsKey, Grip.fromJson),
      maxes: read(_maxesKey, GripMax.fromJson),
      templates: read(_templatesKey, WorkoutTemplate.fromJson),
      sessions: read(_sessionsKey, CustomSession.fromJson),
      forceTests: read(_forceTestsKey, ForceTest.fromJson),
    );
  }

  /// Adds [grip], or replaces the one with its ID.
  Future<void> saveGrip(Grip grip) => _update(
    (training) =>
        _with(training, grips: _saved(training.grips, grip, (grip) => grip.id)),
  );

  /// Archives [grip]. With a [replacement], the blocks that use it change to
  /// that grip.
  Future<void> archiveGrip(Grip grip, {Grip? replacement}) => _update(
    (training) => _with(
      training,
      grips: _saved(
        training.grips,
        grip.copyWith(archived: true),
        (grip) => grip.id,
      ),
      templates: replacement == null
          ? null
          : [
              for (final template in training.templates)
                WorkoutTemplate(
                  id: template.id,
                  name: template.name,
                  blocks: [
                    for (final block in template.blocks)
                      block.gripId == grip.id
                          ? block.withGrip(replacement.id)
                          : block,
                  ],
                ),
            ],
    ),
  );

  /// Adds [max] by its date: one of an older pull does not take over from a
  /// later one.
  Future<void> addMax(GripMax max) => _update(
    (training) => _with(
      training,
      maxes: inDateOrder([...training.maxes, max], (max) => max.date),
    ),
  );

  Future<void> deleteMax(GripMax max) => _update(
    (training) => _with(
      training,
      maxes: [
        for (final other in training.maxes)
          if (other.id != max.id) other,
      ],
    ),
  );

  /// Adds [template], or replaces the one with its ID.
  Future<void> saveTemplate(WorkoutTemplate template) => _update(
    (training) => _with(
      training,
      templates: _saved(
        training.templates,
        template,
        (template) => template.id,
      ),
    ),
  );

  /// Adds the workout of [file] as a new one. Its grips change to those of
  /// [replacements], by their IDs in the file, and the others are added.
  Future<void> addShared(WorkoutFile file, Map<String, String> replacements) =>
      _update((training) {
        final known = {for (final grip in training.grips) grip.id};
        final ids = {...replacements};
        final added = <Grip>[];
        for (final grip in file.grips) {
          if (ids.containsKey(grip.id)) continue;
          // One added before keeps the edits it has here.
          final id = ids[grip.id] = known.contains(grip.id) ? newId() : grip.id;
          added.add(
            Grip(
              id: id,
              name: grip.name.trim(),
              mode: grip.mode,
              fingers: grip.fingers,
              position: grip.position,
            ),
          );
        }
        return _with(
          training,
          grips: added.isEmpty ? null : [...training.grips, ...added],
          templates: [
            ...training.templates,
            WorkoutTemplate(
              id: newId(),
              name: file.template.name.trim(),
              blocks: [
                for (final block in file.template.blocks)
                  block.withGrip(ids[block.gripId]!),
              ],
            ),
          ],
        );
      });

  /// Its sessions stay, with the workout as it ran.
  Future<void> deleteTemplate(WorkoutTemplate template) => _update(
    (training) => _with(
      training,
      templates: [
        for (final other in training.templates)
          if (other.id != template.id) other,
      ],
    ),
  );

  /// Adds [session] once, however often its results are saved.
  Future<void> addSession(CustomSession session) => _update(
    (training) => _with(
      training,
      sessions: inDateOrder(
        _saved(training.sessions, session, (session) => session.id),
        (session) => session.endedAt,
      ),
    ),
  );

  Future<void> deleteSession(CustomSession session) => _update(
    (training) => _with(
      training,
      sessions: [
        for (final other in training.sessions)
          if (other.id != session.id) other,
      ],
    ),
  );

  Future<void> addForceTest(ForceTest test) => _update(
    (training) => _with(
      training,
      forceTests: inDateOrder([
        ...training.forceTests,
        test,
      ], (test) => test.date),
    ),
  );

  Future<void> deleteForceTest(ForceTest test) => _update(
    (training) => _with(
      training,
      forceTests: [
        for (final other in training.forceTests)
          if (other.id != test.id) other,
      ],
    ),
  );

  /// Adds the entries of [imported], such as from a backup, whose IDs are not
  /// here: the ones here keep their edits. Returns how many it added.
  Future<int> merge(CustomTraining imported) async {
    var added = 0;
    List<T> merged<T>(
      List<T> entries,
      List<T> incoming,
      String Function(T entry) id, [
      DateTime Function(T entry)? date,
    ]) {
      final known = {for (final entry in entries) id(entry)};
      final fresh = [
        for (final entry in incoming)
          if (known.add(id(entry))) entry,
      ];
      if (fresh.isEmpty) return entries;
      added += fresh.length;
      final all = [...entries, ...fresh];
      return date == null ? all : inDateOrder(all, date);
    }

    await _update(
      (training) => (
        grips: merged(training.grips, imported.grips, (grip) => grip.id),
        maxes: merged(
          training.maxes,
          imported.maxes,
          (max) => max.id,
          (max) => max.date,
        ),
        templates: merged(
          training.templates,
          imported.templates,
          (template) => template.id,
        ),
        sessions: merged(
          training.sessions,
          imported.sessions,
          (session) => session.id,
          (session) => session.endedAt,
        ),
        forceTests: merged(
          training.forceTests,
          imported.forceTests,
          (test) => test.id,
          (test) => test.date,
        ),
      ),
    );
    return added;
  }

  static CustomTraining _with(
    CustomTraining training, {
    List<Grip>? grips,
    List<GripMax>? maxes,
    List<WorkoutTemplate>? templates,
    List<CustomSession>? sessions,
    List<ForceTest>? forceTests,
  }) => (
    grips: grips ?? training.grips,
    maxes: maxes ?? training.maxes,
    templates: templates ?? training.templates,
    sessions: sessions ?? training.sessions,
    forceTests: forceTests ?? training.forceTests,
  );

  /// [entries] with [entry] in the place of the one with its ID, or last.
  static List<T> _saved<T>(
    List<T> entries,
    T entry,
    String Function(T entry) id,
  ) => entries.any((other) => id(other) == id(entry))
      ? [
          for (final other in entries)
            if (id(other) == id(entry)) entry else other,
        ]
      : [...entries, entry];

  // The last update, so the next one reads the training after it is stored.
  Future<void> _updated = Future.value();

  /// Applies [change] and stores the lists it replaced, after the pending
  /// updates, so overlapping updates cannot drop each other. A list [change]
  /// returns as it was is not written again, so it must never edit one in
  /// place. Throws when it is not stored, and the training stays as it was.
  Future<void> _update(
    CustomTraining Function(CustomTraining training) change,
  ) {
    final update = _updated.then((_) async {
      final previous = await future;
      final training = change(previous);
      await storeStrings({
        if (!identical(training.grips, previous.grips))
          _gripsKey: jsonEncode(training.grips),
        if (!identical(training.maxes, previous.maxes))
          _maxesKey: jsonEncode(training.maxes),
        if (!identical(training.templates, previous.templates))
          _templatesKey: jsonEncode(training.templates),
        if (!identical(training.sessions, previous.sessions))
          _sessionsKey: jsonEncode(training.sessions),
        if (!identical(training.forceTests, previous.forceTests))
          _forceTestsKey: jsonEncode(training.forceTests),
      });
      state = AsyncData(training);
    });
    // A failed update fails its caller, not the later updates.
    _updated = update.catchError((_) {});
    return update;
  }
}

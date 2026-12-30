import 'dart:convert';

import 'package:crimpdeq/models/backup.dart';
import 'package:crimpdeq/models/custom_models.dart';
import 'package:crimpdeq/models/workout_file.dart';
import 'package:crimpdeq/providers/custom_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/custom_training.dart';

void main() {
  final edgeOnly = WorkoutTemplate(
    id: 'edges',
    name: 'Edges',
    blocks: const [edgeBlock, edgeBlock],
  );

  Matcher fails(String message) => throwsA(
    isA<FormatException>().having((e) => e.message, 'message', message),
  );

  test('carries one workout and its grips, and nothing of the user', () {
    final text = encodeWorkoutFile(edgeOnly, [
      edge.copyWith(archived: true),
      pocket,
    ]);
    expect((jsonDecode(text) as Map).keys, [
      'app',
      'type',
      'version',
      'workout',
      'grips',
    ]);
    final file = decodeWorkoutFile(text);
    expect(jsonEncode(file.template), jsonEncode(edgeOnly));
    // Archived only on the device it comes from.
    expect(jsonEncode(file.grips), jsonEncode([edge]));
  });

  test('explains a file it cannot import', () {
    const notWorkout = 'The file is not a Crimpdeq workout.';
    const damaged =
        'The workout file is damaged: it has missing or wrong values.';
    expect(() => decodeWorkoutFile('a,b'), fails(notWorkout));
    expect(() => decodeWorkoutFile('{"app":"crimpdeq"}'), fails(notWorkout));
    expect(
      () => decodeWorkoutFile(
        encodeBackup((
          benchmarks: [],
          workouts: [],
          readiness: [],
          bodyWeights: [],
          custom: training,
        ), exportedAt: DateTime(2026)),
      ),
      fails('The file is a backup, not one workout. Import it in Settings.'),
    );
    final text = encodeWorkoutFile(edgeOnly, [edge]);
    expect(
      () => decodeBackup(text),
      fails(
        'The file is one custom workout, not a backup. Import it on the '
        'Workout page.',
      ),
    );

    void changed(
      void Function(Map<String, Object?> json) change,
      String message,
    ) {
      final json = jsonDecode(text) as Map<String, Object?>;
      change(json);
      expect(() => decodeWorkoutFile(jsonEncode(json)), fails(message));
    }

    changed(
      (json) => json['version'] = workoutFileVersion + 1,
      'The workout is from a newer Crimpdeq app. Update this one to import '
      'it.',
    );
    changed((json) => json['grips'] = <Object>[], damaged);
    changed((json) => json['grips'] = [edge, edge], damaged);
    changed((json) => json.remove('grips'), damaged);
    changed((json) => (json['workout']! as Map)['name'] = ' ', damaged);
    changed(
      (json) => (json['workout']! as Map)['blocks'] = <Object>[],
      damaged,
    );
    changed(
      (json) =>
          (((json['workout']! as Map)['blocks'] as List).first as Map)['reps'] =
              0,
      damaged,
    );
  });

  test('matches a grip by its ID, then by what it is', () {
    const other = Grip(
      id: 'other',
      name: ' 20 MM edge',
      mode: GripMode.active,
      fingers: {Finger.little, Finger.ring, Finger.middle, Finger.indexFinger},
    );
    expect(matchingGrip(edge, [other, edge])?.id, 'edge');
    expect(matchingGrip(edge, [pocket, other])?.id, 'other');
    expect(matchingGrip(edge, [edge.copyWith(archived: true)]), isNull);
    expect(matchingGrip(edge, [pocket]), isNull);
  });

  test('adds a shared workout with the grips chosen for it', () async {
    SharedPreferences.setMockInitialValues({});
    final container = ProviderContainer();
    addTearDown(container.dispose);
    final notifier = container.read(customTrainingProvider.notifier);
    Future<CustomTraining> now() =>
        container.read(customTrainingProvider.future);
    const file = (template: template, grips: [edge, pocket]);

    await notifier.addShared(file, {});
    expect((await now()).grips.map((grip) => grip.id), ['edge', 'pocket']);

    // Again as a copy, with a grip of the user and a new one.
    await notifier.addShared(file, {'pocket': 'edge'});
    final (:grips, maxes: _, :templates, sessions: _, forceTests: _) =
        await now();
    expect(grips, hasLength(3));
    final added = grips.last;
    expect(added.id, isNot('edge'));
    expect(added.name, edge.name);
    expect(templates.first.id, isNot(templates.last.id));
    expect(templates.last.blocks.map((block) => block.gripId), [
      added.id,
      'edge',
    ]);
  });
}

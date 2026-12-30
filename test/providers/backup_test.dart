import 'dart:convert';

import 'package:crimpdeq/analysis/opengrips_curve.dart';
import 'package:crimpdeq/models/backup.dart';
import 'package:crimpdeq/models/custom_models.dart';
import 'package:crimpdeq/models/training_models.dart';
import 'package:crimpdeq/providers/backup_provider.dart';
import 'package:crimpdeq/providers/custom_provider.dart';
import 'package:crimpdeq/providers/schedule_provider.dart';
import 'package:crimpdeq/providers/storage.dart';
import 'package:crimpdeq/providers/training_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/custom_training.dart';
import '../support/declining_store.dart';
import '../support/fake_notifications.dart';

Benchmark _benchmark(int day, double forceKg) => Benchmark(
  date: DateTime(2026, 12, day, 10),
  tool: 'Photon',
  hand: Hand.right,
  forceKg: forceKg,
);

WorkoutRecord _workout(int day) => WorkoutRecord(
  date: DateTime(2026, 12, day, 18, 30, 15, 123, 456),
  tool: 'Photon',
  hand: Hand.right,
  section: CurveSection.strength,
  targetForceKg: 24.5,
  forceKg: 24.1,
  restSeconds: 60,
  targetSeconds: const [20, 18],
  expectedFirstSeconds: 24,
  actualSeconds: const [19.7, 0],
  repForcesKg: const [24.1, null],
  durationSeconds: 120,
  perceivedExertion: 7,
  notes: 'Felt "strong", then ✋',
);

final _readiness = ReadinessCheck(
  date: DateTime(2026, 12, 3, 9),
  tool: 'Photon',
  pulls: const [(hand: Hand.left, forceKg: 28.3, benchmarkKg: 30)],
);

BodyWeight _weight(int day, double kg) =>
    BodyWeight(day: DateTime(2026, 12, day), kg: kg);

String _json(Object? value) => jsonEncode(value);

void main() {
  final Backup backup = (
    benchmarks: [_benchmark(1, 30), _benchmark(8, 31.5)],
    workouts: [_workout(2)],
    readiness: [_readiness],
    bodyWeights: [_weight(1, 70.2)],
    custom: noCustomTraining,
  );

  test('reads back the backup it writes', () {
    final text = encodeBackup(backup, exportedAt: DateTime(2026, 12, 15));
    expect(jsonDecode(text), containsPair('version', backupVersion));
    final read = decodeBackup(text);
    expect(_json(read.benchmarks), _json(backup.benchmarks));
    expect(_json(read.workouts), _json(backup.workouts));
    expect(_json(read.readiness), _json(backup.readiness));
    expect(_json(read.bodyWeights), _json(backup.bodyWeights));
  });

  test('explains a file it cannot import', () {
    Matcher fails(String message) => throwsA(
      isA<FormatException>().having((e) => e.message, 'message', message),
    );
    const notBackup = 'The file is not a Crimpdeq backup.';
    expect(() => decodeBackup('time_s,force_kg\n'), fails(notBackup));
    expect(() => decodeBackup('[]'), fails(notBackup));
    expect(() => decodeBackup('{"app": "frez"}'), fails(notBackup));
    expect(
      () => decodeBackup(
        jsonEncode({'app': 'crimpdeq', 'version': backupVersion + 1}),
      ),
      fails(
        'The backup is from a newer Crimpdeq app. Update this one to import '
        'it.',
      ),
    );
    final damaged = jsonDecode(
      encodeBackup(backup, exportedAt: DateTime(2026)),
    ) as Map<String, Object?>;
    (damaged['workouts']! as List).add({'tool': 'Photon'});
    expect(
      () => decodeBackup(jsonEncode(damaged)),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          startsWith('The backup is damaged'),
        ),
      ),
    );
  });

  group('refuses a backup whose', () {
    const huge = '1e999';
    for (final (name, key, change) in <(String, String, Map<String, Object?>)>[
      ('benchmark is 0 kg', 'benchmarks', {'forceKg': 0}),
      ('benchmark is not finite', 'benchmarks', {'forceKg': huge}),
      ('benchmark has an unknown tool', 'benchmarks', {'tool': 'Anvil'}),
      ('workout has no reps', 'workouts', {'actualSeconds': <Object>[]}),
      (
        'workout has more reps than targets',
        'workouts',
        {
          'targetSeconds': [20],
        },
      ),
      (
        'workout has fractional targets',
        'workouts',
        {
          'targetSeconds': [20.5, 18],
        },
      ),
      (
        'workout misses the force of a rep',
        'workouts',
        {
          'repForcesKg': [24.1],
        },
      ),
      (
        'workout has a hold that is not finite',
        'workouts',
        {
          'actualSeconds': [huge, 0],
        },
      ),
      (
        'workout has a negative hold',
        'workouts',
        {
          'actualSeconds': [-1, 0],
        },
      ),
      (
        'workout has an effort off the scale',
        'workouts',
        {'perceivedExertion': 11},
      ),
      ('readiness check has no pulls', 'readiness', {'pulls': <Object>[]}),
      (
        'readiness check compares with 0 kg',
        'readiness',
        {
          'pulls': [
            {'hand': 'left', 'forceKg': 28, 'benchmarkKg': 0},
          ],
        },
      ),
      ('body weight is 0 kg', 'bodyWeights', {'kg': 0}),
      ('body weight has no day', 'bodyWeights', {'day': null}),
    ]) {
      test(name, () {
        final json = jsonDecode(
          encodeBackup(backup, exportedAt: DateTime(2026)),
        ) as Map<String, Object?>;
        final entries = json[key]! as List;
        (entries.last as Map).addAll(change);
        final label = {
          'benchmarks': 'benchmark',
          'workouts': 'workout',
          'readiness': 'readiness check',
          'bodyWeights': 'body weight',
        }[key];
        expect(
          // A number too large for a double is infinite once read.
          () => decodeBackup(jsonEncode(json).replaceAll('"$huge"', huge)),
          throwsA(
            isA<FormatException>().having(
              (e) => e.message,
              'message',
              'The backup is damaged: $label ${entries.length} of '
                  '${entries.length} has missing or wrong values. Nothing was '
                  'imported.',
            ),
          ),
        );
      });
    }
  });

  test('keeps both first targets, the expected one where apps up to 4.2 read '
      'theirs', () {
    final json = _workout(1).toJson();
    expect(json['targetSeconds'], [24, 18]);
    final read = WorkoutRecord.fromJson(json);
    expect(read.targetSeconds, [20, 18]);
    expect(read.expectedFirstSeconds, 24);
    expect(read.toJson(), json);

    // As those apps save it, or export it after an import.
    final older = WorkoutRecord.fromJson(
      {...json}..remove('plannedFirstSeconds'),
    );
    expect(older.targetSeconds, [24, 18]);
    expect(older.expectedFirstSeconds, isNull);
    expect(older.isValid, isTrue);
    expect(older.toJson()['targetSeconds'], [24, 18]);
    expect(older.toJson(), isNot(contains('plannedFirstSeconds')));
    expect(read.deltaChangeSince(older), isNull);
    expect(read.deltaChangeSince(read), 0);
  });

  test('refuses a backup without one of its lists', () {
    final json = jsonDecode(
      encodeBackup(backup, exportedAt: DateTime(2026)),
    ) as Map<String, Object?>..remove('readiness');
    expect(
      () => decodeBackup(jsonEncode(json)),
      throwsA(
        isA<FormatException>().having(
          (e) => e.message,
          'message',
          'The backup is damaged: its readiness check list is missing.',
        ),
      ),
    );
  });

  test('reads a workout of app 4.0.0, without the force of each rep', () {
    final json = jsonDecode(
      encodeBackup(backup, exportedAt: DateTime(2026)),
    ) as Map<String, Object?>..['version'] = 1;
    ((json['workouts']! as List).single as Map)
      ..remove('repForcesKg')
      ..remove('durationSeconds');
    expect(decodeBackup(jsonEncode(json)).workouts, hasLength(1));
  });

  test('stores only the lists of the log that changed', () async {
    final store = DecliningStore.install();
    final container = ProviderContainer(
      overrides: [
        trainingNotificationsProvider.overrideWithValue(FakeNotifications()),
      ],
    );
    addTearDown(container.dispose);
    final notifier = container.read(trainingLogProvider.notifier);
    Future<void> writes(Future<void> update, List<String> keys) async {
      await update;
      expect(store.written, keys);
      store.written.clear();
    }

    const benchmarks = 'training.benchmarks';
    const workouts = 'training.workouts';
    const readiness = 'training.readiness';
    final TrainingLog imported = (
      benchmarks: backup.benchmarks,
      workouts: backup.workouts,
      readiness: const [],
    );
    final workout = _workout(5);
    await writes(notifier.addBenchmark(_benchmark(5, 29)), [benchmarks]);
    await writes(notifier.addWorkouts([workout]), [workouts]);
    await writes(notifier.addReadiness(_readiness), [readiness]);
    await writes(notifier.merge(imported), [benchmarks, workouts]);
    await writes(notifier.merge(imported), []);
    await writes(notifier.undoMerge(imported), [benchmarks, workouts]);
    await writes(notifier.deleteReadiness(_readiness), [readiness]);
    await writes(notifier.deleteWorkouts([workout]), [workouts]);

    final reloaded = ProviderContainer();
    addTearDown(reloaded.dispose);
    final stored = await reloaded.read(trainingLogProvider.future);
    expect(_json(stored.benchmarks), _json([_benchmark(5, 29)]));
    expect(stored.workouts, isEmpty);
    expect(stored.readiness, isEmpty);
  });

  test('imports all of a backup or none', () async {
    final before = {
      'training.benchmarks': jsonEncode([_benchmark(5, 29)]),
      'training.bodyWeights': jsonEncode([_weight(3, 71)]),
    };
    final store = DecliningStore.install(before)
      ..declined.add('custom.workouts');
    final container = ProviderContainer(
      overrides: [
        trainingNotificationsProvider.overrideWithValue(FakeNotifications()),
      ],
    );
    addTearDown(container.dispose);
    final Backup imported = (
      benchmarks: backup.benchmarks,
      workouts: backup.workouts,
      readiness: backup.readiness,
      bodyWeights: backup.bodyWeights,
      custom: training,
    );

    await expectLater(
      container.read(importBackupProvider)(imported),
      throwsA(isA<StorageException>()),
    );
    for (final MapEntry(:key, :value) in before.entries) {
      expect(await store.stored(key), value);
    }
    final log = await container.read(trainingLogProvider.future);
    expect(log.benchmarks, hasLength(1));
    expect(log.workouts, isEmpty);
    expect(log.readiness, isEmpty);
    expect(await container.read(bodyWeightsProvider.future), hasLength(1));
    expect(
      (await container.read(customTrainingProvider.future)).grips,
      isEmpty,
    );

    store.declined.clear();
    expect(await container.read(importBackupProvider)(imported), 10);
  });

  test('keeps what is saved while an import fails', () async {
    DecliningStore.install({
      'training.benchmarks': jsonEncode([_benchmark(5, 29)]),
    }).declined.add('custom.workouts');
    final container = ProviderContainer(
      overrides: [
        trainingNotificationsProvider.overrideWithValue(FakeNotifications()),
      ],
    );
    addTearDown(container.dispose);
    final log = container.read(trainingLogProvider.notifier);
    final weights = container.read(bodyWeightsProvider.notifier);
    await container.read(trainingLogProvider.future);
    await container.read(bodyWeightsProvider.future);

    // Saved once the import has added its log, before it fails.
    Future<void>? saves;
    container.listen(trainingLogProvider, (_, next) {
      if (saves != null || next.value!.workouts.isEmpty) return;
      saves = Future.wait([
        log.addBenchmark(_benchmark(20, 33)),
        weights.add(_weight(20, 68)),
      ]);
    });
    await expectLater(
      container.read(importBackupProvider)((
        benchmarks: backup.benchmarks,
        workouts: backup.workouts,
        readiness: backup.readiness,
        bodyWeights: backup.bodyWeights,
        custom: training,
      )),
      throwsA(isA<StorageException>()),
    );
    await saves;
    final after = await container.read(trainingLogProvider.future);
    expect(
      [for (final benchmark in after.benchmarks) benchmark.forceKg],
      [29, 33],
    );
    expect(after.workouts, isEmpty);
    expect(
      [
        for (final weight in await container.read(bodyWeightsProvider.future))
          weight.kg,
      ],
      [68],
    );
  });

  test(
    'leaves out the damaged entries stored earlier, and keeps them',
    () async {
      final damaged =
          jsonDecode(jsonEncode(_workout(3))) as Map<String, Object?>
            ..['actualSeconds'] = <Object>[];
      SharedPreferences.setMockInitialValues({
        'training.workouts': jsonEncode([damaged, _workout(2)]),
      });
      final container = ProviderContainer(
        overrides: [
          trainingNotificationsProvider.overrideWithValue(FakeNotifications()),
        ],
      );
      addTearDown(container.dispose);
      final log = await container.read(trainingLogProvider.future);
      expect(log.workouts.single.date, _workout(2).date);
      final notifier = container.read(trainingLogProvider.notifier);
      expect(notifier.unreadable, 1);

      await notifier.addWorkouts([_workout(4)]);
      final stored = (await SharedPreferences.getInstance()).getString(
        'training.workouts',
      )!;
      expect(jsonDecode(stored), hasLength(3));
      expect((jsonDecode(stored) as List).last, damaged);
    },
  );

  test('does not add a workout again after an older app', () async {
    // It drops the planned first target from the workouts it imports.
    SharedPreferences.setMockInitialValues({
      'training.workouts': jsonEncode([_workout(1)]),
    });
    final container = ProviderContainer(
      overrides: [
        trainingNotificationsProvider.overrideWithValue(FakeNotifications()),
      ],
    );
    addTearDown(container.dispose);
    final log = container.read(trainingLogProvider.notifier);
    WorkoutRecord older(int day) => WorkoutRecord.fromJson(
      _workout(day).toJson()..remove('plannedFirstSeconds'),
    );

    expect(
      await log.merge((
        benchmarks: const [],
        workouts: [older(1), older(2)],
        readiness: const [],
      )),
      1,
    );
    final workouts = (await container.read(trainingLogProvider.future))
        .workouts;
    expect(
      [for (final workout in workouts) workout.expectedFirstSeconds],
      [24, null],
    );
  });

  test('adds only what the device does not have, in date order', () async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': jsonEncode([_benchmark(5, 29)]),
      'training.workouts': jsonEncode([_workout(2)]),
      'training.bodyWeights': jsonEncode([_weight(1, 71)]),
    });
    final container = ProviderContainer(
      overrides: [
        trainingNotificationsProvider.overrideWithValue(FakeNotifications()),
      ],
    );
    addTearDown(container.dispose);

    final restored = decodeBackup(
      encodeBackup(backup, exportedAt: DateTime(2026, 12, 15)),
    );
    final log = container.read(trainingLogProvider.notifier);
    final weights = container.read(bodyWeightsProvider.notifier);
    Future<int> import() async =>
        await log.merge((
          benchmarks: restored.benchmarks,
          workouts: restored.workouts,
          readiness: restored.readiness,
        )) +
        await weights.merge(restored.bodyWeights);

    // The workout and the day's weight are already here.
    expect(await import(), 3);
    final merged = await container.read(trainingLogProvider.future);
    expect(
      [for (final benchmark in merged.benchmarks) benchmark.forceKg],
      [30, 29, 31.5],
    );
    expect(merged.workouts, hasLength(1));
    expect(merged.readiness, hasLength(1));
    final bodyWeights = await container.read(bodyWeightsProvider.future);
    expect(bodyWeights.single.kg, 71);

    // Importing it again adds nothing, and the log is stored.
    expect(await import(), 0);
    final reloaded = ProviderContainer();
    addTearDown(reloaded.dispose);
    expect(
      (await reloaded.read(trainingLogProvider.future)).benchmarks,
      hasLength(3),
    );
  });
}

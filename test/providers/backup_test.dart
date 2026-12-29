import 'dart:convert';

import 'package:crimpdeq/analysis/opengrips_curve.dart';
import 'package:crimpdeq/models/backup.dart';
import 'package:crimpdeq/models/custom_models.dart';
import 'package:crimpdeq/models/training_models.dart';
import 'package:crimpdeq/providers/schedule_provider.dart';
import 'package:crimpdeq/providers/training_provider.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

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

import 'dart:convert';

import 'package:crimpdeq/models/custom_models.dart';
import 'package:crimpdeq/models/training_models.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/custom_training.dart';

WorkoutBlock _block({
  int sets = 1,
  int reps = 1,
  int repRest = 3,
  int changeover = 30,
  int? percent = 70,
  int? percentTo,
  double? kg,
  double? kgTo,
}) => WorkoutBlock(
  gripId: 'edge',
  hand: Hand.left,
  sets: sets,
  reps: reps,
  holdSeconds: 7,
  repRestSeconds: repRest,
  setRestSeconds: 60,
  changeoverSeconds: changeover,
  percent: percent,
  percentTo: percentTo,
  kg: kg,
  kgTo: kgTo,
);

void main() {
  test('schedules blocks, sets and reps with one rest between holds', () {
    final schedule = customSchedule(template.blocks);
    expect(
      [for (final hold in schedule) (hold.block, hold.set, hold.rep)],
      [
        (0, 1, 1), (0, 1, 2), (0, 1, 3), (0, 2, 1), (0, 2, 2), (0, 2, 3), //
        (1, 1, 1), (1, 1, 2), (1, 2, 1), (1, 2, 2),
      ],
    );
    // No rest after the last hold: its block's changeover is unused.
    expect(
      [for (final hold in schedule) hold.restSeconds],
      [0, 3, 3, 60, 3, 3, 30, 10, 60, 10],
    );
    expect(schedule.first.rest, isNull);
    expect(schedule[3].rest, RestKind.sets);
    expect(schedule[6].rest, RestKind.changeover);
    expect(customTotals(template.blocks), (
      holds: 10,
      loadSeconds: 62,
      totalSeconds: 244,
    ));
    expect(customTotals([edgeBlock]).totalSeconds, 114);
    expect(customTotals([pocketBlock]).totalSeconds, 100);
  });

  test('schedules single holds, no rests and another order', () {
    expect(customTotals([_block()]).totalSeconds, 7);
    expect(customTotals([_block(reps: 3, repRest: 0)]).totalSeconds, 21);
    // The first block's changeover, whichever comes first.
    expect(customTotals([_block(), _block(sets: 2)]).totalSeconds, 111);
    expect(
      customTotals(template.blocks.reversed.toList()).totalSeconds,
      100 + 90 + 114,
    );
  });

  test('takes the latest max of the hand, never the other one', () {
    final maxes = [
      gripMax('edge', Hand.left, 42),
      gripMax('edge', Hand.right, 45, day: 2),
      gripMax('edge', Hand.left, 40, day: 3),
    ];
    expect(currentMax(maxes, 'edge', Hand.left)!.kg, 40);
    expect(currentMax(maxes, 'pocket', Hand.left), isNull);
    expect(currentMax([maxes[1]], 'edge', Hand.left), isNull);
  });

  test('sets the targets from the maxes, and tells what is missing', () {
    ResolvedBlock resolve(
      WorkoutBlock block, {
      List<GripMax>? maxes,
      List<Grip>? grips,
      double thresholdKg = 2,
    }) => resolveBlock(block, (
      grips: grips ?? training.grips,
      maxes: maxes ?? training.maxes,
      templates: const [],
      sessions: const [],
      forceTests: const [],
    ), thresholdKg: thresholdKg);

    expect(resolve(edgeBlock).target!.kg, closeTo(28, 1e-9));
    expect(resolve(pocketBlock).target!.kg, closeTo(15, 1e-9));
    expect(
      resolve(edgeBlock, maxes: [gripMax('edge', Hand.left, 42)]).target!.kg,
      closeTo(29.4, 1e-9),
    );
    expect(
      resolve(edgeBlock, maxes: [gripMax('edge', Hand.right, 45)]).issue,
      BlockIssue.maxMissing,
    );
    // Without a target it needs no max.
    expect(resolve(_block(percent: null), maxes: const []).issue, isNull);
    expect(
      resolve(edgeBlock, thresholdKg: 28).issue,
      BlockIssue.targetTooLight,
    );
    expect(resolve(edgeBlock, grips: const []).issue, BlockIssue.gripMissing);
    expect(
      resolve(edgeBlock, grips: [edge.copyWith(archived: true)]).issue,
      BlockIssue.gripArchived,
    );
    expect(
      customRun(template, [
        resolve(edgeBlock, maxes: const []),
        resolve(pocketBlock),
      ]),
      isNull,
    );
  });

  test('takes a target in % or kg, as one value or a range', () {
    final single = _block().target(40)!;
    expect(single.kg, closeTo(28, 1e-9));
    expect(single.contains(26.7), isTrue);
    expect(single.contains(29.5), isFalse);
    expect(_block().target(null), isNull);

    final range = _block(percent: 60, percentTo: 70).target(40)!;
    expect((range.kg, range.minKg, range.maxKg), (null, 24, 28));
    expect(range.contains(24), isTrue);
    expect(range.contains(23.9), isFalse);

    // Without a max.
    final kg = _block(percent: null, kg: 12.5);
    expect(kg.target(null)!.kg, 12.5);
    final kgRange = _block(percent: null, kg: 10, kgTo: 12);
    expect(kgRange.target(null)!.maxKg, 12);
    ResolvedBlock resolve(WorkoutBlock block, double thresholdKg) =>
        resolveBlock(block, (
          grips: const [edge],
          maxes: const [],
          templates: const [],
          sessions: const [],
          forceTests: const [],
        ), thresholdKg: thresholdKg);
    expect(resolve(kgRange, 2).issue, isNull);
    // The light end of the range would not count.
    expect(resolve(kgRange, 10).issue, BlockIssue.targetTooLight);

    for (final block in [_block(percentTo: 80), kg, kgRange]) {
      expect(block.isValid, isTrue);
      final json = jsonDecode(jsonEncode(block)) as Map<String, Object?>;
      expect(jsonEncode(WorkoutBlock.fromJson(json)), jsonEncode(block));
      expect(jsonEncode(block.withGrip('edge')), jsonEncode(block));
      expect(block.withoutTarget().target(40), isNull);
    }
    // A single percentage stores as it did.
    expect(_block().toJson().keys.last, 'percent');
    for (final block in [
      _block(percentTo: 70),
      _block(percentTo: 101),
      _block(percent: null, percentTo: 80),
      _block(kg: 10),
      _block(percent: null, kg: 0),
      _block(percent: null, kg: double.nan),
      _block(percent: null, kg: 501),
      _block(percent: null, kg: 10, kgTo: 10),
      _block(percent: null, kgTo: 10),
    ]) {
      expect(block.isValid, isFalse);
    }
  });

  test('checks the counts and times of a block', () {
    expect(_block().isValid, isTrue);
    expect(_block(repRest: 0).isValid, isTrue);
    expect(_block(sets: 0).isValid, isFalse);
    expect(_block(reps: 100).isValid, isFalse);
    expect(_block(repRest: -1).isValid, isFalse);
    expect(_block(percent: 0).isValid, isFalse);
    expect(_block(percent: 101).isValid, isFalse);
  });

  test('tells completed, short and skipped reps apart', () {
    expect(RepStatus.of(7.01, 7), RepStatus.completed);
    expect(RepStatus.of(6.9, 7), RepStatus.short);
    expect(RepStatus.of(0, 7), RepStatus.skipped);
  });

  test('reads back the position of a grip, if it has one', () {
    Grip read(Grip grip) =>
        Grip.fromJson(jsonDecode(jsonEncode(grip)) as Map<String, Object?>);
    const crimp = Grip(
      id: 'crimp',
      name: '20 mm edge',
      mode: GripMode.active,
      position: GripPosition.halfCrimp,
      fingers: {Finger.indexFinger, Finger.middle},
    );
    expect(read(crimp).position, GripPosition.halfCrimp);
    expect(
      crimp.copyWith(archived: true).details,
      'Active · half crimp · index, middle',
    );
    // Saved without one, as before positions existed.
    expect(edge.toJson(), isNot(contains('position')));
    expect(read(edge).position, isNull);
  });

  test('reads back a session', () {
    final session = CustomSession(
      run: runOf(template.blocks),
      startedAt: DateTime(2026, 12, 29, 10),
      endedAt: DateTime(2026, 12, 29, 10, 5),
      endedEarly: WorkoutEnd.stopped,
      heldSeconds: const [7, 3, 0],
      forcesKg: const [28, 20, null],
      perceivedExertion: 7,
      notes: '✋',
    );
    final text = jsonEncode(session);
    final read = CustomSession.fromJson(
      jsonDecode(text) as Map<String, Object?>,
    );
    expect(jsonEncode(read), text);
    expect(read.reps.last.hold.rep, 3);
    expect(read.workloadKgS, closeTo(28 * 7 + 20 * 3, 1e-9));
    expect(read.isValid, isTrue);
  });
}

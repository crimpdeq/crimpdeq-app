import 'package:crimpdeq/models/custom_models.dart';
import 'package:crimpdeq/models/force_test.dart';
import 'package:crimpdeq/models/training_models.dart';

const edge = Grip(
  id: 'edge',
  name: '20 mm edge',
  mode: GripMode.active,
  fingers: {Finger.indexFinger, Finger.middle, Finger.ring, Finger.little},
);

const pocket = Grip(
  id: 'pocket',
  name: 'Two-finger pocket',
  mode: GripMode.passive,
  fingers: {Finger.middle, Finger.ring},
);

const edgeBlock = WorkoutBlock(
  gripId: 'edge',
  hand: Hand.left,
  sets: 2,
  reps: 3,
  holdSeconds: 7,
  repRestSeconds: 3,
  setRestSeconds: 60,
  changeoverSeconds: 30,
  percent: 70,
);

const pocketBlock = WorkoutBlock(
  gripId: 'pocket',
  hand: Hand.right,
  sets: 2,
  reps: 2,
  holdSeconds: 5,
  repRestSeconds: 10,
  setRestSeconds: 60,
  changeoverSeconds: 90,
  percent: 60,
);

const template = WorkoutTemplate(
  id: 'template',
  name: 'Edge and pockets',
  blocks: [edgeBlock, pocketBlock],
);

GripMax gripMax(String gripId, Hand hand, double kg, {int day = 1}) => GripMax(
  id: '$gripId-${hand.name}-$day',
  gripId: gripId,
  hand: hand,
  kg: kg,
  source: MaxSource.measured,
  date: DateTime(2026, 12, day),
);

ForceTest enduranceTest(
  double meanKg, {
  int seconds = 10,
  Hand hand = Hand.left,
  int day = 1,
}) => ForceTest(
  id: 'endurance-${hand.name}-$seconds-$day',
  gripId: 'edge',
  hand: hand,
  date: DateTime(2026, 12, day),
  result: EnduranceResult(
    seconds: seconds,
    meanKg: meanKg,
    firstKg: meanKg + 2,
    lastKg: meanKg - 2,
    highestKg: meanKg + 3,
  ),
);

ForceTest criticalForceTest(List<double> repForcesKg, {int day = 1}) =>
    ForceTest(
      id: 'critical-$day',
      gripId: 'edge',
      hand: Hand.left,
      date: DateTime(2026, 12, day),
      result: CriticalForceResult(repForcesKg: repForcesKg, missedReps: 0),
    );

final rfdTest = ForceTest(
  id: 'rfd',
  gripId: 'edge',
  hand: Hand.left,
  date: DateTime(2026, 12),
  result: const RfdResult(
    peakKg: 40,
    rates: [280, 220, null],
    midRate: 210,
    sampleHz: 983,
  ),
);

/// The example of the feature: 10 holds of an edge, then a pocket.
final CustomTraining training = (
  grips: [edge, pocket],
  maxes: [gripMax('edge', Hand.left, 40), gripMax('pocket', Hand.right, 25)],
  templates: [template],
  sessions: [],
  forceTests: const [],
);

CustomRun runOf(
  List<WorkoutBlock> blocks, {
  CustomTraining? from,
  double thresholdKg = 2,
  bool measured = true,
}) => customRun(
  WorkoutTemplate(id: 'template', name: 'Edge and pockets', blocks: blocks),
  [
    for (final block in blocks)
      resolveBlock(block, from ?? training, thresholdKg: thresholdKg),
  ],
  measured: measured,
)!;

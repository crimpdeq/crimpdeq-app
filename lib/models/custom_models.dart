import 'dart:math';

import '../analysis/force_target.dart';
import 'force_test.dart';
import 'training_models.dart';

/// How the fingers load a grip.
enum GripMode {
  active('Active'),
  passive('Passive');

  const GripMode(this.label);

  final String label;
}

/// How far the fingers bend on a grip.
enum GripPosition {
  openHand('Open hand'),
  halfCrimp('Half crimp'),
  fullCrimp('Full crimp');

  const GripPosition(this.label);

  final String label;
}

enum Finger {
  thumb('thumb'),
  indexFinger('index'),
  middle('middle'),
  ring('ring'),
  little('little');

  const Finger(this.label);

  final String label;
}

/// Finger selections most grips use.
const fingerPresets = {
  'Four fingers': {
    Finger.indexFinger,
    Finger.middle,
    Finger.ring,
    Finger.little,
  },
  'Three fingers': {Finger.indexFinger, Finger.middle, Finger.ring},
  'Middle two': {Finger.indexFinger, Finger.middle},
  'Back two': {Finger.middle, Finger.ring},
};

/// An ID for a grip, max, workout or session, which keeps it apart from those
/// of other devices in a backup.
String newId() {
  final random = Random();
  return [
    DateTime.now().microsecondsSinceEpoch.toRadixString(36),
    for (var i = 0; i < 2; i++) random.nextInt(0xFFFFFFFF).toRadixString(36),
  ].join('-');
}

/// A grip of the user: how the fingers load what the [name] tells, such as
/// "20 mm edge".
class Grip {
  const Grip({
    required this.id,
    required this.name,
    required this.mode,
    required this.fingers,
    this.position,
    this.archived = false,
  });

  Grip.fromJson(Map<String, Object?> json)
    : id = json['id']! as String,
      name = json['name']! as String,
      mode = GripMode.values.byName(json['mode']! as String),
      fingers = {
        for (final finger in json['fingers']! as List)
          Finger.values.byName(finger as String),
      },
      position = switch (json['position']) {
        final String name => GripPosition.values.byName(name),
        _ => null,
      },
      archived = json['archived']! as bool;

  final String id;
  final String name;
  final GripMode mode;

  /// At least one.
  final Set<Finger> fingers;

  /// Null when none fits, as on a pinch or a jug.
  final GripPosition? position;

  /// Hidden from the new blocks, with its maxes kept.
  final bool archived;

  Grip copyWith({String? name, bool? archived}) => Grip(
    id: id,
    name: name ?? this.name,
    mode: mode,
    fingers: fingers,
    position: position,
    archived: archived ?? this.archived,
  );

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'mode': mode.name,
    'fingers': [
      for (final finger in Finger.values)
        if (fingers.contains(finger)) finger.name,
    ],
    'position': ?position?.name,
    'archived': archived,
  };

  /// "Active · half crimp · index, middle, ring, little".
  String get details =>
      '${mode.label} · '
      '${position == null ? '' : '${position!.label.toLowerCase()} · '}'
      '${[for (final finger in Finger.values)
        if (fingers.contains(finger)) finger.label].join(', ')}';
}

enum MaxSource {
  /// The highest reading of a max test.
  measured('Measured'),

  /// Typed in by the user.
  entered('Entered');

  const MaxSource(this.label);

  final String label;
}

/// A max force of one hand on a grip.
class GripMax {
  const GripMax({
    required this.id,
    required this.gripId,
    required this.hand,
    required this.kg,
    required this.source,
    required this.date,
  });

  GripMax.fromJson(Map<String, Object?> json)
    : id = json['id']! as String,
      gripId = json['gripId']! as String,
      hand = Hand.values.byName(json['hand']! as String),
      kg = (json['kg']! as num).toDouble(),
      source = MaxSource.values.byName(json['source']! as String),
      date = DateTime.parse(json['date']! as String);

  final String id;
  final String gripId;
  final Hand hand;
  final double kg;
  final MaxSource source;
  final DateTime date;

  Map<String, Object?> toJson() => {
    'id': id,
    'gripId': gripId,
    'hand': hand.name,
    'kg': kg,
    'source': source.name,
    'date': date.toIso8601String(),
  };
}

/// The latest max of [hand] on the grip, even when lower than an earlier one:
/// the user confirmed it. Null without one, whatever the other hand's.
GripMax? currentMax(List<GripMax> maxes, String gripId, Hand hand) => maxes
    .where((entry) => entry.gripId == gripId && entry.hand == hand)
    .lastOrNull;

/// The holds of one hand on one grip in a custom workout.
class WorkoutBlock {
  const WorkoutBlock({
    required this.gripId,
    required this.hand,
    required this.sets,
    required this.reps,
    required this.holdSeconds,
    required this.repRestSeconds,
    required this.setRestSeconds,
    required this.changeoverSeconds,
    required this.percent,
    this.percentTo,
    this.kg,
    this.kgTo,
  });

  WorkoutBlock.fromJson(Map<String, Object?> json)
    : gripId = json['gripId']! as String,
      hand = Hand.values.byName(json['hand']! as String),
      sets = json['sets']! as int,
      reps = json['reps']! as int,
      holdSeconds = json['holdSeconds']! as int,
      repRestSeconds = json['repRestSeconds']! as int,
      setRestSeconds = json['setRestSeconds']! as int,
      changeoverSeconds = json['changeoverSeconds']! as int,
      percent = json['percent'] as int?,
      percentTo = json['percentTo'] as int?,
      kg = (json['kg'] as num?)?.toDouble(),
      kgTo = (json['kgTo'] as num?)?.toDouble();

  static const maxCount = 99;

  /// Highest target in kg, more than any grip holds.
  static const maxTargetKg = 500.0;
  static const maxSeconds = 3600;

  final String gripId;
  final Hand hand;
  final int sets;

  /// Per set.
  final int reps;
  final int holdSeconds;
  final int repRestSeconds;
  final int setRestSeconds;

  /// Rest before the next block, unused by the last one.
  final int changeoverSeconds;

  /// Target as a percentage of the hand's max, null without one.
  final int? percent;

  /// The highest percentage of a range from [percent], null for one value.
  final int? percentTo;

  /// Target in kg, in place of the [percent].
  final double? kg;

  /// The highest force of a range from [kg], null for one value.
  final double? kgTo;

  /// Null without a target, or without the max that it is a percentage of.
  ForceTarget? target(double? handMaxKg) {
    ForceTarget of(double kg, double? to) =>
        to == null ? ForceTarget(kg) : ForceTarget.range(kg, to);
    if (kg case final kg?) return of(kg, kgTo);
    final percent = this.percent;
    if (percent == null || handMaxKg == null) return null;
    final percentTo = this.percentTo;
    return of(
      handMaxKg * percent / 100,
      percentTo == null ? null : handMaxKg * percentTo / 100,
    );
  }

  /// Whether the counts and times make a schedule, such as in a backup.
  bool get isValid {
    bool within(int value, int min, int max) => value >= min && value <= max;
    return within(sets, 1, maxCount) &&
        within(reps, 1, maxCount) &&
        within(holdSeconds, 1, maxSeconds) &&
        within(repRestSeconds, 0, maxSeconds) &&
        within(setRestSeconds, 0, maxSeconds) &&
        within(changeoverSeconds, 0, maxSeconds) &&
        within(percent ?? 1, 1, 100) &&
        (percentTo == null ||
            percent != null && within(percentTo!, percent! + 1, 100)) &&
        (kg == null ? kgTo == null : percent == null && kg! > 0) &&
        (kgTo ?? kg ?? 0) <= maxTargetKg &&
        (kgTo == null || kgTo! > kg!);
  }

  /// This block with another grip.
  WorkoutBlock withGrip(String gripId) => _copy(gripId: gripId, targeted: true);

  /// This block without a force to aim at.
  WorkoutBlock withoutTarget() => _copy(gripId: gripId, targeted: false);

  WorkoutBlock _copy({required String gripId, required bool targeted}) =>
      WorkoutBlock(
        gripId: gripId,
        hand: hand,
        sets: sets,
        reps: reps,
        holdSeconds: holdSeconds,
        repRestSeconds: repRestSeconds,
        setRestSeconds: setRestSeconds,
        changeoverSeconds: changeoverSeconds,
        percent: targeted ? percent : null,
        percentTo: targeted ? percentTo : null,
        kg: targeted ? kg : null,
        kgTo: targeted ? kgTo : null,
      );

  Map<String, Object?> toJson() => {
    'gripId': gripId,
    'hand': hand.name,
    'sets': sets,
    'reps': reps,
    'holdSeconds': holdSeconds,
    'repRestSeconds': repRestSeconds,
    'setRestSeconds': setRestSeconds,
    'changeoverSeconds': changeoverSeconds,
    'percent': percent,
    // Apps up to 4.2 read a target in kg as none, and a range as its start.
    'percentTo': ?percentTo,
    'kg': ?kg,
    'kgTo': ?kgTo,
  };
}

/// What a rest of a custom workout comes between.
enum RestKind {
  reps('Rest between reps'),
  sets('Rest between sets'),
  changeover('Rest before the next block');

  const RestKind(this.label);

  final String label;
}

/// A hold of a custom workout, after [restSeconds] since the previous one.
/// [block] is an index, [set] and [rep] are 1-based. The first hold has no
/// [rest].
typedef CustomHold = ({
  int block,
  int set,
  int rep,
  RestKind? rest,
  int restSeconds,
});

/// The holds of [blocks] in order: the timer, the preview and the results
/// follow it.
List<CustomHold> customSchedule(List<WorkoutBlock> blocks) {
  final holds = <CustomHold>[];
  for (final (index, block) in blocks.indexed) {
    for (var set = 1; set <= block.sets; set++) {
      for (var rep = 1; rep <= block.reps; rep++) {
        final (rest, restSeconds) = rep > 1
            ? (RestKind.reps, block.repRestSeconds)
            : set > 1
            ? (RestKind.sets, block.setRestSeconds)
            : index > 0
            ? (RestKind.changeover, blocks[index - 1].changeoverSeconds)
            : (null, 0);
        holds.add((
          block: index,
          set: set,
          rep: rep,
          rest: rest,
          restSeconds: restSeconds,
        ));
      }
    }
  }
  return holds;
}

/// The holds, time under load and planned time of [blocks].
({int holds, int loadSeconds, int totalSeconds}) customTotals(
  List<WorkoutBlock> blocks,
) {
  final schedule = customSchedule(blocks);
  var loadSeconds = 0;
  var restSeconds = 0;
  for (final hold in schedule) {
    loadSeconds += blocks[hold.block].holdSeconds;
    restSeconds += hold.restSeconds;
  }
  return (
    holds: schedule.length,
    loadSeconds: loadSeconds,
    totalSeconds: loadSeconds + restSeconds,
  );
}

/// A custom workout, saved to run again.
class WorkoutTemplate {
  const WorkoutTemplate({
    required this.id,
    required this.name,
    required this.blocks,
  });

  WorkoutTemplate.fromJson(Map<String, Object?> json)
    : id = json['id']! as String,
      name = json['name']! as String,
      blocks = [
        for (final block in json['blocks']! as List)
          WorkoutBlock.fromJson(block as Map<String, Object?>),
      ];

  final String id;
  final String name;

  /// At least one.
  final List<WorkoutBlock> blocks;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'blocks': blocks};
}

/// A block as it runs: its grip and max when the workout started, which later
/// changes leave as they were.
class RunBlock {
  RunBlock({required this.block, required this.grip, required this.maxKg});

  RunBlock.fromJson(Map<String, Object?> json)
    : block = WorkoutBlock.fromJson(json['block']! as Map<String, Object?>),
      grip = Grip.fromJson(json['grip']! as Map<String, Object?>),
      maxKg = (json['maxKg'] as num?)?.toDouble();

  final WorkoutBlock block;
  final Grip grip;

  /// Null without a target as a percentage of it.
  final double? maxKg;

  late final ForceTarget? target = block.target(maxKg);

  Map<String, Object?> toJson() => {
    'block': block,
    'grip': grip,
    'maxKg': maxKg,
  };
}

/// A custom workout as it runs.
class CustomRun {
  CustomRun({
    required this.id,
    required this.templateId,
    required this.name,
    required this.blocks,
    this.measured = true,
  });

  CustomRun.fromJson(Map<String, Object?> json)
    : id = json['id']! as String,
      templateId = json['templateId']! as String,
      name = json['name']! as String,
      blocks = [
        for (final block in json['blocks']! as List)
          RunBlock.fromJson(block as Map<String, Object?>),
      ],
      measured = json['measured'] as bool? ?? true;

  /// Of the session it saves, so its results save once.
  final String id;
  final String templateId;
  final String name;

  /// At least one.
  final List<RunBlock> blocks;

  /// Whether the Crimpdeq times the holds, instead of the clock alone.
  final bool measured;

  /// Time to reach the grip before the first hold on the clock.
  static const readySeconds = 10;

  /// Shortest countdown before each other hold on the clock, which does not
  /// wait for the pull.
  static const countdownSeconds = 3;

  late final List<CustomHold> schedule = [
    for (final hold in customSchedule([
      for (final block in blocks) block.block,
    ]))
      if (measured)
        hold
      else
        (
          block: hold.block,
          set: hold.set,
          rep: hold.rep,
          rest: hold.rest,
          restSeconds: max(
            hold.restSeconds,
            hold.rest == null ? readySeconds : countdownSeconds,
          ),
        ),
  ];

  RunBlock blockOf(CustomHold hold) => blocks[hold.block];

  Map<String, Object?> toJson() => {
    'id': id,
    'templateId': templateId,
    'name': name,
    'blocks': blocks,
    if (!measured) 'measured': false,
  };
}

enum RepStatus {
  completed('Done'),
  short('Short'),
  skipped('Skipped');

  const RepStatus(this.label);

  final String label;

  static RepStatus of(double heldSeconds, int targetSeconds) => heldSeconds <= 0
      ? skipped
      : heldSeconds < targetSeconds
      ? short
      : completed;
}

/// A rep done in a custom workout, with its mean force, null when skipped, and
/// the time held on its target, null without one.
typedef CustomRep = ({
  CustomHold hold,
  double heldSeconds,
  double? forceKg,
  double? inRangeSeconds,
});

/// The reps done of [run], in its order, from their times and mean forces.
List<CustomRep> customReps(
  CustomRun run,
  List<double> heldSeconds,
  List<double?> forcesKg,
  List<double?>? inRangeSeconds,
) => [
  for (final (index, seconds) in heldSeconds.indexed)
    (
      hold: run.schedule[index],
      heldSeconds: seconds,
      forceKg: forcesKg[index],
      inRangeSeconds: inRangeSeconds?[index],
    ),
];

/// Time held on the target over [reps], null when none has one.
double? inRangeSecondsOf(Iterable<CustomRep> reps) {
  final seconds = [for (final rep in reps) ?rep.inRangeSeconds];
  return seconds.isEmpty ? null : seconds.fold<double>(0, (a, b) => a + b);
}

/// Mean force over [reps], weighted by their time. Null when none was held.
double? meanRepForceKg(Iterable<CustomRep> reps) {
  var seconds = 0.0;
  var kgSeconds = 0.0;
  for (final CustomRep(:heldSeconds, :forceKg) in reps) {
    if (forceKg == null) continue;
    seconds += heldSeconds;
    kgSeconds += forceKg * heldSeconds;
  }
  return seconds == 0 ? null : kgSeconds / seconds;
}

/// The results of a custom workout.
class CustomSession {
  CustomSession({
    required this.run,
    required this.startedAt,
    required this.endedAt,
    required this.endedEarly,
    required this.heldSeconds,
    required this.forcesKg,
    this.inRangeSeconds,
    required this.perceivedExertion,
    required this.notes,
  });

  CustomSession.fromJson(Map<String, Object?> json)
    : run = CustomRun.fromJson(json['run']! as Map<String, Object?>),
      startedAt = DateTime.parse(json['startedAt']! as String),
      endedAt = DateTime.parse(json['endedAt']! as String),
      endedEarly = switch (json['endedEarly'] as String?) {
        final name? => WorkoutEnd.values.byName(name),
        null => null,
      },
      heldSeconds = [
        for (final seconds in json['heldSeconds']! as List)
          (seconds as num).toDouble(),
      ],
      forcesKg = [
        for (final kg in json['forcesKg']! as List) (kg as num?)?.toDouble(),
      ],
      inRangeSeconds = switch (json['inRangeSeconds'] as List?) {
        final reps? => [
          for (final seconds in reps) (seconds as num?)?.toDouble(),
        ],
        null => null,
      },
      perceivedExertion = json['perceivedExertion']! as int,
      notes = json['notes']! as String;

  final CustomRun run;
  final DateTime startedAt;

  /// When the last rep ended.
  final DateTime endedAt;

  /// Null when every rep was done.
  final WorkoutEnd? endedEarly;

  /// Of each rep done, in the order of the run's schedule.
  final List<double> heldSeconds;

  /// Mean force of each rep done, null when skipped.
  final List<double?> forcesKg;

  /// Time held on the target in each rep done, null without a target. Null
  /// for the sessions saved up to app 4.2.
  final List<double?>? inRangeSeconds;

  /// 1 (easy) to 10 (extreme).
  final int perceivedExertion;
  final String notes;

  String get id => run.id;

  late final List<CustomRep> reps = customReps(
    run,
    heldSeconds,
    forcesKg,
    inRangeSeconds,
  );

  /// Time under load over the reps.
  double get loadSeconds => heldSeconds.fold(0, (a, b) => a + b);

  /// Force times time held over the reps.
  double get workloadKgS => (meanRepForceKg(reps) ?? 0) * loadSeconds;

  /// Whether the results fit the workout, such as in a backup.
  bool get isValid =>
      run.blocks.isNotEmpty &&
      run.blocks.every(
        (block) => block.block.isValid && (block.maxKg ?? 0).isFinite,
      ) &&
      heldSeconds.length == forcesKg.length &&
      heldSeconds.length <= run.schedule.length &&
      heldSeconds.every((seconds) => seconds >= 0 && seconds.isFinite) &&
      forcesKg.every((kg) => (kg ?? 0).isFinite) &&
      (inRangeSeconds == null ||
          inRangeSeconds!.length == heldSeconds.length &&
              inRangeSeconds!.every((seconds) => (seconds ?? 0).isFinite)) &&
      perceivedExertion >= 1 &&
      perceivedExertion <= 10;

  Map<String, Object?> toJson() => {
    'run': run,
    'startedAt': startedAt.toIso8601String(),
    'endedAt': endedAt.toIso8601String(),
    'endedEarly': endedEarly?.name,
    'heldSeconds': heldSeconds,
    'forcesKg': forcesKg,
    'inRangeSeconds': ?inRangeSeconds,
    'perceivedExertion': perceivedExertion,
    'notes': notes,
  };
}

/// The grips of the user with their maxes in date order, the custom workouts
/// with their sessions in date order, and the force tests in date order.
typedef CustomTraining = ({
  List<Grip> grips,
  List<GripMax> maxes,
  List<WorkoutTemplate> templates,
  List<CustomSession> sessions,
  List<ForceTest> forceTests,
});

const CustomTraining noCustomTraining = (
  grips: [],
  maxes: [],
  templates: [],
  sessions: [],
  forceTests: [],
);

/// Why a block keeps a custom workout from starting.
enum BlockIssue {
  gripMissing,
  gripArchived,
  maxMissing,
  targetTooLight;

  /// Whether it matters without the Crimpdeq, whose targets need a max.
  bool get blocksTimer => this == gripMissing || this == gripArchived;
}

/// A block of a custom workout with the grip and max it would start with now.
typedef ResolvedBlock = ({
  WorkoutBlock block,
  Grip? grip,
  double? maxKg,
  ForceTarget? target,
  BlockIssue? issue,
});

/// [block] with its grip and its hand's current max in [training]. A target
/// needs to pull more than [thresholdKg] for its holds to count.
ResolvedBlock resolveBlock(
  WorkoutBlock block,
  CustomTraining training, {
  required double thresholdKg,
}) {
  final gripId = block.gripId;
  final grip = training.grips.where((grip) => grip.id == gripId).firstOrNull;
  final maxKg = currentMax(training.maxes, gripId, block.hand)?.kg;
  final target = block.target(maxKg);
  return (
    block: block,
    grip: grip,
    maxKg: maxKg,
    target: target,
    issue: grip == null
        ? BlockIssue.gripMissing
        : grip.archived
        ? BlockIssue.gripArchived
        : block.percent != null && maxKg == null
        ? BlockIssue.maxMissing
        : target != null && target.lightestKg <= thresholdKg
        ? BlockIssue.targetTooLight
        : null,
  );
}

/// [template] ready to run with its resolved [blocks], null while one has an
/// issue. Not [measured], it runs on the clock, without targets.
CustomRun? customRun(
  WorkoutTemplate template,
  List<ResolvedBlock> blocks, {
  bool measured = true,
}) {
  if (blocks.isEmpty ||
      blocks.any(
        (block) =>
            measured ? block.issue != null : block.issue?.blocksTimer ?? false,
      )) {
    return null;
  }
  return CustomRun(
    id: newId(),
    templateId: template.id,
    name: template.name,
    measured: measured,
    blocks: [
      for (final (:block, :grip, :maxKg, target: _, issue: _) in blocks)
        RunBlock(
          block: measured ? block : block.withoutTarget(),
          grip: grip!,
          maxKg: block.percent == null || !measured ? null : maxKg,
        ),
    ],
  );
}

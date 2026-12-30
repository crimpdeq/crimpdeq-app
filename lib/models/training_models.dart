import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:freezed_annotation/freezed_annotation.dart';

import '../analysis/opengrips_curve.dart';
import 'custom_models.dart';

part 'training_models.freezed.dart';

/// Grips the Crimpdeq pulls through: the crimpdeq-grips rebuilds of the
/// OpenGrips Prometheus and Sisyphus.
const trainingTools = ['Photon', 'Spark'];

enum Hand {
  left('Left'),
  right('Right');

  const Hand(this.label);

  final String label;
}

/// Highest force held for 5 s with one hand on one tool.
class Benchmark {
  const Benchmark({
    required this.date,
    required this.tool,
    required this.hand,
    required this.forceKg,
  });

  Benchmark.fromJson(Map<String, Object?> json)
    : date = DateTime.parse(json['date']! as String),
      tool = json['tool']! as String,
      hand = Hand.values.byName(json['hand']! as String),
      forceKg = (json['forceKg']! as num).toDouble();

  final DateTime date;
  final String tool;
  final Hand hand;
  final double forceKg;

  /// Whether the pages can show it, such as from a backup.
  bool get isValid =>
      trainingTools.contains(tool) && forceKg > 0 && forceKg.isFinite;

  Map<String, Object?> toJson() => {
    'date': date.toIso8601String(),
    'tool': tool,
    'hand': hand.name,
    'forceKg': forceKg,
  };
}

/// Highest benchmark for [tool] and [hand], the latest among equals.
Benchmark? bestBenchmark(List<Benchmark> benchmarks, String tool, Hand hand) {
  Benchmark? best;
  for (final benchmark in benchmarks) {
    if (benchmark.tool != tool || benchmark.hand != hand) continue;
    if (best == null ||
        benchmark.forceKg > best.forceKg ||
        (benchmark.forceKg == best.forceKg &&
            benchmark.date.isAfter(best.date))) {
      best = benchmark;
    }
  }
  return best;
}

/// A force of one hand and when it was measured.
typedef HandForce = ({double kg, DateTime date});

/// The weaker hand as a rounded percentage of the stronger one, and the days
/// between their measurements.
typedef HandComparison = ({Hand weaker, int percent, int daysApart});

/// Compares the [left] and [right] hand, of the same measurement.
HandComparison compareHands(HandForce left, HandForce right) {
  final weaker = left.kg <= right.kg ? Hand.left : Hand.right;
  final (weak, strong) = weaker == Hand.left ? (left, right) : (right, left);
  DateTime day(DateTime date) {
    final local = date.toLocal();
    return DateTime.utc(local.year, local.month, local.day);
  }

  return (
    weaker: weaker,
    percent: (weak.kg / strong.kg * 100).round(),
    daysApart: day(left.date).difference(day(right.date)).inDays.abs(),
  );
}

/// The section suggested for the next workout with [tool] and [hand], from
/// their workouts and best benchmark. Null without a benchmark.
CurveSection? suggestedSection(
  List<Benchmark> benchmarks,
  List<WorkoutRecord> workouts,
  String tool,
  Hand hand,
) {
  final benchmark = bestBenchmark(benchmarks, tool, hand);
  if (benchmark == null) return null;
  return suggestSection([
    for (final workout in workouts)
      if (workout.tool == tool && workout.hand == hand) ?workout.curvePoint,
  ], benchmark.forceKg);
}

/// Body weight logged for a local day, which the forces of that day and the
/// next ones, until another weight, compare with.
class BodyWeight {
  const BodyWeight({required this.day, required this.kg});

  BodyWeight.fromJson(Map<String, Object?> json)
    : day = DateTime.parse(json['day']! as String),
      kg = (json['kg']! as num).toDouble();

  /// Local midnight.
  final DateTime day;
  final double kg;

  /// Whether the pages can show it, such as from a backup.
  bool get isValid => kg > 0 && kg.isFinite;

  Map<String, Object?> toJson() => {'day': day.toIso8601String(), 'kg': kg};
}

/// The body weight of the latest day of [weights], in day order, on or before
/// [date]. Null before the first one.
double? bodyWeightOn(List<BodyWeight> weights, DateTime date) =>
    weights.where((weight) => !weight.day.isAfter(date)).lastOrNull?.kg;

/// One hand's pull of a readiness check: the best 5 s of a maximal pull, and
/// the benchmark it compares with.
typedef ReadinessPull = ({Hand hand, double forceKg, double benchmarkKg});

/// Maximal pulls after a climbing warm-up, against the benchmarks then: how
/// ready the fingers are for the session.
class ReadinessCheck {
  const ReadinessCheck({
    required this.date,
    required this.tool,
    required this.pulls,
  });

  ReadinessCheck.fromJson(Map<String, Object?> json)
    : date = DateTime.parse(json['date']! as String),
      tool = json['tool']! as String,
      pulls = [
        for (final pull in (json['pulls']! as List).cast<Map>())
          (
            hand: Hand.values.byName(pull['hand']! as String),
            forceKg: (pull['forceKg']! as num).toDouble(),
            benchmarkKg: (pull['benchmarkKg']! as num).toDouble(),
          ),
      ];

  final DateTime date;
  final String tool;

  /// The hands pulled for at least 5 s, in their order.
  final List<ReadinessPull> pulls;

  /// Whether the pages can show it, such as from a backup.
  bool get isValid =>
      trainingTools.contains(tool) &&
      pulls.isNotEmpty &&
      pulls.every(
        (pull) =>
            pull.forceKg > 0 &&
            pull.forceKg.isFinite &&
            pull.benchmarkKg > 0 &&
            pull.benchmarkKg.isFinite,
      );

  Map<String, Object?> toJson() => {
    'date': date.toIso8601String(),
    'tool': tool,
    'pulls': [
      for (final pull in pulls)
        {
          'hand': pull.hand.name,
          'forceKg': pull.forceKg,
          'benchmarkKg': pull.benchmarkKg,
        },
    ],
  };
}

class WorkoutRecord {
  const WorkoutRecord({
    required this.date,
    required this.tool,
    required this.hand,
    required this.section,
    required this.targetForceKg,
    required this.forceKg,
    required this.restSeconds,
    required this.targetSeconds,
    required this.expectedFirstSeconds,
    required this.actualSeconds,
    required this.repForcesKg,
    required this.durationSeconds,
    required this.perceivedExertion,
    required this.notes,
  });

  WorkoutRecord.fromJson(Map<String, Object?> json)
    : date = DateTime.parse(json['date']! as String),
      tool = json['tool']! as String,
      hand = Hand.values.byName(json['hand']! as String),
      section = CurveSection.values.byName(json['section']! as String),
      targetForceKg = (json['targetForceKg']! as num).toDouble(),
      forceKg = (json['forceKg'] as num?)?.toDouble(),
      restSeconds = json['restSeconds']! as int,
      targetSeconds = [
        for (final (rep, seconds) in (json['targetSeconds']! as List).indexed)
          (rep == 0 ? json[_plannedFirst] ?? seconds : seconds) as int,
      ],
      expectedFirstSeconds = json[_plannedFirst] == null
          ? null
          : (json['targetSeconds']! as List).first as int,
      actualSeconds = [
        for (final seconds in json['actualSeconds']! as List)
          (seconds as num).toDouble(),
      ],
      repForcesKg = switch (json['repForcesKg'] as List?) {
        final forces? => [for (final kg in forces) (kg as num?)?.toDouble()],
        null => null,
      },
      durationSeconds = json['durationSeconds'] as int?,
      perceivedExertion = json['perceivedExertion']! as int,
      notes = json['notes']! as String;

  final DateTime date;
  final String tool;
  final Hand hand;
  final CurveSection section;
  final double targetForceKg;

  /// Mean measured force over the hangs, null when every rep was skipped.
  final double? forceKg;
  final int restSeconds;

  /// As trained: the first one planned, the later ones scaled to the first
  /// hang. Without [expectedFirstSeconds], that is the first one instead.
  final List<int> targetSeconds;

  /// The first hang the ideal force curve expects at [forceKg], which
  /// OpenGrips takes as the first target. Null for the workouts saved up to
  /// app 4.2, which kept it in place of the planned one.
  final int? expectedFirstSeconds;
  final List<double> actualSeconds;

  /// Mean force of each rep, null for a rep not held. Null for the workouts
  /// saved by app 4.0.0, which kept only [forceKg].
  final List<double?>? repForcesKg;

  /// From the start of the workout to the end of its last rep, shared by the
  /// hands trained together. Null for the workouts saved by app 4.0.0.
  final int? durationSeconds;

  /// 1 (easy) to 10 (extreme).
  final int perceivedExertion;
  final String notes;

  /// Whether the pages can show it, such as from a backup: they take means
  /// over the reps done, each with its target.
  bool get isValid =>
      trainingTools.contains(tool) &&
      targetForceKg >= 0 &&
      targetForceKg.isFinite &&
      (forceKg ?? 0).isFinite &&
      restSeconds >= 0 &&
      actualSeconds.isNotEmpty &&
      actualSeconds.every((seconds) => seconds >= 0 && seconds.isFinite) &&
      targetSeconds.length >= actualSeconds.length &&
      targetSeconds.every((seconds) => seconds >= 0) &&
      (expectedFirstSeconds ?? 0) >= 0 &&
      (repForcesKg == null ||
          repForcesKg!.length == actualSeconds.length &&
              repForcesKg!.every((kg) => (kg ?? 0).isFinite)) &&
      perceivedExertion >= 1 &&
      perceivedExertion <= 10;

  // Apart from the targets, whose first one stays the expected one, so the
  // apps up to 4.2 read these workouts like their own.
  static const _plannedFirst = 'plannedFirstSeconds';

  Map<String, Object?> toJson() => {
    'date': date.toIso8601String(),
    'tool': tool,
    'hand': hand.name,
    'section': section.name,
    'targetForceKg': targetForceKg,
    'forceKg': forceKg,
    'restSeconds': restSeconds,
    'targetSeconds': switch (expectedFirstSeconds) {
      final expected? => [expected, ...targetSeconds.skip(1)],
      null => targetSeconds,
    },
    if (expectedFirstSeconds != null) _plannedFirst: targetSeconds.first,
    'actualSeconds': actualSeconds,
    'repForcesKg': repForcesKg,
    'durationSeconds': durationSeconds,
    'perceivedExertion': perceivedExertion,
    'notes': notes,
  };

  /// Hangs held, or the targets when every rep was skipped.
  List<double> get _hangSeconds {
    final held = actualSeconds.where((seconds) => seconds > 0).toList();
    return held.isNotEmpty
        ? held
        : [for (final seconds in targetSeconds) seconds.toDouble()];
  }

  /// Mean target of the reps done: a workout ended by a disconnect has fewer
  /// hangs than targets.
  double get meanTargetSeconds =>
      targetSeconds.take(actualSeconds.length).reduce((a, b) => a + b) /
      actualSeconds.length;

  double get meanActualSeconds =>
      actualSeconds.reduce((a, b) => a + b) / actualSeconds.length;

  /// Mean of each rep's actual minus target hang.
  double get meanDeltaSeconds => meanActualSeconds - meanTargetSeconds;

  /// Change of [meanDeltaSeconds] since [previous], null when only one of
  /// them kept its planned first target: their deltas do not compare.
  double? deltaChangeSince(WorkoutRecord previous) =>
      (expectedFirstSeconds == null) == (previous.expectedFirstSeconds == null)
      ? meanDeltaSeconds - previous.meanDeltaSeconds
      : null;

  int get repsHeld => actualSeconds.where((seconds) => seconds > 0).length;

  /// Time under load over the reps.
  double get heldSeconds => actualSeconds.reduce((a, b) => a + b);

  /// Force times time held over the reps, the isometric workload: [forceKg]
  /// is their mean weighted by the time held.
  double get workloadKgS => (forceKg ?? 0) * heldSeconds;

  double get meanHangSeconds =>
      _hangSeconds.reduce((a, b) => a + b) / _hangSeconds.length;

  /// The workout on the force curve, by its first hang.
  CurvePoint? get curvePoint {
    final forceKg = this.forceKg;
    if (forceKg == null) return null;
    return (forceKg: forceKg, firstHangSeconds: _hangSeconds.first);
  }

  /// The workout with its point, null without one.
  (WorkoutRecord, CurvePoint)? get withPoint => switch (curvePoint) {
    final point? => (this, point),
    null => null,
  };
}

/// [workouts] in order, grouped by the workout they were trained in: one
/// record per hand, saved together at one date.
List<List<WorkoutRecord>> workoutSessions(List<WorkoutRecord> workouts) {
  final sessions = <List<WorkoutRecord>>[];
  for (final workout in workouts) {
    final last = sessions.lastOrNull;
    if (last != null && last.first.date == workout.date) {
      last.add(workout);
    } else {
      sessions.add([workout]);
    }
  }
  return sessions;
}

/// For each of [workouts], by identity, the latest one before it with its
/// tool, hand and section: the forces and holds of other sections do not
/// compare. The first ones have none.
Map<WorkoutRecord, WorkoutRecord> previousWorkouts(
  List<WorkoutRecord> workouts,
) {
  final latest = <(String, Hand, CurveSection), WorkoutRecord>{};
  final previous = Map<WorkoutRecord, WorkoutRecord>.identity();
  for (final workout in workouts) {
    final key = (workout.tool, workout.hand, workout.section);
    if (latest[key] case final before?) previous[workout] = before;
    latest[key] = workout;
  }
  return previous;
}

/// When the rest after the latest workout, with another tool than [tool],
/// ends: HoG Academy sets an hour between gripper workouts. Null without a
/// rest, such as after a workout with [tool], which a workout of the other
/// hand continues.
DateTime? gripperRestEnd(
  List<WorkoutRecord> workouts,
  String tool,
  Duration rest,
) {
  final latest = workouts.lastOrNull;
  if (latest == null || latest.tool == tool || rest == Duration.zero) {
    return null;
  }
  return latest.date.add(rest);
}

/// The tools of [tools] without a workout on the local day of [now]: a grip
/// day trains both grippers.
List<String> toolsLeftToday(
  List<WorkoutRecord> workouts,
  List<String> tools,
  DateTime now,
) {
  DateTime day(DateTime date) {
    final local = date.toLocal();
    return DateTime(local.year, local.month, local.day);
  }

  final today = day(now);
  return [
    for (final tool in tools)
      if (!workouts.any(
        (workout) => workout.tool == tool && day(workout.date) == today,
      ))
        tool,
  ];
}

/// A weekly reminder to train [tool] on [weekdays] at [hour]:[minute], local
/// time.
class Reminder {
  const Reminder({
    required this.tool,
    required this.weekdays,
    required this.hour,
    required this.minute,
  });

  Reminder.fromJson(Map<String, Object?> json)
    : tool = json['tool']! as String,
      weekdays = (json['weekdays']! as List).cast<int>(),
      hour = json['hour']! as int,
      minute = json['minute']! as int;

  final String tool;

  /// [DateTime.monday] to [DateTime.sunday], in order.
  final List<int> weekdays;
  final int hour;
  final int minute;

  Reminder copyWith({
    String? tool,
    List<int>? weekdays,
    int? hour,
    int? minute,
  }) => Reminder(
    tool: tool ?? this.tool,
    weekdays: weekdays ?? this.weekdays,
    hour: hour ?? this.hour,
    minute: minute ?? this.minute,
  );

  Map<String, Object?> toJson() => {
    'tool': tool,
    'weekdays': weekdays,
    'hour': hour,
    'minute': minute,
  };
}

@freezed
sealed class WorkoutPlan with _$WorkoutPlan {
  const WorkoutPlan._();

  const factory WorkoutPlan({
    required String tool,
    required Hand hand,
    required CurveSection section,
    required double benchmarkKg,
    required int firstHangSeconds,
    required int reps,
    required int restSeconds,

    /// Null follows the section's rep ratios.
    EnergySystems? energySystems,
  }) = _WorkoutPlan;

  /// The section's defaults for a benchmark.
  factory WorkoutPlan.forSection({
    required String tool,
    required Hand hand,
    required CurveSection section,
    required double benchmarkKg,
  }) => WorkoutPlan(
    tool: tool,
    hand: hand,
    section: section,
    benchmarkKg: benchmarkKg,
    firstHangSeconds: section.firstRepSeconds,
    reps: section.reps,
    restSeconds: defaultRestSeconds,
  );

  double get targetForceKg => section.targetForceKg(benchmarkKg);

  List<int> targets([double? firstHangActualSeconds]) => repTargetSeconds(
    section,
    reps: reps,
    firstHangSeconds: firstHangSeconds,
    firstHangActualSeconds: firstHangActualSeconds,
    energySystems: energySystems,
  );

  /// Rest of the hand since its previous rep: the first rep starts rested.
  int restBefore(int rep) => rep == 1 ? 0 : restSeconds;
}

/// Which hands a workout trains: the selected one, or both, starting with it.
enum WorkoutHands {
  one('One hand'),

  /// Every rep of the first hand, then of the other.
  inTurn('Both in turn'),

  /// Each rep with the first hand, then the other: the other hand holds
  /// during each rest, which [alternateRestSeconds] keeps long enough.
  alternating('Alternate');

  const WorkoutHands(this.label);

  final String label;
}

/// One rep of a workout: the index of its plan, and the rep, 1-based.
typedef WorkoutRep = ({int plan, int rep});

/// The reps of [plans] in order: each plan's reps in turn, or with
/// [alternating], every plan's rep before the next rep.
List<WorkoutRep> workoutSchedule(
  List<WorkoutPlan> plans, {
  required bool alternating,
}) {
  if (!alternating) {
    return [
      for (final (index, plan) in plans.indexed)
        for (var rep = 1; rep <= plan.reps; rep++) (plan: index, rep: rep),
    ];
  }
  final reps = plans.map((plan) => plan.reps).reduce(max);
  return [
    for (var rep = 1; rep <= reps; rep++)
      for (final (index, plan) in plans.indexed)
        if (rep <= plan.reps) (plan: index, rep: rep),
  ];
}

/// Time to change to the other hand and back during a rest between reps.
const alternateMarginSeconds = 2 * handChangeSeconds;

/// Shortest rest between reps that alternating with [other] needs: its
/// longest hold and [alternateMarginSeconds]. A shorter rest would be over
/// before the other hand's hold, so the hand would rest longer than planned.
int alternateRestSeconds(WorkoutPlan other) =>
    other.targets().reduce(max) + alternateMarginSeconds;

/// Estimated time of a workout of [plans] at the planned targets.
int workoutSeconds(List<WorkoutPlan> plans, {required bool alternating}) =>
    holdsSeconds([
      for (final (:plan, :rep) in workoutSchedule(
        plans,
        alternating: alternating,
      ))
        (
          hand: plans[plan].hand,
          seconds: plans[plan].targets()[rep - 1],
          restSeconds: plans[plan].restBefore(rep),
        ),
    ]);

/// Time to change hands or tools, for the estimated totals: each hold waits
/// for the pull.
const handChangeSeconds = 5;

/// A hold of [hand] for [seconds], once the hand has rested [restSeconds]
/// since its previous hold or the start.
typedef TimedHold = ({Hand hand, int seconds, int restSeconds});

/// Estimated time of [holds] in order, with [handChangeSeconds] between the
/// holds and the rests that the other hand's holds do not cover.
int holdsSeconds(List<TimedHold> holds) {
  var seconds = 0;
  final restedFrom = {for (final hand in Hand.values) hand: 0};
  for (final (index, hold) in holds.indexed) {
    final ready = restedFrom[hold.hand]! + hold.restSeconds;
    final changed = index == 0 ? 0 : seconds + handChangeSeconds;
    seconds = max(changed, ready) + hold.seconds;
    restedFrom[hold.hand] = seconds;
  }
  return seconds;
}

/// The workout setup choices, kept while switching tabs. Null follows the
/// default: the tool and hands of the last workout or benchmark, the suggested
/// section and its template.
@freezed
sealed class WorkoutSetup with _$WorkoutSetup {
  const factory WorkoutSetup({
    String? tool,
    Hand? hand,
    WorkoutHands? hands,
    CurveSection? section,
    WorkoutPlan? plan,
  }) = _WorkoutSetup;
}

/// Each hold waits for the pull, so the workout starts with the first one.
enum WorkoutPhase { idle, hold, rest, done }

enum WarmupKind {
  climbing('Before climbing'),
  training('Before training'),
  readiness('Readiness check');

  const WarmupKind(this.label);

  final String label;
}

/// One hold of a warm-up: [forceKg] for [seconds], or without a force, as
/// hard as possible. Its hand rests [restSeconds] first, since its previous
/// hold or the start of the warm-up.
typedef WarmupStep = ({
  String tool,
  Hand hand,
  double benchmarkKg,
  double? forceKg,
  int seconds,
  int restSeconds,
});

/// A warm-up timer: each step rests, then holds once the pull starts, and
/// ends at its target or when released.
@freezed
sealed class WarmupState with _$WarmupState {
  const WarmupState._();

  const factory WarmupState({
    WarmupKind? kind,
    @Default([]) List<WarmupStep> steps,
    @Default(WorkoutPhase.idle) WorkoutPhase phase,

    /// Current step, or the next one during its hand's rest. 0-based.
    @Default(0) int step,

    /// The rest of the step's hand, or once a training warm-up is done, the
    /// rest before the workout.
    @Default(0) int restRemainingSeconds,
    @Default(false) bool paused,
    @Default(false) bool holding,
    @Default(false) bool waitingForRelease,
    @Default(0.0) double heldSeconds,

    /// The hold pulls well over its target force.
    @Default(false) bool overshooting,
    @Default([]) List<FlSpot> forceTrace,

    /// Best 5 s of each step done, null for a hold at a force or a maximal
    /// pull under 5 s.
    @Default([]) List<double?> bestKg,

    /// The readiness check is stored in the training log.
    @Default(false) bool saved,

    /// Storing the readiness check failed, to try again.
    @Default(false) bool saveFailed,
    WorkoutEnd? endedEarly,
  }) = _WarmupState;

  bool get isRunning =>
      phase != WorkoutPhase.idle && phase != WorkoutPhase.done;

  WarmupStep get current => steps[step];
}

/// Why a workout ended before its last rep.
enum WorkoutEnd {
  /// Disconnected by the user. A lost connection waits to reconnect.
  disconnected,
  measurementFailed,

  /// Stopped by the user, who kept the reps done.
  stopped,

  /// The app closed during the workout, whose reps done it kept.
  appClosed,
}

@freezed
sealed class WorkoutState with _$WorkoutState {
  const WorkoutState._();

  const factory WorkoutState({
    /// One plan per hand, in the order of their first reps.
    @Default([]) List<WorkoutPlan> plans,

    /// The hands take turns rep by rep, instead of plan by plan.
    @Default(false) bool alternating,

    /// Set for a custom workout, which runs its own schedule instead of the
    /// [plans].
    CustomRun? custom,
    @Default(WorkoutPhase.idle) WorkoutPhase phase,

    /// The rest the current rep's hand still needs.
    @Default(0) int restRemainingSeconds,
    @Default(false) bool paused,

    /// The pull passed the threshold, so the current hold counts.
    @Default(false) bool holding,

    /// The current rep waits for a load left on to drop.
    @Default(false) bool waitingForRelease,
    @Default(0.0) double heldSeconds,

    /// The latest force of the workout, through the holds and rests.
    @Default([]) List<FlSpot> forceTrace,

    /// Time held in each rep done, in the [schedule] order, or the one of the
    /// [custom] workout.
    @Default([]) List<double> actualSeconds,

    /// Mean force of each rep done, null for a rep not held.
    @Default([]) List<double?> repForcesKg,

    /// Time held on the target in each rep done of a [custom] workout, null
    /// without a target.
    @Default([]) List<double?> repInRangeSeconds,

    /// The effort rated for the results, 1 (easy) to 10 (extreme), null until
    /// rated.
    int? perceivedExertion,

    /// The notes written for the results.
    @Default('') String notes,
    @Default(false) bool saved,

    /// Set when the workout ended before its last rep.
    WorkoutEnd? endedEarly,

    /// When the workout started, and once done, when its last rep ended.
    DateTime? startedAt,
    DateTime? endedAt,
  }) = _WorkoutState;

  bool get isRunning =>
      phase != WorkoutPhase.idle && phase != WorkoutPhase.done;

  /// Whether the Crimpdeq times the holds, instead of the clock alone.
  bool get measured => custom?.measured ?? true;

  /// Whether a rep done was held, which a saved workout needs: skipped
  /// reps alone are no workout.
  bool get anyRepHeld => actualSeconds.any((seconds) => seconds > 0);

  List<WorkoutRep> get schedule =>
      workoutSchedule(plans, alternating: alternating);

  /// Reps of the whole workout.
  int get totalReps => custom?.schedule.length ?? schedule.length;

  /// The hold after those done of a [custom] workout, like [current].
  CustomHold get customHold => custom!.schedule[actualSeconds.length];

  /// The rep after those done: the current one, or the next one during a
  /// rest.
  WorkoutRep get current => schedule[actualSeconds.length];

  WorkoutPlan get plan => plans[current.plan];

  int get rep => current.rep;

  /// The current rep's target.
  int get target => switch (custom) {
    final run? => run.blockOf(customHold).block.holdSeconds,
    null => targetsOf(current.plan)[rep - 1],
  };

  /// The rest before the current rep.
  int get restBefore => switch (custom) {
    _? => customHold.restSeconds,
    null => plan.restBefore(rep),
  };

  /// Indexes of the reps done with plan [plan].
  Iterable<int> _repsDoneOf(int plan) => [
    for (final (index, rep) in schedule.take(actualSeconds.length).indexed)
      if (rep.plan == plan) index,
  ];

  List<double> actualSecondsOf(int plan) => [
    for (final index in _repsDoneOf(plan)) actualSeconds[index],
  ];

  List<double?> repForcesKgOf(int plan) => [
    for (final index in _repsDoneOf(plan)) repForcesKg[index],
  ];

  /// Targets of plan [plan], adapted to its first hang once it is over.
  List<int> targetsOf(int plan) =>
      plans[plan].targets(actualSecondsOf(plan).firstOrNull);

  /// The first hang of plan [plan] that the ideal force curve expects at its
  /// mean force, null without one.
  int? expectedFirstSecondsOf(int plan) => switch (meanForceKgOf(plan)) {
    final kg? when kg > 0 => idealFirstHangSeconds(kg, plans[plan].benchmarkKg),
    _ => null,
  };

  /// Mean force over the hangs of plan [plan], weighted by their duration.
  double? meanForceKgOf(int plan) {
    var seconds = 0.0;
    var kgSeconds = 0.0;
    for (final index in _repsDoneOf(plan)) {
      final forceKg = repForcesKg[index];
      if (forceKg == null) continue;
      seconds += actualSeconds[index];
      kgSeconds += forceKg * actualSeconds[index];
    }
    return seconds == 0 ? null : kgSeconds / seconds;
  }
}

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analysis/opengrips_curve.dart';
import '../models/custom_models.dart';
import '../models/training_models.dart';
import '../providers/custom_provider.dart';
import '../providers/navigation_provider.dart';
import '../providers/progressor_provider.dart';
import '../providers/training_provider.dart';
import '../theme.dart';
import 'benchmark_widgets.dart';
import 'connection_widgets.dart';
import 'custom_workout_widgets.dart';
import 'live_widgets.dart';
import 'schedule_widgets.dart';
import 'training_charts.dart';
import 'training_common.dart';
import 'warmup_widgets.dart';

/// The OpenGrips workouts and the custom ones, with the Crimpdeq as the
/// weight, on the same timer.
class WorkoutTab extends ConsumerWidget {
  const WorkoutTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final phase = ref.watch(workoutProvider.select((state) => state.phase));
    final mode = ref.watch(workoutModeProvider);
    if (phase == WorkoutPhase.hold || phase == WorkoutPhase.rest) {
      return const TimerLayout(child: _WorkoutTimer());
    }
    return TrainingLogView(
      buildsPage: true,
      builder: (context, log) => phase != WorkoutPhase.idle
          ? const ScrollingPage(child: _WorkoutResults())
          : switch (mode) {
              WorkoutMode.openGrips => _WorkoutSetup(log: log),
              WorkoutMode.custom => const _SetupPage(child: CustomWorkouts()),
            },
    );
  }
}

/// The setup of a workout under the choice of its mode, above its [start].
class _SetupPage extends ConsumerWidget {
  const _SetupPage({this.start, required this.child});

  final StartBar? start;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) => ScrollingPage(
    action: start,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (!watchConnected(ref)) ...[
          const ConnectCard(),
          const SizedBox(height: 16),
        ],
        ChoiceSegments<WorkoutMode>(
          options: WorkoutMode.values,
          label: (mode) => mode.label,
          selected: ref.watch(workoutModeProvider),
          onSelected: ref.read(workoutModeProvider.notifier).select,
        ),
        const SizedBox(height: 16),
        const WarmupRestCard(),
        child,
      ],
    ),
  );
}

String _howWorkoutsWork(double thresholdKg) =>
    'The workout type is suggested from your history: first the type with '
    'the fewest workouts, then the one whose first holds fall furthest below '
    'the ideal force curve.\n\n'
    'Tare the Crimpdeq unloaded before you start. Each hold waits for you, '
    'even after its rest: it counts down from its target while you pull more '
    'than ${formatKg(thresholdKg)}, and ends a second after you let go. '
    'Change the threshold in Settings, in the menu. Pull close to the target force: the '
    'force you actually pull is what the workout records.\n\n'
    'If the first hold misses its target by more than $repToleranceSeconds s, '
    'the later targets scale with it. A rep that falls that short, such as a '
    'pull ended by accident, can be redone during the rest after it.\n\n'
    'Both hands train the same plan, each at its own benchmark, starting '
    'with the selected hand. In turn does every rep of one hand, then of the '
    'other. Alternate switches hands after each rep and holds the other hand '
    'during each rest, so it needs a rest longer than the longest hold, with '
    '${alternateMarginSeconds ~/ 2} s to change hands each way. Then each '
    'hand rests as planned.';

/// What to do before the first benchmark, once connected.
class _FirstSteps extends ConsumerWidget {
  const _FirstSteps();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return TitledCard(
      title: 'Set up your workouts',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const RecordBenchmark(
            message:
                'Workout targets are fractions of your strongest 5-second '
                'pull. Record one with each tool and hand you train.',
          ),
          if (watchConnected(ref)) ...[
            const SizedBox(height: 16),
            const Text('Or just see how hard you pull.'),
            const SizedBox(height: 12),
            OutlinedButton.icon(
              onPressed: () => openLive(context),
              icon: const Icon(Icons.show_chart),
              label: const Text('Live Force'),
            ),
          ],
        ],
      ),
    );
  }
}

/// The workout that starts next, from the choices of the user and their
/// defaults.
class _NextWorkout {
  _NextWorkout._({
    required this.tools,
    required this.tool,
    required this.hand,
    required this.hands,
    required this.benchmark,
    required this.otherBenchmark,
    required this.suggested,
    required this.section,
    required this.plan,
    required this.defaults,
  });

  /// Null without a benchmark.
  static _NextWorkout? of(TrainingLog log, WorkoutSetup setup) {
    final tools = [
      for (final tool in trainingTools)
        if (log.benchmarks.any((benchmark) => benchmark.tool == tool)) tool,
    ];
    if (tools.isEmpty) return null;

    // Repeats the last workout, unless a later benchmark unlocked another.
    // Deleting the last benchmark of the selected tool removes it.
    final latest = log.benchmarks.last;
    final session = workoutSessions(log.workouts).lastOrNull;
    final repeats =
        session != null &&
        session.first.date.isAfter(latest.date) &&
        tools.contains(session.first.tool);
    final tool = tools.contains(setup.tool)
        ? setup.tool!
        : repeats
        ? session.first.tool
        : latest.tool;
    final hand = setup.hand ?? (repeats ? session.first.hand : latest.hand);
    final otherHand = Hand.values.firstWhere((other) => other != hand);
    final benchmark = bestBenchmark(log.benchmarks, tool, hand);
    final otherBenchmark = bestBenchmark(log.benchmarks, tool, otherHand);
    final suggested = benchmark == null
        ? null
        : suggestedSection(log.benchmarks, log.workouts, tool, hand);
    final section = setup.section ?? suggested ?? CurveSection.endurance;
    // An edited plan follows the current best benchmark. A new benchmark or
    // workout can move the default tool, hand or section away from it.
    final edited = setup.plan;
    final defaults = WorkoutPlan.forSection(
      tool: tool,
      hand: hand,
      section: section,
      benchmarkKg: benchmark?.forceKg ?? 0,
    );
    return _NextWorkout._(
      tools: tools,
      tool: tool,
      hand: hand,
      hands:
          setup.hands ??
          (repeats && session.length > 1 && otherBenchmark != null
              ? WorkoutHands.inTurn
              : WorkoutHands.one),
      benchmark: benchmark,
      otherBenchmark: otherBenchmark,
      suggested: suggested,
      section: section,
      plan:
          edited != null &&
              edited.tool == tool &&
              edited.hand == hand &&
              edited.section == section
          ? edited.copyWith(benchmarkKg: defaults.benchmarkKg)
          : defaults,
      defaults: defaults,
    );
  }

  /// Those with a benchmark of any hand.
  final List<String> tools;
  final String tool;
  final Hand hand;
  final WorkoutHands hands;

  /// Null when [hand] has none on [tool], so there is nothing to start.
  final Benchmark? benchmark;
  final Benchmark? otherBenchmark;
  final CurveSection? suggested;
  final CurveSection section;
  final WorkoutPlan plan;

  /// The [plan] without the changes of the user.
  final WorkoutPlan defaults;

  Hand get otherHand => Hand.values.firstWhere((other) => other != hand);

  bool get bothHands => hands != WorkoutHands.one;
  bool get alternating => hands == WorkoutHands.alternating;
  bool get missesOtherHand => bothHands && otherBenchmark == null;

  /// Both hands train the plan, each at its own benchmark.
  late final List<WorkoutPlan> plans = [
    plan,
    if (bothHands)
      if (otherBenchmark case final benchmark?)
        plan.copyWith(hand: otherHand, benchmarkKg: benchmark.forceKg),
  ];

  /// Both hands share the targets and the rest.
  late final int alternateRest = alternateRestSeconds(plan);
  bool get canAlternate => plan.restSeconds >= alternateRest;

  double get lightestKg =>
      plans.map((plan) => plan.targetForceKg).reduce((a, b) => a < b ? a : b);
}

_NextWorkout? _watchNextWorkout(WidgetRef ref, TrainingLog log) =>
    _NextWorkout.of(log, ref.watch(workoutSetupProvider));

ToolAndHand _toolAndHand(WidgetRef ref, _NextWorkout next) {
  final notifier = ref.read(workoutSetupProvider.notifier);
  return ToolAndHand(
    tools: next.tools,
    tool: next.tool,
    hand: next.hand,
    onToolChanged: notifier.selectTool,
    onHandChanged: notifier.selectHand,
  );
}

/// The next workout with its numbers, ready to start. What else it could be
/// is in [_ChangeWorkoutPage].
class _WorkoutSetup extends ConsumerWidget {
  const _WorkoutSetup({required this.log});

  final TrainingLog log;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final next = _watchNextWorkout(ref, log);
    if (next == null) return const _SetupPage(child: _FirstSteps());

    final _NextWorkout(:tool, :hand, :otherHand, :section, :plan, :plans) =
        next;
    final thresholdKg = watchHoldThreshold(ref);
    final info = InfoButton(
      title: 'How workouts work',
      content: _howWorkoutsWork(thresholdKg),
    );
    final benchmark = next.benchmark;
    if (benchmark == null) {
      return _SetupPage(
        child: TitledCard(
          title: 'Next workout',
          trailing: info,
          child: _MissingBenchmark(next: next),
        ),
      );
    }

    final alternateBlocked = next.alternating && !next.canAlternate;
    final best = plans.length == 1
        ? 'best 5 s, ${hand.label.toLowerCase()} hand: '
              '${formatKg(benchmark.forceKg)}'
        : 'best 5 s: ${[for (final plan in plans) '${plan.hand.label.toLowerCase()} ${formatKg(plan.benchmarkKg)}'].join(', ')}';
    // A hold only counts above the threshold, which a light target is not.
    final holdsCount = next.lightestKg > thresholdKg;
    final blocked =
        watchStartBlocked(ref) ??
        (next.missesOtherHand
            ? 'Record the ${otherHand.label} benchmark to start.'
            : alternateBlocked
            ? 'Alternate needs a longer rest to start.'
            : !holdsCount
            ? 'The target is too light to start.'
            : null);

    return _SetupPage(
      start: StartBar(
        label: 'Start Workout',
        blocked: blocked,
        onStart: () => startTimer(
          context,
          () => ref
              .read(workoutProvider.notifier)
              .start(plans, alternating: next.alternating),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          GripperRestCard(workouts: log.workouts, tool: tool),
          TitledCard(
            title: 'Next workout',
            trailing: info,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        section.label,
                        style: textTheme.titleLarge?.copyWith(
                          color: sectionTextColor(context, section),
                        ),
                      ),
                    ),
                    if (section == next.suggested)
                      Text('Suggested', style: textTheme.bodySmall),
                  ],
                ),
                Text(switch (next.hands) {
                  WorkoutHands.one => '$tool · ${hand.label} hand',
                  WorkoutHands.inTurn =>
                    '$tool · ${hand.label} hand, then '
                        '${otherHand.label.toLowerCase()}',
                  WorkoutHands.alternating =>
                    '$tool · Alternating hands, '
                        '${hand.label.toLowerCase()} first',
                }, style: textTheme.titleSmall),
                const SizedBox(height: 12),
                StatRow([
                  for (final plan in plans)
                    StatTile(
                      label: plans.length > 1
                          ? '${plan.hand.label} force'
                          : 'Force',
                      value: formatKg(plan.targetForceKg),
                    ),
                  StatTile(
                    label: 'First hold',
                    value: formatDuration(plan.firstHangSeconds),
                  ),
                  StatTile(
                    label: 'Reps',
                    value: plans.length > 1
                        ? '2 × ${plan.reps}'
                        : '${plan.reps}',
                  ),
                  StatTile(
                    label: 'Total',
                    value: formatClock(
                      workoutSeconds(plans, alternating: next.alternating),
                    ),
                  ),
                ]),
                const SizedBox(height: 4),
                Text(
                  '${(plan.targetForceKg / benchmark.forceKg * 100).round()}% '
                  'of your $best.',
                  style: textTheme.bodySmall,
                ),
                if (next.missesOtherHand) ...[
                  const SizedBox(height: 12),
                  RecordBenchmark(
                    message:
                        'Record a benchmark for $tool with the '
                        '${otherHand.label} hand to train both hands.',
                  ),
                ],
                if (!holdsCount) ...[
                  const SizedBox(height: 8),
                  Text(
                    'The ${formatKg(next.lightestKg)} target is too light to '
                    'start a hold above ${formatKg(thresholdKg)}. Choose a '
                    'heavier workout type or a lower threshold.',
                    style: textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                OutlinedButton.icon(
                  onPressed: () => Navigator.of(context).push(
                    MaterialPageRoute<void>(
                      builder: (context) => const _ChangeWorkoutPage(),
                    ),
                  ),
                  icon: const Icon(Icons.tune),
                  label: const Text('Change Workout'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size.fromHeight(48),
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  'Tare it unloaded first. Each hold starts when you pull more '
                  'than ${formatKg(thresholdKg)}.',
                  style: textTheme.bodySmall,
                  textAlign: TextAlign.center,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// The tool and hand to choose while the selected ones have no benchmark.
class _MissingBenchmark extends ConsumerWidget {
  const _MissingBenchmark({required this.next});

  final _NextWorkout next;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      _toolAndHand(ref, next),
      const SizedBox(height: 16),
      RecordBenchmark(
        message:
            'Record a benchmark for ${next.tool} with the ${next.hand.label} '
            'hand to unlock its workouts.',
      ),
    ],
  );
}

/// The choices of the next workout: its tool, hands, type and targets.
class _ChangeWorkoutPage extends ConsumerWidget {
  const _ChangeWorkoutPage();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final log = ref.watch(trainingLogProvider).value;
    final next = log == null ? null : _watchNextWorkout(ref, log);
    return DetailPage(
      title: 'Change workout',
      children: [
        if (next != null)
          if (next.benchmark case final benchmark?)
            ..._choices(context, ref, log!, next, benchmark)
          else
            Card(
              child: Padding(
                padding: const EdgeInsets.all(16),
                child: _MissingBenchmark(next: next),
              ),
            ),
        const SizedBox(height: 16),
        FilledButton(
          onPressed: () => Navigator.pop(context),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
          child: const Text('Done'),
        ),
      ],
    );
  }

  List<Widget> _choices(
    BuildContext context,
    WidgetRef ref,
    TrainingLog log,
    _NextWorkout next,
    Benchmark benchmark,
  ) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final setupNotifier = ref.read(workoutSetupProvider.notifier);
    final _NextWorkout(:tool, :hand, :otherHand, :section, :plan) = next;
    final workouts = [
      for (final workout in log.workouts)
        if (workout.tool == tool && workout.hand == hand) ?workout.withPoint,
    ];
    final sessions = [
      for (final (workout, point) in workouts.reversed)
        if (CurveSection.of(point.forceKg, benchmark.forceKg) == section)
          workout,
    ];
    return [
      TitledCard(
        title: 'Tool and hands',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            _toolAndHand(ref, next),
            const SizedBox(height: 12),
            ChoiceSegments<WorkoutHands>(
              options: WorkoutHands.values,
              label: (hands) => hands.label,
              enabled: (hands) =>
                  hands != WorkoutHands.alternating || next.canAlternate,
              selected: next.hands,
              onSelected: setupNotifier.selectHands,
            ),
            if (next.bothHands) ...[
              const SizedBox(height: 4),
              Text(
                next.alternating
                    ? 'Each rep with the ${hand.label} hand, then the '
                          '${otherHand.label}: the other hand holds during '
                          'each rest.'
                    : 'Every rep with the ${hand.label} hand, then with '
                          'the ${otherHand.label}.',
                style: textTheme.bodySmall,
              ),
              if (!next.canAlternate) ...[
                const SizedBox(height: 4),
                Text(
                  'Alternate needs at least ${next.alternateRest} s of rest '
                  'between reps: the other hand\'s longest hold, '
                  '${formatDuration(next.alternateRest - alternateMarginSeconds)}, '
                  'and ${alternateMarginSeconds ~/ 2} s to change hands '
                  'each way. Raise the rest or shorten the first hold in '
                  'Customize.',
                  style: next.alternating
                      ? textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.error,
                        )
                      : textTheme.bodySmall,
                ),
              ],
            ],
          ],
        ),
      ),
      const SizedBox(height: 16),
      TitledCard(
        title: 'Type',
        child: Column(
          children: [
            for (final option in CurveSection.values)
              _SectionTile(
                plan: WorkoutPlan.forSection(
                  tool: tool,
                  hand: hand,
                  section: option,
                  benchmarkKg: benchmark.forceKg,
                ),
                selected: option == section,
                suggested: option == next.suggested,
                onTap: () => setupNotifier.selectSection(option),
              ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      TitledCard(
        title: 'Rep targets',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            TargetWorkoutGraph(targets: plan.targets(), section: section),
            _PlanSettings(
              plan: plan,
              section: section,
              edited: plan != next.defaults,
            ),
          ],
        ),
      ),
      const SizedBox(height: 16),
      TitledCard(
        title: 'Force curve',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            ForceCurveGraph(
              benchmarkKg: benchmark.forceKg,
              section: section,
              targetForceKg: plan.targetForceKg,
              workouts: [for (final (_, point) in workouts) point],
            ),
            const SizedBox(height: 12),
            Text(
              sessions.isEmpty
                  ? 'No ${section.label} workouts yet.'
                  : 'Latest ${section.label} workouts',
              style: textTheme.titleSmall,
            ),
            for (final workout in sessions.take(3))
              Text(
                '${formatDate(workout.date)} · '
                '${formatKg(workout.forceKg!)} · '
                '${formatDuration(workout.meanHangSeconds.round())} '
                'average hold',
                style: textTheme.bodySmall,
              ),
          ],
        ),
      ),
    ];
  }
}

/// A workout type to choose, with its [plan] at the current benchmark.
class _SectionTile extends StatelessWidget {
  const _SectionTile({
    required this.plan,
    required this.selected,
    required this.suggested,
    required this.onTap,
  });

  final WorkoutPlan plan;
  final bool selected;
  final bool suggested;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) => ListTile(
    contentPadding: EdgeInsets.zero,
    leading: Icon(Icons.circle, color: sectionColors[plan.section]),
    title: Text('${plan.section.label}${suggested ? ' · suggested' : ''}'),
    subtitle: Text(
      '${formatKg(plan.targetForceKg)} · '
      '${formatDuration(plan.firstHangSeconds)} first hold · '
      '${plan.reps} reps',
    ),
    trailing: Icon(selected ? Icons.check : null),
    selected: selected,
    onTap: onTap,
  );
}

/// The reps, rest and rep target shape, which few change.
class _PlanSettings extends ConsumerWidget {
  const _PlanSettings({
    required this.plan,
    required this.section,
    required this.edited,
  });

  final WorkoutPlan plan;
  final CurveSection section;

  /// Whether the plan differs from the section's defaults.
  final bool edited;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final setupNotifier = ref.read(workoutSetupProvider.notifier);
    final update = setupNotifier.updatePlan;
    final energySystems = clampEnergySystems(
      plan.energySystems ?? section.energySystems,
    );
    void updateEnergySystems(EnergySystems systems) =>
        update(plan.copyWith(energySystems: clampEnergySystems(systems)));
    final powerEndurance = powerEnduranceRange(energySystems.endurance);
    final power = powerRange(energySystems.powerEndurance);

    return ExpansionTile(
      title: const Text('Customize'),
      subtitle: Text(
        edited
            ? 'Changed from the ${section.label} defaults'
            : 'First hold, reps, rest and rep targets',
        style: textTheme.bodySmall,
      ),
      tilePadding: EdgeInsets.zero,
      childrenPadding: EdgeInsets.zero,
      expandedCrossAxisAlignment: CrossAxisAlignment.stretch,
      shape: const Border(),
      children: [
        _SliderRow(
          label: 'First hold target: ${plan.firstHangSeconds} s',
          value: plan.firstHangSeconds.toDouble(),
          range: (min: 10, max: 300),
          step: 1,
          onChanged: (value) =>
              update(plan.copyWith(firstHangSeconds: value.round())),
        ),
        _SliderRow(
          label: 'Reps: ${plan.reps}',
          value: plan.reps.toDouble(),
          range: (min: 2, max: 20),
          step: 1,
          onChanged: (value) => update(plan.copyWith(reps: value.round())),
        ),
        _SliderRow(
          label: 'Rest between reps: ${plan.restSeconds} s',
          value: plan.restSeconds.toDouble(),
          range: (min: 5, max: 60),
          step: 1,
          onChanged: (value) =>
              update(plan.copyWith(restSeconds: value.round())),
        ),
        const SizedBox(height: 8),
        // The template and the energy systems are different formulas, so the
        // switch, not a slider's first move, changes the targets.
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('Shape by energy systems'),
          subtitle: Text(
            plan.energySystems == null
                ? 'Off: the rep targets follow the ${section.label} '
                      'template.'
                : 'The rep targets follow the values below.',
            style: textTheme.bodySmall,
          ),
          value: plan.energySystems != null,
          onChanged: (on) => update(
            plan.copyWith(
              energySystems: on
                  ? clampEnergySystems(section.energySystems)
                  : null,
            ),
          ),
        ),
        if (plan.energySystems != null) ...[
          _SliderRow(
            label:
                'Power: ${energySystems.power.toStringAsFixed(2)} '
                '(rep 2 target as a fraction of the first hold)',
            value: energySystems.power,
            range: power,
            step: 0.01,
            onChanged: (value) => updateEnergySystems((
              power: value,
              powerEndurance: energySystems.powerEndurance,
              endurance: energySystems.endurance,
            )),
          ),
          _SliderRow(
            label:
                'Power-Endurance: '
                '${energySystems.powerEndurance.toStringAsFixed(2)} '
                '(how far the later reps fall)',
            value: energySystems.powerEndurance,
            range: powerEndurance,
            step: 0.01,
            onChanged: (value) => updateEnergySystems((
              power: energySystems.power,
              powerEndurance: value,
              endurance: energySystems.endurance,
            )),
          ),
          _SliderRow(
            label:
                'Endurance: ${energySystems.endurance.toStringAsFixed(2)} '
                '(the tail of the later reps)',
            value: energySystems.endurance,
            range: enduranceRange,
            step: 0.01,
            onChanged: (value) => updateEnergySystems((
              power: energySystems.power,
              powerEndurance: energySystems.powerEndurance,
              endurance: value,
            )),
          ),
        ],
        if (edited)
          TextButton.icon(
            onPressed: () => setupNotifier.selectSection(section),
            icon: const Icon(Icons.restart_alt),
            label: Text('Reset to the ${section.label} defaults'),
          ),
      ],
    );
  }
}

class _SliderRow extends StatelessWidget {
  const _SliderRow({
    required this.label,
    required this.value,
    required this.range,
    required this.step,
    required this.onChanged,
  });

  final String label;
  final double value;
  final Range range;
  final double step;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        Slider(
          value: value.clamp(range.min, range.max),
          min: range.min,
          max: range.max,
          divisions: ((range.max - range.min) / step).round(),
          onChanged: onChanged,
        ),
      ],
    );
  }
}

double? _watchCurrentKg(WidgetRef ref) => ref.watch(
  progressorProvider.select((state) => state.measurement.currentKg),
);

/// A reading further from zero, unloaded, offsets every force.
const _unloadedToleranceKg = 0.5;

TimerView _openGripsTimerView(WorkoutState workout) {
  final plan = workout.plan;
  final rep = workout.rep;
  final target = workout.target;
  final targetKg = formatKg(plan.targetForceKg);
  final targets = workout.targetsOf(workout.current.plan);
  final bothHands = workout.plans.length > 1;
  final hand = '${plan.hand.label} hand';
  final planned = plan.targets()[rep - 1];

  // A rep well short of its target may be a pull ended by accident, and a
  // first one scales the later targets: it can hold again.
  ({int rep, String message})? redo;
  if (workout.actualSeconds.isNotEmpty) {
    final (plan: lastPlan, rep: lastRep) =
        workout.schedule[workout.actualSeconds.length - 1];
    final lastHeld = workout.actualSeconds.last;
    final lastTarget = workout.targetsOf(lastPlan)[lastRep - 1];
    if (lastTarget - lastHeld > repToleranceSeconds) {
      redo = (
        rep: lastRep,
        message:
            '${bothHands ? '${workout.plans[lastPlan].hand.label} hand, ' : ''}'
            'rep $lastRep held ${lastHeld.round()} s of $lastTarget s',
      );
    }
  }
  return (
    position: workout.phase == WorkoutPhase.hold
        ? '$hand · Rep $rep of ${plan.reps}'
        : '${bothHands ? '$hand · ' : ''}Rep ${rep - 1} of ${plan.reps} done',
    grip: null,
    next:
        'Next: ${bothHands ? '$hand, ' : ''}'
        'rep $rep, ${formatClock(target)} at $targetKg'
        '${target == planned ? '' : ' (planned ${formatClock(planned)})'}',
    redo: redo,
    targetKg: plan.targetForceKg,
    section: plan.section,
    targets: targets,
    actual: workout.actualSecondsOf(workout.current.plan),
  );
}

/// The force against its target, such as "0.4 kg above 8.0 kg", in green
/// within the target band.
class _ForceVsTarget extends ConsumerWidget {
  const _ForceVsTarget({required this.targetKg});

  /// Null without a target.
  final double? targetKg;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final targetKg = this.targetKg;
    final currentKg = _watchCurrentKg(ref);
    final off = targetKg == null || currentKg == null
        ? null
        : currentKg - targetKg;
    final onTarget = off != null && isOnTarget(currentKg!, targetKg!);
    return Text(
      targetKg == null
          ? 'Keep pulling'
          : off == null || onTarget
          ? '${onTarget ? 'On target' : 'Target'}: ${formatKg(targetKg)}'
          : '${formatKg(off.abs())} ${off > 0 ? 'above' : 'below'} '
                '${formatKg(targetKg)}',
      style: Theme.of(context).textTheme.titleMedium?.copyWith(
        color: onTarget ? gainColor(context) : null,
        fontFeatures: const [FontFeature.tabularFigures()],
      ),
      textAlign: TextAlign.center,
    );
  }
}

/// Readable from the hangboard: the phase in its color, a large clock and
/// the force, then the controls. Fills the height, the graph taking what is
/// left.
class _WorkoutTimer extends ConsumerWidget {
  const _WorkoutTimer();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final colorScheme = theme.colorScheme;
    // Without the force, which each reading changes: only what shows it, the
    // graph and the warning, rebuilds with it.
    final workout = ref.watch(
      workoutProvider.select(
        (workout) => workout.copyWith(forceTrace: const []),
      ),
    );
    final thresholdKg = watchHoldThreshold(ref);
    final isConnected = watchConnected(ref);
    final notifier = ref.read(workoutProvider.notifier);
    final holdPhase = workout.phase == WorkoutPhase.hold;
    final pulling = holdPhase && workout.holding;
    final phaseColor = timerColor(context, workout.phase, pulling: pulling);
    final view = workout.custom == null
        ? _openGripsTimerView(workout)
        : customTimerView(workout);

    final String clock;
    final double progress;
    final Widget instruction;
    final Widget? warning;
    if (holdPhase) {
      final target = workout.target;
      final remaining = target - workout.heldSeconds;
      // Counts down from the target while pulling, then up past it.
      clock = remaining >= 0
          ? formatClock(remaining.ceil())
          : '+${formatClock((-remaining).floor())}';
      progress = (workout.heldSeconds / target).clamp(0, 1);
      instruction = pulling
          ? _ForceVsTarget(targetKg: view.targetKg)
          : Text(
              workout.waitingForRelease
                  ? 'Release the Crimpdeq, then pull to start'
                  : 'Pull more than ${formatKg(thresholdKg)} to start',
              style: textTheme.titleMedium?.copyWith(
                color: colorScheme.primary,
              ),
              textAlign: TextAlign.center,
            );
      warning = null;
    } else {
      clock = formatClock(workout.restRemainingSeconds);
      progress = 1 - workout.restRemainingSeconds / workout.restBefore;
      instruction = Text(
        view.next,
        style: textTheme.bodyLarge,
        textAlign: TextAlign.center,
      );
      // A reading above the threshold through the rest is taken for a load
      // left on, which the next hold waits to drop.
      warning = Consumer(
        builder: (context, ref, _) {
          final currentKg = _watchCurrentKg(ref) ?? 0;
          return currentKg > thresholdKg
              ? Text(
                  'Over ${formatKg(thresholdKg)} at rest: the next hold waits '
                  'for a release, or tare it unloaded.',
                  style: textTheme.bodyMedium?.copyWith(
                    color: colorScheme.error,
                  ),
                )
              : currentKg.abs() > _unloadedToleranceKg
              ? Text(
                  'It reads ${formatKg(currentKg)} unloaded: tare it, so the '
                  'forces start from zero.',
                  style: textTheme.bodySmall,
                )
              : const SizedBox.shrink();
        },
      );
    }
    final redo = switch (view.redo) {
      final redo? when !holdPhase => Tooltip(
        message: redo.message,
        child: OutlinedButton.icon(
          onPressed: notifier.redoRep,
          icon: const Icon(Icons.replay),
          label: Text('Redo Rep ${redo.rep}'),
          style: OutlinedButton.styleFrom(minimumSize: const Size(0, 56)),
        ),
      ),
      _ => null,
    };

    final bigButton = FilledButton.styleFrom(
      minimumSize: const Size.fromHeight(56),
    );
    final graph = Consumer(
      builder: (context, ref, _) => LiveForceGraph(
        trace: ref.watch(
          workoutProvider.select((workout) => workout.forceTrace),
        ),
        currentKg: _watchCurrentKg(ref),
        target: switch (view.targetKg) {
          final kg? => (
            kg: kg,
            thresholdKg: holdPhase && !pulling ? thresholdKg : null,
            section: view.section,
          ),
          null => null,
        },
        fill: true,
      ),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                PhasePill(
                  label: timerLabel(workout.phase, pulling: pulling),
                  color: phaseColor,
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(view.position, style: textTheme.titleSmall),
                ),
                const MuteButton(),
              ],
            ),
            if (view.grip case final grip?) ...[
              Text(
                grip.name,
                style: textTheme.titleMedium,
                textAlign: TextAlign.center,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              Text(
                grip.details,
                style: textTheme.bodySmall,
                textAlign: TextAlign.center,
              ),
            ],
            // Large already, so the text scale would only push the
            // controls off the screen.
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                clock,
                textScaler: TextScaler.noScaling,
                style: textTheme.displayLarge?.copyWith(
                  fontFamily: interFont,
                  fontWeight: FontWeight.w800,
                  fontSize: 88,
                  color: phaseColor,
                  fontFeatures: const [FontFeature.tabularFigures()],
                ),
              ),
            ),
            ClipRRect(
              borderRadius: BorderRadius.circular(4),
              child: LinearProgressIndicator(
                value: progress,
                minHeight: 8,
                color: phaseColor,
                backgroundColor: colorScheme.outlineVariant,
              ),
            ),
            const SizedBox(height: 16),
            instruction,
            const SizedBox(height: 12),
            Expanded(child: isConnected ? graph : const LostConnection()),
            ?warning,
            const SizedBox(height: 16),
            RepBars(
              targets: view.targets,
              actual: [...view.actual, if (holdPhase) workout.heldSeconds],
              color: sectionColors[view.section]!,
            ),
            const SizedBox(height: 16),
            if (!holdPhase) ...[
              Row(
                children: [
                  Expanded(
                    child: FilledButton.icon(
                      onPressed: notifier.togglePause,
                      style: bigButton,
                      icon: Icon(
                        workout.paused ? Icons.play_arrow : Icons.pause,
                      ),
                      label: Text(workout.paused ? 'Resume' : 'Pause'),
                    ),
                  ),
                  if (redo != null) ...[const SizedBox(width: 8), redo],
                ],
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => _confirmStop(
                      context,
                      notifier,
                      repsDone: workout.actualSeconds.length,
                      held: workout.anyRepHeld,
                      pulling: workout.heldSeconds > 0,
                    ),
                    icon: const Icon(Icons.stop),
                    label: const Text('Stop'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  // A release ends the rep too, so its button is a secondary
                  // one. Skipping it would lose the pull.
                  child: pulling
                      ? OutlinedButton.icon(
                          onPressed: notifier.finishRep,
                          icon: const Icon(Icons.check),
                          label: const Text('End Rep'),
                        )
                      : OutlinedButton.icon(
                          onPressed: notifier.skip,
                          icon: const Icon(Icons.skip_next),
                          label: Text(holdPhase ? 'Skip Rep' : 'Skip Rest'),
                        ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  /// Offers to keep the reps done, of which some [held], and the current pull.
  Future<void> _confirmStop(
    BuildContext context,
    WorkoutNotifier notifier, {
    required int repsDone,
    required bool held,
    required bool pulling,
  }) async {
    final done = '$repsDone rep${repsDone == 1 ? '' : 's'} done';
    final toKeep = !held
        ? 'this pull'
        : pulling
        ? 'the $done and this pull'
        : 'the $done';
    final stop = await showDialog<_Stop>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Stop the workout?'),
        content: Text(
          held || pulling
              ? 'Save $toKeep, or discard the workout.'
              : 'No rep is held yet, so there is nothing to save.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context),
            child: const Text('Continue'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, _Stop.discard),
            child: Text(held || pulling ? 'Discard' : 'Stop'),
          ),
          if (held || pulling)
            TextButton(
              onPressed: () => Navigator.pop(context, _Stop.keep),
              child: Text(held ? 'Save Reps' : 'Save Pull'),
            ),
        ],
      ),
    );
    switch (stop) {
      case _Stop.discard:
        await notifier.stop();
      case _Stop.keep:
        await notifier.stopKeepingReps();
      case null:
        return;
    }
  }
}

/// How a workout stops: without its reps, or with them to save.
enum _Stop { discard, keep }

/// Perceived exertion labels, from 1 to 10.
const _effort = [
  'Very easy',
  'Easy',
  'Easy',
  'Moderate',
  'Moderate',
  'Hard',
  'Hard',
  'Very hard',
  'Very hard',
  'Maximal',
];

class _WorkoutResults extends ConsumerStatefulWidget {
  const _WorkoutResults();

  @override
  ConsumerState<_WorkoutResults> createState() => _WorkoutResultsState();
}

class _WorkoutResultsState extends ConsumerState<_WorkoutResults> {
  // As written before, such as when the app closed in between.
  late final _notes = TextEditingController(
    text: ref.read(workoutProvider).notes,
  );

  @override
  void dispose() {
    _notes.dispose();
    super.dispose();
  }

  Future<void> _discard(WorkoutNotifier notifier) async {
    if (await confirm(
      context,
      title: 'Discard the workout?',
      content: 'Its results do not reach the history.',
      action: 'Discard',
    )) {
      notifier.reset();
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final workout = ref.watch(workoutProvider);
    final notifier = ref.read(workoutProvider.notifier);
    final reps = workout.actualSeconds.length;
    final held = workout.anyRepHeld;
    // Unrated until chosen, so a default is not saved as the effort.
    final rated = workout.perceivedExertion;

    return TitledCard(
      title: switch (workout.endedEarly) {
        null => 'Workout complete',
        WorkoutEnd.stopped => 'Workout stopped',
        _ => 'Workout ended early',
      },
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (workout.endedEarly case final end?) ...[
            Text(
              '${switch (end) {
                WorkoutEnd.disconnected => 'You disconnected the Crimpdeq',
                WorkoutEnd.measurementFailed => 'The Crimpdeq stopped measuring',
                WorkoutEnd.stopped => 'You stopped',
                WorkoutEnd.appClosed => 'The app closed',
              }} after rep $reps of ${workout.totalReps}.'
              '${held ? ' You can still save the reps done.' : ''}',
              style: end == WorkoutEnd.stopped
                  ? textTheme.bodyMedium
                  : textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
            ),
            const SizedBox(height: 8),
          ],
          for (final (index, plan) in workout.plans.indexed)
            if (workout.actualSecondsOf(index).isNotEmpty) ...[
              if (index > 0) const SizedBox(height: 16),
              _HandResults(
                plan: plan,
                targets: workout.targetsOf(index),
                actual: workout.actualSecondsOf(index),
                meanForceKg: workout.meanForceKgOf(index),
                expectedFirstSeconds: workout.expectedFirstSecondsOf(index),
              ),
            ],
          if (workout.custom case final run?)
            CustomResults(
              run: run,
              reps: customReps(run, workout.actualSeconds, workout.repForcesKg),
            ),
          if (!held) ...[
            const SizedBox(height: 8),
            Text(
              'No rep was held, so there is nothing to save.',
              style: textTheme.bodyMedium,
            ),
          ],
          const SizedBox(height: 16),
          Text(switch (rated) {
            final exertion? =>
              'Effort: $exertion/10 · ${_effort[exertion - 1]}',
            null => 'Effort: how hard was it, from 1 to 10?',
          }, style: textTheme.titleSmall),
          Slider(
            value: (rated ?? 5).toDouble(),
            min: 1,
            max: 10,
            divisions: 9,
            // Unrated, the thumb waits in the middle without a color.
            thumbColor: rated == null ? theme.colorScheme.outline : null,
            activeColor: rated == null
                ? theme.colorScheme.surfaceContainerHighest
                : null,
            onChanged: workout.saved
                ? null
                : (value) => notifier.rateExertion(value.round()),
          ),
          TextField(
            controller: _notes,
            onChanged: notifier.writeNotes,
            enabled: !workout.saved,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Notes'),
          ),
          const SizedBox(height: 12),
          if (workout.saved) ...[
            Row(
              children: [
                Icon(Icons.check_circle, color: gainColor(context), size: 18),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Saved to your history.',
                    style: textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      notifier.reset();
                      ref
                          .read(trainingPageProvider.notifier)
                          .open(TrainingPage.history);
                    },
                    child: const Text('View History'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton(
                    onPressed: notifier.reset,
                    child: const Text('New Workout'),
                  ),
                ),
              ],
            ),
          ] else ...[
            if (held && rated == null) ...[
              Text(
                'Rate the effort to save.',
                style: textTheme.bodySmall,
                textAlign: TextAlign.end,
              ),
              const SizedBox(height: 8),
            ],
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => _discard(notifier),
                    child: const Text('Discard'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: FilledButton.icon(
                    onPressed: switch (rated) {
                      final exertion? when held => () => tryStore(
                        ScaffoldMessenger.of(context),
                        () => notifier.save(
                          perceivedExertion: exertion,
                          notes: _notes.text.trim(),
                        ),
                        action: 'save the workout',
                      ),
                      _ => null,
                    },
                    icon: const Icon(Icons.save_alt),
                    label: const Text('Save Results'),
                    style: FilledButton.styleFrom(
                      minimumSize: const Size.fromHeight(48),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

/// One hand's reps against their targets.
class _HandResults extends StatelessWidget {
  const _HandResults({
    required this.plan,
    required this.targets,
    required this.actual,
    required this.meanForceKg,
    required this.expectedFirstSeconds,
  });

  final WorkoutPlan plan;
  final List<int> targets;

  /// At least one rep.
  final List<double> actual;
  final double? meanForceKg;
  final int? expectedFirstSeconds;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final meanForceKg = this.meanForceKg;
    final meanActual = actual.reduce((a, b) => a + b) / actual.length;
    final meanTarget =
        targets.take(actual.length).reduce((a, b) => a + b) / actual.length;
    final meanDelta = meanActual - meanTarget;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          '${plan.section.label} · ${plan.tool} · ${plan.hand.label} hand',
          style: textTheme.titleSmall?.copyWith(
            color: sectionTextColor(context, plan.section),
          ),
        ),
        const SizedBox(height: 12),
        StatRow([
          StatTile(
            label: 'Force',
            value: meanForceKg == null ? '—' : formatKg(meanForceKg),
          ),
          StatTile(
            label: 'Avg hold',
            value: '${meanActual.round()} / ${meanTarget.round()} s',
          ),
          StatTile(
            label: 'vs target',
            value: formatDelta(meanDelta, 's'),
            color: holdDeltaColor(context, meanDelta),
          ),
          StatTile(
            label: 'Reps held',
            value:
                '${actual.where((seconds) => seconds > 0).length}'
                '/${actual.length}',
          ),
        ]),
        Text(
          meanForceKg == null
              ? 'No rep held.'
              : 'Target force ${formatKg(plan.targetForceKg)}.',
          style: textTheme.bodySmall,
        ),
        if ((meanForceKg, expectedFirstSeconds) case (final kg?, final hold?))
          Text(formatExpectedHold(kg, hold), style: textTheme.bodySmall),
        const SizedBox(height: 12),
        RepResultsGraph(
          targets: targets,
          actual: actual,
          section: plan.section,
        ),
        const SizedBox(height: 8),
        Table(
          columnWidths: const {0: FlexColumnWidth(1.2)},
          children: [
            TableRow(
              children: [
                for (final label in ['Rep', 'Target', 'Actual', 'Δ'])
                  Text(label, style: textTheme.bodySmall),
              ],
            ),
            for (final (rep, seconds) in actual.indexed)
              TableRow(
                children: [
                  Text('${rep + 1}'),
                  Text('${targets[rep]} s'),
                  Text(formatHeld(seconds)),
                  HeldDelta(shownHeldSeconds(seconds) - targets[rep]),
                ],
              ),
          ],
        ),
      ],
    );
  }
}

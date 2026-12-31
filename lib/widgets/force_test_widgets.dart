import 'dart:async';
import 'dart:math';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../analysis/force_test_run.dart';
import '../models/custom_models.dart';
import '../models/force_test.dart';
import '../models/training_models.dart';
import '../providers/custom_provider.dart';
import '../providers/force_test_provider.dart';
import '../providers/progressor_provider.dart';
import '../theme.dart';
import 'connection_widgets.dart';
import 'grip_widgets.dart';
import 'training_charts.dart';
import 'training_common.dart';
import 'zero_widgets.dart';

void openEnduranceTest(BuildContext context, WidgetRef ref) =>
    _openTest(context, ref, const _EndurancePage());

void openCriticalForceTest(BuildContext context, WidgetRef ref) => _openTest(
  context,
  ref,
  _ForceTestPage(
    title: 'Critical Force',
    intro:
        '${CriticalForceResult.reps} pulls as hard as you can, each of '
        '${CriticalForceResult.pullSeconds} s with '
        '${CriticalForceResult.restSeconds} s of rest: 4 min in all. The '
        'clock starts with your first pull and does not wait for the others. '
        'Do not save strength: the mean of the last '
        '${CriticalForceResult.lastReps} is the force you can sustain. Warm '
        'up first.',
    create: (thresholdKg) => CriticalForceRun(thresholdKg: thresholdKg),
    isShown: (result) => result is CriticalForceResult,
  ),
);

void openRfdTest(BuildContext context, WidgetRef ref) => _openTest(
  context,
  ref,
  _ForceTestPage(
    title: 'Rate of force',
    intro:
        'How fast you build force. Let go and stay still for a second, then '
        'pull as fast and as hard as you can, hold it for a second and let go.',
    create: (thresholdKg) => RfdRun(thresholdKg: thresholdKg),
    isShown: (result) => result is RfdResult,
  ),
);

void _openTest(BuildContext context, WidgetRef ref, Widget page) {
  // Without the result of an earlier test.
  ref.read(forceTestProvider.notifier).clear();
  Navigator.of(context)
      .push(MaterialPageRoute<void>(builder: (context) => page));
}

class _EndurancePage extends StatefulWidget {
  const _EndurancePage();

  @override
  State<_EndurancePage> createState() => _EndurancePageState();
}

class _EndurancePageState extends State<_EndurancePage> {
  int _seconds = 30;

  @override
  Widget build(BuildContext context) => _ForceTestPage(
    title: 'Endurance',
    intro:
        'Pull as hard as you can hold for the whole time. It starts with your '
        'pull, and letting go before the end gives no result.',
    options: (enabled) => ChoiceSegments<int>(
      options: EnduranceResult.times,
      label: (seconds) => '$seconds s',
      selected: _seconds,
      onSelected: enabled
          ? (seconds) => setState(() => _seconds = seconds)
          : null,
    ),
    create: (thresholdKg) =>
        EnduranceRun(seconds: _seconds, thresholdKg: thresholdKg),
    isShown: (result) =>
        result is EnduranceResult && result.seconds == _seconds,
  );
}

/// Runs a force test, then saves its result for a hand on a grip, under the
/// earlier ones to compare it with.
class _ForceTestPage extends ConsumerStatefulWidget {
  const _ForceTestPage({
    required this.title,
    required this.intro,
    required this.create,
    required this.isShown,
    this.options,
  });

  final String title;

  /// What to do.
  final String intro;

  /// What the test can change, which it cannot once it is under way or done.
  final Widget Function(bool enabled)? options;
  final ForceTestRun Function(double thresholdKg) create;

  /// Whether an earlier result belongs on the page.
  final bool Function(ForceTestResult result) isShown;

  @override
  ConsumerState<_ForceTestPage> createState() => _ForceTestPageState();
}

class _ForceTestPageState extends ConsumerState<_ForceTestPage> {
  // The test starts after the measurement does.
  bool _starting = false;
  // A second tap meanwhile would save it twice.
  bool _saving = false;

  // Chosen by the user. Null follows the latest test, then the latest max.
  String? _gripId;
  Hand? _hand;

  Future<void> _start() async {
    if (!await zeroFirst(context) || !mounted) return;
    final recorder = ref.read(forceTestProvider.notifier)..clear();
    setState(() => _starting = true);
    try {
      await recorder.start(widget.create);
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _save(Grip grip, Hand hand, ForceTestResult result) async {
    if (_saving) return;
    final messenger = ScaffoldMessenger.of(context);
    final training = ref.read(customTrainingProvider.notifier);
    setState(() => _saving = true);
    final stored = await tryStore(
      messenger,
      () => training.addForceTest(
        ForceTest(
          id: newId(),
          gripId: grip.id,
          hand: hand,
          date: DateTime.now(),
          result: result,
        ),
      ),
      action: 'save the result',
    );
    if (!mounted) return;
    setState(() {
      _saving = false;
      if (stored) {
        // On to the other hand of the same grip.
        _gripId = grip.id;
        _hand = Hand.values.firstWhere((other) => other != hand);
      }
    });
    if (!stored) return;
    ref.read(forceTestProvider.notifier).clear();
    messenger
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Saved: ${grip.name}, ${hand.label.toLowerCase()} hand.',
          ),
        ),
      );
  }

  Future<void> _delete(ForceTest test) async {
    final messenger = ScaffoldMessenger.of(context);
    final training = ref.read(customTrainingProvider.notifier);
    if (await confirm(
      context,
      title: 'Delete the result?',
      content: '${_summary(test.result)}, ${formatDay(test.date)}.',
      action: 'Delete',
    )) {
      await tryStore(
        messenger,
        () => training.deleteForceTest(test),
        action: 'delete the result',
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final test = ref.watch(forceTestProvider);
    final isConnected = watchConnected(ref);
    final training = watchCustomTraining(ref);
    final grips = usableGrips(training);
    final latest = training.forceTests
        .where((test) => grips.any((grip) => grip.id == test.gripId))
        .lastOrNull;
    final (:grip, :hand) = gripAndHandOf(
      training,
      _gripId ?? latest?.gripId,
      _hand,
    );
    final earlier = [
      for (final test in training.forceTests.reversed)
        if (test.gripId == grip?.id &&
            test.hand == hand &&
            widget.isShown(test.result))
          test,
    ];
    final result = test.result;
    final stop = test.stop;
    final missedRange = test.missedRange;
    // Not while it saves either, which clears the result once stored.
    final start = isConnected && !_starting && !_saving ? _start : null;
    const tall = Size.fromHeight(48);

    return StopOnLeave(
      recording: test.recording,
      stop: ref.read(forceTestProvider.notifier).stop,
      starting: _starting,
      child: DetailPage(
        title: widget.title,
        children: [
          if (!isConnected) ...[
            const ConnectCard(),
            const SizedBox(height: 16),
          ],
          if (test.recording)
            _RunningTest(test: test)
          else ...[
            TitledCard(
              title: result == null ? 'Test' : 'Result',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (result == null) ...[
                    Text(widget.intro),
                    const SizedBox(height: 16),
                    if (widget.options case final options?) ...[
                      options(!_starting),
                      const SizedBox(height: 16),
                    ],
                  ] else ...[
                    _ResultStats(
                      result: result,
                      previous: earlier
                          .where((test) => test.result.comparesWith(result))
                          .firstOrNull,
                    ),
                    const SizedBox(height: 16),
                    if (missedRange != null) ...[
                      OutsideRangeWarning(range: missedRange),
                      const SizedBox(height: 16),
                    ],
                  ],
                  if (stop != null) ...[
                    Text(
                      result == null
                          ? '${stop.reason} There is no result.'
                          : stop.reason,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.error,
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                  if (grips.isNotEmpty) ...[
                    GripAndHand(
                      grips: grips,
                      grip: grip,
                      hand: hand,
                      onGripChanged: (id) => setState(() => _gripId = id),
                      onHandChanged: (hand) => setState(() => _hand = hand),
                    ),
                    const SizedBox(height: 16),
                  ] else ...[
                    if (result != null) ...[
                      const Text('Create a grip to save the result.'),
                      const SizedBox(height: 8),
                    ],
                    OutlinedButton.icon(
                      onPressed: () => openGripEditor(context),
                      icon: const Icon(Icons.add),
                      label: const Text('New Grip'),
                      style: OutlinedButton.styleFrom(minimumSize: tall),
                    ),
                    const SizedBox(height: 8),
                  ],
                  if (result == null)
                    FilledButton.icon(
                      onPressed: start,
                      icon: const Icon(Icons.fiber_manual_record),
                      label: const ButtonLabel('Start Test'),
                      style: FilledButton.styleFrom(minimumSize: tall),
                    )
                  else ...[
                    FilledButton.icon(
                      onPressed: grip == null || hand == null || _saving
                          ? null
                          : () => _save(grip, hand, result),
                      icon: const Icon(Icons.check),
                      label: const ButtonLabel('Save Result'),
                      style: FilledButton.styleFrom(minimumSize: tall),
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: start,
                      icon: const Icon(Icons.replay),
                      label: const ButtonLabel('Retry'),
                      style: OutlinedButton.styleFrom(minimumSize: tall),
                    ),
                  ],
                ],
              ),
            ),
            if (earlier.isNotEmpty) ...[
              const SizedBox(height: 16),
              TitledCard(
                title: 'Earlier results',
                child: Column(
                  children: [
                    for (final test in earlier)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        onTap: () => _openResult(context, test),
                        title: Text(_summary(test.result)),
                        subtitle: Text(
                          '${_details(test.result)}\n${formatDay(test.date)}',
                        ),
                        trailing: IconButton(
                          tooltip: 'Delete result',
                          icon: const Icon(Icons.delete_outline),
                          onPressed: () => _delete(test),
                        ),
                      ),
                  ],
                ),
              ),
            ],
          ],
        ],
      ),
    );
  }
}

/// Shows all of a saved [test].
void _openResult(BuildContext context, ForceTest test) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      showDragHandle: true,
      constraints: const BoxConstraints(maxWidth: maxPageWidth),
      builder: (context) => SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                '${test.hand.label} hand · ${formatDay(test.date)}',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 16),
              _ResultStats(result: test.result, previous: null),
            ],
          ),
        ),
      ),
    );

/// The clock of a test over the force, to read from afar.
class _RunningTest extends ConsumerWidget {
  const _RunningTest({required this.test});

  final ForceTestState test;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final (label, color) = switch (test.phase) {
      ForceTestPhase.pull => ('Pull', gainColor(context)),
      ForceTestPhase.rest => ('Rest', theme.colorScheme.primary),
      _ => ('Ready', theme.colorScheme.onSurface),
    };
    final secondsLeft = test.secondsLeft;
    final currentKg = ref.watch(
      progressorProvider.select((state) => state.measurement.currentKg),
    );
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                PhasePill(label: label, color: color),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    test.reps == 1 ? '' : 'Rep ${test.rep} of ${test.reps}',
                    style: theme.textTheme.bodyLarge,
                  ),
                ),
                const MuteButton(),
              ],
            ),
            // As in the workout timer.
            if (secondsLeft != null)
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(
                  formatClock(secondsLeft),
                  textScaler: TextScaler.noScaling,
                  style: theme.textTheme.displayLarge?.copyWith(
                    fontFamily: interFont,
                    fontSize: 88,
                    fontWeight: FontWeight.w800,
                    color: color,
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ),
            Text(
              switch (test.phase) {
                ForceTestPhase.pull => 'As hard as you can',
                ForceTestPhase.rest => 'Let go',
                _ when secondsLeft == null => 'Stay still, then pull fast',
                _ => 'Pull to start',
              },
              textAlign: TextAlign.center,
              style: theme.textTheme.titleMedium,
            ),
            const SizedBox(height: 16),
            LiveForceGraph(trace: test.trace, currentKg: currentKg),
            const SizedBox(height: 16),
            OutlinedButton.icon(
              onPressed: () =>
                  unawaited(ref.read(forceTestProvider.notifier).stop()),
              icon: const Icon(Icons.stop),
              label: const ButtonLabel('Stop'),
              style: OutlinedButton.styleFrom(
                minimumSize: const Size.fromHeight(48),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

String _rate(double? kgPerS) => kgPerS == null ? '—' : '${kgPerS.round()} kg/s';

String _percent(double share) => '${(share * 100).round()}%';

/// [result] in a line, such as in a list.
String _summary(ForceTestResult result) => switch (result) {
  EnduranceResult(:final meanKg, :final seconds) =>
    '${formatKg(meanKg)} over $seconds s',
  CriticalForceResult(:final criticalKg?) => formatKg(criticalKg),
  CriticalForceResult() => 'Not a whole test',
  RfdResult(:final midRate) => '${_rate(midRate)} from 20% to 80%',
};

/// What else [result] tells.
String _details(ForceTestResult result) => switch (result) {
  EnduranceResult(:final firstKg, :final lastKg, :final drop) =>
    '${formatKg(firstKg)} → ${formatKg(lastKg)} · ${_percent(drop)} drop',
  CriticalForceResult(:final repForcesKg, :final missedReps) => [
    'highest rep ${formatKg(repForcesKg.reduce(max))}',
    if (repForcesKg.length < CriticalForceResult.reps)
      '${repForcesKg.length} of ${CriticalForceResult.reps} reps',
    if (missedReps > 0) '$missedReps missed',
  ].join(' · '),
  RfdResult(:final peakKg, :final rates) =>
    '${_rate(rates.first)} over ${RfdResult.timesMs.first} ms · '
        '${formatKg(peakKg)} peak',
};

/// The values of [result], beside the [previous] one of the same test.
class _ResultStats extends StatelessWidget {
  const _ResultStats({required this.result, required this.previous});

  final ForceTestResult result;
  final ForceTest? previous;

  @override
  Widget build(BuildContext context) {
    final previous = this.previous;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ...switch (result) {
          EnduranceResult(
            :final meanKg,
            :final highestKg,
            :final firstKg,
            :final lastKg,
            :final drop,
          ) =>
            [
              StatRow([
                StatTile(
                  label: 'Mean',
                  value: formatKg(meanKg),
                  color: Theme.of(context).colorScheme.primary,
                ),
                StatTile(label: 'Highest', value: formatKg(highestKg)),
              ]),
              const SizedBox(height: 12),
              StatRow([
                StatTile(label: 'First 2 s', value: formatKg(firstKg)),
                StatTile(label: 'Last 2 s', value: formatKg(lastKg)),
                StatTile(label: 'Drop', value: _percent(drop)),
              ]),
            ],
          CriticalForceResult(
            :final criticalKg,
            :final repForcesKg,
            :final missedReps,
          ) =>
            [
              StatRow([
                StatTile(
                  label: 'Critical Force',
                  value: criticalKg == null ? '—' : formatKg(criticalKg),
                  color: criticalKg == null
                      ? null
                      : Theme.of(context).colorScheme.primary,
                ),
                StatTile(
                  label: 'Highest rep',
                  value: formatKg(repForcesKg.reduce(max)),
                ),
                StatTile(
                  label: 'Reps',
                  value:
                      '${repForcesKg.length - missedReps}/'
                      '${CriticalForceResult.reps}',
                ),
              ]),
              if (criticalKg == null) ...[
                const SizedBox(height: 12),
                const Text(
                  'Only a whole test, with every pull, gives a Critical Force: '
                  'more rest would raise it.',
                ),
              ],
              const SizedBox(height: 16),
              RepForcesGraph(
                forcesKg: repForcesKg,
                reps: CriticalForceResult.reps,
                lastReps: CriticalForceResult.lastReps,
                lastKg: criticalKg,
              ),
            ],
          RfdResult(
            :final peakKg,
            :final rates,
            :final midRate,
            :final sampleHz,
          ) =>
            [
              StatRow([
                StatTile(
                  label: '20% to 80%',
                  value: _rate(midRate),
                  color: Theme.of(context).colorScheme.primary,
                ),
                StatTile(label: 'Peak', value: formatKg(peakKg)),
              ]),
              const SizedBox(height: 12),
              StatRow([
                for (final (index, ms) in RfdResult.timesMs.indexed)
                  StatTile(label: 'First $ms ms', value: _rate(rates[index])),
              ]),
              const SizedBox(height: 12),
              Text(
                'Mean rates, measured ${sampleHz.round()} times a second. They '
                'may differ in other apps, which find the start of the pull '
                'in another way.',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ],
        },
        if (previous != null) ...[
          const SizedBox(height: 12),
          Text(
            'Before: ${_summary(previous.result)}, '
            '${_details(previous.result)}, ${formatDay(previous.date)}.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
        ],
      ],
    );
  }
}

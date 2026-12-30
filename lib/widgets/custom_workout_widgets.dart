import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../analysis/opengrips_curve.dart';
import '../models/custom_models.dart';
import '../models/training_models.dart';
import '../providers/custom_provider.dart';
import '../providers/training_provider.dart';
import 'connection_widgets.dart';
import 'grip_widgets.dart';
import 'training_common.dart';
import 'workout_file_widgets.dart';

String _plural(int count, String noun) =>
    '$count $noun${count == 1 ? '' : 's'}';

/// "2 × 3 reps · 7 s hold · 3 s rest · 1:00 between sets", without the rests
/// the block does not have.
String formatBlock(WorkoutBlock block) => [
  '${block.sets} × ${_plural(block.reps, 'rep')}',
  '${formatDuration(block.holdSeconds)} hold',
  if (block.reps > 1) '${formatDuration(block.repRestSeconds)} rest',
  if (block.sets > 1) '${formatDuration(block.setRestSeconds)} between sets',
].join(' · ');

/// The target of [block] before it has a max: "70% of max" or "12.0 kg".
String formatPlannedTarget(WorkoutBlock block) => block.percent == null
    ? switch (block.target(null)) {
        final target? => formatTarget(target),
        null => 'No force target',
      }
    : '${_formatPercent(block)} of max';

String _formatPercent(WorkoutBlock block) =>
    '${block.percent}${block.percentTo == null ? '' : '–${block.percentTo}'}%';

/// The target of [block] from its hand's max, null when it has none: "70% of
/// 40.0 kg = 28.0 kg".
String _formatTarget(WorkoutBlock block, double? maxKg) =>
    block.percent == null || maxKg == null
    ? formatPlannedTarget(block)
    : '${_formatPercent(block)} of ${formatKg(maxKg)} = '
          '${formatTarget(block.target(maxKg)!)}';

/// The saved custom workouts, to run, edit, duplicate or delete.
class CustomWorkouts extends ConsumerWidget {
  const CustomWorkouts({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final loaded = ref.watch(customTrainingProvider);
    if (loaded.hasError) {
      return Text('Could not load the custom workouts: ${loaded.error}');
    }
    final training = loaded.value;
    if (training == null) {
      return const Center(child: CircularProgressIndicator());
    }
    // The last one done first, to repeat it.
    final lastId = training.sessions.lastOrNull?.run.templateId;
    final templates = [
      for (final last in [true, false])
        for (final template in training.templates)
          if ((template.id == lastId) == last) template,
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        TitledCard(
          title: 'Custom workouts',
          trailing: const InfoButton(
            title: 'How custom workouts work',
            content:
                'A workout has one or more blocks, each with a grip, a hand, '
                'its sets, reps, holds and rests, and a target: a percentage '
                'of the max of that hand on that grip, or a force in kg, as '
                'one value or a range. The percentages follow a new max from '
                'the next workout on.\n\n'
                'Each hold starts when you pull above the hold threshold and '
                'ends at its time, or a second after you let go. Pull close '
                'to the target: the time counts anywhere above the threshold, '
                'and after each set you see how much of it was in range, '
                'within 5% of a single value. '
                'Release before each new pull.\n\n'
                'Without a Crimpdeq, such as on a hangboard, a workout can '
                'run on its timer only: a countdown starts each hold, and no '
                'force is measured.',
          ),
          child: training.templates.isEmpty
              ? const Text(
                  'Build your own workout: choose the grips, holds, rests, '
                  'reps and sets, at a percentage of your max. New Workout '
                  'starts from an example, 3 sets of 6 repeaters, to change '
                  'as you like.',
                )
              : Column(
                  children: [
                    for (final template in templates)
                      _TemplateTile(
                        template: template,
                        last: template.id == lastId,
                      ),
                  ],
                ),
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: OutlinedButton.icon(
                onPressed: () => openGrips(context),
                icon: const Icon(Icons.back_hand_outlined),
                label: const Text('My Grips'),
                style: OutlinedButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                onPressed: () => _openEditor(context),
                icon: const Icon(Icons.add),
                label: const Text('New Workout'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Center(
          child: TextButton.icon(
            onPressed: () => importWorkout(context),
            icon: const Icon(Icons.file_open_outlined),
            label: const Text('Import Workout'),
          ),
        ),
      ],
    );
  }
}

Future<void> _openEditor(BuildContext context, [WorkoutTemplate? template]) =>
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (context) => _WorkoutEditor(template: template),
      ),
    );

enum _TemplateAction { edit, duplicate, export, delete }

class _TemplateTile extends ConsumerWidget {
  const _TemplateTile({required this.template, required this.last});

  final WorkoutTemplate template;

  /// The last one done.
  final bool last;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final totals = customTotals(template.blocks);
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: const Icon(Icons.play_circle_outline),
      title: Text(template.name),
      subtitle: Text(
        '${last ? 'Last workout · ' : ''}'
        '${_plural(template.blocks.length, 'block')} · '
        '${_plural(totals.holds, 'hold')} · '
        '${formatDuration(totals.totalSeconds)}',
      ),
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => _WorkoutPage(templateId: template.id),
        ),
      ),
      trailing: PopupMenuButton<_TemplateAction>(
        tooltip: 'Workout actions',
        onSelected: (action) async {
          final messenger = ScaffoldMessenger.of(context);
          final notifier = ref.read(customTrainingProvider.notifier);
          switch (action) {
            case _TemplateAction.edit:
              await _openEditor(context, template);
            case _TemplateAction.duplicate:
              await tryStore(
                messenger,
                () => notifier.saveTemplate(
                  WorkoutTemplate(
                    id: newId(),
                    name: '${template.name} copy',
                    blocks: template.blocks,
                  ),
                ),
                action: 'duplicate the workout',
              );
            case _TemplateAction.export:
              await exportWorkout(
                context,
                template,
                ref.read(customTrainingProvider).value?.grips ?? const [],
              );
            case _TemplateAction.delete:
              if (await confirm(
                context,
                title: 'Delete ${template.name}?',
                content: 'Its past results stay in the history.',
                action: 'Delete',
              )) {
                await tryStore(
                  messenger,
                  () => notifier.deleteTemplate(template),
                  action: 'delete the workout',
                );
              }
          }
        },
        itemBuilder: (context) => const [
          PopupMenuItem(value: _TemplateAction.edit, child: Text('Edit')),
          PopupMenuItem(
            value: _TemplateAction.duplicate,
            child: Text('Duplicate'),
          ),
          PopupMenuItem(value: _TemplateAction.export, child: Text('Export')),
          PopupMenuItem(value: _TemplateAction.delete, child: Text('Delete')),
        ],
      ),
    );
  }
}

/// A custom workout before it starts: its blocks with their targets now, and
/// what keeps it from starting.
class _WorkoutPage extends ConsumerWidget {
  const _WorkoutPage({required this.templateId});

  final String templateId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final training = watchCustomTraining(ref);
    final template = training.templates
        .where((template) => template.id == templateId)
        .firstOrNull;
    if (template == null) {
      return const DetailPage(title: 'Workout', children: []);
    }
    final thresholdKg = watchHoldThreshold(ref);
    final blocks = [
      for (final block in template.blocks)
        resolveBlock(block, training, thresholdKg: thresholdKg),
    ];
    final issue = blocks.indexWhere((block) => block.issue != null);
    final connected = watchConnected(ref);
    final timerRun = connected
        ? null
        : customRun(template, blocks, measured: false);
    final totals = customTotals(template.blocks);
    final blocked = watchStartBlocked(ref);
    final notice = issue >= 0
        ? 'Block ${issue + 1} is not ready to start.'
        : blocked;

    return DetailPage(
      title: template.name,
      actions: [
        IconButton(
          tooltip: 'Edit workout',
          icon: const Icon(Icons.edit_outlined),
          onPressed: () => _openEditor(context, template),
        ),
      ],
      children: [
        if (!connected) ...[const ConnectCard(), const SizedBox(height: 12)],
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: WorkoutTotals(totals: totals),
          ),
        ),
        for (final (index, block) in blocks.indexed) ...[
          const SizedBox(height: 12),
          _BlockPreview(
            index: index,
            resolved: block,
            max: currentMax(
              training.maxes,
              block.block.gripId,
              block.block.hand,
            ),
            thresholdKg: thresholdKg,
            onEdit: () => _openEditor(context, template),
          ),
          if (index < blocks.length - 1) ...[
            const SizedBox(height: 12),
            Text(
              'Rest ${formatDuration(block.block.changeoverSeconds)}',
              style: textTheme.bodySmall,
              textAlign: TextAlign.center,
            ),
          ],
        ],
        const SizedBox(height: 16),
        Row(
          children: [
            const TareButton(),
            const SizedBox(width: 8),
            Expanded(
              child: FilledButton.icon(
                onPressed: notice != null
                    ? null
                    : () => startTimer(
                        context,
                        () => ref
                            .read(workoutProvider.notifier)
                            .startCustom(customRun(template, blocks)!),
                      ),
                icon: const Icon(Icons.play_arrow),
                label: const Text('Start Workout'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 8),
        Text(
          notice ??
              'Tare it unloaded first. Each hold starts when you pull more '
                  'than ${formatKg(thresholdKg)}.',
          style: textTheme.bodySmall,
          textAlign: TextAlign.center,
        ),
        if (!connected) ...[
          const SizedBox(height: 16),
          OutlinedButton.icon(
            onPressed: timerRun == null
                ? null
                : () => startTimer(
                    context,
                    () => ref
                        .read(workoutProvider.notifier)
                        .startCustom(timerRun),
                  ),
            icon: const Icon(Icons.timer_outlined),
            label: const Text('Run Timer Only'),
            style: OutlinedButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            'For a hangboard or a flat battery: a countdown starts each hold, '
            'and no force is measured.',
            style: textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }
}

class WorkoutTotals extends StatelessWidget {
  const WorkoutTotals({super.key, required this.totals});

  final ({int holds, int loadSeconds, int totalSeconds})? totals;

  @override
  Widget build(BuildContext context) {
    final totals = this.totals;
    return StatRow([
      StatTile(label: 'Holds', value: totals == null ? '—' : '${totals.holds}'),
      StatTile(
        label: 'Under load',
        value: totals == null ? '—' : formatDuration(totals.loadSeconds),
      ),
      StatTile(
        label: 'Total',
        value: totals == null ? '—' : formatDuration(totals.totalSeconds),
      ),
    ]);
  }
}

class _BlockPreview extends StatelessWidget {
  const _BlockPreview({
    required this.index,
    required this.resolved,
    required this.max,
    required this.thresholdKg,
    required this.onEdit,
  });

  final int index;
  final ResolvedBlock resolved;

  /// What the target is a percentage of, null without one.
  final GripMax? max;
  final double thresholdKg;
  final VoidCallback onEdit;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final textTheme = theme.textTheme;
    final (:block, :grip, :maxKg, :target, :issue) = resolved;
    return TitledCard(
      title: 'Block ${index + 1} · ${grip?.name ?? 'No grip'}',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (grip != null) Text(grip.details, style: textTheme.bodySmall),
          Text('${block.hand.label} hand · ${formatBlock(block)}'),
          const SizedBox(height: 4),
          Text(_formatTarget(block, maxKg), style: textTheme.titleMedium),
          if (max case final max? when block.percent != null)
            Text(maxOfHandLabel(max), style: textTheme.bodySmall),
          if (issue != null) ...[
            const SizedBox(height: 8),
            Text(
              'Block ${index + 1} · ${switch (issue) {
                BlockIssue.gripMissing => 'its grip is not on this device. Choose another one.',
                BlockIssue.gripArchived => 'its grip is archived. Choose another one, or restore it in My grips.',
                BlockIssue.maxMissing => '${block.hand.label} hand max missing',
                BlockIssue.targetTooLight => 'the ${formatTarget(target!)} target is too light to start a hold above ${formatKg(thresholdKg)}. Raise it, or lower the threshold in Settings.',
              }}',
              style: textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
            const SizedBox(height: 8),
            if (issue == BlockIssue.maxMissing)
              MaxButtons(grip: grip!, hand: block.hand)
            else
              OutlinedButton.icon(
                onPressed: onEdit,
                icon: const Icon(Icons.edit_outlined),
                label: const Text('Edit Workout'),
              ),
          ],
        ],
      ),
    );
  }
}

/// What a block's target is in.
enum _TargetUnit {
  percent('% of max'),
  kg('kg'),
  none('No target');

  const _TargetUnit(this.label);

  final String label;
}

/// A force as it is typed, with either decimal separator.
double? _parseKg(String text) =>
    double.tryParse(text.trim().replaceAll(',', '.'));

String _kgText(double? kg) => kg == null
    ? ''
    : kg == kg.roundToDouble()
    ? '${kg.round()}'
    : '$kg';

/// A block as it is typed, which may not be one yet.
class _DraftBlock {
  _DraftBlock(WorkoutBlock block)
    : gripId = block.gripId.isEmpty ? null : block.gripId,
      hand = block.hand,
      unit = block.percent != null
          ? _TargetUnit.percent
          : block.kg != null
          ? _TargetUnit.kg
          : _TargetUnit.none,
      percent = TextEditingController(text: '${block.percent ?? 70}'),
      percentTo = TextEditingController(text: '${block.percentTo ?? ''}'),
      kg = TextEditingController(text: _kgText(block.kg)),
      kgTo = TextEditingController(text: _kgText(block.kgTo)),
      sets = TextEditingController(text: '${block.sets}'),
      reps = TextEditingController(text: '${block.reps}'),
      holdSeconds = TextEditingController(text: '${block.holdSeconds}'),
      repRestSeconds = TextEditingController(text: '${block.repRestSeconds}'),
      setRestSeconds = TextEditingController(text: '${block.setRestSeconds}'),
      changeoverSeconds = TextEditingController(
        text: '${block.changeoverSeconds}',
      );

  /// Repeaters, a common first workout.
  _DraftBlock.initial({String? gripId})
    : this(
        WorkoutBlock(
          gripId: gripId ?? '',
          hand: Hand.left,
          sets: 3,
          reps: 6,
          holdSeconds: 7,
          repRestSeconds: 3,
          setRestSeconds: 120,
          changeoverSeconds: 120,
          percent: 70,
        ),
      );

  String? gripId;
  Hand hand;
  _TargetUnit unit;
  final TextEditingController percent;

  /// Empty for a single value, like [kgTo].
  final TextEditingController percentTo;
  final TextEditingController kg;
  final TextEditingController kgTo;
  final TextEditingController sets;
  final TextEditingController reps;
  final TextEditingController holdSeconds;
  final TextEditingController repRestSeconds;
  final TextEditingController setRestSeconds;
  final TextEditingController changeoverSeconds;

  /// Keeps the fields with their block when it moves.
  final key = GlobalKey();

  List<TextEditingController> get _fields => [
    percent,
    percentTo,
    kg,
    kgTo,
    sets,
    reps,
    holdSeconds,
    repRestSeconds,
    setRestSeconds,
    changeoverSeconds,
  ];

  /// A copy as it is typed, for [hand].
  _DraftBlock copy({required Hand hand}) {
    final copy = _DraftBlock.initial(gripId: gripId)
      ..hand = hand
      ..unit = unit;
    for (final (index, field) in _fields.indexed) {
      copy._fields[index].text = field.text;
    }
    return copy;
  }

  void dispose() {
    for (final field in _fields) {
      field.dispose();
    }
  }

  /// What the block would save, to tell the changes.
  List<Object?> get content => [
    gripId,
    hand,
    unit,
    for (final field in _fields) field.text,
  ];

  static int? _parse(TextEditingController field) => int.tryParse(field.text);

  bool get hasRepRest => (_parse(reps) ?? 0) > 1;
  bool get hasSetRest => (_parse(sets) ?? 0) > 1;

  /// The block, or null while a field shown is wrong. A rest that is not
  /// shown keeps its value for later, or none when it is wrong.
  WorkoutBlock? toBlock({required bool last}) {
    int rest(TextEditingController field, {required bool shown}) {
      final seconds = _parse(field);
      if (seconds != null && seconds <= WorkoutBlock.maxSeconds) return seconds;
      return shown ? -1 : 0;
    }

    final inPercent = unit == _TargetUnit.percent;
    final inKg = unit == _TargetUnit.kg;
    final block = WorkoutBlock(
      gripId: gripId ?? '',
      hand: hand,
      sets: _parse(sets) ?? 0,
      reps: _parse(reps) ?? 0,
      holdSeconds: _parse(holdSeconds) ?? 0,
      repRestSeconds: rest(repRestSeconds, shown: hasRepRest),
      setRestSeconds: rest(setRestSeconds, shown: hasSetRest),
      changeoverSeconds: rest(changeoverSeconds, shown: !last),
      // Zero is no target, so the block is not one yet.
      percent: inPercent ? _parse(percent) ?? 0 : null,
      percentTo: inPercent && percentTo.text.isNotEmpty
          ? _parse(percentTo) ?? 0
          : null,
      kg: inKg ? _parseKg(kg.text) ?? 0 : null,
      kgTo: inKg && kgTo.text.trim().isNotEmpty
          ? _parseKg(kgTo.text) ?? 0
          : null,
    );
    return block.isValid ? block : null;
  }
}

/// Builds a custom workout, or edits [template].
class _WorkoutEditor extends ConsumerStatefulWidget {
  const _WorkoutEditor({this.template});

  final WorkoutTemplate? template;

  @override
  ConsumerState<_WorkoutEditor> createState() => _WorkoutEditorState();
}

class _WorkoutEditorState extends ConsumerState<_WorkoutEditor> {
  final _form = GlobalKey<FormState>();
  late final _name = TextEditingController(text: widget.template?.name);
  late final List<_DraftBlock> _blocks = switch (widget.template) {
    final template? => [
      for (final block in template.blocks) _DraftBlock(block),
    ],
    null => [_DraftBlock.initial()],
  };
  late final List<Object?> _initial = _content;
  // A second tap meanwhile would save it twice.
  bool _saving = false;

  List<Object?> get _content => [
    _name.text,
    for (final block in _blocks) ...block.content,
  ];

  @override
  void initState() {
    super.initState();
    _initial;
  }

  @override
  void dispose() {
    _name.dispose();
    for (final block in _blocks) {
      block.dispose();
    }
    super.dispose();
  }

  List<WorkoutBlock?> get _parsed => [
    for (final (index, block) in _blocks.indexed)
      block.toBlock(last: index == _blocks.length - 1),
  ];

  Future<void> _save() async {
    final blocks = _parsed.nonNulls.toList();
    if (!_form.currentState!.validate() || blocks.length != _blocks.length) {
      ScaffoldMessenger.of(context)
        ..removeCurrentSnackBar()
        ..showSnackBar(
          const SnackBar(content: Text('Complete the marked fields to save.')),
        );
      return;
    }
    if (_saving) return;
    _saving = true;
    final navigator = Navigator.of(context);
    final training = ref.read(customTrainingProvider.notifier);
    final template = WorkoutTemplate(
      id: widget.template?.id ?? newId(),
      name: _name.text.trim(),
      blocks: blocks,
    );
    try {
      final stored = await tryStore(
        ScaffoldMessenger.of(context),
        () => training.saveTemplate(template),
        action: 'save the workout',
      );
      if (stored && navigator.mounted) navigator.pop();
    } finally {
      _saving = false;
    }
  }

  void _move(int from, int to) =>
      setState(() => _blocks.insert(to, _blocks.removeAt(from)));

  void _remove(int index) {
    final block = _blocks[index];
    setState(() => _blocks.removeAt(index));
    // Its fields leave with this frame.
    WidgetsBinding.instance.addPostFrameCallback((_) => block.dispose());
  }

  @override
  Widget build(BuildContext context) {
    final blocks = _parsed.nonNulls.toList();
    final last = _blocks.length - 1;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop) return;
        if (listEquals(_content, _initial) ||
            await confirm(
              context,
              title: 'Discard the changes?',
              content: 'The workout is not saved.',
              action: 'Discard',
            )) {
          if (context.mounted) Navigator.pop(context);
        }
      },
      child: DetailPage(
        title: widget.template == null ? 'New workout' : 'Edit workout',
        actions: [
          TextButton(onPressed: _save, child: const Text('Save')),
          const SizedBox(width: 8),
        ],
        children: [
          Form(
            key: _form,
            // The rests shown and the totals follow what is typed.
            onChanged: () => setState(() {}),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  controller: _name,
                  textCapitalization: TextCapitalization.sentences,
                  autovalidateMode: AutovalidateMode.onUserInteraction,
                  decoration: const InputDecoration(labelText: 'Name'),
                  validator: (text) =>
                      text!.trim().isEmpty ? 'Enter a name' : null,
                ),
                const SizedBox(height: 12),
                for (final (index, block) in _blocks.indexed)
                  Padding(
                    key: block.key,
                    padding: const EdgeInsets.only(bottom: 12),
                    child: _BlockEditor(
                      index: index,
                      last: index == last,
                      block: block,
                      onChanged: () => setState(() {}),
                      actions: [
                        if (index > 0)
                          ('Move up', () => _move(index, index - 1)),
                        if (index < last)
                          ('Move down', () => _move(index, index + 1)),
                        (
                          'Duplicate',
                          () => setState(
                            () => _blocks.insert(
                              index + 1,
                              block.copy(hand: block.hand),
                            ),
                          ),
                        ),
                        (
                          'Duplicate for other hand',
                          () => setState(
                            () => _blocks.insert(
                              index + 1,
                              block.copy(
                                hand: Hand.values.firstWhere(
                                  (hand) => hand != block.hand,
                                ),
                              ),
                            ),
                          ),
                        ),
                        if (last > 0) ('Remove', () => _remove(index)),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          OutlinedButton.icon(
            onPressed: () => setState(() => _blocks.add(_DraftBlock.initial())),
            icon: const Icon(Icons.add),
            label: const Text('Add Block'),
          ),
          const SizedBox(height: 16),
          Card(
            child: Padding(
              padding: const EdgeInsets.all(16),
              child: WorkoutTotals(
                totals: blocks.length == _blocks.length
                    ? customTotals(blocks)
                    : null,
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _save,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            child: const Text('Save Workout'),
          ),
        ],
      ),
    );
  }
}

class _BlockEditor extends ConsumerWidget {
  const _BlockEditor({
    required this.index,
    required this.last,
    required this.block,
    required this.onChanged,
    required this.actions,
  });

  final int index;
  final bool last;
  final _DraftBlock block;
  final VoidCallback onChanged;
  final List<(String, VoidCallback)> actions;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final training = watchCustomTraining(ref);
    final grips = [
      for (final grip in training.grips)
        if (!grip.archived || grip.id == block.gripId) grip,
    ];
    final grip = grips.where((grip) => grip.id == block.gripId).firstOrNull;
    final typed = block.toBlock(last: last);
    final max = grip == null
        ? null
        : currentMax(training.maxes, grip.id, block.hand);

    return TitledCard(
      title: 'Block ${index + 1}',
      trailing: PopupMenuButton<VoidCallback>(
        tooltip: 'Block actions',
        onSelected: (action) => action(),
        itemBuilder: (context) => [
          for (final (label, action) in actions)
            PopupMenuItem(value: action, child: Text(label)),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: DropdownButtonFormField<String>(
                  // Rebuilt for a grip chosen elsewhere, such as a new one.
                  key: ValueKey((grip?.id, grips.length)),
                  isExpanded: true,
                  initialValue: grip?.id,
                  decoration: const InputDecoration(labelText: 'Grip'),
                  items: [
                    for (final grip in grips)
                      DropdownMenuItem(
                        value: grip.id,
                        child: Text(
                          '${grip.name}${grip.archived ? ' (archived)' : ''}',
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  validator: (id) => id == null ? 'Choose a grip' : null,
                  onChanged: (id) {
                    block.gripId = id;
                    onChanged();
                  },
                ),
              ),
              const SizedBox(width: 8),
              IconButton.outlined(
                tooltip: 'New grip',
                icon: const Icon(Icons.add),
                onPressed: () async {
                  final created = await openGripEditor(context);
                  if (created == null || !context.mounted) return;
                  block.gripId = created.id;
                  onChanged();
                },
              ),
            ],
          ),
          if (grip != null) ...[
            const SizedBox(height: 4),
            Text(grip.details, style: textTheme.bodySmall),
          ],
          const SizedBox(height: 12),
          SegmentedButton<Hand>(
            segments: [
              for (final hand in Hand.values)
                ButtonSegment(value: hand, label: Text('${hand.label} hand')),
            ],
            selected: {block.hand},
            showSelectedIcon: false,
            onSelectionChanged: (selection) {
              block.hand = selection.single;
              onChanged();
            },
          ),
          const SizedBox(height: 16),
          _FieldRow([
            _NumberField('Sets', block.sets, max: WorkoutBlock.maxCount),
            _NumberField('Reps', block.reps, max: WorkoutBlock.maxCount),
            _NumberField('Hold (s)', block.holdSeconds),
          ]),
          if (block.hasRepRest || block.hasSetRest) ...[
            const SizedBox(height: 12),
            _FieldRow([
              if (block.hasRepRest)
                _NumberField('Rep rest (s)', block.repRestSeconds, min: 0),
              if (block.hasSetRest)
                _NumberField('Set rest (s)', block.setRestSeconds, min: 0),
            ]),
          ],
          if (!last) ...[
            const SizedBox(height: 12),
            _NumberField(
              'Rest before the next block (s)',
              block.changeoverSeconds,
              min: 0,
            ),
          ],
          const SizedBox(height: 16),
          ChoiceSegments<_TargetUnit>(
            options: _TargetUnit.values,
            label: (unit) => unit.label,
            selected: block.unit,
            onSelected: (unit) {
              block.unit = unit;
              onChanged();
            },
          ),
          if (block.unit == _TargetUnit.kg) ...[
            const SizedBox(height: 12),
            _FieldRow([
              _KgField('Target (kg)', block.kg),
              _KgField('Up to (kg)', block.kgTo, from: block.kg),
            ]),
          ],
          if (block.unit == _TargetUnit.percent) ...[
            const SizedBox(height: 12),
            _FieldRow([
              _NumberField('Target (% of max)', block.percent, max: 100),
              _NumberField(
                'Up to (% of max)',
                block.percentTo,
                min: (int.tryParse(block.percent.text) ?? 0) + 1,
                max: 100,
                optional: true,
              ),
            ]),
          ],
          if (block.unit != _TargetUnit.none) ...[
            const SizedBox(height: 4),
            Text(
              'Fill in Up to for a range. A single value counts within 5%.',
              style: textTheme.bodySmall,
            ),
          ],
          if (block.unit == _TargetUnit.percent) ...[
            if (grip != null) ...[
              const SizedBox(height: 8),
              if (max == null) ...[
                Text(
                  'No ${block.hand.label.toLowerCase()} hand max yet. You can '
                  'save the workout, and set it before you start.',
                  style: textTheme.bodySmall,
                ),
                const SizedBox(height: 8),
                MaxButtons(grip: grip, hand: block.hand),
              ] else if (typed != null) ...[
                Text(_formatTarget(typed, max.kg), style: textTheme.titleSmall),
                Text(maxOfHandLabel(max), style: textTheme.bodySmall),
              ],
            ],
          ],
        ],
      ),
    );
  }
}

class _FieldRow extends StatelessWidget {
  const _FieldRow(this.fields);

  final List<Widget> fields;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        for (final (index, field) in fields.indexed) ...[
          if (index > 0) const SizedBox(width: 8),
          Expanded(child: field),
        ],
      ],
    );
  }
}

/// A whole number from [min] to [max].
class _NumberField extends StatelessWidget {
  const _NumberField(
    this.label,
    this.controller, {
    this.min = 1,
    this.max = WorkoutBlock.maxSeconds,
    this.optional = false,
  });

  final String label;
  final TextEditingController controller;
  final int min;
  final int max;

  /// Whether it can stay empty.
  final bool optional;

  @override
  Widget build(BuildContext context) {
    return TextFormField(
      controller: controller,
      keyboardType: TextInputType.number,
      inputFormatters: [
        FilteringTextInputFormatter.digitsOnly,
        LengthLimitingTextInputFormatter(4),
      ],
      autovalidateMode: AutovalidateMode.onUserInteraction,
      decoration: InputDecoration(labelText: label),
      validator: (text) {
        if (optional && text!.isEmpty) return null;
        final value = int.tryParse(text!);
        return value == null || value < min || value > max
            ? '$min to $max'
            : null;
      },
    );
  }
}

/// A target in kg. The end of a range [from] another field, which can stay
/// empty, is over it.
class _KgField extends StatelessWidget {
  const _KgField(this.label, this.controller, {this.from});

  final String label;
  final TextEditingController controller;
  final TextEditingController? from;

  @override
  Widget build(BuildContext context) {
    final from = this.from;
    return TextFormField(
      controller: controller,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      autovalidateMode: AutovalidateMode.onUserInteraction,
      decoration: InputDecoration(labelText: label),
      validator: (text) {
        if (from != null && text!.trim().isEmpty) return null;
        final kg = _parseKg(text!);
        final over = from == null ? 0.0 : _parseKg(from.text) ?? 0;
        // NaN passes no comparison.
        return kg != null && kg > over && kg <= WorkoutBlock.maxTargetKg
            ? null
            : 'Over ${_kgText(over)}, up to '
                  '${WorkoutBlock.maxTargetKg.round()}';
      },
    );
  }
}

/// The current rep of a custom workout for the timer, with the bars of its
/// set.
TimerView customTimerView(WorkoutState workout) {
  final run = workout.custom!;
  final hold = workout.customHold;
  final current = run.blockOf(hold);
  final block = current.block;
  final target = current.target;
  final resting = workout.phase == WorkoutPhase.rest;
  final time =
      '${formatClock(block.holdSeconds)}'
      '${target == null ? '' : ' at ${formatTarget(target)}'}';
  final place = [
    if (run.blocks.length > 1)
      'Block ${hold.block + 1} of ${run.blocks.length}',
    if (block.sets > 1) 'Set ${hold.set} of ${block.sets}',
    'Rep ${hold.rep} of ${block.reps}',
  ].join(' · ');
  final reps = customReps(
    run,
    workout.actualSeconds,
    workout.repForcesKg,
    workout.repInRangeSeconds,
  );

  ({int rep, String message})? redo;
  if (reps.lastOrNull case final last?) {
    final seconds = run.blockOf(last.hold).block.holdSeconds;
    if (RepStatus.of(last.heldSeconds, seconds) != RepStatus.completed) {
      redo = (
        rep: last.hold.rep,
        message:
            'rep ${last.hold.rep} held ${formatHeld(last.heldSeconds)} of '
            '$seconds s',
      );
    }
  }

  // Once its set is over.
  String? inRange;
  if (reps.lastOrNull?.hold case final done?
      when resting && hold.rest != RestKind.reps) {
    final set = reps.where(
      (rep) => rep.hold.block == done.block && rep.hold.set == done.set,
    );
    if (inRangeSecondsOf(set) case final seconds?) {
      final held = set.fold(0.0, (sum, rep) => sum + rep.heldSeconds);
      inRange =
          'Last set: ${formatHeld(seconds)} of ${formatHeld(held)} in range';
    }
  }
  return (
    position: resting ? hold.rest?.label ?? 'Get to the grip' : place,
    grip: (
      name:
          '${resting ? 'Next: ' : ''}${block.hand.label} hand · '
          '${current.grip.name}',
      details: current.grip.details,
    ),
    next: '$place\n$time',
    redo: redo,
    inRange: inRange,
    target: target,
    section: switch ((target, current.maxKg)) {
      (final target?, final maxKg?) => CurveSection.of(target.middleKg, maxKg),
      _ => CurveSection.strength,
    },
    targets: List.filled(block.reps, block.holdSeconds),
    actual: [
      for (final rep in reps)
        if (rep.hold.block == hold.block && rep.hold.set == hold.set)
          rep.heldSeconds,
    ],
  );
}

/// The reps done of [run], block by block, against its targets as it ran.
class CustomResults extends StatelessWidget {
  const CustomResults({super.key, required this.run, required this.reps});

  final CustomRun run;
  final List<CustomRep> reps;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (final (index, block) in run.blocks.indexed) ...[
          if (index > 0) const SizedBox(height: 20),
          _BlockResults(
            index: index,
            block: block,
            measured: run.measured,
            reps: [
              for (final rep in reps)
                if (rep.hold.block == index) rep,
            ],
          ),
        ],
      ],
    );
  }
}

int _completed(Iterable<CustomRep> reps, WorkoutBlock block) => reps
    .where(
      (rep) =>
          RepStatus.of(rep.heldSeconds, block.holdSeconds) ==
          RepStatus.completed,
    )
    .length;

class _BlockResults extends StatelessWidget {
  const _BlockResults({
    required this.index,
    required this.block,
    required this.measured,
    required this.reps,
  });

  final int index;
  final RunBlock block;

  /// Without, there are no forces to show.
  final bool measured;

  /// Those done, none when the workout ended before the block.
  final List<CustomRep> reps;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final RunBlock(block: plan, :grip, :maxKg, :target) = block;
    final inRange = inRangeSecondsOf(reps);
    final meanKg = meanRepForceKg(reps);
    final heldSeconds = reps.fold(0.0, (sum, rep) => sum + rep.heldSeconds);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Block ${index + 1} · ${grip.name} · ${plan.hand.label} hand',
          style: textTheme.titleSmall,
        ),
        Text(grip.details, style: textTheme.bodySmall),
        Text(formatBlock(plan), style: textTheme.bodySmall),
        if (target != null)
          Text(_formatTarget(plan, maxKg), style: textTheme.bodySmall),
        const SizedBox(height: 8),
        if (reps.isEmpty)
          const Text('Not reached.')
        else ...[
          StatRow([
            if (measured) ...[
              StatTile(
                label: 'Force',
                value: meanKg == null ? '—' : formatKg(meanKg),
              ),
              StatTile(
                label: 'Target',
                value: target == null ? '—' : formatTarget(target),
              ),
            ],
            StatTile(label: 'Under load', value: formatHeld(heldSeconds)),
            if (inRange != null)
              StatTile(label: 'In range', value: formatHeld(inRange)),
            StatTile(
              label: 'Done',
              value: '${_completed(reps, plan)}/${plan.sets * plan.reps}',
            ),
          ]),
          const SizedBox(height: 8),
          Table(
            columnWidths: {
              0: const FlexColumnWidth(0.7),
              1: const FlexColumnWidth(0.7),
              (measured ? 4 : 3): const FlexColumnWidth(1.3),
            },
            children: [
              TableRow(
                children: [
                  for (final label in [
                    'Set',
                    'Rep',
                    'Held',
                    if (measured) 'Force',
                    'Result',
                  ])
                    Text(label, style: textTheme.bodySmall),
                ],
              ),
              for (final CustomRep(:hold, heldSeconds: held, :forceKg) in reps)
                TableRow(
                  children: [
                    Text('${hold.set}'),
                    Text('${hold.rep}'),
                    Text(formatHeld(held)),
                    if (measured)
                      Text(forceKg == null ? '—' : formatKg(forceKg)),
                    Text(RepStatus.of(held, plan.holdSeconds).label),
                  ],
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// The totals of a custom session, like those of an OpenGrips workout.
class _SessionStats extends StatelessWidget {
  const _SessionStats(this.session);

  final CustomSession session;

  @override
  Widget build(BuildContext context) => StatRow([
    StatTile(
      label: 'Time',
      value: formatDuration(
        session.endedAt.difference(session.startedAt).inSeconds,
      ),
    ),
    StatTile(
      label: 'Under load',
      value: formatDuration(session.loadSeconds.round()),
    ),
    StatTile(label: 'Effort', value: '${session.perceivedExertion}/10'),
    if (session.run.measured)
      StatTile(label: 'Workload', value: formatWorkload(session.workloadKgS)),
  ]);
}

/// A custom session in the history, which opens its reps.
class CustomSessionCard extends StatelessWidget {
  const CustomSessionCard({super.key, required this.session});

  final CustomSession session;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final color = Theme.of(context).colorScheme.primary;
    return StripedCard(
      color: color,
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (context) => _SessionPage(session: session),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(session.run.name, style: textTheme.titleMedium),
              ),
              Text(formatDate(session.endedAt), style: textTheme.bodySmall),
              Icon(
                Icons.chevron_right,
                size: 20,
                color: textTheme.bodySmall?.color,
              ),
            ],
          ),
          Text(
            'Custom'
            '${session.run.measured ? '' : ' · timer only, not measured'}'
            '${session.endedEarly == null ? '' : ' · ended early'}',
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 8),
          for (final (index, block) in session.run.blocks.indexed)
            Text(
              _summary(block, [
                for (final rep in session.reps)
                  if (rep.hold.block == index) rep,
              ]),
            ),
        ],
      ),
    );
  }

  /// "20 mm edge · Left · 27.6 kg · 6/6 reps".
  static String _summary(RunBlock block, List<CustomRep> reps) => [
    block.grip.name,
    block.block.hand.label,
    if (meanRepForceKg(reps) case final kg?) formatKg(kg),
    '${_completed(reps, block.block)}/'
        '${block.block.sets * block.block.reps} reps',
  ].join(' · ');
}

class _SessionPage extends ConsumerWidget {
  const _SessionPage({required this.session});

  final CustomSession session;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return DetailPage(
      title: session.run.name,
      actions: [
        IconButton(
          tooltip: 'Delete',
          icon: const Icon(Icons.delete_outline),
          onPressed: () async {
            final messenger = ScaffoldMessenger.of(context);
            final notifier = ref.read(customTrainingProvider.notifier);
            if (!await confirm(
              context,
              title: 'Delete the workout?',
              content: 'Its results leave the history.',
              action: 'Delete',
            )) {
              return;
            }
            if (context.mounted) Navigator.pop(context);
            await tryStore(
              messenger,
              () => notifier.deleteSession(session),
              action: 'delete the workout',
            );
          },
        ),
      ],
      children: [
        Text(formatDate(session.endedAt)),
        const SizedBox(height: 12),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: _SessionStats(session),
          ),
        ),
        const SizedBox(height: 16),
        Card(
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: CustomResults(run: session.run, reps: session.reps),
          ),
        ),
        if (session.notes.isNotEmpty) ...[
          const SizedBox(height: 16),
          TitledCard(title: 'Notes', child: Text(session.notes)),
        ],
      ],
    );
  }
}

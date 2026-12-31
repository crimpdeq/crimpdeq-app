import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/custom_models.dart';
import '../models/training_models.dart';
import '../providers/custom_provider.dart';
import '../providers/progressor_provider.dart';
import '../providers/training_provider.dart';
import 'connection_widgets.dart';
import 'training_charts.dart';
import 'training_common.dart';
import 'zero_widgets.dart';

/// The user's grips, empty while they load.
CustomTraining watchCustomTraining(WidgetRef ref) =>
    ref.watch(customTrainingProvider).value ?? noCustomTraining;

Future<T?> _open<T>(BuildContext context, Widget page) =>
    Navigator.of(context)
        .push(MaterialPageRoute<T>(builder: (context) => page));

void openGrips(BuildContext context) =>
    _open<void>(context, const _GripsPage());

/// Edits [grip], or a new one. Returns the grip saved, which is another one
/// when its mode, position or fingers changed after it was used.
Future<Grip?> openGripEditor(BuildContext context, {Grip? grip}) =>
    _open<Grip>(context, _GripEditor(grip: grip));

class _GripsPage extends StatelessWidget {
  const _GripsPage();

  @override
  Widget build(BuildContext context) =>
      const DetailPage(title: 'My grips', children: [GripsList()]);
}

/// The user's grips with the max of each hand, to open, add or restore.
class GripsList extends ConsumerWidget {
  const GripsList({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final training = watchCustomTraining(ref);
    final grips = training.grips.where((grip) => !grip.archived);
    final archived = training.grips.where((grip) => grip.archived);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (grips.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 12),
            child: Text(
              'No grips yet. A grip has a name, such as "20 mm edge", its '
              'position and fingers, and a max force for each hand.',
            ),
          ),
        for (final grip in grips) ...[
          Card(
            clipBehavior: Clip.antiAlias,
            child: ListTile(
              title: Text(grip.name),
              subtitle: Text(
                '${grip.details}\n'
                '${[for (final hand in Hand.values) '${hand.label} ${_formatMax(currentMax(training.maxes, grip.id, hand))}'].join(' · ')}',
              ),
              isThreeLine: true,
              trailing: const Icon(Icons.chevron_right),
              onTap: () => _open<void>(context, _GripPage(gripId: grip.id)),
            ),
          ),
          const SizedBox(height: 8),
        ],
        const SizedBox(height: 4),
        OutlinedButton.icon(
          onPressed: () async {
            final grip = await openGripEditor(context);
            // Its maxes are the next step.
            if (grip != null && context.mounted) {
              await _open<void>(context, _GripPage(gripId: grip.id));
            }
          },
          icon: const Icon(Icons.add),
          label: const Text('New Grip'),
          style: OutlinedButton.styleFrom(
            minimumSize: const Size.fromHeight(48),
          ),
        ),
        if (archived.isNotEmpty) ...[
          const SizedBox(height: 16),
          ExpansionTile(
            title: Text('Archived (${archived.length})'),
            tilePadding: EdgeInsets.zero,
            childrenPadding: EdgeInsets.zero,
            shape: const Border(),
            children: [
              for (final grip in archived)
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  title: Text(grip.name),
                  subtitle: Text(grip.details),
                  trailing: TextButton(
                    onPressed: () => tryStore(
                      ScaffoldMessenger.of(context),
                      () => ref
                          .read(customTrainingProvider.notifier)
                          .saveGrip(grip.copyWith(archived: false)),
                      action: 'restore the grip',
                    ),
                    child: const Text('Restore'),
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

/// "Latest peak", or "Entered max" when the user typed it in: what sets the
/// targets of custom workouts.
String maxLabel(GripMax max) => switch (max.source) {
  MaxSource.measured => 'Latest peak',
  MaxSource.entered => 'Entered max',
};

/// "Latest peak, right hand".
String maxOfHandLabel(GripMax max) =>
    '${maxLabel(max)}, ${max.hand.label.toLowerCase()} hand';

String _formatMax(GripMax? max) => max == null ? '—' : formatKg(max.kg);

/// One grip: the max of each hand, and their history.
class _GripPage extends ConsumerWidget {
  const _GripPage({required this.gripId});

  final String gripId;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final training = watchCustomTraining(ref);
    final grip = training.grips.where((grip) => grip.id == gripId).firstOrNull;
    if (grip == null) {
      return const DetailPage(title: 'Grip', children: []);
    }
    final maxes = [
      for (final max in training.maxes)
        if (max.gripId == gripId) max,
    ];
    return DetailPage(
      title: grip.name,
      actions: [
        IconButton(
          tooltip: 'Edit grip',
          icon: const Icon(Icons.edit_outlined),
          onPressed: () async {
            final saved = await openGripEditor(context, grip: grip);
            if (saved == null || saved.id == gripId || !context.mounted) {
              return;
            }
            // Another mode, position or fingers made a new grip.
            await Navigator.of(context).pushReplacement(
              MaterialPageRoute<void>(
                builder: (context) => _GripPage(gripId: saved.id),
              ),
            );
          },
        ),
        if (!grip.archived)
          IconButton(
            tooltip: 'Archive grip',
            icon: const Icon(Icons.archive_outlined),
            onPressed: () => _archive(context, ref, grip, training),
          ),
      ],
      children: [
        Text(grip.details, style: textTheme.bodyMedium),
        const SizedBox(height: 12),
        for (final hand in Hand.values) ...[
          TitledCard(
            title: '${hand.label} hand',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _CurrentMax(max: currentMax(maxes, gripId, hand)),
                const SizedBox(height: 12),
                MaxButtons(grip: grip, hand: hand),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        if ((
              currentMax(maxes, gripId, Hand.left),
              currentMax(maxes, gripId, Hand.right),
            )
            case (final left?, final right?)) ...[
          TitledCard(
            title: 'Left and right',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                StatRow([
                  for (final max in [left, right])
                    StatTile(label: max.hand.label, value: formatKg(max.kg)),
                ]),
                StatRowNotes([
                  for (final max in [left, right])
                    '${max.source.label} · ${formatDay(max.date)}',
                ]),
                const SizedBox(height: 8),
                left.source == right.source
                    ? ComparedHands(
                        left: (kg: left.kg, date: left.date),
                        right: (kg: right.kg, date: right.date),
                      )
                    : Text(
                        'One is measured and the other entered, so they '
                        'cannot be compared.',
                        style: textTheme.bodySmall,
                      ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        Text(
          'Custom workouts take their percentages from the latest max of the '
          'hand, even when it is lower than an earlier one.',
          style: textTheme.bodySmall,
        ),
        if (maxes.isNotEmpty) ...[
          const SizedBox(height: 16),
          TitledCard(
            title: 'Max history',
            child: Column(
              children: [
                for (final max in maxes.reversed)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text('${max.hand.label} hand · ${formatKg(max.kg)}'),
                    subtitle: Text(
                      '${max.source.label} · ${formatDay(max.date)}',
                    ),
                    trailing: IconButton(
                      tooltip: 'Delete max',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        final messenger = ScaffoldMessenger.of(context);
                        final training = ref.read(
                          customTrainingProvider.notifier,
                        );
                        if (await confirm(
                          context,
                          title: 'Delete the max?',
                          content:
                              '${max.hand.label} hand, ${formatKg(max.kg)}. '
                              'The next workouts take the latest one left.',
                          action: 'Delete',
                        )) {
                          await tryStore(
                            messenger,
                            () => training.deleteMax(max),
                            action: 'delete the max',
                          );
                        }
                      },
                    ),
                  ),
              ],
            ),
          ),
        ],
      ],
    );
  }

  Future<void> _archive(
    BuildContext context,
    WidgetRef ref,
    Grip grip,
    CustomTraining training,
  ) async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final notifier = ref.read(customTrainingProvider.notifier);
    final choice = await showDialog<_Archive>(
      context: context,
      builder: (context) => _ArchiveDialog(
        grip: grip,
        workouts: [
          for (final template in training.templates)
            if (template.blocks.any((block) => block.gripId == grip.id))
              template.name,
        ],
        others: [
          for (final other in training.grips)
            if (!other.archived && other.id != grip.id) other,
        ],
      ),
    );
    if (choice == null) return;
    final stored = await tryStore(
      messenger,
      () => notifier.archiveGrip(grip, replacement: choice.replacement),
      action: 'archive the grip',
    );
    if (stored && navigator.mounted) navigator.pop();
  }
}

class _CurrentMax extends StatelessWidget {
  const _CurrentMax({required this.max});

  final GripMax? max;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final max = this.max;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          _formatMax(max),
          style: textTheme.headlineMedium?.copyWith(
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          max == null
              ? 'No max yet'
              : '${maxLabel(max)} · ${formatDay(max.date)}',
          style: textTheme.bodySmall,
        ),
      ],
    );
  }
}

/// An archive confirmed, with the grip that takes over the blocks, if any.
typedef _Archive = ({Grip? replacement});

class _ArchiveDialog extends StatefulWidget {
  const _ArchiveDialog({
    required this.grip,
    required this.workouts,
    required this.others,
  });

  final Grip grip;

  /// Names of the workouts that use the grip.
  final List<String> workouts;
  final List<Grip> others;

  @override
  State<_ArchiveDialog> createState() => _ArchiveDialogState();
}

class _ArchiveDialogState extends State<_ArchiveDialog> {
  Grip? _replacement;

  @override
  Widget build(BuildContext context) {
    final used = widget.workouts.isNotEmpty;
    return AlertDialog(
      title: Text('Archive ${widget.grip.name}?'),
      content: SingleChildScrollView(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              used
                  ? 'Used by ${widget.workouts.join(', ')}. These workouts '
                        'cannot start until their blocks use another grip.'
                  : 'Its maxes and past workouts stay, and you can restore it '
                        'later.',
            ),
            if (used && widget.others.isNotEmpty) ...[
              const SizedBox(height: 16),
              DropdownButtonFormField<Grip?>(
                isExpanded: true,
                initialValue: _replacement,
                decoration: const InputDecoration(labelText: 'Use instead'),
                items: [
                  const DropdownMenuItem(child: Text('Choose later')),
                  for (final grip in widget.others)
                    DropdownMenuItem(
                      value: grip,
                      child: Text(grip.name, overflow: TextOverflow.ellipsis),
                    ),
                ],
                onChanged: (grip) => setState(() => _replacement = grip),
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Cancel'),
        ),
        TextButton(
          onPressed: () =>
              Navigator.pop<_Archive>(context, (replacement: _replacement)),
          child: const Text('Archive'),
        ),
      ],
    );
  }
}

/// The name, mode, position and fingers of a grip.
class _GripEditor extends ConsumerStatefulWidget {
  const _GripEditor({this.grip});

  final Grip? grip;

  @override
  ConsumerState<_GripEditor> createState() => _GripEditorState();
}

class _GripEditorState extends ConsumerState<_GripEditor> {
  late final _name = TextEditingController(text: widget.grip?.name);
  late GripMode _mode = widget.grip?.mode ?? GripMode.active;
  late GripPosition? _position = widget.grip?.position;
  late Set<Finger> _fingers =
      widget.grip?.fingers ?? fingerPresets.values.first;

  // A second tap meanwhile would save it twice.
  bool _saving = false;

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving) return;
    _saving = true;
    try {
      await _saveGrip();
    } finally {
      _saving = false;
    }
  }

  Future<void> _saveGrip() async {
    final navigator = Navigator.of(context);
    final messenger = ScaffoldMessenger.of(context);
    final notifier = ref.read(customTrainingProvider.notifier);
    final training = await ref.read(customTrainingProvider.future);
    final grip = widget.grip;
    final sameLoad =
        grip != null &&
        grip.mode == _mode &&
        grip.position == _position &&
        setEquals(grip.fingers, _fingers);
    // A max belongs to its mode, position and fingers, so a used grip keeps
    // them.
    final asNew =
        grip != null &&
        !sameLoad &&
        (training.maxes.any((max) => max.gripId == grip.id) ||
            training.templates.any(
              (template) =>
                  template.blocks.any((block) => block.gripId == grip.id),
            ) ||
            training.sessions.any(
              (session) =>
                  session.run.blocks.any((block) => block.grip.id == grip.id),
            ) ||
            training.forceTests.any((test) => test.gripId == grip.id));
    if (asNew) {
      if (!mounted) return;
      if (!await confirm(
        context,
        title: 'Save as a new grip?',
        content:
            '${grip.name} is already used with ${grip.details}. The new grip '
            'starts without a max, and the old one stays as it is.',
        action: 'Save as New',
      )) {
        return;
      }
    }
    final saved = Grip(
      id: grip == null || asNew ? newId() : grip.id,
      name: _name.text.trim(),
      mode: _mode,
      fingers: _fingers,
      position: _position,
      archived: !asNew && (grip?.archived ?? false),
    );
    final stored = await tryStore(
      messenger,
      () => notifier.saveGrip(saved),
      action: 'save the grip',
    );
    if (stored && navigator.mounted) navigator.pop(saved);
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return DetailPage(
      title: widget.grip == null ? 'New grip' : 'Edit grip',
      children: [
        TextField(
          controller: _name,
          textCapitalization: TextCapitalization.sentences,
          decoration: const InputDecoration(
            labelText: 'Name',
            hintText: '20 mm edge',
          ),
        ),
        const SizedBox(height: 20),
        SegmentedButton<GripMode>(
          segments: [
            for (final mode in GripMode.values)
              ButtonSegment(value: mode, label: Text(mode.label)),
          ],
          selected: {_mode},
          showSelectedIcon: false,
          onSelectionChanged: (selection) =>
              setState(() => _mode = selection.single),
        ),
        const SizedBox(height: 20),
        Text('Position (optional)', style: textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final position in GripPosition.values)
              ChoiceChip(
                label: Text(position.label),
                selected: _position == position,
                // A second tap clears it.
                onSelected: (selected) =>
                    setState(() => _position = selected ? position : null),
              ),
          ],
        ),
        const SizedBox(height: 20),
        Text('Fingers', style: textTheme.titleSmall),
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final finger in Finger.values)
              FilterChip(
                label: Text(
                  '${finger.label[0].toUpperCase()}'
                  '${finger.label.substring(1)}',
                ),
                selected: _fingers.contains(finger),
                onSelected: (selected) => setState(
                  () => _fingers = selected
                      ? {..._fingers, finger}
                      : {..._fingers.where((other) => other != finger)},
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Text('Shortcuts', style: textTheme.bodySmall),
        const SizedBox(height: 4),
        Wrap(
          spacing: 8,
          runSpacing: 4,
          children: [
            for (final MapEntry(key: label, value: fingers)
                in fingerPresets.entries)
              ActionChip(
                label: Text(label),
                onPressed: () => setState(() => _fingers = fingers),
              ),
          ],
        ),
        const SizedBox(height: 24),
        // Off until the grip has a name and a finger, instead of an error
        // after a tap.
        ListenableBuilder(
          listenable: _name,
          builder: (context, _) => FilledButton(
            onPressed: _name.text.trim().isEmpty || _fingers.isEmpty
                ? null
                : _save,
            style: FilledButton.styleFrom(
              minimumSize: const Size.fromHeight(48),
            ),
            child: const Text('Save Grip'),
          ),
        ),
        if (_fingers.isEmpty) ...[
          const SizedBox(height: 8),
          Text(
            'Choose at least one finger.',
            style: textTheme.bodySmall,
            textAlign: TextAlign.center,
          ),
        ],
      ],
    );
  }
}

/// Sets the max of [hand] on [grip], by a test or by hand.
class MaxButtons extends ConsumerWidget {
  const MaxButtons({super.key, required this.grip, required this.hand});

  final Grip grip;
  final Hand hand;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Row(
      children: [
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () =>
                openPeakForce(context, ref, load: (grip: grip, hand: hand)),
            icon: const Icon(Icons.speed),
            label: const Text('Measure'),
          ),
        ),
        const SizedBox(width: 8),
        Expanded(
          child: OutlinedButton.icon(
            onPressed: () => showDialog<void>(
              context: context,
              builder: (context) => _EnterMaxDialog(grip: grip, hand: hand),
            ),
            icon: const Icon(Icons.edit_outlined),
            label: const Text('Enter'),
          ),
        ),
      ],
    );
  }
}

/// The grips to pull with.
List<Grip> usableGrips(CustomTraining training) => [
  for (final grip in training.grips)
    if (!grip.archived) grip,
];

/// The grip and hand of a pull, null until known: those chosen, else the grip
/// of the latest max, or the only one, and its other hand.
({Grip? grip, Hand? hand}) gripAndHandOf(
  CustomTraining training,
  String? gripId,
  Hand? hand,
) {
  final grips = {for (final grip in usableGrips(training)) grip.id: grip};
  final latest = training.maxes
      .where(
        (max) => gripId == null
            ? grips.containsKey(max.gripId)
            : max.gripId == gripId,
      )
      .lastOrNull;
  return (
    grip:
        grips[gripId ?? latest?.gripId] ??
        (grips.length == 1 ? grips.values.single : null),
    hand:
        hand ??
        (latest == null
            ? null
            : Hand.values.firstWhere((hand) => hand != latest.hand)),
  );
}

/// The grip, one of [grips], and the hand of a pull.
class GripAndHand extends StatelessWidget {
  const GripAndHand({
    super.key,
    required this.grips,
    required this.grip,
    required this.hand,
    required this.onGripChanged,
    required this.onHandChanged,
  });

  final List<Grip> grips;
  final Grip? grip;
  final Hand? hand;
  final ValueChanged<String?> onGripChanged;
  final ValueChanged<Hand> onHandChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      DropdownButtonFormField<String>(
        // Follows the default after a save.
        key: ValueKey(grip?.id),
        isExpanded: true,
        initialValue: grip?.id,
        decoration: const InputDecoration(labelText: 'Grip'),
        items: [
          for (final grip in grips)
            DropdownMenuItem(
              value: grip.id,
              child: Text(grip.name, overflow: TextOverflow.ellipsis),
            ),
        ],
        onChanged: onGripChanged,
      ),
      const SizedBox(height: 12),
      ChoiceSegments<Hand>(
        options: Hand.values,
        label: (hand) => hand.label,
        selected: hand,
        onSelected: onHandChanged,
      ),
    ],
  );
}

/// Says that [max] is stored.
void showSavedMax(ScaffoldMessengerState messenger, Grip grip, GripMax max) =>
    messenger
      ..removeCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Text(
            'Saved: ${grip.name}, ${max.hand.label.toLowerCase()} hand '
            '${formatKg(max.kg)}.',
          ),
        ),
      );

GripMax _newMax(Grip grip, Hand hand, double kg, MaxSource source) => GripMax(
  id: newId(),
  gripId: grip.id,
  hand: hand,
  kg: kg,
  source: source,
  date: DateTime.now(),
);

class _EnterMaxDialog extends ConsumerStatefulWidget {
  const _EnterMaxDialog({required this.grip, required this.hand});

  final Grip grip;
  final Hand hand;

  @override
  ConsumerState<_EnterMaxDialog> createState() => _EnterMaxDialogState();
}

class _EnterMaxDialogState extends ConsumerState<_EnterMaxDialog> {
  final _kg = TextEditingController();

  @override
  void dispose() {
    _kg.dispose();
    super.dispose();
  }

  /// Null until it is a force.
  double? get _enteredKg {
    final kg = double.tryParse(_kg.text.trim().replaceAll(',', '.'));
    return kg != null && kg.isFinite && kg > 0 ? kg : null;
  }

  Future<void> _save(double kg) {
    final messenger = ScaffoldMessenger.of(context);
    final training = ref.read(customTrainingProvider.notifier);
    // Closed first, so a second tap does not save it twice.
    Navigator.pop(context);
    return tryStore(
      messenger,
      () => training.addMax(
        _newMax(widget.grip, widget.hand, kg, MaxSource.entered),
      ),
      action: 'save the max of ${formatKg(kg)}',
    );
  }

  @override
  Widget build(BuildContext context) {
    final current = currentMax(
      watchCustomTraining(ref).maxes,
      widget.grip.id,
      widget.hand,
    );
    return ListenableBuilder(
      listenable: _kg,
      builder: (context, _) {
        final kg = _enteredKg;
        return AlertDialog(
          title: Text('${widget.grip.name} · ${widget.hand.label} hand'),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                controller: _kg,
                autofocus: true,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(labelText: 'Max (kg)'),
              ),
              const SizedBox(height: 12),
              Text(switch ((current, kg)) {
                (null, null) => 'No max yet.',
                (null, final kg?) => 'New max: ${formatKg(kg)}',
                (final current?, null) => 'Now ${formatKg(current.kg)}.',
                (final current?, final kg?) =>
                  '${formatKg(current.kg)} → ${formatKg(kg)}',
              }),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Cancel'),
            ),
            TextButton(
              onPressed: kg == null ? null : () => _save(kg),
              child: const Text('Save Max'),
            ),
          ],
        );
      },
    );
  }
}

/// Measures the peak force of [load], or of the grip and hand the user
/// chooses.
void openPeakForce(
  BuildContext context,
  WidgetRef ref, {
  ({Grip grip, Hand hand})? load,
}) {
  // Without the pull of an earlier test.
  ref.read(gripMaxRecorderProvider.notifier).clear();
  _open<void>(context, _PeakForcePage(load: load));
}

/// Measures the highest force of a pull, saved once confirmed as the max of a
/// hand on a grip.
class _PeakForcePage extends ConsumerStatefulWidget {
  const _PeakForcePage({required this.load});

  /// The grip and hand measured. Null lets the user choose them, before or
  /// after the pull, or measure without any.
  final ({Grip grip, Hand hand})? load;

  @override
  ConsumerState<_PeakForcePage> createState() => _PeakForcePageState();
}

class _PeakForcePageState extends ConsumerState<_PeakForcePage> {
  // The recording starts after the measurement does.
  bool _starting = false;
  // A second tap meanwhile would save it twice.
  bool _saving = false;

  // Chosen by the user. Null follows the latest max.
  String? _gripId;
  Hand? _hand;

  Future<void> _start() async {
    if (!await zeroFirst(context) || !mounted) return;
    final recorder = ref.read(gripMaxRecorderProvider.notifier)..clear();
    setState(() => _starting = true);
    try {
      await recorder.start();
    } finally {
      if (mounted) setState(() => _starting = false);
    }
  }

  Future<void> _use(Grip grip, Hand hand, double kg) async {
    if (_saving) return;
    final messenger = ScaffoldMessenger.of(context);
    final training = ref.read(customTrainingProvider.notifier);
    final max = _newMax(grip, hand, kg, MaxSource.measured);
    Future<bool> store() => tryStore(
      messenger,
      () => training.addMax(max),
      action: 'save the max of ${formatKg(kg)}',
    );
    if (widget.load != null) {
      // Closed first, so a second tap does not save it twice.
      Navigator.pop(context);
      await store();
      return;
    }
    setState(() => _saving = true);
    final stored = await store();
    if (!mounted) return;
    setState(() {
      _saving = false;
      // On to the other hand of the same grip.
      if (stored) _gripId = _hand = null;
    });
    if (!stored) return;
    ref.read(gripMaxRecorderProvider.notifier).clear();
    showSavedMax(messenger, grip, max);
  }

  /// The grip and hand to save the pull as, null until known.
  ({Grip? grip, Hand? hand}) _loadOf(CustomTraining training) =>
      switch (widget.load) {
        final load? => (grip: load.grip, hand: load.hand),
        null => gripAndHandOf(training, _gripId, _hand),
      };

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final recording = ref.watch(gripMaxRecorderProvider);
    final recorder = ref.read(gripMaxRecorderProvider.notifier);
    final measurement = ref.watch(
      progressorProvider.select(
        (state) => (
          isMeasuring: state.measurement.isMeasuring,
          currentKg: state.measurement.currentKg,
        ),
      ),
    );
    final isConnected = watchConnected(ref);
    final thresholdKg = watchHoldThreshold(ref);
    final training = watchCustomTraining(ref);
    final grips = usableGrips(training);
    final fixed = widget.load != null;
    final (:grip, :hand) = _loadOf(training);
    final current = grip == null || hand == null
        ? null
        : currentMax(training.maxes, grip.id, hand);
    final peakKg = recording.bestKg;
    final pulled = peakKg != null && peakKg > thresholdKg;
    final missedRange = recording.missedRange;
    final finished = !recording.recording && recording.elapsedSeconds > 0;
    // Not while it saves either, which clears the pull once stored.
    final start = isConnected && !_starting && !_saving ? _start : null;
    const tall = Size.fromHeight(48);

    return StopOnLeave(
      recording: recording.recording,
      stop: recorder.stop,
      starting: _starting,
      child: DetailPage(
        title: 'Peak force',
        children: [
          if (!isConnected) ...[
            const ConnectCard(),
            const SizedBox(height: 16),
          ],
          TitledCard(
            title: fixed
                ? '${grip!.name} · ${hand!.label} hand'
                : 'Your hardest pull',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (fixed) ...[
                  Text(grip!.details, style: theme.textTheme.bodySmall),
                  const SizedBox(height: 8),
                ],
                Text(
                  'Start, let go until it reads zero, then pull as hard as '
                  'you can. The highest reading until you stop is the '
                  '${fixed ? 'max' : 'peak'}.',
                ),
                const SizedBox(height: 16),
                if (!fixed && grips.isNotEmpty) ...[
                  GripAndHand(
                    grips: grips,
                    grip: grip,
                    hand: hand,
                    onGripChanged: (id) => setState(() => _gripId = id),
                    onHandChanged: (hand) => setState(() => _hand = hand),
                  ),
                  const SizedBox(height: 16),
                ],
                StatRow([
                  StatTile(
                    label: 'Peak',
                    value: peakKg == null ? '—' : formatKg(peakKg),
                    color: pulled ? theme.colorScheme.primary : null,
                  ),
                  if (fixed || grips.isNotEmpty)
                    StatTile(label: 'Current max', value: _formatMax(current)),
                ]),
                const SizedBox(height: 16),
                if (finished && !pulled) ...[
                  Text(
                    'Pull more than ${formatKg(thresholdKg)} to set a max.',
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: theme.colorScheme.error,
                    ),
                  ),
                  const SizedBox(height: 8),
                ],
                Center(
                  child: recording.recording
                      ? FilledButton.icon(
                          onPressed: recorder.stop,
                          icon: const Icon(Icons.stop),
                          label: const ButtonLabel('Stop'),
                          style: FilledButton.styleFrom(minimumSize: tall),
                        )
                      : finished && pulled
                      ? OutlinedButton.icon(
                          onPressed: start,
                          icon: const Icon(Icons.replay),
                          label: const ButtonLabel('Retry'),
                          style: OutlinedButton.styleFrom(minimumSize: tall),
                        )
                      : FilledButton.icon(
                          onPressed: start,
                          icon: const Icon(Icons.fiber_manual_record),
                          label: const ButtonLabel('Start Test'),
                          style: FilledButton.styleFrom(minimumSize: tall),
                        ),
                ),
                if (finished && pulled) ...[
                  const SizedBox(height: 8),
                  if (missedRange != null) ...[
                    OutsideRangeWarning(range: missedRange),
                    const SizedBox(height: 8),
                  ],
                  if (!fixed && grips.isEmpty) ...[
                    Text(
                      'Create a grip to keep it as the max of a hand, for '
                      'custom workouts.',
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    OutlinedButton.icon(
                      onPressed: () => openGripEditor(context),
                      icon: const Icon(Icons.add),
                      label: const Text('New Grip'),
                      style: OutlinedButton.styleFrom(minimumSize: tall),
                    ),
                  ] else ...[
                    if (!fixed) ...[
                      Text(
                        grip == null || hand == null
                            ? 'Choose the grip and hand to save.'
                            : 'Sets the targets of ${grip.name}, '
                                  '${hand.label.toLowerCase()} hand, in custom '
                                  'workouts.',
                        style: theme.textTheme.bodyMedium,
                      ),
                      const SizedBox(height: 8),
                    ],
                    FilledButton.icon(
                      onPressed: grip == null || hand == null || _saving
                          ? null
                          : () => _use(grip, hand, peakKg),
                      icon: const Icon(Icons.check),
                      label: Text('Use ${formatKg(peakKg)}'),
                      style: FilledButton.styleFrom(minimumSize: tall),
                    ),
                  ],
                ],
                const SizedBox(height: 16),
                LiveForceGraph(
                  trace: recording.trace,
                  // A stopped measurement's last reading is not the force now.
                  currentKg: measurement.isMeasuring
                      ? measurement.currentKg
                      : null,
                ),
                if (fixed) ...[
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => Navigator.maybePop(context),
                    child: const Text('Cancel'),
                  ),
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

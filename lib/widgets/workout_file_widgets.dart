import 'dart:convert';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../models/custom_models.dart';
import '../models/workout_file.dart';
import '../providers/custom_provider.dart';
import 'custom_workout_widgets.dart';
import 'grip_widgets.dart';
import 'training_common.dart';

void _show(ScaffoldMessengerState messenger, String message) => messenger
  ..removeCurrentSnackBar()
  ..showSnackBar(SnackBar(content: Text(message)));

/// Shares [template] with its grips as a file. [context] is where the share
/// sheet points on a tablet.
Future<void> exportWorkout(
  BuildContext context,
  WorkoutTemplate template,
  List<Grip> grips,
) async {
  final messenger = ScaffoldMessenger.of(context);
  final slug = template.name
      .toLowerCase()
      .replaceAll(RegExp('[^a-z0-9]+'), '-')
      .replaceAll(RegExp(r'^-+|-+$'), '');
  try {
    await shareFile(
      context,
      utf8.encode(encodeWorkoutFile(template, grips)),
      name: 'crimpdeq-workout${slug.isEmpty ? '' : '-$slug'}.json',
      mimeType: 'application/json',
    );
  } catch (e) {
    _show(messenger, 'Could not export the workout: $e');
  }
}

/// Opens a workout file and shows its workout, to add it.
Future<void> importWorkout(BuildContext context) async {
  final messenger = ScaffoldMessenger.of(context);
  final navigator = Navigator.of(context);
  try {
    final text = await openJsonFile('Crimpdeq workout');
    if (text == null) return;
    final file = decodeWorkoutFile(text);
    if (!navigator.mounted) return;
    await navigator.push(
      MaterialPageRoute<void>(
        builder: (context) => ImportWorkoutPage(file: file),
      ),
    );
  } on FormatException catch (e) {
    _show(messenger, e.message);
  } catch (e) {
    _show(messenger, 'Could not open the workout: $e');
  }
}

/// The workout of a [file] before it is added, with the grips it takes: the
/// user's own, or new ones.
class ImportWorkoutPage extends ConsumerStatefulWidget {
  const ImportWorkoutPage({super.key, required this.file});

  final WorkoutFile file;

  @override
  ConsumerState<ImportWorkoutPage> createState() => _ImportWorkoutPageState();
}

class _ImportWorkoutPageState extends ConsumerState<ImportWorkoutPage> {
  /// The user's grip chosen for each of the file, null to add it. Without
  /// one, the matching grip.
  final _chosen = <String, String?>{};

  // A second tap meanwhile would add it twice.
  bool _adding = false;

  String? _gripFor(Grip grip, List<Grip> own) => _chosen.containsKey(grip.id)
      ? _chosen[grip.id]
      : matchingGrip(grip, own)?.id;

  Future<void> _add(List<Grip> own) async {
    if (_adding) return;
    _adding = true;
    final navigator = Navigator.of(context);
    try {
      final stored = await tryStore(
        ScaffoldMessenger.of(context),
        () => ref.read(customTrainingProvider.notifier).addShared(widget.file, {
          for (final grip in widget.file.grips) grip.id: ?_gripFor(grip, own),
        }),
        action: 'add the workout',
      );
      if (stored && navigator.mounted) navigator.pop();
    } finally {
      _adding = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final (:template, :grips) = widget.file;
    final own = [
      for (final grip in watchCustomTraining(ref).grips)
        if (!grip.archived) grip,
    ];
    return DetailPage(
      title: 'Import workout',
      children: [
        TitledCard(
          title: template.name,
          child: WorkoutTotals(totals: customTotals(template.blocks)),
        ),
        for (final (index, block) in template.blocks.indexed) ...[
          const SizedBox(height: 12),
          TitledCard(
            title:
                'Block ${index + 1} · '
                '${grips.firstWhere((grip) => grip.id == block.gripId).name}',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text('${block.hand.label} hand · ${formatBlock(block)}'),
                Text(formatPlannedTarget(block), style: textTheme.titleMedium),
              ],
            ),
          ),
        ],
        const SizedBox(height: 12),
        TitledCard(
          title: 'Grips',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(
                'Use one of your grips, with its maxes, or add the one of the '
                'workout.',
                style: textTheme.bodySmall,
              ),
              for (final grip in grips) ...[
                const SizedBox(height: 16),
                Text(grip.name, style: textTheme.titleSmall),
                Text(grip.details, style: textTheme.bodySmall),
                const SizedBox(height: 8),
                DropdownButtonFormField<String?>(
                  key: ValueKey((grip.id, own.length)),
                  isExpanded: true,
                  initialValue: _gripFor(grip, own),
                  decoration: const InputDecoration(labelText: 'Use'),
                  items: [
                    const DropdownMenuItem(child: Text('Add as a new grip')),
                    for (final other in own)
                      DropdownMenuItem(
                        value: other.id,
                        child: Text(
                          other.name,
                          overflow: TextOverflow.ellipsis,
                        ),
                      ),
                  ],
                  onChanged: (id) => setState(() => _chosen[grip.id] = id),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        FilledButton.icon(
          onPressed: () => _add(own),
          icon: const Icon(Icons.add),
          label: const Text('Add Workout'),
          style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(48)),
        ),
      ],
    );
  }
}

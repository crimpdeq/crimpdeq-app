import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../analysis/attempts.dart';
import '../models/custom_models.dart';
import '../models/live_models.dart';
import '../models/training_models.dart';
import '../providers/custom_provider.dart';
import '../providers/live_provider.dart';
import 'grip_widgets.dart';
import 'training_common.dart';

/// Opens the attempt at [index] of the finished recording shown, to save it as
/// a max or ignore it.
void openAttempt(BuildContext context, int index) => showModalBottomSheet<void>(
  context: context,
  isScrollControlled: true,
  showDragHandle: true,
  constraints: const BoxConstraints(maxWidth: maxPageWidth),
  builder: (context) => _AttemptSheet(index: index),
);

class _AttemptSheet extends ConsumerStatefulWidget {
  const _AttemptSheet({required this.index});

  final int index;

  @override
  ConsumerState<_AttemptSheet> createState() => _AttemptSheetState();
}

class _AttemptSheetState extends ConsumerState<_AttemptSheet> {
  // Chosen by the user. Null follows the latest max.
  String? _gripId;
  Hand? _hand;

  /// When the attempt was pulled, which its max keeps.
  static DateTime _pulledAt(LiveRecording recording, Attempt attempt) =>
      recording.startedAt.add(
        Duration(milliseconds: (attempt.startSeconds * 1000).round()),
      );

  Future<void> _use(GripMax max, Grip grip) async {
    final messenger = ScaffoldMessenger.of(context);
    final training = ref.read(customTrainingProvider.notifier);
    // Closed first, so a second tap does not save it twice.
    Navigator.pop(context);
    if (await tryStore(
      messenger,
      () => training.addMax(max),
      action: 'save the max of ${formatKg(max.kg)}',
    )) {
      showSavedMax(messenger, grip, max);
    }
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final recording = ref.watch(
      liveRecorderProvider.select((live) => live.current),
    );
    final attempt = recording?.attempts.elementAtOrNull(widget.index);
    // Another recording took its place.
    if (recording == null || attempt == null) return const SizedBox.shrink();
    final ignored = recording.ignored.contains(widget.index);
    final training = watchCustomTraining(ref);
    final grips = usableGrips(training);
    final (:grip, :hand) = gripAndHandOf(training, _gripId, _hand);
    final date = _pulledAt(recording, attempt);
    final current = grip == null || hand == null
        ? null
        : currentMax(training.maxes, grip.id, hand);
    final kg = attempt.peakKg;
    return SafeArea(
      child: SingleChildScrollView(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Attempt ${widget.index + 1} · ${formatKg(kg)}',
              style: textTheme.titleMedium,
            ),
            Text(
              '${formatHeld(attempt.seconds)} · ${formatDate(date)}',
              style: textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            if (grips.isEmpty) ...[
              const Text(
                'Create a grip to keep it as the max of a hand, for custom '
                'workouts.',
              ),
              const SizedBox(height: 12),
              OutlinedButton.icon(
                onPressed: () => openGripEditor(context),
                icon: const Icon(Icons.add),
                label: const Text('New Grip'),
              ),
            ] else ...[
              GripAndHand(
                grips: grips,
                grip: grip,
                hand: hand,
                onGripChanged: (id) => setState(() => _gripId = id),
                onHandChanged: (hand) => setState(() => _hand = hand),
              ),
              const SizedBox(height: 12),
              Text(switch (current) {
                _ when grip == null || hand == null =>
                  'Choose the grip and hand it was pulled with.',
                null => 'New max: ${formatKg(kg)}',
                final current when current.date.isAfter(date) =>
                  'The max of ${formatDay(current.date)}, '
                      '${formatKg(current.kg)}, is later and stays in use. '
                      'This one goes to the history.',
                final current => '${formatKg(current.kg)} → ${formatKg(kg)}',
              }),
              const SizedBox(height: 4),
              Text(
                'Its highest force, for custom workouts. It is not a 5 s '
                'benchmark.',
                style: textTheme.bodySmall,
              ),
              const SizedBox(height: 12),
              FilledButton.icon(
                onPressed: grip == null || hand == null
                    ? null
                    : () => _use(
                        GripMax(
                          id: newId(),
                          gripId: grip.id,
                          hand: hand,
                          kg: kg,
                          source: MaxSource.measured,
                          date: date,
                        ),
                        grip,
                      ),
                icon: const Icon(Icons.check),
                label: const Text('Use as Max'),
                style: FilledButton.styleFrom(
                  minimumSize: const Size.fromHeight(48),
                ),
              ),
            ],
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: () {
                final recorder = ref.read(liveRecorderProvider.notifier);
                tryStore(
                  ScaffoldMessenger.of(context),
                  () => recorder.ignoreAttempt(widget.index, ignored: !ignored),
                  action: ignored ? 'count the attempt' : 'ignore the attempt',
                );
                Navigator.pop(context);
              },
              icon: Icon(ignored ? Icons.undo : Icons.block),
              label: Text(ignored ? 'Count Attempt' : 'Ignore Attempt'),
            ),
          ],
        ),
      ),
    );
  }
}

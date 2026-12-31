import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/backup.dart';
import '../providers/backup_provider.dart';
import '../providers/custom_provider.dart';
import '../providers/theme_mode_provider.dart';
import '../providers/training_provider.dart';
import '../providers/warmup_provider.dart';
import '../providers/workout_feedback_provider.dart';
import 'training_common.dart';

/// The theme, the hold threshold, which every workout and warm-up share, the
/// sounds of a pull off its target, and the backup of the training data.
class SettingsTab extends ConsumerWidget {
  const SettingsTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    final thresholdKg = watchHoldThreshold(ref);
    // A running session keeps the threshold it started with.
    final running =
        ref.watch(workoutProvider.select((workout) => workout.isRunning)) ||
        ref.watch(warmupProvider.select((warmup) => warmup.isRunning));
    return TrainingLogView(
      builder: (context, _) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          TitledCard(
            title: 'Theme',
            child: ChoiceSegments<ThemeMode>(
              options: ThemeMode.values,
              label: (mode) => switch (mode) {
                ThemeMode.system => 'System',
                ThemeMode.light => 'Light',
                ThemeMode.dark => 'Dark',
              },
              selected: ref.watch(themeModeProvider),
              onSelected: ref.read(themeModeProvider.notifier).set,
            ),
          ),
          const SizedBox(height: 16),
          TitledCard(
            title: 'Hold threshold: ${formatKg(thresholdKg)}',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Text(
                  running
                      ? 'Stop the workout or warm-up to change it.'
                      : 'A workout or warm-up hold starts when you pull '
                            'more, and ends a second after the force drops to '
                            'it. Lower it for light targets.',
                  style: textTheme.bodySmall,
                ),
                Slider(
                  value: thresholdKg.clamp(0.5, 10),
                  min: 0.5,
                  max: 10,
                  divisions: 19,
                  label: formatKg(thresholdKg),
                  onChanged: running
                      ? null
                      : ref.read(holdThresholdProvider.notifier).set,
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          const _TargetSoundsCard(),
          const SizedBox(height: 16),
          const _BackupCard(),
        ],
      ),
    );
  }
}

/// Turns the sounds of a pull off its target on, and plays them to learn them.
class _TargetSoundsCard extends ConsumerWidget {
  const _TargetSoundsCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final on = ref.watch(targetSoundsProvider).value ?? false;
    final play = ref.read(workoutFeedbackProvider).play;
    return TitledCard(
      title: 'Target sounds',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('Sound off target'),
            subtitle: const Text(
              'In a workout, when a pull stays above or below its target.',
            ),
            value: on,
            onChanged: ref.read(targetSoundsProvider.notifier).set,
          ),
          if (on) ...[
            const SizedBox(height: 8),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => play(WorkoutCue.aboveTarget),
                    icon: const Icon(Icons.north_east),
                    label: const Text('Above'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: () => play(WorkoutCue.belowTarget),
                    icon: const Icon(Icons.south_east),
                    label: const Text('Below'),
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

/// Exports the training data to a file, and imports one, such as on another
/// device or app.
class _BackupCard extends ConsumerStatefulWidget {
  const _BackupCard();

  @override
  ConsumerState<_BackupCard> createState() => _BackupCardState();
}

class _BackupCardState extends ConsumerState<_BackupCard> {
  bool _importing = false;

  void _show(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text(message)));
  }

  /// [context] is the button's, where the share sheet points on a tablet.
  Future<void> _export(BuildContext context) async {
    final log = await ref.read(trainingLogProvider.future);
    final bodyWeights = await ref.read(bodyWeightsProvider.future);
    final custom = await ref.read(customTrainingProvider.future);
    final now = DateTime.now();
    final json = encodeBackup((
      benchmarks: log.benchmarks,
      workouts: log.workouts,
      readiness: log.readiness,
      bodyWeights: bodyWeights,
      custom: custom,
    ), exportedAt: now);
    try {
      if (!context.mounted) return;
      await shareFile(
        context,
        utf8.encode(json),
        name: 'crimpdeq-backup-${formatFileDate(now)}.json',
        mimeType: 'application/json',
      );
    } catch (e) {
      _show('Could not export the data: $e');
    }
  }

  Future<void> _import() async {
    setState(() => _importing = true);
    try {
      final text = await openJsonFile('Crimpdeq backup');
      if (text == null) return;
      final backup = decodeBackup(text);
      if (!mounted) return;
      final added = await ref.read(importBackupProvider)(backup);
      final total =
          backup.benchmarks.length +
          backup.workouts.length +
          backup.readiness.length +
          backup.bodyWeights.length +
          backup.custom.grips.length +
          backup.custom.maxes.length +
          backup.custom.templates.length +
          backup.custom.sessions.length +
          backup.custom.forceTests.length;
      final present = total - added;
      _show(
        'Imported $added ${added == 1 ? 'entry' : 'entries'}'
        '${present == 0 ? '' : ', $present already here'}.',
      );
    } on FormatException catch (e) {
      _show(e.message);
    } catch (e) {
      _show('Could not import the data: $e');
    } finally {
      if (mounted) setState(() => _importing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Importing during a session would change the log it saves into.
    final running =
        ref.watch(workoutProvider.select((workout) => workout.isRunning)) ||
        ref.watch(warmupProvider.select((warmup) => warmup.isRunning));
    return TitledCard(
      title: 'Your data',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'Export your benchmarks, grips, force tests, workouts, readiness '
            'checks and body weights as a file, to keep it or move it to another device. '
            'Importing one adds what this device does not have yet. Live '
            'recordings export on their own, as CSV.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          Row(
            children: [
              Expanded(
                // Its own context, where the share sheet points on a tablet.
                child: Builder(
                  builder: (context) => OutlinedButton.icon(
                    onPressed: () => _export(context),
                    icon: const Icon(Icons.ios_share),
                    label: const Text('Export'),
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: OutlinedButton.icon(
                  onPressed: _importing || running ? null : _import,
                  icon: const Icon(Icons.file_open_outlined),
                  label: const Text('Import'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

import 'package:flutter/foundation.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../models/backup.dart';
import 'custom_provider.dart';
import 'training_provider.dart';

/// Adds the entries of a backup that this device does not have, all or none.
/// Returns how many it added.
final importBackupProvider = Provider<Future<int> Function(Backup backup)>(
  (ref) => (backup) async {
    final log = ref.read(trainingLogProvider.notifier);
    final weights = ref.read(bodyWeightsProvider.notifier);
    final custom = ref.read(customTrainingProvider.notifier);
    final importedLog = (
      benchmarks: backup.benchmarks,
      workouts: backup.workouts,
      readiness: backup.readiness,
    );
    // Read first, so data that does not load fails before anything is added.
    await ref.read(customTrainingProvider.future);
    var added = 0;
    try {
      added += await log.merge(importedLog);
      added += await weights.merge(backup.bodyWeights);
      // Last, and stored all or none, so it never needs to go back.
      return added + await custom.merge(backup.custom);
    } catch (_) {
      for (final undo in [
        () => log.undoMerge(importedLog),
        () => weights.undoMerge(backup.bodyWeights),
      ]) {
        try {
          await undo();
        } catch (error) {
          // The first failure is the one to report.
          debugPrint('Could not undo the import: $error');
        }
      }
      rethrow;
    }
  },
);

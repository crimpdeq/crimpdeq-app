import 'dart:math';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analysis/attempts.dart';
import '../models/live_models.dart';
import '../providers/live_provider.dart';
import '../providers/progressor_provider.dart';
import '../providers/recordings_provider.dart';
import '../providers/training_provider.dart';
import '../providers/warmup_provider.dart';
import 'app_body.dart';
import 'attempt_widgets.dart';
import 'connection_widgets.dart';
import 'training_charts.dart';
import 'training_common.dart';
import 'zero_widgets.dart';

const _tall = Size.fromHeight(56);

void openLive(BuildContext context) => Navigator.of(context)
    .push(MaterialPageRoute<void>(builder: (context) => const LiveScreen()));

/// The force as it is applied, recorded to export. A recording keeps the
/// screen, and cannot be left by a stray tap or the back gesture.
class LiveScreen extends ConsumerWidget {
  const LiveScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // Also while it starts, which would record out of sight.
    final recording = ref.watch(
      liveRecorderProvider.select((state) => state.recording || state.starting),
    );
    return PopScope(
      canPop: !recording,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        ScaffoldMessenger.of(context)
          ..removeCurrentSnackBar()
          ..showSnackBar(
            const SnackBar(content: Text('Finish the recording to leave.')),
          );
      },
      child: Scaffold(
        appBar: AppBar(title: const Text('Live force')),
        body: const AppBody(child: LiveTab()),
      ),
    );
  }
}

/// The force as it is applied, with its maximum and attempts, recorded until
/// finished, then saved to export.
class LiveTab extends ConsumerStatefulWidget {
  const LiveTab({super.key});

  @override
  ConsumerState<LiveTab> createState() => _LiveTabState();
}

class _LiveTabState extends ConsumerState<LiveTab> {
  final _exportKey = GlobalKey();

  // A long recording takes a moment, in which a second tap would share twice.
  bool _exporting = false;

  /// Starts a recording, null when it cannot start.
  VoidCallback? _start;

  Future<void> _zeroAndStart() async {
    if (await zeroFirst(context)) {
      await ref.read(liveRecorderProvider.notifier).start();
    }
  }

  /// Shares the samples of the finished recording as a CSV file, or downloads
  /// it on the web. Returns whether it did, and says why when it fails.
  Future<bool> _export() async {
    final messenger = ScaffoldMessenger.of(context);
    final notifier = ref.read(liveRecorderProvider.notifier);
    final recording = ref.read(liveRecorderProvider).current!;
    final started = recording.startedAt;
    String two(int value) => value.toString().padLeft(2, '0');
    setState(() => _exporting = true);
    try {
      final csv = await forceCsvBytes(recording.samples);
      final button = _exportKey.currentContext;
      if (button == null || !button.mounted) return false;
      // The share sheet of a tablet points at the button, which may be out of
      // sight when a saved recording is opened.
      await Scrollable.ensureVisible(button);
      if (!button.mounted) return false;
      final exported = await shareFile(
        button,
        csv,
        name:
            'crimpdeq-${formatFileDate(started)}-'
            '${two(started.hour)}${two(started.minute)}${two(started.second)}'
            '.csv',
        mimeType: 'text/csv',
      );
      if (exported) notifier.markExported(recording);
      return exported;
    } catch (e) {
      messenger
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Could not export the recording: $e')),
        );
      return false;
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  /// Runs [replace], which replaces the recording shown. Asks first when it
  /// is neither saved nor exported.
  Future<void> _replace(VoidCallback replace) async {
    final live = ref.read(liveRecorderProvider);
    final current = live.current;
    final unsaved =
        current != null &&
        current.samples.isNotEmpty &&
        current.id == null &&
        !live.exported &&
        // Otherwise it is still being saved.
        (live.saveError != null ||
            _isTemporary(ref.read(recordingsDirectoryProvider)));
    if (unsaved) {
      final choice = await _askToReplace(context);
      if (choice == null || !mounted) return;
      if (choice == _Replaced.export && !await _export()) return;
      if (!mounted) return;
    }
    replace();
  }

  @override
  Widget build(BuildContext context) {
    final live = ref.watch(liveRecorderProvider);
    if (live.recording) {
      return const TimerLayout(child: _LiveRecordingCard());
    }
    final isConnected = watchConnected(ref);
    // One can start while this page opens.
    final training =
        ref.watch(workoutProvider.select((state) => state.isRunning)) ||
        ref.watch(warmupProvider.select((state) => state.isRunning));
    final blocked = training
        ? 'Finish the workout or warm-up to start.'
        : watchStartBlocked(ref);
    final start = _start = blocked == null ? _zeroAndStart : null;
    final current = live.current;
    final saveError = live.saveError;
    final temporary = _isTemporary(ref.watch(recordingsDirectoryProvider));
    final theme = Theme.of(context);
    return ScrollingPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!isConnected) ...[
            const ConnectCard(),
            const SizedBox(height: 16),
          ],
          if (current != null && current.samples.isNotEmpty)
            _RecordingResult(
              recording: current,
              missedRange: live.missedRange,
              exportKey: _exportKey,
              onExport: _exporting ? null : _export,
              // The device can disconnect while it asks.
              onNewRecording: _exporting || start == null
                  ? null
                  : () => _replace(() => _start?.call()),
            )
          else
            TitledCard(
              title: 'Live force',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'See the force as you pull, with the highest one marked. '
                    'Each pull above ${formatKg(watchHoldThreshold(ref))} '
                    'counts as an attempt. Once finished, export every sample '
                    'as CSV.'
                    '${temporary ? ' Only the latest recording is kept, until '
                              'you close this page.' : ''}',
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 16),
                  FilledButton.icon(
                    onPressed: start,
                    icon: const Icon(Icons.play_arrow),
                    label: const Text('Start'),
                    style: FilledButton.styleFrom(minimumSize: _tall),
                  ),
                  if (blocked != null) ...[
                    const SizedBox(height: 8),
                    Text(
                      blocked,
                      style: theme.textTheme.bodyMedium?.copyWith(
                        color: theme.colorScheme.primary,
                      ),
                      textAlign: TextAlign.center,
                    ),
                  ],
                ],
              ),
            ),
          if (temporary &&
              current != null &&
              current.samples.isNotEmpty &&
              !live.exported) ...[
            const SizedBox(height: 8),
            Text(
              'Export the recording to keep it: it is lost once you close '
              'this page.',
              style: theme.textTheme.bodyMedium,
            ),
          ],
          if (saveError != null) ...[
            const SizedBox(height: 8),
            Text(
              'Could not save the recording: $saveError.'
              '${live.exported ? '' : ' Export it to keep it.'}',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.error,
              ),
            ),
          ],
          _SavedRecordings(onReplace: _exporting ? null : _replace),
        ],
      ),
    );
  }
}

String _formatAttempt(Attempt attempt) =>
    '${formatKg(attempt.peakKg)} · ${formatHeld(attempt.seconds)}';

/// The force of the latest seconds, its maximum and the attempt, readable
/// from the hangboard, then the controls. Fills the height, the graph taking
/// what is left.
class _LiveRecordingCard extends ConsumerWidget {
  const _LiveRecordingCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recording = ref.watch(liveRecorderProvider).current!;
    final currentKg = ref.watch(
      progressorProvider.select((state) => state.measurement.currentKg),
    );
    final notifier = ref.read(liveRecorderProvider.notifier);
    final peak = recording.peak;
    final attempt = recording.attempt;
    final last = attempt ?? recording.attempts.lastOrNull;
    final colorScheme = Theme.of(context).colorScheme;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                PhasePill(label: 'Live', color: colorScheme.error),
                const Spacer(),
                Text(
                  formatClock((recording.trace.lastOrNull?.x ?? 0).floor()),
                  style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Expanded(
              child: LiveForceGraph(
                trace: recording.trace,
                currentKg: currentKg,
                peak: peak,
                fill: true,
              ),
            ),
            const SizedBox(height: 16),
            StatRow([
              StatTile(
                label: 'Max',
                value: peak == null ? '—' : formatKg(peak.y),
              ),
              StatTile(
                label: attempt != null
                    ? 'Attempt ${recording.attempts.length + 1}'
                    : last != null
                    ? 'Attempt ${recording.attempts.length}'
                    : 'Attempts',
                value: last == null ? '—' : _formatAttempt(last),
                color: attempt == null ? null : gainColor(context),
              ),
            ]),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton.icon(
                    onPressed: notifier.resetPeak,
                    icon: const Icon(Icons.restart_alt),
                    label: const Text('Reset Max'),
                    style: OutlinedButton.styleFrom(minimumSize: _tall),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: FilledButton.icon(
                    onPressed: notifier.finish,
                    icon: const Icon(Icons.stop),
                    label: const Text('Finish'),
                    style: FilledButton.styleFrom(minimumSize: _tall),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

/// A finished recording: its force, maximum, attempts and length, to export.
class _RecordingResult extends StatelessWidget {
  const _RecordingResult({
    required this.recording,
    required this.missedRange,
    required this.exportKey,
    required this.onExport,
    required this.onNewRecording,
  });

  /// Finished, with samples.
  final LiveRecording recording;

  /// The calibrated range, when the maximum is outside it.
  final ({double min, double max})? missedRange;

  /// Of the export button, where the share sheet points on a tablet.
  final Key exportKey;

  /// Null while it exports.
  final VoidCallback? onExport;

  /// Null when a recording cannot start.
  final VoidCallback? onNewRecording;

  @override
  Widget build(BuildContext context) {
    final peak = recording.peak;
    final samples = recording.samples;
    return TitledCard(
      title: 'Recording',
      trailing: Text(
        formatDate(recording.startedAt),
        style: Theme.of(context).textTheme.bodySmall,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          StatRow([
            StatTile(
              label: 'Max',
              value: peak == null ? '—' : formatKg(peak.y),
            ),
            StatTile(
              label: 'Duration',
              value: formatDuration(samples.last.timestampSec.round()),
            ),
            StatTile(label: 'Samples', value: '${samples.length}'),
          ]),
          if (missedRange case final range?) ...[
            const SizedBox(height: 8),
            OutsideRangeWarning(range: range),
          ],
          const SizedBox(height: 16),
          RecordedForceGraph(trace: recording.trace, peak: peak),
          if (recording.attempts.isNotEmpty) ...[
            const SizedBox(height: 16),
            _AttemptsTable(
              attempts: recording.attempts,
              ignored: recording.ignored,
              thresholdKg: recording.thresholdKg,
            ),
          ],
          const SizedBox(height: 16),
          FilledButton.icon(
            key: exportKey,
            onPressed: onExport,
            icon: const Icon(Icons.ios_share),
            label: const Text('Export CSV'),
            style: FilledButton.styleFrom(minimumSize: _tall),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: onNewRecording,
            icon: const Icon(Icons.play_arrow),
            label: const Text('New Recording'),
            style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
          ),
        ],
      ),
    );
  }
}

/// Whether finished recordings stay only until the page closes, as on the
/// web, which does not save them.
bool _isTemporary(AsyncValue<Object?> directory) =>
    directory is AsyncData && directory.value == null;

/// What to do with a recording that another one would replace.
enum _Replaced { export, discard }

/// Asks what to do with a recording that is not saved or exported before
/// another one replaces it. Null keeps it.
Future<_Replaced?> _askToReplace(BuildContext context) => showDialog<_Replaced>(
  context: context,
  builder: (context) => AlertDialog(
    title: const Text('Replace the recording?'),
    content: const Text(
      'It is not saved or exported, so its samples would be lost.',
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, _Replaced.discard),
        child: const Text('Discard'),
      ),
      TextButton(
        onPressed: () => Navigator.pop(context, _Replaced.export),
        child: const Text('Export CSV'),
      ),
    ],
  ),
);

/// Each attempt's start, time above the threshold and highest force, with
/// the best and average of those not ignored. An attempt opens to save it as a
/// max or ignore it.
class _AttemptsTable extends StatelessWidget {
  const _AttemptsTable({
    required this.attempts,
    required this.ignored,
    required this.thresholdKg,
  });

  /// At least one.
  final List<Attempt> attempts;

  /// Indexes of the ones left out.
  final Set<int> ignored;
  final double thresholdKg;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final peaksKg = [
      for (final (index, attempt) in attempts.indexed)
        if (!ignored.contains(index)) attempt.peakKg,
    ];
    final bestKg = peaksKg.isEmpty ? null : peaksKg.reduce(max);
    final averageKg = peaksKg.isEmpty
        ? null
        : peaksKg.reduce((a, b) => a + b) / peaksKg.length;
    TableRow row(List<String> cells, {TextStyle? style, VoidCallback? onTap}) =>
        TableRow(
          children: [
            for (final (column, cell) in cells.indexed)
              TableRowInkWell(
                onTap: onTap,
                child: Padding(
                  padding: EdgeInsets.symmetric(
                    // High enough to tap.
                    vertical: onTap == null ? 4 : 10,
                  ),
                  child: Text(
                    cell,
                    style: style,
                    textAlign: column == 0 ? TextAlign.start : TextAlign.end,
                  ),
                ),
              ),
          ],
        );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        StatRow([
          StatTile(label: 'Attempts', value: '${peaksKg.length}'),
          StatTile(
            label: 'Best',
            value: bestKg == null ? '—' : formatKg(bestKg),
          ),
          StatTile(
            label: 'Average',
            value: averageKg == null ? '—' : formatKg(averageKg),
          ),
        ]),
        const SizedBox(height: 4),
        Text(
          'Pulls above ${formatKg(thresholdKg)}: the time above it and the '
          'highest force. Tap one to use it as a max, or to ignore it.',
          style: textTheme.bodySmall,
        ),
        const SizedBox(height: 8),
        Table(
          children: [
            row(['', 'Start', 'Time', 'Max'], style: textTheme.bodySmall),
            for (final (index, attempt) in attempts.indexed)
              row(
                [
                  '#${index + 1}',
                  formatClock(attempt.startSeconds.floor()),
                  formatHeld(attempt.seconds),
                  formatKg(attempt.peakKg),
                ],
                onTap: () => openAttempt(context, index),
                style: ignored.contains(index)
                    ? textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.onSurfaceVariant,
                        decoration: TextDecoration.lineThrough,
                      )
                    : attempt.peakKg == bestKg
                    ? textTheme.bodyMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: gainColor(context),
                      )
                    : textTheme.bodyMedium,
              ),
          ],
        ),
      ],
    );
  }
}

/// The recordings kept on the device, to open or delete. Nothing on the
/// web, which does not keep them.
class _SavedRecordings extends ConsumerWidget {
  const _SavedRecordings({required this.onReplace});

  /// Runs what replaces the recording shown, once it may. Null while that one
  /// exports.
  final void Function(VoidCallback replace)? onReplace;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final saved = ref.watch(savedRecordingsProvider);
    final live = ref.watch(liveRecorderProvider);
    final notifier = ref.read(liveRecorderProvider.notifier);
    final onReplace = this.onReplace;
    final textTheme = Theme.of(context).textTheme;
    final unreadable = saved.hasValue
        ? ref.read(savedRecordingsProvider.notifier).unreadable
        : 0;
    return switch (saved) {
      AsyncData(value: final saved) when saved.isNotEmpty || unreadable > 0 =>
        Padding(
          padding: const EdgeInsets.only(top: 16),
          child: TitledCard(
            title: 'Saved recordings',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (unreadable > 0)
                  Text(
                    unreadable == 1
                        ? '1 recording is damaged and is not shown. Its files '
                              'stay on this device.'
                        : '$unreadable recordings are damaged and are not shown. '
                              'Their files stay on this device.',
                    style: textTheme.bodySmall,
                  ),
                for (final recording in saved)
                  ListTile(
                    contentPadding: EdgeInsets.zero,
                    selected: live.current?.id == recording.id,
                    title: Text(formatDate(recording.startedAt)),
                    subtitle: Text(
                      '${formatDuration(recording.seconds.round())} · '
                      'Max ${switch (recording.peak) {
                        final peak? => formatKg(peak.y),
                        null => '—',
                      }}',
                    ),
                    onTap: live.starting || onReplace == null
                        ? null
                        : () => onReplace(
                            () => _open(context, notifier, recording),
                          ),
                    trailing: IconButton(
                      tooltip: 'Delete recording',
                      icon: const Icon(Icons.delete_outline),
                      onPressed: () async {
                        if (await confirm(
                          context,
                          title: 'Delete the recording?',
                          content:
                              '${formatDate(recording.startedAt)}, '
                              '${formatDuration(recording.seconds.round())}. '
                              'Its samples cannot be exported after.',
                          action: 'Delete',
                        )) {
                          await notifier.delete(recording);
                        }
                      },
                    ),
                  ),
              ],
            ),
          ),
        ),
      AsyncError(:final error) => Padding(
        padding: const EdgeInsets.only(top: 16),
        child: Text(
          'Could not load the saved recordings: $error',
          style: textTheme.bodyMedium?.copyWith(
            color: Theme.of(context).colorScheme.error,
          ),
        ),
      ),
      _ => const SizedBox.shrink(),
    };
  }

  Future<void> _open(
    BuildContext context,
    LiveRecorder notifier,
    SavedRecording recording,
  ) async {
    final messenger = ScaffoldMessenger.of(context);
    try {
      await notifier.open(recording);
    } catch (e) {
      messenger
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Could not open the recording: $e')),
        );
    }
  }
}

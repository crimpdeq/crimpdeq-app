import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../analysis/force_trace.dart';
import '../providers/live_provider.dart';
import '../providers/progressor_provider.dart';
import '../providers/training_provider.dart';
import '../providers/warmup_provider.dart';
import 'connection_widgets.dart';
import 'training_charts.dart';
import 'training_common.dart';

const _tall = Size.fromHeight(56);

/// The force as it is applied, with its maximum, recorded until finished,
/// then exported as CSV.
class LiveTab extends ConsumerWidget {
  const LiveTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recording = ref.watch(liveRecorderProvider);
    if (recording.recording) {
      return const TimerLayout(child: _LiveRecordingCard());
    }
    final isConnected = watchConnected(ref);
    // The app bar opens this page during a workout or warm-up too.
    final training =
        ref.watch(workoutProvider.select((state) => state.isRunning)) ||
        ref.watch(warmupProvider.select((state) => state.isRunning));
    final blocked = training
        ? 'Finish the workout or warm-up to start.'
        : watchStartBlocked(ref);
    final start = blocked == null
        ? ref.read(liveRecorderProvider.notifier).start
        : null;
    final finished = recording.samples.isNotEmpty;
    final textTheme = Theme.of(context).textTheme;
    return ScrollingPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!isConnected) ...[
            const ConnectCard(),
            const SizedBox(height: 16),
          ],
          if (finished)
            _RecordingResult(recording: recording, onNewRecording: start)
          else
            TitledCard(
              title: 'Live force',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    'See the force as you pull, with the highest one marked. '
                    'Once started, tare the Crimpdeq unloaded. Once finished, '
                    'export every sample as CSV.',
                    style: textTheme.bodySmall,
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
                      style: textTheme.bodyMedium?.copyWith(
                        color: Theme.of(context).colorScheme.primary,
                      ),
                      textAlign: TextAlign.center,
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

/// The force of the latest seconds and its maximum, readable from the
/// hangboard, then the controls. Fills the height, the graph taking what is
/// left.
class _LiveRecordingCard extends ConsumerWidget {
  const _LiveRecordingCard();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recording = ref.watch(liveRecorderProvider);
    final currentKg = ref.watch(
      progressorProvider.select((state) => state.measurement.currentKg),
    );
    final notifier = ref.read(liveRecorderProvider.notifier);
    final peak = recording.peak;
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
                trace: ForceTrace.latestWindow(recording.trace),
                currentKg: currentKg,
                peak: peak,
                fill: true,
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                Expanded(
                  child: StatTile(
                    label: 'Max',
                    value: peak == null ? '—' : formatKg(peak.y),
                  ),
                ),
                OutlinedButton.icon(
                  onPressed: notifier.resetPeak,
                  icon: const Icon(Icons.restart_alt),
                  label: const Text('Reset Max'),
                  style: OutlinedButton.styleFrom(
                    minimumSize: const Size(0, 48),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            FilledButton.icon(
              onPressed: notifier.finish,
              icon: const Icon(Icons.stop),
              label: const Text('Finish'),
              style: FilledButton.styleFrom(minimumSize: _tall),
            ),
          ],
        ),
      ),
    );
  }
}

/// A finished recording: its force, maximum and length, to export.
class _RecordingResult extends StatelessWidget {
  const _RecordingResult({
    required this.recording,
    required this.onNewRecording,
  });

  /// Finished, with samples.
  final LiveRecording recording;

  /// Null when a recording cannot start.
  final VoidCallback? onNewRecording;

  @override
  Widget build(BuildContext context) {
    final peak = recording.peak;
    final samples = recording.samples;
    return TitledCard(
      title: 'Recording',
      trailing: Text(
        formatDate(recording.startedAt!),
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
          const SizedBox(height: 16),
          RecordedForceGraph(trace: recording.trace, peak: peak),
          const SizedBox(height: 16),
          // Its own context, where the share sheet points on a tablet.
          Builder(
            builder: (context) => FilledButton.icon(
              onPressed: () => _export(context),
              icon: const Icon(Icons.ios_share),
              label: const Text('Export CSV'),
              style: FilledButton.styleFrom(minimumSize: _tall),
            ),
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

  /// Shares the samples as a CSV file, or downloads it on the web.
  Future<void> _export(BuildContext context) async {
    final messenger = ScaffoldMessenger.of(context);
    final box = context.findRenderObject() as RenderBox?;
    final started = recording.startedAt!;
    String two(int value) => value.toString().padLeft(2, '0');
    final name =
        'crimpdeq-${started.year}-${two(started.month)}-${two(started.day)}-'
        '${two(started.hour)}${two(started.minute)}${two(started.second)}.csv';
    try {
      await SharePlus.instance.share(
        ShareParams(
          files: [
            XFile.fromData(
              utf8.encode(forceCsv(recording.samples)),
              mimeType: 'text/csv',
              name: name,
            ),
          ],
          fileNameOverrides: [name],
          sharePositionOrigin: box == null
              ? null
              : box.localToGlobal(Offset.zero) & box.size,
        ),
      );
    } catch (e) {
      messenger
        ..removeCurrentSnackBar()
        ..showSnackBar(
          SnackBar(content: Text('Could not export the recording: $e')),
        );
    }
  }
}

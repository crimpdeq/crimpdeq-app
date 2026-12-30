import 'dart:typed_data';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../analysis/hold_tracker.dart';
import '../analysis/opengrips_curve.dart';
import '../models/training_models.dart';
import '../providers/navigation_provider.dart';
import '../providers/progressor_provider.dart';
import '../providers/training_provider.dart';
import '../providers/warmup_provider.dart';
import '../providers/workout_feedback_provider.dart';
import 'connection_widgets.dart';

String formatKg(double kg) {
  final text = kg.toStringAsFixed(1);
  // A reading just below zero, such as after a tare, would show as "-0.0".
  return '${text == '-0.0' ? '0.0' : text} kg';
}

/// [forceKg] as a share of [bodyKg]: "64% BW".
String formatBodyWeightShare(double forceKg, double bodyKg) =>
    '${(forceKg / bodyKg * 100).round()}% BW';

String formatClock(int seconds) =>
    '${(seconds ~/ 60).toString().padLeft(2, '0')}:'
    '${(seconds % 60).toString().padLeft(2, '0')}';

/// A hold's time as shown, in tenths: whole seconds would show a short hold
/// as "0 s", and one precision keeps a column of holds alike.
double shownHeldSeconds(double seconds) => (seconds * 10).round() / 10;

/// "0.4 s", "7.5 s" or "46.3 s".
String formatHeld(double seconds) =>
    '${shownHeldSeconds(seconds).toStringAsFixed(1)} s';

/// Seconds as OpenGrips shows hang durations: "45 s" or "1:05".
String formatDuration(int seconds) => seconds < 60
    ? '$seconds s'
    : '${seconds ~/ 60}:${(seconds % 60).toString().padLeft(2, '0')}';

const _weekdays = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
const _months = [
  'Jan',
  'Feb',
  'Mar',
  'Apr',
  'May',
  'Jun',
  'Jul',
  'Aug',
  'Sep',
  'Oct',
  'Nov',
  'Dec',
];

/// "Oct".
String formatMonth(DateTime date) => _months[date.toLocal().month - 1];

/// "27 Oct".
String formatDayMonth(DateTime date) {
  final local = date.toLocal();
  return '${local.day} ${_months[local.month - 1]}';
}

/// "27 Oct 2026".
String formatDay(DateTime date) =>
    '${formatDayMonth(date)} ${date.toLocal().year}';

/// "Tue 27 Oct · 07:20".
String formatDate(DateTime date) {
  final local = date.toLocal();
  return '${_weekdays[local.weekday - 1]} ${local.day} '
      '${_months[local.month - 1]} · '
      '${local.hour.toString().padLeft(2, '0')}:'
      '${local.minute.toString().padLeft(2, '0')}';
}

/// Isometric workload, force times time held: "1240 kg·s".
String formatWorkload(double kgS) => '${kgS.round()} kg·s';

/// A change with its sign, or a dash without a value.
String formatDelta(double? value, String unit, {int digits = 1}) =>
    value == null
    ? '—'
    : '${value > 0 ? '+' : ''}${value.toStringAsFixed(digits)} $unit';

/// [light] in the light theme, where the bright [dark] one lacks contrast.
Color _themed(
  BuildContext context, {
  required Color dark,
  required Color light,
}) => Theme.of(context).brightness == Brightness.light ? light : dark;

/// Colors of a change, like OpenGrips: green above the target or the previous
/// result, red below, and neutral without a change.
Color gainColor(BuildContext context) => _themed(
  context,
  dark: const Color(0xFF10B981),
  light: const Color(0xFF047857),
);
Color lossColor(BuildContext context) => _themed(
  context,
  dark: const Color(0xFFF43F5E),
  light: const Color(0xFFE11D48),
);

/// Colors that tell the hands apart, away from the gain and loss colors.
Color handColor(BuildContext context, Hand hand) => switch (hand) {
  Hand.left => _themed(
    context,
    dark: const Color(0xFF818CF8),
    light: const Color(0xFF4F46E5),
  ),
  Hand.right => _themed(
    context,
    dark: const Color(0xFFFB923C),
    light: const Color(0xFFC2410C),
  ),
};

/// Color of the highest force, on the graph and its label.
Color peakColor(BuildContext context) => _themed(
  context,
  dark: const Color(0xFFF97316),
  light: const Color(0xFFC2410C),
);

/// Color of a hold against its target: neutral within
/// [repToleranceSeconds], which counts as on target.
Color? holdDeltaColor(BuildContext context, double seconds) =>
    seconds.abs() <= repToleranceSeconds ? null : deltaColor(context, seconds);

Color? deltaColor(BuildContext context, double? value) =>
    value == null || value.abs() < 0.05
    ? null
    : value > 0
    ? gainColor(context)
    : lossColor(context);

/// Widest training page, so a desktop window does not stretch the controls.
const maxPageWidth = 760.0;

/// Builds a training page once the log is loaded.
class TrainingLogView extends ConsumerWidget {
  const TrainingLogView({super.key, required this.builder});

  final Widget Function(BuildContext context, TrainingLog log) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return switch (ref.watch(trainingLogProvider)) {
      AsyncData(value: final log) => ScrollingPage(
        child: builder(context, log),
      ),
      AsyncError(:final error) => Center(
        child: Text('Could not load the training log: $error'),
      ),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }
}

/// A page that scrolls, centered up to [maxPageWidth].
class ScrollingPage extends StatelessWidget {
  const ScrollingPage({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    // The top padding keeps the floating label of a leading field visible.
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 4, bottom: 16),
      child: Center(
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: maxPageWidth),
          child: child,
        ),
      ),
    );
  }
}

/// A page opened over the training pages, which scrolls.
class DetailPage extends StatelessWidget {
  const DetailPage({
    super.key,
    required this.title,
    required this.children,
    this.actions = const [],
  });

  final String title;
  final List<Widget> actions;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(title), actions: actions),
      body: SafeArea(
        top: false,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: SizedBox.expand(
            child: ScrollingPage(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [const SizedBox(height: 8), ...children],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// A running timer: the whole height, so its controls stay on screen, or
/// scrolling when its content does not fit, such as with large text.
class TimerLayout extends StatelessWidget {
  const TimerLayout({super.key, required this.child});

  /// Fills the height it is given.
  final Widget child;

  @override
  Widget build(BuildContext context) {
    // The padding inside the remaining height, which a padding around it
    // would push below the screen.
    return CustomScrollView(
      slivers: [
        SliverFillRemaining(
          hasScrollBody: false,
          child: Padding(
            padding: const EdgeInsets.only(top: 4, bottom: 16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: maxPageWidth),
                child: child,
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class TitledCard extends StatelessWidget {
  const TitledCard({
    super.key,
    required this.title,
    required this.child,
    this.trailing,
  });

  final String title;
  final Widget child;

  /// Beside the title, such as an info button.
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                ),
                ?trailing,
              ],
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      ),
    );
  }
}

/// A rep's time held against its target, from the time as shown, in the
/// colors of a hold.
class HeldDelta extends StatelessWidget {
  const HeldDelta(this.seconds, {super.key});

  final double seconds;

  @override
  Widget build(BuildContext context) => Text(
    formatDelta(seconds, 's'),
    style: TextStyle(color: holdDeltaColor(context, seconds)),
  );
}

/// A labeled value, such as a workout result.
class StatTile extends StatelessWidget {
  const StatTile({
    super.key,
    required this.label,
    required this.value,
    this.color,
  });

  final String label;
  final String value;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: textTheme.bodySmall),
        FittedBox(
          fit: BoxFit.scaleDown,
          alignment: Alignment.centerLeft,
          child: Text(
            value,
            style: textTheme.titleMedium?.copyWith(
              fontWeight: FontWeight.w800,
              color: color,
            ),
          ),
        ),
      ],
    );
  }
}

/// Stat tiles sharing a row evenly.
class StatRow extends StatelessWidget {
  const StatRow(this.tiles, {super.key});

  final List<StatTile> tiles;

  @override
  Widget build(BuildContext context) {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [for (final tile in tiles) Expanded(child: tile)],
    );
  }
}

/// One bar per rep target, filled by the share of it held: in [color], green
/// once the target is reached. Reps without a time yet stay empty.
class RepBars extends StatelessWidget {
  const RepBars({
    super.key,
    required this.targets,
    required this.actual,
    required this.color,
  });

  final List<int> targets;
  final List<double> actual;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final track = Theme.of(context).colorScheme.outlineVariant;
    return Row(
      children: [
        for (final (rep, target) in targets.indexed) ...[
          // Narrower between the many reps a custom set can have.
          if (rep > 0) SizedBox(width: targets.length > 30 ? 1 : 4),
          Expanded(
            child: Tooltip(
              message: switch (actual.elementAtOrNull(rep)) {
                null => 'Rep ${rep + 1}: $target s target',
                final seconds =>
                  'Rep ${rep + 1}: ${formatHeld(seconds)} of $target s',
              },
              child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: ((actual.elementAtOrNull(rep) ?? 0) / target).clamp(
                    0,
                    1,
                  ),
                  minHeight: 6,
                  backgroundColor: track,
                  color: (actual.elementAtOrNull(rep) ?? 0) >= target
                      ? gainColor(context)
                      : color,
                ),
              ),
            ),
          ),
        ],
      ],
    );
  }
}

/// Tool and hand selection, without the hand when [onHandChanged] is null.
/// A null tool stands for every tool, and nothing is selected before a
/// first choice.
class ToolAndHand extends StatelessWidget {
  const ToolAndHand({
    super.key,
    required this.tools,
    required this.tool,
    required this.onToolChanged,
    this.hand,
    this.onHandChanged,
  });

  final List<String?> tools;
  final String? tool;
  final ValueChanged<String?> onToolChanged;
  final Hand? hand;
  final ValueChanged<Hand>? onHandChanged;

  @override
  Widget build(BuildContext context) {
    final onHandChanged = this.onHandChanged;
    final tool = this.tool;
    final hand = this.hand;
    // Nothing selected before a first choice, except "All tools".
    final toolSelected = tool != null || tools.contains(null);
    return Row(
      children: [
        Expanded(
          flex: tools.length,
          child: SegmentedButton<String?>(
            segments: [
              for (final tool in tools)
                ButtonSegment(value: tool, label: Text(tool ?? 'All')),
            ],
            selected: {if (toolSelected) tool},
            emptySelectionAllowed: !toolSelected,
            showSelectedIcon: false,
            onSelectionChanged: (selection) {
              if (selection.isNotEmpty) onToolChanged(selection.single);
            },
          ),
        ),
        if (onHandChanged != null) ...[
          const SizedBox(width: 12),
          Expanded(
            flex: Hand.values.length,
            child: SegmentedButton<Hand>(
              segments: [
                for (final hand in Hand.values)
                  ButtonSegment(value: hand, label: Text(hand.label)),
              ],
              selected: {?hand},
              emptySelectionAllowed: hand == null,
              showSelectedIcon: false,
              onSelectionChanged: (selection) {
                if (selection.isNotEmpty) onHandChanged(selection.single);
              },
            ),
          ),
        ],
      ],
    );
  }
}

/// What the workout timer shows of the current rep, or of the next one during
/// a rest.
typedef TimerView = ({
  /// Where the rep is in the workout.
  String position,

  /// The hand and the custom grip, null for an OpenGrips workout.
  ({String name, String details})? grip,

  /// Who pulls next, when the hands or grips change.
  String? puller,

  /// The instructions while holding and during a rest.
  String holding,
  String next,

  /// The rep just done, short of its target, to hold again.
  ({int rep, String message})? redo,

  /// Null without a target.
  double? targetKg,
  CurveSection section,

  /// Of the reps shown together: their targets, and the times of those done.
  List<int> targets,
  List<double> actual,
});

/// Why a workout or warm-up cannot start on the device, null when it can.
String? watchStartBlocked(WidgetRef ref) {
  if (!watchConnected(ref)) return 'Connect your Crimpdeq to start.';
  if (ref.watch(
    benchmarkRecorderProvider.select((recording) => recording.recording),
  )) {
    return 'Finish the benchmark pull to start.';
  }
  return null;
}

/// In place of the force graph of a running workout or warm-up while the
/// Crimpdeq is disconnected: the rests go on, and the holds wait for it.
class LostConnection extends StatelessWidget {
  const LostConnection({super.key});

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return SingleChildScrollView(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'The Crimpdeq disconnected. The rests go on, and the holds count '
            'again once it reconnects.',
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.error,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
          const ConnectCard(),
        ],
      ),
    );
  }
}

/// Whether the device measures but sends no samples.
bool watchStalled(WidgetRef ref) =>
    ref.watch(progressorProvider.select((state) => state.measurement.stalled));

/// Says that the device sends no samples though connected, with a button that
/// starts it again. The session goes on with the next samples.
class StalledForce extends ConsumerWidget {
  const StalledForce({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          'No force readings from the Crimpdeq. Pulls count again once they '
          'are back.',
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.error,
          ),
          textAlign: TextAlign.center,
        ),
        const SizedBox(height: 8),
        FilledButton.icon(
          onPressed: ref.read(progressorProvider.notifier).startMeasurement,
          icon: const Icon(Icons.refresh),
          label: const Text('Restart Readings'),
        ),
      ],
    );
  }
}

/// [date] for a file name: "2026-12-15".
String formatFileDate(DateTime date) =>
    '${date.year}-${date.month.toString().padLeft(2, '0')}-'
    '${date.day.toString().padLeft(2, '0')}';

/// Shares [bytes] as the file [name] through the share sheet, or downloads it
/// in a browser that cannot share files. [context] is where the sheet points
/// on a tablet.
Future<void> shareFile(
  BuildContext context,
  Uint8List bytes, {
  required String name,
  required String mimeType,
}) {
  final box = context.findRenderObject() as RenderBox?;
  return SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: mimeType, name: name)],
      fileNameOverrides: [name],
      sharePositionOrigin: box == null
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    ),
  );
}

/// Whether a device is connected, which measuring needs.
bool watchConnected(WidgetRef ref) => ref.watch(
  progressorProvider.select((state) => state.connection.isConnected),
);

/// The force a hold counts above, the default while it loads.
double watchHoldThreshold(WidgetRef ref) =>
    ref.watch(holdThresholdProvider).value ?? HoldTracker.defaultThresholdKg;

/// Tares the Crimpdeq, unloaded, so the forces start from zero. Off during a
/// counting hold or a max test, whose load a tare would zero.
class TareButton extends ConsumerWidget {
  const TareButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    // The flag outlives its hold, so it counts only in the hold phase.
    final holding =
        ref.watch(
          workoutProvider.select(
            (workout) => workout.phase == WorkoutPhase.hold && workout.holding,
          ),
        ) ||
        ref.watch(
          warmupProvider.select(
            (warmup) => warmup.phase == WorkoutPhase.hold && warmup.holding,
          ),
        ) ||
        ref.watch(
          gripMaxRecorderProvider.select((recording) => recording.recording),
        );
    return OutlinedButton.icon(
      onPressed: watchConnected(ref) && !holding
          ? ref.read(progressorProvider.notifier).tareScale
          : null,
      icon: const Icon(Icons.adjust),
      label: const Text('Tare'),
      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
    );
  }
}

/// Asks for the benchmark that sets a workout's or warm-up's forces.
class RecordBenchmark extends ConsumerWidget {
  const RecordBenchmark({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(message),
        const SizedBox(height: 12),
        FilledButton.icon(
          onPressed: () => ref
              .read(trainingPageProvider.notifier)
              .open(TrainingPage.benchmarks),
          icon: const Icon(Icons.emoji_events_outlined),
          label: const Text('Record a Benchmark'),
        ),
      ],
    );
  }
}

class MuteButton extends ConsumerWidget {
  const MuteButton({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final muted = ref.watch(soundsMutedProvider).value ?? false;
    return IconButton(
      tooltip: muted ? 'Unmute sounds' : 'Mute sounds',
      onPressed: ref.read(soundsMutedProvider.notifier).toggle,
      icon: Icon(muted ? Icons.volume_off : Icons.volume_up),
    );
  }
}

/// A timer's phase, such as a hold or a rest, in its color.
class PhasePill extends StatelessWidget {
  const PhasePill({super.key, required this.label, required this.color});

  final String label;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 4),
      decoration: BoxDecoration(
        color: color.withValues(alpha: 0.18),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: color),
      ),
      child: Text(
        label.toUpperCase(),
        style: Theme.of(context).textTheme.labelLarge?.copyWith(
          color: color,
          fontWeight: FontWeight.w800,
          letterSpacing: 1.2,
        ),
      ),
    );
  }
}

/// Asks before an action that cannot be undone, such as a deletion.
Future<bool> confirm(
  BuildContext context, {
  required String title,
  required String content,
  required String action,
}) async =>
    await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(title),
        content: Text(content),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: Text(action),
          ),
        ],
      ),
    ) ??
    false;

/// Runs [store], and says when it fails to [action], such as with a full
/// storage. Returns whether it stored.
Future<bool> tryStore(
  ScaffoldMessengerState messenger,
  Future<void> Function() store, {
  required String action,
}) async {
  try {
    await store();
    return true;
  } catch (e) {
    messenger
      ..removeCurrentSnackBar()
      ..showSnackBar(SnackBar(content: Text('Could not $action: $e.')));
    return false;
  }
}

/// Opens a dialog that explains a page, so the page keeps only the controls.
class InfoButton extends StatelessWidget {
  const InfoButton({super.key, required this.title, required this.content});

  final String title;
  final String content;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      icon: const Icon(Icons.info_outline),
      tooltip: title,
      visualDensity: VisualDensity.compact,
      onPressed: () => showDialog<void>(
        context: context,
        builder: (context) => AlertDialog(
          title: Text(title),
          content: SingleChildScrollView(child: Text(content)),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context),
              child: const Text('Close'),
            ),
          ],
        ),
      ),
    );
  }
}

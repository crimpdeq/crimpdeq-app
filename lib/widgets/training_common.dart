import 'dart:math';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:share_plus/share_plus.dart';

import '../analysis/force_target.dart';
import '../analysis/hold_tracker.dart';
import '../analysis/opengrips_curve.dart';
import '../models/training_models.dart';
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

/// "13.3 kg", or "10.0–12.0 kg" for a range.
String formatTarget(ForceTarget target) => target.kg == null
    ? '${target.minKg.toStringAsFixed(1)}–${formatKg(target.maxKg)}'
    : formatKg(target.kg!);

/// [forceKg] as a share of [bodyKg]: "64% BW".
String formatBodyWeightShare(double forceKg, double bodyKg) =>
    '${(forceKg / bodyKg * 100).round()}% BW';

String formatClock(int seconds) =>
    '${(seconds ~/ 60).toString().padLeft(2, '0')}:'
    '${(seconds % 60).toString().padLeft(2, '0')}';

/// A hold's time as shown, in tenths: whole seconds would show a short hold
/// as "0 s", and one precision keeps a column of holds alike.
double shownHeldSeconds(double seconds) => (seconds * 10).round() / 10;

/// What the force curve expects of a first hold at the mean force of a
/// workout, beside its planned target.
String formatExpectedHold(double forceKg, int seconds) =>
    'At ${formatKg(forceKg)}, the force curve expects a first hold of '
    '$seconds s.';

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
  const TrainingLogView({
    super.key,
    this.buildsPage = false,
    required this.builder,
  });

  /// Whether [builder] returns the whole page, such as one with an action,
  /// instead of the content of one that scrolls.
  final bool buildsPage;

  final Widget Function(BuildContext context, TrainingLog log) builder;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    return switch (ref.watch(trainingLogProvider)) {
      AsyncData(value: final log) =>
        buildsPage
            ? builder(context, log)
            : ScrollingPage(child: builder(context, log)),
      AsyncError(:final error) => Center(
        child: Text('Could not load the training log: $error'),
      ),
      _ => const Center(child: CircularProgressIndicator()),
    };
  }
}

/// A page that scrolls, centered up to [maxPageWidth], above its [action],
/// which stays in sight.
class ScrollingPage extends StatelessWidget {
  const ScrollingPage({super.key, this.action, required this.child});

  final Widget? action;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final action = this.action;
    return Column(
      children: [
        Expanded(
          // The top padding keeps the floating label of a leading field
          // visible.
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(top: 4, bottom: 16),
            child: Center(
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: maxPageWidth),
                child: child,
              ),
            ),
          ),
        ),
        if (action != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: maxPageWidth),
              child: action,
            ),
          ),
      ],
    );
  }
}

/// A page like [ScrollingPage] with a [header] and a list under it, of which
/// only the items in sight are built, since a log grows without end.
class ScrollingListPage extends StatelessWidget {
  const ScrollingListPage({
    super.key,
    required this.header,
    required this.itemCount,
    required this.itemBuilder,
  });

  final List<Widget> header;
  final int itemCount;
  final IndexedWidgetBuilder itemBuilder;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final side = max(0.0, (constraints.maxWidth - maxPageWidth) / 2);
      return CustomScrollView(
        slivers: [
          SliverPadding(
            padding: EdgeInsets.fromLTRB(side, 4, side, 0),
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: header,
              ),
            ),
          ),
          SliverPadding(
            padding: EdgeInsets.fromLTRB(side, 0, side, 28),
            sliver: SliverList.separated(
              itemCount: itemCount,
              itemBuilder: itemBuilder,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
            ),
          ),
        ],
      );
    },
  );
}

/// Tares and starts a workout or warm-up, under the reason it cannot start
/// yet when [blocked].
class StartBar extends StatelessWidget {
  const StartBar({
    super.key,
    required this.label,
    required this.blocked,
    required this.onStart,
  });

  final String label;
  final String? blocked;
  final VoidCallback onStart;

  @override
  Widget build(BuildContext context) {
    final blocked = this.blocked;
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (blocked != null) ...[
          Text(
            blocked,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.primary,
            ),
            textAlign: TextAlign.center,
          ),
          const SizedBox(height: 8),
        ],
        TareAnd(
          FilledButton.icon(
            onPressed: blocked == null ? onStart : null,
            icon: const Icon(Icons.play_arrow),
            label: ButtonLabel(label),
            style: FilledButton.styleFrom(minimumSize: const Size(0, 48)),
          ),
        ),
      ],
    );
  }
}

/// The tare button beside the [button] that starts, since a pull is tared
/// first.
class TareAnd extends StatelessWidget {
  const TareAnd(this.button, {super.key});

  final Widget button;

  @override
  Widget build(BuildContext context) => Row(
    children: [
      const TareButton(),
      const SizedBox(width: 8),
      Expanded(child: button),
    ],
  );
}

/// A button's label on one line, smaller when the text size makes it wider
/// than the button.
class ButtonLabel extends StatelessWidget {
  const ButtonLabel(this.label, {super.key});

  final String label;

  @override
  Widget build(BuildContext context) =>
      FittedBox(fit: BoxFit.scaleDown, child: Text(label));
}

/// A card that opens a page, with a stripe of [color] on its left.
class StripedCard extends StatelessWidget {
  const StripedCard({
    super.key,
    required this.color,
    required this.onTap,
    required this.child,
  });

  final Color color;
  final VoidCallback onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    clipBehavior: Clip.antiAlias,
    child: InkWell(
      onTap: onTap,
      child: Container(
        decoration: BoxDecoration(
          border: Border(left: BorderSide(color: color, width: 5)),
        ),
        padding: const EdgeInsets.fromLTRB(14, 12, 8, 14),
        child: child,
      ),
    ),
  );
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

/// The width of [label] on one line, by default at the text size set on the
/// device.
double labelWidth(
  BuildContext context,
  String label,
  TextStyle? style, {
  TextScaler? textScaler,
}) {
  final painter = TextPainter(
    text: TextSpan(
      text: label,
      style: DefaultTextStyle.of(context).style
          .merge(style)
          .copyWith(
            fontWeight: MediaQuery.boldTextOf(context) ? FontWeight.bold : null,
          ),
    ),
    textDirection: Directionality.of(context),
    textScaler: textScaler ?? MediaQuery.textScalerOf(context),
  )..layout();
  final width = painter.width;
  painter.dispose();
  return width;
}

/// Stat tiles sharing a row evenly, or more rows of fewer when a label would
/// wrap.
class StatRow extends StatelessWidget {
  const StatRow(this.tiles, {super.key});

  final List<StatTile> tiles;

  static const _spacing = 8.0;

  @override
  Widget build(BuildContext context) {
    // Two always fit. A timer's row also lays out without a width, which a
    // layout builder cannot.
    if (tiles.length <= 2) return _rows(tiles.length);
    final style = Theme.of(context).textTheme.bodySmall;
    final widest = tiles
        .map((tile) => labelWidth(context, tile.label, style))
        .reduce(max);
    return LayoutBuilder(
      builder: (context, constraints) => _rows(
        [tiles.length, (tiles.length / 2).ceil()].firstWhere(
          (columns) =>
              widest <=
              (constraints.maxWidth - _spacing * (columns - 1)) / columns,
          orElse: () => 2,
        ),
      ),
    );
  }

  Widget _rows(int columns) => Column(
    spacing: _spacing,
    children: [
      for (var first = 0; first < tiles.length; first += columns)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: _spacing,
          children: [
            // The last row keeps the columns.
            for (var i = first; i < first + columns; i++)
              Expanded(child: tiles.elementAtOrNull(i) ?? const SizedBox()),
          ],
        ),
    ],
  );
}

/// A small note under each tile of a [StatRow] of two.
class StatRowNotes extends StatelessWidget {
  const StatRowNotes(this.notes, {super.key});

  final List<String> notes;

  @override
  Widget build(BuildContext context) => Row(
    crossAxisAlignment: CrossAxisAlignment.start,
    spacing: StatRow._spacing,
    children: [
      for (final note in notes)
        Expanded(
          child: Text(note, style: Theme.of(context).textTheme.bodySmall),
        ),
    ],
  );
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

/// One of [options], side by side, or stacked when a word of a label would
/// break. A null [selected] is an option only when [options] has it.
class ChoiceSegments<T> extends StatelessWidget {
  const ChoiceSegments({
    super.key,
    required this.options,
    required this.label,
    required this.selected,
    required this.onSelected,
    this.enabled,
    this.tooltip,
  });

  final List<T> options;
  final String Function(T option) label;
  final T? selected;

  /// Null while the choice cannot change.
  final ValueChanged<T>? onSelected;

  /// Every option without it.
  final bool Function(T option)? enabled;
  final String Function(T option)? tooltip;

  /// Beside a segment's label, at most.
  static const _padding = 24;

  /// Whether every word of [labels] fits a segment of [width].
  static bool fits(
    BuildContext context,
    Iterable<String> labels,
    double width,
  ) {
    final style = Theme.of(context).textTheme.labelLarge;
    return labels
        .expand((label) => label.split(' '))
        .every((word) => labelWidth(context, word, style) + _padding <= width);
  }

  @override
  Widget build(BuildContext context) {
    final onSelected = this.onSelected;
    final selected = {
      for (final option in options)
        if (option == this.selected) option,
    };
    return LayoutBuilder(
      builder: (context, constraints) {
        final sideBySide = fits(
          context,
          options.map(label),
          constraints.maxWidth / options.length,
        );
        return SegmentedButton<T>(
          segments: [
            for (final option in options)
              ButtonSegment(
                value: option,
                label: Text(label(option), textAlign: TextAlign.center),
                enabled: enabled?.call(option) ?? true,
                tooltip: tooltip?.call(option),
              ),
          ],
          selected: selected,
          emptySelectionAllowed: selected.isEmpty,
          showSelectedIcon: false,
          direction: sideBySide ? Axis.horizontal : Axis.vertical,
          // The default, a stadium, would round a stack into an oval.
          style: sideBySide
              ? null
              : SegmentedButton.styleFrom(
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(20),
                  ),
                ),
          onSelectionChanged: onSelected == null
              ? null
              : (selection) {
                  if (selection.isNotEmpty) onSelected(selection.single);
                },
        );
      },
    );
  }
}

/// Tool and hand selection, without the hand when [onHandChanged] is null,
/// and the hand under the tool when their labels do not fit side by side.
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

  static const _spacing = 12.0;

  static String _toolLabel(String? tool) => tool ?? 'All';

  @override
  Widget build(BuildContext context) {
    final onHandChanged = this.onHandChanged;
    final toolSegments = ChoiceSegments<String?>(
      options: tools,
      label: _toolLabel,
      selected: tool,
      onSelected: onToolChanged,
    );
    if (onHandChanged == null) return toolSegments;
    final handSegments = ChoiceSegments<Hand>(
      options: Hand.values,
      label: (hand) => hand.label,
      selected: hand,
      onSelected: onHandChanged,
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        final sideBySide = ChoiceSegments.fits(
          context,
          [
            ...tools.map(_toolLabel),
            for (final hand in Hand.values) hand.label,
          ],
          (constraints.maxWidth - _spacing) /
              (tools.length + Hand.values.length),
        );
        return sideBySide
            ? Row(
                spacing: _spacing,
                children: [
                  Expanded(flex: tools.length, child: toolSegments),
                  Expanded(flex: Hand.values.length, child: handSegments),
                ],
              )
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: _spacing,
                children: [toolSegments, handSegments],
              );
      },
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

  /// The rep after a rest.
  String next,

  /// The rep just done, short of its target, to hold again.
  ({int rep, String message})? redo,

  /// The time held on the target in the set just done, null without one.
  String? inRange,

  /// Null without a target.
  ForceTarget? target,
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
/// on a tablet. Returns false when the user closed the sheet instead.
Future<bool> shareFile(
  BuildContext context,
  Uint8List bytes, {
  required String name,
  required String mimeType,
}) async {
  final box = context.findRenderObject() as RenderBox?;
  final result = await SharePlus.instance.share(
    ShareParams(
      files: [XFile.fromData(bytes, mimeType: mimeType, name: name)],
      fileNameOverrides: [name],
      sharePositionOrigin: box == null
          ? null
          : box.localToGlobal(Offset.zero) & box.size,
    ),
  );
  // Where the choice is unknown, such as for a download, it counts as shared.
  return result.status != ShareResultStatus.dismissed;
}

/// The text of a JSON file that the user picks, null without one. [label] is
/// what the file dialog of a desktop calls it.
Future<String?> openJsonFile(String label) async {
  // Android lists only the files whose type it knows to be JSON, which a
  // download or a chat app may not, so it lists every file.
  final file = await openFile(
    acceptedTypeGroups: [
      if (kIsWeb || defaultTargetPlatform != TargetPlatform.android)
        XTypeGroup(
          label: label,
          extensions: const ['json'],
          uniformTypeIdentifiers: const ['public.json'],
        ),
    ],
  );
  return file?.readAsString();
}

/// The weaker hand as a share of the stronger one, such as "Left hand: 82% of
/// the right", and how far apart they were measured when that is long.
class ComparedHands extends StatelessWidget {
  const ComparedHands({super.key, required this.left, required this.right});

  final HandForce left;
  final HandForce right;

  /// The strength of a hand can change in more days than these.
  static const _farApartDays = 28;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    final (:weaker, :percent, :daysApart) = compareHands(left, right);
    final other = weaker == Hand.left ? Hand.right : Hand.left;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          percent == 100
              ? 'Both hands pull the same.'
              : '${weaker.label} hand: $percent% of the '
                    '${other.label.toLowerCase()}',
          style: textTheme.titleSmall,
        ),
        if (daysApart > _farApartDays)
          Text(
            'Measured $daysApart days apart, so they may not compare.',
            style: textTheme.bodySmall,
          ),
      ],
    );
  }
}

/// Warns that the device extrapolated a result: it is outside the calibrated
/// [range] in kg.
class OutsideRangeWarning extends StatelessWidget {
  const OutsideRangeWarning({super.key, required this.range});

  final ({double min, double max}) range;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Text(
      'Outside the calibrated range (${range.min.toStringAsFixed(1)} to '
      '${range.max.toStringAsFixed(1)} kg), so it may be wrong. Add a '
      'calibration point near this force in Device tools.',
      style: theme.textTheme.bodyMedium?.copyWith(
        color: theme.colorScheme.error,
      ),
    );
  }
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

/// Runs [start], then shows the timer of the workout or warm-up it started:
/// it awaits the device, during which another page can be opened.
Future<void> startTimer(
  BuildContext context,
  Future<void> Function() start,
) async {
  final navigator = Navigator.of(context);
  final container = ProviderScope.containerOf(context, listen: false);
  await start();
  final running =
      container.read(workoutProvider).isRunning ||
      container.read(warmupProvider).isRunning;
  if (running && navigator.mounted) {
    navigator.popUntil((route) => route.isFirst);
  }
}

/// Stops the pull that [recorder] records when the user leaves the page, which
/// waits for one that is [starting]: it would record out of sight.
class StopOnLeave extends ConsumerWidget {
  const StopOnLeave({
    super.key,
    required this.recorder,
    required this.starting,
    required this.child,
  });

  final NotifierProvider<BenchmarkRecorder, BenchmarkRecording> recorder;
  final bool starting;
  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final recording = ref.watch(
      recorder.select((recording) => recording.recording),
    );
    return PopScope(
      canPop: !recording && !starting,
      onPopInvokedWithResult: (didPop, _) async {
        if (didPop || starting) return;
        final route = ModalRoute.of(context);
        await ref.read(recorder.notifier).stop();
        // Unless a second back gesture closed it meanwhile.
        if (context.mounted && (route?.isCurrent ?? false)) {
          Navigator.pop(context);
        }
      },
      child: child,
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

/// What a workout or warm-up waits for, as its [PhasePill] says: the pull, its
/// end, or the end of the rest, which is the time to get ready for the [first]
/// hold.
String timerLabel(
  WorkoutPhase phase, {
  required bool pulling,
  bool first = false,
}) => phase != WorkoutPhase.hold
    ? (first ? 'Ready' : 'Rest')
    : pulling
    ? 'Pull'
    : 'Ready';

/// The color of a [timerLabel] and its clock.
Color timerColor(
  BuildContext context,
  WorkoutPhase phase, {
  required bool pulling,
}) => phase != WorkoutPhase.hold
    ? Theme.of(context).colorScheme.primary
    : pulling
    ? gainColor(context)
    : Theme.of(context).colorScheme.onSurface;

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

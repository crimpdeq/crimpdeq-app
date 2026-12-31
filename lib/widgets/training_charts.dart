import 'dart:math';

import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analysis/force_target.dart';
import '../analysis/force_trace.dart';
import '../analysis/opengrips_curve.dart';
import '../models/training_models.dart';
import 'training_common.dart';

/// OpenGrips colors of the curve sections.
const sectionColors = {
  CurveSection.endurance: Color(0xFF22C55E),
  CurveSection.strengthEndurance: Color(0xFF3B82F6),
  CurveSection.strength: Color(0xFFEAB308),
  CurveSection.powerStrength: Color(0xFFF97316),
  CurveSection.power: Color(0xFFEF4444),
};

/// A section's color for text, darker on a light background, where yellow and
/// orange lack contrast.
Color sectionTextColor(BuildContext context, CurveSection section) {
  final color = sectionColors[section]!;
  return Theme.of(context).brightness == Brightness.light
      ? Color.lerp(color, Colors.black, 0.3)!
      : color;
}

const _workoutColor = Color(0xFFF97316);

const _hiddenTitles = AxisTitles(sideTitles: SideTitles(showTitles: false));

String _whole(double value) => '${value.round()}';

/// Labels of the left axis, or of the bottom one, under the [name] of the
/// axis with its unit: beside each label the unit would wrap with large text.
/// Fractional bounds would overlap the interval labels, so they are labeled
/// only when [minIncluded] or [maxIncluded].
AxisTitles _titles(
  BuildContext context, {
  String? name,
  String Function(double value) label = _whole,
  bool left = false,
  double? interval,
  bool minIncluded = true,
  bool maxIncluded = true,
}) {
  final style = Theme.of(context).textTheme.bodySmall?.copyWith(fontSize: 10);
  final textScaler = MediaQuery.textScalerOf(context);
  return AxisTitles(
    axisNameWidget: name == null ? null : Text(name, style: style),
    axisNameSize: textScaler.scale(16),
    sideTitles: SideTitles(
      showTitles: true,
      // Three digits wide, or a line high, and the space to the chart.
      reservedSize: textScaler.scale(left ? 24 : 14) + 8,
      interval: interval,
      minIncluded: minIncluded,
      maxIncluded: maxIncluded,
      // Kept inside the chart, so the labels at the ends are not cut.
      getTitlesWidget: (value, meta) => SideTitleWidget(
        meta: meta,
        fitInside: SideTitleFitInsideData.fromTitleMeta(meta),
        child: Text(label(value), style: style),
      ),
    ),
  );
}

AxisTitles _repTitles(BuildContext context) => _titles(
  context,
  name: 'Rep',
  interval: 1,
  minIncluded: false,
  maxIncluded: false,
);

/// The bottom of a force graph up to [maxY]: zero, or a little under a
/// reading below it, such as before a tare, so its line stays in sight.
double _forceMinY(Iterable<FlSpot> trace, double maxY) {
  final lowestKg = trace.fold(0.0, (lowest, spot) => min(lowest, spot.y));
  return lowestKg < 0 ? lowestKg - maxY * 0.02 : 0;
}

/// A time axis up to [maxSeconds], labeled alike along it: in seconds within
/// a minute, otherwise "0:05".
AxisTitles _timeTitles(
  BuildContext context,
  double maxSeconds, {
  required double interval,
  bool minIncluded = true,
}) => _titles(
  context,
  name: maxSeconds < 60 ? 'Time (s)' : 'Time (min:s)',
  label: maxSeconds < 60
      ? _whole
      : (seconds) {
          final whole = seconds.round();
          return '${whole ~/ 60}:${(whole % 60).toString().padLeft(2, '0')}';
        },
  interval: interval,
  minIncluded: minIncluded,
  maxIncluded: false,
);

FlGridData _grid(ColorScheme colorScheme, {double? xInterval}) => FlGridData(
  verticalInterval: xInterval,
  getDrawingHorizontalLine: (_) => FlLine(
    color: colorScheme.outlineVariant.withValues(alpha: 0.5),
    strokeWidth: 1,
  ),
  getDrawingVerticalLine: (_) => FlLine(
    color: colorScheme.outlineVariant.withValues(alpha: 0.35),
    strokeWidth: 1,
  ),
);

LineTooltipItem _tooltip(BuildContext context, String text) => LineTooltipItem(
  text,
  TextStyle(
    color: Theme.of(context).colorScheme.onSurface,
    fontWeight: FontWeight.w600,
    fontSize: 11,
  ),
);

/// Room beside the first and last reps, in reps, so their labels center
/// under them instead of shifting inside the chart.
const _repPadding = 0.4;

/// How far a graph goes above its highest force, with room for the label of
/// [_peakLine].
const _peakHeadroom = 1.2;

/// The highest force: a line across with its value.
HorizontalLine _peakLine(BuildContext context, FlSpot peak) => HorizontalLine(
  y: peak.y,
  color: peakColor(context),
  strokeWidth: 1.5,
  dashArray: [6, 4],
  label: HorizontalLineLabel(
    show: true,
    alignment: Alignment.topLeft,
    style: Theme.of(context).textTheme.labelMedium
        ?.copyWith(color: peakColor(context), fontWeight: FontWeight.w700),
    labelResolver: (_) => 'Max ${formatKg(peak.y)}',
  ),
);

/// A dot where the highest force was.
LineChartBarData _peakDot(BuildContext context, FlSpot peak) =>
    LineChartBarData(
      spots: [peak],
      color: Colors.transparent,
      barWidth: 0,
      dotData: FlDotData(
        getDotPainter: (spot, percent, bar, index) => FlDotCirclePainter(
          radius: 5,
          color: peakColor(context),
          strokeWidth: 1.5,
          strokeColor: Colors.white,
        ),
      ),
    );

List<FlSpot> _repSpots(List<num> seconds) => [
  for (final (rep, value) in seconds.indexed) FlSpot(rep + 1, value.toDouble()),
];

class _Legend extends StatelessWidget {
  const _Legend(this.entries);

  final List<(Color, String)> entries;

  @override
  Widget build(BuildContext context) {
    return Wrap(
      alignment: WrapAlignment.center,
      spacing: 16,
      children: [
        for (final (color, label) in entries)
          Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(Icons.circle, size: 10, color: color),
              const SizedBox(width: 4),
              Flexible(
                child: Text(
                  label,
                  style: Theme.of(context).textTheme.bodySmall,
                ),
              ),
            ],
          ),
      ],
    );
  }
}

/// The forecast of each rep's target, in the section's color.
class TargetWorkoutGraph extends StatelessWidget {
  const TargetWorkoutGraph({
    super.key,
    required this.targets,
    required this.section,
  });

  final List<int> targets;
  final CurveSection section;

  @override
  Widget build(BuildContext context) {
    final color = sectionColors[section]!;
    return Column(
      children: [
        SizedBox(
          height: 180,
          child: LineChart(
            duration: Duration.zero,
            LineChartData(
              minX: 1 - _repPadding,
              maxX: max(targets.length, 2) + _repPadding,
              minY: 0,
              maxY: max(targets.reduce(max), 50).toDouble(),
              lineBarsData: [
                LineChartBarData(
                  spots: _repSpots(targets),
                  color: color,
                  barWidth: 2.5,
                  dashArray: [8, 6],
                  belowBarData: BarAreaData(
                    show: true,
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        color.withValues(alpha: 0.22),
                        color.withValues(alpha: 0.07),
                      ],
                    ),
                  ),
                ),
              ],
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  fitInsideHorizontally: true,
                  fitInsideVertically: true,
                  getTooltipItems: (spots) => [
                    for (final spot in spots)
                      _tooltip(
                        context,
                        'Rep ${spot.x.round()}: ${spot.y.round()} s',
                      ),
                  ],
                ),
              ),
              titlesData: FlTitlesData(
                topTitles: _hiddenTitles,
                rightTitles: _hiddenTitles,
                leftTitles: _titles(
                  context,
                  name: 'Hold (s)',
                  left: true,
                  maxIncluded: false,
                ),
                bottomTitles: _repTitles(context),
              ),
              gridData: _grid(Theme.of(context).colorScheme),
              borderData: FlBorderData(show: false),
            ),
          ),
        ),
        _Legend([(color, 'Forecasted')]),
      ],
    );
  }
}

/// Lowest height of a filling live graph, with its legend, to show it.
const _minFillChartHeight = 120.0;

/// The force of the latest [ForceTrace.windowSeconds] over the time since
/// the start, the newest at the right, under the current force, centered. With
/// a [target], also its force, in green when on
/// target, its band and the threshold that starts the hold. With a [peak],
/// also the highest force. While the device sends no samples, it says so
/// instead: the force now is unknown.
class LiveForceGraph extends ConsumerWidget {
  const LiveForceGraph({
    super.key,
    required this.trace,
    required this.currentKg,
    this.target,
    this.peak,
    this.fill = false,
  });

  final List<FlSpot> trace;

  /// Null without a reading.
  final double? currentKg;

  /// Its threshold is null when a pull does not have to pass it.
  final ({ForceTarget force, double? thresholdKg, CurveSection section})?
  target;

  /// The highest force and when, which may be before the window.
  final FlSpot? peak;

  /// Takes the height left, such as by a timer that fits the screen, instead
  /// of a fixed one, and tares beside the force: elsewhere that is beside the
  /// button that starts.
  final bool fill;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    if (watchStalled(ref)) {
      return fill
          ? const SingleChildScrollView(child: StalledForce())
          : const StalledForce();
    }
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final target = this.target;
    final currentKg = this.currentKg;
    final peak = this.peak;
    final targetColor = target == null ? null : sectionColors[target.section]!;
    // The window ends at the newest point, so it scrolls with the force.
    final maxX = max(
      ForceTrace.windowSeconds.toDouble(),
      trace.lastOrNull?.x ?? 0,
    );
    final peakKg = trace.fold(
      peak?.y ?? 0.0,
      (highest, spot) => max(highest, spot.y),
    );
    final thresholdKg = target?.thresholdKg;
    final legend = target == null
        ? null
        : _Legend([
            (colorScheme.primary, 'Force'),
            (targetColor!, 'Target ${formatTarget(target.force)}'),
            if (thresholdKg != null)
              (
                targetColor.withValues(alpha: 0.7),
                '${formatKg(thresholdKg)}: timer starts',
              ),
          ]);
    final onTarget =
        target != null && currentKg != null && target.force.contains(currentKg);
    final targetKg = target?.force.kg;
    final highestKg = targetKg ?? target?.force.maxKg ?? 8;
    final maxY = max(highestKg * 1.25, peakKg * _peakHeadroom);
    final minY = _forceMinY(trace, maxY);
    final chart = LineChart(
      duration: Duration.zero,
      LineChartData(
        minX: maxX - ForceTrace.windowSeconds,
        maxX: maxX,
        minY: minY,
        maxY: maxY,
        clipData: const FlClipData.all(),
        rangeAnnotations: RangeAnnotations(
          horizontalRangeAnnotations: [
            if (target != null)
              HorizontalRangeAnnotation(
                y1: target.force.minKg,
                y2: target.force.maxKg,
                color: targetColor!.withValues(alpha: 0.18),
              ),
          ],
        ),
        lineBarsData: [
          LineChartBarData(
            spots: trace,
            color: colorScheme.primary,
            barWidth: 2.5,
            dotData: const FlDotData(show: false),
            belowBarData: BarAreaData(
              show: true,
              color: colorScheme.primary.withValues(alpha: 0.12),
            ),
          ),
          if (peak != null) _peakDot(context, peak),
        ],
        extraLinesData: ExtraLinesData(
          horizontalLines: [
            if (peak != null) _peakLine(context, peak),
            if (targetKg != null)
              HorizontalLine(y: targetKg, color: targetColor, strokeWidth: 2),
            if (thresholdKg != null)
              HorizontalLine(
                y: thresholdKg,
                color: targetColor!.withValues(alpha: 0.7),
                strokeWidth: 1.5,
                dashArray: [6, 4],
              ),
          ],
        ),
        lineTouchData: const LineTouchData(enabled: false),
        titlesData: FlTitlesData(
          topTitles: _hiddenTitles,
          rightTitles: _hiddenTitles,
          leftTitles: _titles(
            context,
            name: 'Force (kg)',
            left: true,
            // Not the bottom under zero, which is no round force.
            minIncluded: minY == 0,
            maxIncluded: false,
          ),
          // The time since the pull or workout started.
          bottomTitles: _timeTitles(
            context,
            maxX,
            interval: 5,
            minIncluded: false,
          ),
        ),
        gridData: _grid(colorScheme),
        borderData: FlBorderData(show: false),
      ),
    );
    return Column(
      children: [
        Row(
          children: [
            const Spacer(),
            Text(
              currentKg == null ? '—' : formatKg(currentKg),
              style: textTheme.headlineMedium?.copyWith(
                fontWeight: FontWeight.w800,
                color: onTarget ? gainColor(context) : null,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
            Expanded(
              child: fill
                  ? const Align(
                      alignment: Alignment.centerRight,
                      child: FittedBox(
                        fit: BoxFit.scaleDown,
                        child: TareButton(),
                      ),
                    )
                  : const SizedBox(),
            ),
          ],
        ),
        const SizedBox(height: 8),
        if (fill)
          // Without the height to read it, such as with large text, the
          // graph gives way to the controls.
          Expanded(
            child: _HiddenUnder(
              minHeight: _minFillChartHeight,
              child: Column(
                children: [
                  Expanded(child: chart),
                  ?legend,
                ],
              ),
            ),
          )
        else ...[
          SizedBox(height: 200, child: chart),
          ?legend,
        ],
      ],
    );
  }
}

/// A finished recording's force over its whole length, with its [peak].
class RecordedForceGraph extends StatelessWidget {
  const RecordedForceGraph({
    super.key,
    required this.trace,
    required this.peak,
  });

  /// At least one point.
  final List<FlSpot> trace;

  /// Null when reset after the last sample.
  final FlSpot? peak;

  /// Whole seconds between the time labels, for at most six of them.
  static double _timeInterval(double seconds) => [
    1,
    2,
    5,
    10,
    15,
    30,
    60,
    120,
    300,
    600,
    1800,
  ].firstWhere((step) => seconds / step <= 6, orElse: () => 3600).toDouble();

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final peak = this.peak;
    final maxX = max(trace.last.x, 1.0);
    final highestKg = trace.fold(
      peak?.y ?? 0.0,
      (highest, spot) => max(highest, spot.y),
    );
    final maxY = max(8.0, highestKg * _peakHeadroom);
    final minY = _forceMinY(trace, maxY);
    return SizedBox(
      height: 220,
      child: LineChart(
        duration: Duration.zero,
        LineChartData(
          minX: 0,
          maxX: maxX,
          minY: minY,
          maxY: maxY,
          clipData: const FlClipData.all(),
          lineBarsData: [
            LineChartBarData(
              spots: trace,
              color: colorScheme.primary,
              barWidth: 2,
              dotData: const FlDotData(show: false),
              belowBarData: BarAreaData(
                show: true,
                color: colorScheme.primary.withValues(alpha: 0.12),
              ),
            ),
            if (peak != null) _peakDot(context, peak),
          ],
          extraLinesData: ExtraLinesData(
            horizontalLines: [if (peak != null) _peakLine(context, peak)],
          ),
          lineTouchData: LineTouchData(
            touchTooltipData: LineTouchTooltipData(
              fitInsideHorizontally: true,
              fitInsideVertically: true,
              getTooltipItems: (spots) => [
                for (final spot in spots)
                  spot.barIndex == 0
                      ? _tooltip(
                          context,
                          '${formatKg(spot.y)}\n'
                          '${spot.x.toStringAsFixed(1)} s',
                        )
                      : null,
              ],
            ),
          ),
          titlesData: FlTitlesData(
            topTitles: _hiddenTitles,
            rightTitles: _hiddenTitles,
            leftTitles: _titles(
              context,
              name: 'Force (kg)',
              left: true,
              minIncluded: minY == 0,
              maxIncluded: false,
            ),
            bottomTitles: _timeTitles(
              context,
              maxX,
              interval: _timeInterval(maxX),
            ),
          ),
          gridData: _grid(colorScheme),
          borderData: FlBorderData(show: false),
        ),
      ),
    );
  }
}

/// [child] in the height it is given, or nothing under [minHeight]. It asks
/// for no height, so a layout that fills the screen, or scrolls when it
/// cannot, gives it only what is left.
class _HiddenUnder extends SingleChildRenderObjectWidget {
  const _HiddenUnder({required this.minHeight, required super.child});

  final double minHeight;

  @override
  RenderObject createRenderObject(BuildContext context) =>
      _RenderHiddenUnder(minHeight);

  @override
  void updateRenderObject(
    BuildContext context,
    _RenderHiddenUnder renderObject,
  ) => renderObject.minHeight = minHeight;
}

class _RenderHiddenUnder extends RenderProxyBox {
  _RenderHiddenUnder(this._minHeight);

  double _minHeight;
  set minHeight(double value) {
    if (value == _minHeight) return;
    _minHeight = value;
    markNeedsLayout();
  }

  bool get _shown => constraints.maxHeight >= _minHeight;

  @override
  double computeMinIntrinsicHeight(double width) => 0;

  @override
  double computeMaxIntrinsicHeight(double width) => 0;

  @override
  void performLayout() {
    if (_shown) {
      child!.layout(constraints, parentUsesSize: true);
      size = child!.size;
    } else {
      size = constraints.smallest;
    }
  }

  @override
  void paint(PaintingContext context, Offset offset) {
    if (_shown) super.paint(context, offset);
  }

  @override
  bool hitTestChildren(BoxHitTestResult result, {required Offset position}) =>
      _shown && super.hitTestChildren(result, position: position);

  @override
  void visitChildrenForSemantics(RenderObjectVisitor visitor) {
    if (_shown) super.visitChildrenForSemantics(visitor);
  }
}

/// Past workouts by force and first hold, against the ideal force curve.
/// With a [section], also its force range and the target force.
class ForceCurveGraph extends StatelessWidget {
  const ForceCurveGraph({
    super.key,
    required this.benchmarkKg,
    required this.workouts,
    this.section,
    this.targetForceKg,
  });

  final double benchmarkKg;
  final List<CurvePoint> workouts;
  final CurveSection? section;
  final double? targetForceKg;

  @override
  Widget build(BuildContext context) {
    // Neutral, apart from the section colors, such as Power's red.
    final idealCurveColor = Theme.of(context).colorScheme.onSurface
        .withValues(alpha: 0.6);
    final section = this.section;
    final targetForceKg = this.targetForceKg;
    final floorKg = curveFloorKg(benchmarkKg);
    final axisKg = forceAxisKg(benchmarkKg, [
      for (final workout in workouts) workout.forceKg,
    ]);
    final sectionKg = section?.rangeKg(benchmarkKg);
    final maxSeconds = [
      CurveSection.endurance.firstRepSeconds.toDouble(),
      for (final workout in workouts) workout.firstHangSeconds,
    ].reduce(max);
    final idealCurve = [
      for (var seconds = 5; seconds <= maxSeconds; seconds += 2)
        if (idealForceKg(seconds.toDouble(), benchmarkKg) case final kg
            when kg >= floorKg)
          FlSpot(kg, seconds.toDouble()),
    ].reversed.toList();

    return Column(
      children: [
        SizedBox(
          height: 220,
          child: LineChart(
            duration: Duration.zero,
            LineChartData(
              minX: axisKg.min,
              maxX: axisKg.max,
              minY: 0,
              // Headroom, so the longest first hang's dot is not cut.
              maxY: maxSeconds * 1.1,
              clipData: const FlClipData.all(),
              rangeAnnotations: RangeAnnotations(
                verticalRangeAnnotations: [
                  if (sectionKg != null)
                    VerticalRangeAnnotation(
                      x1: sectionKg.min,
                      x2: sectionKg.max,
                      color: sectionColors[section]!.withValues(alpha: 0.15),
                    ),
                ],
              ),
              extraLinesData: ExtraLinesData(
                verticalLines: [
                  if (section != null && targetForceKg != null)
                    VerticalLine(
                      x: targetForceKg,
                      color: sectionColors[section]!,
                      strokeWidth: 2,
                      dashArray: [5, 5],
                    ),
                ],
              ),
              lineBarsData: [
                LineChartBarData(
                  spots: idealCurve,
                  color: idealCurveColor,
                  barWidth: 2.5,
                  dotData: const FlDotData(show: false),
                ),
                // Dots only: the workouts are not a series.
                LineChartBarData(
                  spots: [
                    for (final workout in workouts)
                      FlSpot(workout.forceKg, workout.firstHangSeconds),
                  ],
                  color: Colors.transparent,
                  barWidth: 0,
                  dotData: FlDotData(
                    getDotPainter: (spot, percent, bar, index) =>
                        FlDotCirclePainter(
                          radius: 5,
                          color: _workoutColor,
                          strokeWidth: 1.5,
                          strokeColor: Colors.white,
                        ),
                  ),
                ),
              ],
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  fitInsideHorizontally: true,
                  fitInsideVertically: true,
                  getTooltipItems: (spots) => [
                    for (final spot in spots)
                      spot.barIndex == 1
                          ? _tooltip(
                              context,
                              '${spot.x.toStringAsFixed(1)} kg, '
                              '${spot.y.round()} s',
                            )
                          : null,
                  ],
                ),
              ),
              titlesData: FlTitlesData(
                topTitles: _hiddenTitles,
                rightTitles: _hiddenTitles,
                leftTitles: _titles(
                  context,
                  name: 'Hold (s)',
                  left: true,
                  maxIncluded: false,
                ),
                bottomTitles: _titles(
                  context,
                  name: 'Force (kg)',
                  minIncluded: false,
                  maxIncluded: false,
                ),
              ),
              gridData: _grid(Theme.of(context).colorScheme),
              borderData: FlBorderData(show: false),
            ),
          ),
        ),
        _Legend([
          (idealCurveColor, 'Ideal force curve'),
          (_workoutColor, 'First holds'),
          if (section != null)
            (sectionColors[section]!, '${section.label} range and target'),
        ]),
      ],
    );
  }
}

/// Benchmarks of one tool over time, a line per hand in its color.
class BenchmarkProgressGraph extends StatelessWidget {
  const BenchmarkProgressGraph({super.key, required this.benchmarks});

  /// In date order, spanning at least a day.
  final List<Benchmark> benchmarks;

  /// The x axis spans 0 to 3, so its four dates fall on whole values.
  static const _dateSteps = 3;

  @override
  Widget build(BuildContext context) {
    final first = benchmarks.first.date;
    final span = benchmarks.last.date.difference(first);
    double x(DateTime date) =>
        date.difference(first).inMilliseconds /
        span.inMilliseconds *
        _dateSteps;
    final forces = [for (final benchmark in benchmarks) benchmark.forceKg];
    final minKg = forces.reduce(min);
    final maxKg = forces.reduce(max);
    final paddingKg = max((maxKg - minKg) * 0.2, 2);
    return Column(
      children: [
        SizedBox(
          height: 180,
          child: LineChart(
            duration: Duration.zero,
            LineChartData(
              minX: 0,
              maxX: _dateSteps.toDouble(),
              minY: max(0, (minKg - paddingKg).floorToDouble()),
              maxY: (maxKg + paddingKg).ceilToDouble(),
              lineBarsData: [
                for (final hand in Hand.values)
                  LineChartBarData(
                    spots: [
                      for (final benchmark in benchmarks)
                        if (benchmark.hand == hand)
                          FlSpot(x(benchmark.date), benchmark.forceKg),
                    ],
                    color: handColor(context, hand),
                    barWidth: 2.5,
                    dotData: FlDotData(
                      getDotPainter: (spot, percent, bar, index) =>
                          FlDotCirclePainter(
                            radius: 3,
                            color: handColor(context, hand),
                            strokeWidth: 0,
                          ),
                    ),
                  ),
              ],
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  fitInsideHorizontally: true,
                  fitInsideVertically: true,
                  getTooltipItems: (spots) => [
                    for (final spot in spots)
                      _tooltip(
                        context,
                        '${Hand.values[spot.barIndex].label} '
                        '${formatKg(spot.y)}',
                      ),
                  ],
                ),
              ),
              titlesData: FlTitlesData(
                topTitles: _hiddenTitles,
                rightTitles: _hiddenTitles,
                leftTitles: _titles(
                  context,
                  name: 'Force (kg)',
                  left: true,
                  minIncluded: false,
                  maxIncluded: false,
                ),
                bottomTitles: _titles(
                  context,
                  label: (value) =>
                      formatDayMonth(first.add(span * (value / _dateSteps))),
                  interval: 1,
                ),
              ),
              gridData: _grid(Theme.of(context).colorScheme),
              borderData: FlBorderData(show: false),
            ),
          ),
        ),
        _Legend([
          for (final hand in Hand.values)
            (handColor(context, hand), hand.label),
        ]),
      ],
    );
  }
}

/// The force of each rep of a test of [reps], with the mean of the last
/// [lastReps] of them, [lastKg], once it has one.
class RepForcesGraph extends StatelessWidget {
  const RepForcesGraph({
    super.key,
    required this.forcesKg,
    required this.reps,
    required this.lastReps,
    required this.lastKg,
  });

  final List<double> forcesKg;
  final int reps;
  final int lastReps;
  final double? lastKg;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final lastKg = this.lastKg;
    final forces = LineChartBarData(
      spots: _repSpots(forcesKg),
      color: colorScheme.primary,
      barWidth: 2.5,
    );
    return Column(
      children: [
        SizedBox(
          height: 180,
          child: LineChart(
            duration: Duration.zero,
            LineChartData(
              minX: 1 - _repPadding,
              maxX: reps + _repPadding,
              minY: 0,
              maxY: forcesKg.reduce(max) * 1.1,
              lineBarsData: [
                forces,
                if (lastKg != null)
                  LineChartBarData(
                    spots: [
                      FlSpot(reps - lastReps + 1, lastKg),
                      FlSpot(reps.toDouble(), lastKg),
                    ],
                    color: peakColor(context),
                    barWidth: 2.5,
                    dashArray: [8, 6],
                    dotData: const FlDotData(show: false),
                  ),
              ],
              lineTouchData: LineTouchData(
                touchTooltipData: LineTouchTooltipData(
                  getTooltipColor: (_) => colorScheme.surfaceContainerHighest,
                  getTooltipItems: (spots) => [
                    for (final spot in spots)
                      identical(spot.bar, forces) || spot.barIndex == 0
                          ? _tooltip(
                              context,
                              'Rep ${spot.x.round()}: ${formatKg(spot.y)}',
                            )
                          : null,
                  ],
                ),
              ),
              titlesData: FlTitlesData(
                topTitles: _hiddenTitles,
                rightTitles: _hiddenTitles,
                leftTitles: _titles(
                  context,
                  name: 'Force (kg)',
                  left: true,
                  maxIncluded: false,
                ),
                bottomTitles: _titles(
                  context,
                  name: 'Rep',
                  interval: lastReps.toDouble(),
                  minIncluded: false,
                  maxIncluded: false,
                ),
              ),
              gridData: _grid(colorScheme, xInterval: lastReps.toDouble()),
              borderData: FlBorderData(show: false),
            ),
          ),
        ),
        _Legend([
          (colorScheme.primary, 'Mean of each rep'),
          if (lastKg != null)
            (peakColor(context), 'Mean of the last $lastReps'),
        ]),
      ],
    );
  }
}

/// Each rep's target, in the section's color, and actual hang.
class RepResultsGraph extends StatelessWidget {
  const RepResultsGraph({
    super.key,
    required this.targets,
    required this.actual,
    required this.section,
  });

  final List<int> targets;
  final List<double> actual;
  final CurveSection section;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final targetColor = sectionColors[section]!;
    LineChartBarData line(
      List<num> seconds,
      Color color, {
      bool dashed = false,
    }) => LineChartBarData(
      spots: _repSpots(seconds),
      color: color,
      barWidth: 2.5,
      dashArray: dashed ? [8, 6] : null,
    );

    return Column(
      children: [
        SizedBox(
          height: 180,
          child: LineChart(
            duration: Duration.zero,
            LineChartData(
              minX: 1 - _repPadding,
              maxX: max(targets.length, 2) + _repPadding,
              minY: 0,
              lineBarsData: [
                line(targets, targetColor, dashed: true),
                line(actual, colorScheme.primary),
              ],
              titlesData: FlTitlesData(
                topTitles: _hiddenTitles,
                rightTitles: _hiddenTitles,
                leftTitles: _titles(
                  context,
                  name: 'Hold (s)',
                  left: true,
                  maxIncluded: false,
                ),
                bottomTitles: _repTitles(context),
              ),
              gridData: _grid(colorScheme),
              borderData: FlBorderData(show: false),
            ),
          ),
        ),
        _Legend([
          (targetColor, 'Target (dashed)'),
          (colorScheme.primary, 'Actual'),
        ]),
      ],
    );
  }
}

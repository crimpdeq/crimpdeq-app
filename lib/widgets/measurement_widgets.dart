import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../analysis/calibration_curve.dart';
import '../analysis/force_stats.dart';
import '../constants/progressor_constants.dart';
import '../models/progressor_models.dart';
import '../providers/progressor_provider.dart';
import '../theme.dart';
import 'chart_widgets.dart';
import 'data_widgets.dart';
import 'training_common.dart';

/// The readings of the device. Each card watches only what it shows, and those
/// scrolled out of view are not built: every reading redraws the rest.
class MeasurementTab extends ConsumerWidget {
  const MeasurementTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final hasData = ref.watch(
      progressorProvider.select(
        (state) => state.measurement.receivedData.isNotEmpty,
      ),
    );
    const gap = SizedBox(height: 16);
    return LayoutBuilder(
      builder: (context, constraints) {
        final charts = [
          Consumer(
            builder: (context, ref, _) => WeightHistoryCard(
              measurement: ref.watch(
                progressorProvider.select((state) => state.measurement),
              ),
            ),
          ),
          gap,
          Consumer(
            builder: (context, ref, _) => NotifyIntervalCard(
              performance: ref.watch(
                progressorProvider.select((state) => state.performance),
              ),
            ),
          ),
        ];
        final samples = Consumer(
          builder: (context, ref, _) => ReceivedDataCard(
            measurements: ref.watch(
              progressorProvider.select(
                (state) => state.measurement.receivedData,
              ),
            ),
          ),
        );
        return ListView(
          padding: const EdgeInsets.only(bottom: 16),
          scrollCacheExtent: const ScrollCacheExtent.pixels(0),
          children: [
            const _Controls(),
            gap,
            const _ResponsivePair(
              breakpoint: 900,
              first: _ForceSummary(),
              second: _Performance(),
            ),
            if (hasData) ...[
              gap,
              if (constraints.maxWidth < 1200) ...[
                ...charts,
                gap,
                samples,
              ] else
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: Column(children: charts)),
                    const SizedBox(width: 16),
                    samples,
                  ],
                ),
            ],
          ],
        );
      },
    );
  }
}

bool _watchMeasuring(WidgetRef ref) => ref.watch(
  progressorProvider.select((state) => state.measurement.isMeasuring),
);

class _Controls extends ConsumerWidget {
  const _Controls();

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final notifier = ref.read(progressorProvider.notifier);
    return MeasurementControls(
      isMeasuring: _watchMeasuring(ref),
      onStartMeasurement: notifier.startMeasurement,
      onStopMeasurement: notifier.stopMeasurement,
      onTareScale: notifier.tareScale,
      onResetMeasurement: notifier.resetMeasurement,
    );
  }
}

class _ForceSummary extends ConsumerWidget {
  const _ForceSummary();

  @override
  Widget build(BuildContext context, WidgetRef ref) => ForceSummaryCard(
    measurement: ref.watch(
      progressorProvider.select((state) => state.measurement),
    ),
    calibration: ref.watch(
      progressorProvider.select((state) => state.calibration.details),
    ),
  );
}

class _Performance extends ConsumerWidget {
  const _Performance();

  @override
  Widget build(BuildContext context, WidgetRef ref) => PerformanceCard(
    performance: ref.watch(
      progressorProvider.select((state) => state.performance),
    ),
    sampleRate: ref.watch(
      progressorProvider.select((state) => state.deviceInfo.sampleRate),
    ),
    // A change mid-stream would mix rates within one measurement, and older firmware
    // reboots on it (crimpdeq/crimpdeq-firmware#83).
    onSampleRateChanged: _watchMeasuring(ref)
        ? null
        : ref.read(progressorProvider.notifier).setSampleRate,
  );
}

/// Side by side from [breakpoint] wide, stacked below it.
class _ResponsivePair extends StatelessWidget {
  const _ResponsivePair({
    required this.breakpoint,
    required this.first,
    required this.second,
  });

  final double breakpoint;
  final Widget first;
  final Widget second;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth < breakpoint) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [first, const SizedBox(height: 16), second],
          );
        }
        return IntrinsicHeight(
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Expanded(child: first),
              const SizedBox(width: 16),
              Expanded(child: second),
            ],
          ),
        );
      },
    );
  }
}

class MeasurementControls extends StatelessWidget {
  const MeasurementControls({
    super.key,
    required this.isMeasuring,
    required this.onStartMeasurement,
    required this.onStopMeasurement,
    required this.onTareScale,
    required this.onResetMeasurement,
  });

  final bool isMeasuring;
  final VoidCallback onStartMeasurement;
  final VoidCallback onStopMeasurement;
  final VoidCallback onTareScale;
  final VoidCallback onResetMeasurement;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4.0, vertical: 2.0),
      child: Row(
        children: [
          Expanded(
            child: ElevatedButton.icon(
              onPressed: isMeasuring ? onStopMeasurement : onStartMeasurement,
              icon: Icon(isMeasuring ? Icons.stop : Icons.play_arrow),
              label: Text(isMeasuring ? 'Stop' : 'Start'),
              style: ElevatedButton.styleFrom(
                backgroundColor: isMeasuring ? paleRed : colorScheme.primary,
                foregroundColor: isMeasuring
                    ? colorScheme.onError
                    : colorScheme.onPrimary,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: ElevatedButton.icon(
              onPressed: onTareScale,
              icon: const Icon(Icons.adjust),
              label: const Text('Tare'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: OutlinedButton.icon(
              onPressed: onResetMeasurement,
              icon: const Icon(Icons.restart_alt),
              label: const Text('Reset'),
            ),
          ),
        ],
      ),
    );
  }
}

/// Current force and the summary of the window since start, tare or reset.
class ForceSummaryCard extends StatelessWidget {
  const ForceSummaryCard({
    super.key,
    required this.measurement,
    this.calibration,
  });

  final MeasurementState measurement;

  /// Calibration the device reports, to flag readings outside its calibrated
  /// range.
  final CalibrationDetails? calibration;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    String kg(double? value) =>
        value == null ? '—' : '${value.toStringAsFixed(2)} kg';
    final peakRfd = measurement.peakRfdKgPerS;
    final range = calibration?.loadRangeKg;
    final outside = [
      for (final (label, value) in [
        ('current reading', measurement.currentKg),
        ('peak', measurement.peakKg),
        ('minimum', measurement.minKg),
      ])
        if (value != null && (calibration?.isOutsideRange(value) ?? false))
          label,
    ];

    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(child: Text('Force', style: textTheme.titleMedium)),
                if (measurement.isMeasuring)
                  Icon(
                    Icons.radio_button_checked,
                    color: colorScheme.error,
                    size: 20,
                  ),
              ],
            ),
            const SizedBox(height: 8),
            if (measurement.stalled) ...[
              const StalledForce(),
              const SizedBox(height: 12),
            ],
            // A fixed grid, so the card does not reflow as the values change
            // width while measuring.
            Row(
              children: [
                Expanded(
                  child: _Metric(
                    label: 'Current',
                    value: kg(measurement.currentKg),
                  ),
                ),
                Expanded(
                  child: _Metric(label: 'Min', value: kg(measurement.minKg)),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              children: [
                Expanded(
                  child: _Metric(label: 'Peak', value: kg(measurement.peakKg)),
                ),
                Expanded(
                  child: _Metric(
                    label: 'Peak RFD',
                    value: peakRfd == null
                        ? '—'
                        : '${peakRfd.toStringAsFixed(1)} kg/s',
                  ),
                ),
              ],
            ),
            if (range != null && outside.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(
                'Outside the calibrated range '
                '(${range.min.toStringAsFixed(1)} to '
                '${range.max.toStringAsFixed(1)} kg): ${outside.join(', ')}. '
                'The device extrapolated these readings.',
                style: textTheme.bodyMedium?.copyWith(color: colorScheme.error),
              ),
            ],
            const SizedBox(height: 8),
            Text(
              'Elapsed: ${(measurement.elapsedUs / Duration.microsecondsPerSecond).toStringAsFixed(1)} s · '
              'RFD over ${ForceStats.rfdSpanUs ~/ Duration.microsecondsPerMillisecond} ms',
              style: textTheme.bodySmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _Metric extends StatelessWidget {
  const _Metric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label, style: textTheme.bodySmall),
        Text(
          value,
          style: textTheme.headlineSmall?.copyWith(
            color: Theme.of(context).colorScheme.primary,
          ),
        ),
      ],
    );
  }
}

class PerformanceCard extends StatelessWidget {
  const PerformanceCard({
    super.key,
    required this.performance,
    required this.sampleRate,
    required this.onSampleRateChanged,
  });

  final PerformanceMetrics performance;
  // Rate reported by the device; null hides the selector.
  final int? sampleRate;
  // Null disables the selector.
  final ValueChanged<int>? onSampleRateChanged;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final sampleRate = this.sampleRate;
    final onSampleRateChanged = this.onSampleRateChanged;
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16.0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Performance', style: textTheme.titleMedium),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Data sample', style: textTheme.bodySmall),
                    Text(
                      '${performance.currentHz.toStringAsFixed(1)} Hz',
                      style: textTheme.titleLarge?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ),
                Column(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    Text('Notify interval', style: textTheme.bodySmall),
                    Text(
                      '${performance.currentNotifyIntervalMs.toStringAsFixed(2)} ms',
                      style: textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.w800,
                        color: colorScheme.primary,
                      ),
                    ),
                  ],
                ),
              ],
            ),
            const SizedBox(height: 8),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text('Packets: ${performance.dataPacketCount}'),
                Text('Samples/packet: ${performance.samplesPerPacket}'),
              ],
            ),
            if (sampleRate != null)
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Text('Sample rate'),
                  DropdownButton<int>(
                    value: sampleRate,
                    onChanged: onSampleRateChanged == null
                        ? null
                        : (value) {
                            if (value != null) onSampleRateChanged(value);
                          },
                    // With the device's rate, which older firmware may set
                    // outside the list.
                    items: [
                      for (final rate in {
                        ...AppConstants.sampleRateUseCases.keys,
                        sampleRate,
                      })
                        DropdownMenuItem(
                          value: rate,
                          child: Text(
                            '${AppConstants.sampleRateUseCases[rate] ?? 'Device'}'
                            ' · $rate SPS',
                          ),
                        ),
                    ],
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

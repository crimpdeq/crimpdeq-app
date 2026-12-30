import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../analysis/steady_load.dart';
import '../models/progressor_models.dart';
import '../providers/progressor_provider.dart';
import 'training_common.dart';

/// Zeroes the Crimpdeq once it hangs still, so the weight of a strap or grip
/// is not measured as a pull. Returns whether to go on: also when the user
/// skips it, but not when they cancel or the device disconnects.
Future<bool> zeroFirst(BuildContext context) async =>
    await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (context) => const _ZeroDialog(),
    ) ??
    false;

class _ZeroDialog extends ConsumerStatefulWidget {
  const _ZeroDialog();

  @override
  ConsumerState<_ZeroDialog> createState() => _ZeroDialogState();
}

class _ZeroDialogState extends ConsumerState<_ZeroDialog> {
  /// A steady reading closer to zero needs no tare.
  static const _zeroKg = 0.05;

  late final ProgressorNotifier _device = ref.read(progressorProvider.notifier);
  final _detector = SteadyLoadDetector();
  StreamSubscription<List<WeightMeasurement>>? _samples;
  late final bool _startedMeasurement;
  bool _zeroing = false;
  bool _closed = false;

  @override
  void initState() {
    super.initState();
    _startedMeasurement = !ref.read(progressorProvider).measurement.isMeasuring;
    _samples = _device.sampleBatches.listen(_add);
    if (!_startedMeasurement) return;
    // A provider cannot change while the dialog builds.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_closed) unawaited(_device.startMeasurement());
    });
  }

  @override
  void dispose() {
    unawaited(_samples?.cancel());
    super.dispose();
  }

  Future<void> _add(List<WeightMeasurement> samples) async {
    if (_zeroing || _closed || !_detector.add(samples)) return;
    if (_detector.steadyLoadKg!.abs() > _zeroKg) {
      setState(() => _zeroing = true);
      await _device.tareScale();
    }
    await _close(true);
  }

  Future<void> _close(bool goOn) async {
    if (_closed) return;
    _closed = true;
    // The recording starts its own measurement, and stops it at its end.
    if (_startedMeasurement) await _device.stopMeasurement();
    if (mounted) Navigator.pop(context, goOn);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(
      progressorProvider.select((state) => state.connection.isConnected),
      (_, isConnected) {
        if (!isConnected) _close(false);
      },
    );
    final currentKg = ref.watch(
      progressorProvider.select((state) => state.measurement.currentKg),
    );
    final textTheme = Theme.of(context).textTheme;
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_zeroing) _close(false);
      },
      child: AlertDialog(
        title: Text(_zeroing ? 'Zeroing…' : 'Let go of the Crimpdeq'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'Leave the strap or grip hanging. It starts from zero once the '
              'reading holds still for a second.',
            ),
            const SizedBox(height: 16),
            Text(
              currentKg == null ? '—' : formatKg(currentKg),
              style: textTheme.headlineMedium,
              textAlign: TextAlign.center,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: _zeroing ? null : () => _close(false),
            child: const Text('Cancel'),
          ),
          TextButton(
            onPressed: _zeroing ? null : () => _close(true),
            child: const Text('Skip'),
          ),
        ],
      ),
    );
  }
}

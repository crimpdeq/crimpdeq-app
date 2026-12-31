import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import 'benchmark_widgets.dart';
import 'connection_widgets.dart';
import 'force_test_widgets.dart';
import 'grip_widgets.dart';
import 'live_widgets.dart';
import 'training_common.dart';

/// What the Crimpdeq measures, then the user's grips.
class MeasureTab extends ConsumerWidget {
  const MeasureTab({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final textTheme = Theme.of(context).textTheme;
    return ScrollingPage(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (!watchConnected(ref)) ...[
            const ConnectCard(),
            const SizedBox(height: 16),
          ],
          Card(
            clipBehavior: Clip.antiAlias,
            child: Column(
              children: [
                for (final (icon, title, purpose, open) in [
                  (
                    Icons.show_chart,
                    'Live force',
                    'See and record your force',
                    () => openLive(context),
                  ),
                  (
                    Icons.speed,
                    'Peak force',
                    'Your hardest pull on any grip',
                    () => openPeakForce(context, ref),
                  ),
                  (
                    Icons.emoji_events_outlined,
                    '5 s benchmark',
                    'Sets your OpenGrips targets',
                    () => openBenchmark(context),
                  ),
                  (
                    Icons.timer_outlined,
                    'Endurance',
                    'How well you hold a pull',
                    () => openEnduranceTest(context, ref),
                  ),
                  (
                    Icons.repeat,
                    'Critical Force',
                    'The force you can sustain over many pulls',
                    () => openCriticalForceTest(context, ref),
                  ),
                  (
                    Icons.bolt,
                    'Rate of force',
                    'How fast you build force',
                    () => openRfdTest(context, ref),
                  ),
                ])
                  ListTile(
                    leading: Icon(icon),
                    title: Text(title),
                    subtitle: Text(purpose),
                    trailing: const Icon(Icons.chevron_right),
                    onTap: open,
                  ),
              ],
            ),
          ),
          const SizedBox(height: 24),
          Text('My grips', style: textTheme.titleMedium),
          const SizedBox(height: 4),
          Text(
            'Custom workouts take their targets from the latest max of each '
            'hand.',
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: 12),
          const GripsList(),
        ],
      ),
    );
  }
}

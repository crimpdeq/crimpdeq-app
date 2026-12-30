import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../providers/progressor_provider.dart';
import '../theme.dart';
import 'connection_widgets.dart';

/// The background and the low battery warning around a page.
class AppBody extends ConsumerWidget {
  const AppBody({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final lowBattery = ref.watch(
      progressorProvider.select((state) => state.deviceInfo.lowBattery),
    );
    final isDark = Theme.of(context).brightness == Brightness.dark;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [webBg, Color(0xFF070C12)]
              : const [Color(0xFFF5FAFF), Color(0xFFEAF3FB)],
        ),
      ),
      child: Stack(
        children: [
          Positioned(
            top: -80,
            left: -40,
            child: _BackgroundGlow(
              size: 260,
              color: webAccent.withValues(alpha: 0.14),
            ),
          ),
          Positioned(
            top: 30,
            right: -70,
            child: _BackgroundGlow(
              size: 220,
              color: webAccentStrong.withValues(alpha: 0.10),
            ),
          ),
          // The background reaches under the system bars, the page does not.
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
              child: Column(
                children: [
                  if (lowBattery) ...[
                    const LowBatteryBanner(),
                    const SizedBox(height: 12),
                  ],
                  Expanded(child: child),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _BackgroundGlow extends StatelessWidget {
  const _BackgroundGlow({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          gradient: RadialGradient(colors: [color, color.withValues(alpha: 0)]),
        ),
      ),
    );
  }
}

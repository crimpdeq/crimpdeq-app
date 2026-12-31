import 'force_target.dart';

enum TargetSide { above, below }

/// Tells when a pull left its target for long enough to say so, without the
/// climber looking at the phone.
class TargetAlert {
  TargetAlert(this.target);

  /// The start of a pull, while its force still settles.
  static const settleUs = 1500000;

  /// How long the force stays off the target first: a pull released goes
  /// through the forces below its target in less.
  static const offUs = 500000;

  /// From one alert to the next.
  static const pauseUs = 2000000;

  /// How far past the end of the target, as a share of it, so a force at the
  /// edge is still on target.
  static const marginRatio = 0.02;

  final ForceTarget target;

  TargetSide? _side;
  int _sinceUs = 0;
  int? _alertedUs;

  /// The side to alert about, or null, for a force of [kg] after pulling for
  /// [heldUs].
  TargetSide? add(double kg, int heldUs) {
    final side = kg > target.maxKg * (1 + marginRatio)
        ? TargetSide.above
        : kg < target.minKg * (1 - marginRatio)
        ? TargetSide.below
        : null;
    if (side != _side) {
      _side = side;
      _sinceUs = heldUs;
    }
    final alertedUs = _alertedUs;
    if (side == null ||
        heldUs < settleUs ||
        heldUs - _sinceUs < offUs ||
        (alertedUs != null && heldUs - alertedUs < pauseUs)) {
      return null;
    }
    _alertedUs = heldUs;
    return side;
  }
}

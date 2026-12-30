/// The force a pull aims at, and the band around it that counts as on target.
class ForceTarget {
  /// One force, with [bandRatio] around it.
  const ForceTarget(double this.kg)
    : minKg = kg * (1 - bandRatio),
      maxKg = kg * (1 + bandRatio);

  /// Anywhere from [minKg] to [maxKg].
  const ForceTarget.range(this.minKg, this.maxKg) : kg = null;

  /// Share of the target force a pull can miss it by and still be on target.
  static const bandRatio = 0.05;

  /// Null for a range, which has no force to prefer.
  final double? kg;
  final double minKg;
  final double maxKg;

  /// The lightest force to aim at.
  double get lightestKg => kg ?? minKg;

  double get middleKg => kg ?? (minKg + maxKg) / 2;

  bool contains(double kg) => kg >= minKg && kg <= maxKg;

  /// How far [kg] is from the target: from its force, or from the nearest end
  /// of a range.
  ({double byKg, double ofKg}) offsetOf(double kg) {
    final of = this.kg ?? (kg < middleKg ? minKg : maxKg);
    return (byKg: kg - of, ofKg: of);
  }
}

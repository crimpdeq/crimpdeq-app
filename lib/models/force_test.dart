import 'training_models.dart';

/// What a force test found.
sealed class ForceTestResult {
  const ForceTestResult();

  static ForceTestResult fromJson(Map<String, Object?> json) =>
      switch (json['kind']) {
        EnduranceResult.kindName => EnduranceResult.fromJson(json),
        final kind => throw FormatException('Unknown force test: $kind.'),
      };

  /// The test, as stored.
  String get kind;

  /// Whether the values can show, such as those of a backup.
  bool get isValid;

  /// Whether [other] was measured the same way, so their values compare.
  bool comparesWith(ForceTestResult other);

  /// Its values, with its [kind].
  Map<String, Object?> toJson();
}

bool _isForce(double kg) => kg.isFinite && kg > 0;

/// A pull held for [seconds].
class EnduranceResult extends ForceTestResult {
  const EnduranceResult({
    required this.seconds,
    required this.meanKg,
    required this.firstKg,
    required this.lastKg,
    required this.highestKg,
  });

  EnduranceResult.fromJson(Map<String, Object?> json)
    : seconds = json['seconds']! as int,
      meanKg = (json['meanKg']! as num).toDouble(),
      firstKg = (json['firstKg']! as num).toDouble(),
      lastKg = (json['lastKg']! as num).toDouble(),
      highestKg = (json['highestKg']! as num).toDouble();

  static const kindName = 'endurance';

  /// The times to choose from, in seconds.
  static const times = [10, 20, 30, 60];

  /// The first and last time compared, as in Frez.
  static const edgeUs = 2000000;

  final int seconds;

  /// Over the whole time.
  final double meanKg;

  /// Mean over the first and the last [edgeUs].
  final double firstKg;
  final double lastKg;
  final double highestKg;

  /// How much of the force of the start the end lost, negative for a gain.
  double get drop => 1 - lastKg / firstKg;

  @override
  String get kind => kindName;

  @override
  bool get isValid =>
      seconds > 0 &&
      [meanKg, firstKg, highestKg].every(_isForce) &&
      lastKg.isFinite;

  @override
  bool comparesWith(ForceTestResult other) =>
      other is EnduranceResult && other.seconds == seconds;

  @override
  Map<String, Object?> toJson() => {
    'kind': kind,
    'seconds': seconds,
    'meanKg': meanKg,
    'firstKg': firstKg,
    'lastKg': lastKg,
    'highestKg': highestKg,
  };
}

/// A force test of one hand on a grip.
class ForceTest {
  const ForceTest({
    required this.id,
    required this.gripId,
    required this.hand,
    required this.date,
    required this.result,
  });

  ForceTest.fromJson(Map<String, Object?> json)
    : id = json['id']! as String,
      gripId = json['gripId']! as String,
      hand = Hand.values.byName(json['hand']! as String),
      date = DateTime.parse(json['date']! as String),
      result = ForceTestResult.fromJson(
        json['result']! as Map<String, Object?>,
      );

  final String id;
  final String gripId;
  final Hand hand;
  final DateTime date;
  final ForceTestResult result;

  Map<String, Object?> toJson() => {
    'id': id,
    'gripId': gripId,
    'hand': hand.name,
    'date': date.toIso8601String(),
    'result': result.toJson(),
  };
}

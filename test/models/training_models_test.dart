import 'package:crimpdeq/models/training_models.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('compares the weaker hand with the stronger one', () {
    HandForce force(double kg, DateTime date) => (kg: kg, date: date);
    final evening = DateTime(2026, 12, 1, 23);
    final morning = DateTime(2026, 12, 2, 7);
    expect(compareHands(force(20, evening), force(25, morning)), (
      weaker: Hand.left,
      percent: 80,
      daysApart: 1,
    ));
    expect(compareHands(force(30, morning), force(24.9, evening)), (
      weaker: Hand.right,
      percent: 83,
      daysApart: 1,
    ));
    expect(compareHands(force(30, morning), force(30, morning)).percent, 100);
    // Days, whatever the clock change between them.
    expect(
      compareHands(
        force(30, DateTime(2026, 10, 1)),
        force(30, DateTime(2026, 11, 1)),
      ).daysApart,
      31,
    );
  });
}

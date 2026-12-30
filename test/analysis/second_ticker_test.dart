import 'package:crimpdeq/analysis/second_ticker.dart';
import 'package:flutter_test/flutter_test.dart';

import '../support/suspension.dart';

void main() {
  testWidgets('counts the seconds passed while suspended once', (tester) async {
    final app = Suspension();
    await app.run(() async {
      final counted = <int>[];
      final ticker = SecondTicker(counted.add)..start();
      await tester.pump(const Duration(milliseconds: 2500));
      expect(counted, [1, 1]);

      app.suspend(const Duration(milliseconds: 40300));
      await tester.pump(const Duration(seconds: 3));
      // The part of a second left over counts with the later ones.
      expect(counted, [1, 1, 41, 1, 1]);

      // A start leaves out the time before it.
      app.suspend(const Duration(seconds: 20));
      counted.clear();
      ticker.start();
      await tester.pump(const Duration(seconds: 1));
      expect(counted, [1]);

      ticker.stop();
      await tester.pump(const Duration(seconds: 5));
      expect(counted, [1]);
    });
  });

  testWidgets('goes on when the clock is set back', (tester) async {
    final app = Suspension();
    await app.run(() async {
      final counted = <int>[];
      final ticker = SecondTicker(counted.add)..start();
      app.suspend(const Duration(hours: -1));
      await tester.pump(const Duration(seconds: 3));
      expect(counted, [1, 1, 1]);
      ticker.stop();
    });
  });
}

import 'package:crimpdeq/widgets/training_charts.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/phone.dart';

String _benchmark(String tool, String hand, double forceKg) =>
    '{"date":"2026-10-26T10:00:00.000","tool":"$tool","hand":"$hand",'
    '"forceKg":$forceKg}';

String _workout(String hand) =>
    '{"date":"2026-10-26T10:00:00.000","tool":"Photon","hand":"$hand",'
    '"section":"strength","targetForceKg":12,"forceKg":12,"restSeconds":20,'
    '"targetSeconds":[50,36],"actualSeconds":[50,30],"repForcesKg":[12,12],'
    '"durationSeconds":754,"perceivedExertion":7,"notes":""}';

/// A benchmark for every tool and hand, and a workout with both hands.
final _stored = {
  'training.benchmarks': [
    _benchmark('Photon', 'left', 20),
    _benchmark('Photon', 'right', 30),
    _benchmark('Spark', 'left', 40),
    _benchmark('Spark', 'right', 50),
  ].toString(),
  'training.workouts': [_workout('left'), _workout('right')].toString(),
};

/// The longest word of every text fits its width, so none breaks in it.
void _expectWholeWords(WidgetTester tester) {
  for (final paragraph in tester.renderObjectList<RenderParagraph>(
    find.byType(RichText),
  )) {
    expect(
      paragraph.getMinIntrinsicWidth(double.infinity),
      lessThanOrEqualTo(paragraph.size.width + 0.01),
      reason: 'breaks "${paragraph.text.toPlainText()}"',
    );
  }
}

/// Whether [finder] is whole above the navigation bar, before any scrolling.
void _expectInSight(WidgetTester tester, Finder finder) => expect(
  tester.getRect(finder).bottom,
  lessThanOrEqualTo(tester.getRect(find.byType(NavigationBar)).top),
);

void main() {
  setUpAll(loadFonts);

  for (final (size, textScale) in [
    (const Size(320, 568), 1.0),
    (const Size(360, 740), 1.5),
  ]) {
    group('on ${size.width.round()} × ${size.height.round()} '
        'at $textScale× text', () {
      for (final (page, start) in [
        ('Warm-up', 'Start Warm-up'),
        ('Workout', 'Start Workout'),
        ('Measure', null),
        ('History', null),
      ]) {
        testWidgets('$page keeps its words whole'
            '${start == null ? '' : ' and $start in sight'}', (tester) async {
          await pumpPhone(
            tester,
            size: size,
            textScale: textScale,
            stored: _stored,
          );
          await tester.tap(find.widgetWithText(NavigationDestination, page));
          await tester.pumpAndSettle();
          _expectWholeWords(tester);
          if (start != null) {
            _expectInSight(
              tester,
              find.ancestor(
                of: find.text(start),
                matching: find.bySubtype<FilledButton>(),
              ),
            );
          }
        });
      }

      for (final (page, start) in [
        ('Live force', 'Start'),
        ('Peak force', 'Start Test'),
        ('5 s benchmark', 'Start Pull'),
      ]) {
        testWidgets('$page keeps its words whole and $start in sight', (
          tester,
        ) async {
          await pumpPhone(
            tester,
            size: size,
            textScale: textScale,
            stored: _stored,
          );
          await tester.tap(
            find.widgetWithText(NavigationDestination, 'Measure'),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text(page));
          await tester.pumpAndSettle();
          _expectWholeWords(tester);
          final button = tester.getRect(
            find.ancestor(
              of: find.text(start),
              matching: find.bySubtype<FilledButton>(),
            ),
          );
          expect(button.bottom, lessThanOrEqualTo(size.height));
          if (page != 'Live force') {
            expect(
              button.bottom,
              lessThan(tester.getRect(find.byType(LiveForceGraph)).top),
            );
          }
        });
      }
    });
  }
}

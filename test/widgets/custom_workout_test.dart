import 'dart:async';
import 'dart:convert';

import 'package:crimpdeq/models/custom_models.dart';
import 'package:crimpdeq/models/force_test.dart';
import 'package:crimpdeq/models/progressor_models.dart';
import 'package:crimpdeq/models/training_models.dart';
import 'package:crimpdeq/protocol/progressor_protocol.dart';
import 'package:crimpdeq/providers/custom_provider.dart';
import 'package:crimpdeq/providers/force_test_provider.dart';
import 'package:crimpdeq/providers/progressor_provider.dart';
import 'package:crimpdeq/providers/recordings_provider.dart';
import 'package:crimpdeq/providers/schedule_provider.dart';
import 'package:crimpdeq/providers/training_provider.dart';
import 'package:crimpdeq/providers/workout_feedback_provider.dart';
import 'package:crimpdeq/screens/crimpdeq_screen.dart';
import 'package:crimpdeq/theme.dart';
import 'package:crimpdeq/widgets/workout_file_widgets.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import '../support/custom_training.dart';
import '../support/declining_store.dart';
import '../support/fake_notifications.dart';

const _deviceId = '00:11:22:33:44:55';

/// Connected without Bluetooth; the test feeds the samples.
class _Progressor extends ProgressorNotifier {
  _Progressor({this.connected = true});

  final bool connected;

  final samples = StreamController<List<WeightMeasurement>>.broadcast(
    sync: true,
  );
  int _ms = 0;

  @override
  ProgressorState build() => !connected
      ? const ProgressorState()
      : ProgressorState(
          connection: DeviceConnection(
            device: BluetoothDevice.fromId(_deviceId),
            deviceName: 'Progressor_1A2B',
            writeCharacteristic: BluetoothCharacteristic(
              remoteId: const DeviceIdentifier(_deviceId),
              serviceUuid: Guid(progressorServiceUuid),
              characteristicUuid: Guid(progressorWriteCharUuid),
            ),
            bluetoothReady: true,
            status: 'Connected to Progressor',
          ),
        );

  @override
  Stream<List<WeightMeasurement>> get sampleBatches => samples.stream;

  @override
  Future<void> startMeasurement() async =>
      state = state.copyWith.measurement(isMeasuring: true);

  @override
  Future<void> stopMeasurement() async =>
      state = state.copyWith.measurement(isMeasuring: false);

  int tares = 0;
  bool tareFails = false;

  @override
  Future<bool> tareScale() async {
    if (tareFails) return false;
    tares++;
    return true;
  }

  /// Samples of [kg] every 100 ms.
  void pull(double kg, double seconds, {int stepMs = 100}) {
    for (var i = 0; i < (seconds * 1000 / stepMs).round(); i++) {
      samples.add([WeightMeasurement(weightKg: kg, timestampUs: _ms * 1000)]);
      _ms += stepMs;
    }
    state = state.copyWith.measurement(currentKg: kg);
  }

  void stall() =>
      state = state.copyWith.measurement(stalled: true, currentKg: null);
}

class _Silent extends WorkoutFeedback {
  @override
  Future<void> play(WorkoutCue cue) async {}

  @override
  Future<void> keepScreenOn(bool on) async {}
}

Map<String, Object> _stored(CustomTraining training) => {
  'custom.grips': jsonEncode(training.grips),
  'custom.gripMaxes': jsonEncode(training.maxes),
  'custom.workouts': jsonEncode(training.templates),
  'custom.sessions': jsonEncode(training.sessions),
  'custom.forceTests': jsonEncode(training.forceTests),
};

/// The storage of the app opened last.
late DecliningStore _store;

/// Opens the app on a 360 dp phone.
Future<(_Progressor, ProviderContainer)> _pump(
  WidgetTester tester, {
  CustomTraining stored = noCustomTraining,
  double textScale = 1,
  bool connected = true,
}) async {
  tester.view.physicalSize = const Size(1080, 2340);
  tester.view.devicePixelRatio = 3;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  _store = DecliningStore.install(_stored(stored));
  final progressor = _Progressor(connected: connected);
  final container = ProviderContainer(
    overrides: [
      progressorProvider.overrideWith(() => progressor),
      workoutFeedbackProvider.overrideWithValue(_Silent()),
      trainingNotificationsProvider.overrideWithValue(FakeNotifications()),
      recordingsDirectoryProvider.overrideWith((ref) async => null),
    ],
  );
  addTearDown(container.dispose);
  await tester.pumpWidget(
    UncontrolledProviderScope(
      container: container,
      child: MaterialApp(theme: buildDarkTheme(), home: const CrimpdeqScreen()),
    ),
  );
  await tester.pumpAndSettle();
  return (progressor, container);
}

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
  await tester.tap(finder);
  await tester.pumpAndSettle();
}

Future<void> _openCustom(WidgetTester tester) =>
    _tap(tester, find.text('Custom'));

/// Starts a max test, zeroed once the load of [restKg] holds still.
Future<void> _startTest(
  WidgetTester tester,
  _Progressor progressor, {
  double restKg = 0,
}) async {
  await _tap(tester, _button('Start Test'));
  expect(find.text('Let go of the Crimpdeq'), findsOne);
  progressor.pull(restKg, 1.2);
  await tester.pumpAndSettle();
  expect(find.text('Let go of the Crimpdeq'), findsNothing);
}

Finder _button(String label) => find.ancestor(
  of: find.text(label),
  matching: find.bySubtype<ButtonStyleButton>(),
);

bool _enabled(WidgetTester tester, String label) =>
    tester.widget<ButtonStyleButton>(_button(label)).onPressed != null;

Finder _field(String label) => find.widgetWithText(TextFormField, label);

Future<void> _type(WidgetTester tester, Finder field, String text) async {
  await tester.ensureVisible(field);
  await tester.enterText(field, text);
  await tester.pumpAndSettle();
}

/// Loads the app's fonts: every glyph of the default test font is a square,
/// far wider than the text a phone has to fit.
Future<void> _loadFonts() async {
  for (final (family, weights) in [
    ('Inter', ['Regular', 'Medium', 'SemiBold', 'Bold', 'ExtraBold']),
    ('SpaceGrotesk', ['Regular', 'Medium', 'SemiBold', 'Bold']),
  ]) {
    final loader = FontLoader(family);
    for (final weight in weights) {
      loader.addFont(rootBundle.load('assets/fonts/$family-$weight.ttf'));
    }
    await loader.load();
  }
}

void main() {
  setUpAll(_loadFonts);

  testWidgets('builds, runs and saves a workout from scratch', (tester) async {
    final (progressor, container) = await _pump(tester);
    CustomTraining training() =>
        container.read(customTrainingProvider).requireValue;

    // The custom workouts need no OpenGrips benchmark.
    await _openCustom(tester);
    await _tap(tester, _button('New Workout'));
    await _tap(tester, _button('Save Workout'));
    expect(find.text('Enter a name'), findsOne);
    expect(find.text('Choose a grip'), findsOne);
    expect(training().templates, isEmpty);
    await _type(tester, _field('Name'), 'Pockets');

    // A grip created from the builder is chosen in its block.
    await _tap(tester, find.byTooltip('New grip'));
    expect(_enabled(tester, 'Save Grip'), isFalse);
    await tester.enterText(
      find.widgetWithText(TextField, 'Name').last,
      'Two-finger pocket',
    );
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Passive'));
    await _tap(tester, find.text('Half crimp'));
    await _tap(tester, find.text('Open hand'));
    await _tap(tester, find.text('Back two'));
    await _tap(tester, _button('Save Grip'));
    const details = 'Passive · open hand · middle, ring';
    expect(training().grips.single.details, details);
    expect(find.text(details), findsOne);
    expect(find.textContaining('No left hand max yet'), findsOne);

    // The rests follow the reps and sets.
    await _type(tester, _field('Sets'), '1');
    expect(find.text('Set rest (s)'), findsNothing);
    await _type(tester, _field('Reps'), '2');
    await _type(tester, _field('Hold (s)'), '0');
    expect(find.text('1 to 3600'), findsOne);
    await _type(tester, _field('Hold (s)'), '5');
    await _type(tester, _field('Rep rest (s)'), '10');
    await _type(tester, _field('Target (% of max)'), '60');
    expect(find.text('20 s'), findsOne);

    await _tap(tester, _button('Save Workout'));
    expect(find.text('1 block · 2 holds · 20 s'), findsOne);

    // Without a max it does not start, and tells where it is missing.
    await _tap(tester, find.text('Pockets'));
    expect(find.text('Block 1 · Left hand max missing'), findsOne);
    expect(_enabled(tester, 'Start Workout'), isFalse);
    await _tap(tester, _button('Enter'));
    await tester.enterText(find.widgetWithText(TextField, 'Max (kg)'), '0');
    await tester.pump();
    expect(_enabled(tester, 'Save Max'), isFalse);
    await tester.enterText(find.widgetWithText(TextField, 'Max (kg)'), '25,5');
    await tester.pump();
    expect(find.text('New max: 25.5 kg'), findsOne);
    await _tap(tester, _button('Save Max'));
    expect(training().maxes.single.source, MaxSource.entered);
    expect(find.text('60% of 25.5 kg = 15.3 kg'), findsOne);

    // The timer takes over the home page.
    await _tap(tester, _button('Start Workout'));
    expect(find.text('READY'), findsOne);
    expect(find.text('Rep 1 of 2'), findsOne);
    expect(find.text('Left hand · Two-finger pocket'), findsOne);
    progressor
      ..pull(0, 0.3)
      ..pull(15, 2);
    await tester.pump();
    expect(find.text('PULL'), findsOne);
    expect(find.text('On target: 15.3 kg'), findsOne);
    progressor.pull(15, 4);
    await tester.pump();
    expect(find.text('REST'), findsOne);
    expect(find.text('Rest between reps'), findsOne);
    expect(find.text('Next: Left hand · Two-finger pocket'), findsOne);
    expect(find.textContaining('Redo'), findsNothing);
    progressor.pull(0, 1);
    await tester.pump(const Duration(seconds: 10));
    progressor
      ..pull(12, 2)
      ..pull(0, 1.2);
    await tester.pumpAndSettle();

    expect(find.text('Workout complete'), findsOne);
    expect(find.text('Done'), findsNWidgets(2));
    expect(find.text('Short'), findsOne);
    await tester.ensureVisible(find.byType(Slider));
    await tester.drag(find.byType(Slider), const Offset(40, 0));
    await tester.pumpAndSettle();
    await _tap(tester, _button('Save Results'));
    await _tap(tester, _button('View History'));

    expect(find.text('Pockets'), findsOne);
    expect(find.textContaining('1/2 reps'), findsOne);
    expect(find.text('Workload'), findsNothing);
    await _tap(tester, find.text('Pockets'));
    expect(find.text('60% of 25.5 kg = 15.3 kg'), findsOne);
    await _tap(tester, find.byTooltip('Delete'));
    await _tap(tester, find.widgetWithText(TextButton, 'Delete'));
    expect(training().sessions, isEmpty);
    expect(find.text('No workouts yet'), findsOne);
  });

  testWidgets('measures a max, saved only once confirmed', (tester) async {
    final (progressor, container) = await _pump(tester, stored: training);
    List<GripMax> maxes() =>
        container.read(customTrainingProvider).requireValue.maxes;
    await tester.tap(find.widgetWithText(NavigationDestination, 'Measure'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Left 40.0 kg · Right —'), findsOne);
    await _tap(tester, find.text('20 mm edge'));

    Future<void> test(double kg) async {
      progressor
        ..pull(0, 1)
        ..pull(kg, 0.1)
        ..pull(10, 1);
      await tester.pump();
      await _tap(tester, _button('Stop'));
    }

    await _tap(tester, _button('Measure').first);
    await _startTest(tester, progressor);
    await test(1.5);
    // The 10 kg of the pull is the peak here.
    expect(find.text('Use 10.0 kg'), findsOne);
    await _tap(tester, _button('Retry'));
    await test(42);
    await _tap(tester, _button('Cancel'));
    expect(maxes(), hasLength(2));

    await _tap(tester, _button('Measure').first);
    expect(find.textContaining('Use '), findsNothing);
    await _startTest(tester, progressor);
    // The back gesture stops the test and leaves it.
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(container.read(gripMaxRecorderProvider).recording, isFalse);
    expect(find.text('Max history'), findsOne);

    await _tap(tester, _button('Measure').first);
    await _startTest(tester, progressor);
    await test(38);
    await _tap(tester, _button('Use 38.0 kg'));
    // The latest one counts, though lower.
    expect(find.text('38.0 kg'), findsOne);
    expect(find.textContaining('Latest peak · '), findsOne);
    expect(maxes().last.source, MaxSource.measured);
    expect(maxes().last.hand, Hand.left);
  });

  testWidgets('zeroes the load at rest before a max test', (tester) async {
    final (progressor, container) = await _pump(tester);
    await tester.tap(find.widgetWithText(NavigationDestination, 'Measure'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Peak force'));
    BenchmarkRecording recording() => container.read(gripMaxRecorderProvider);
    bool measuring() =>
        container.read(progressorProvider).measurement.isMeasuring;

    // The strap hangs from it.
    await _startTest(tester, progressor, restKg: 0.4);
    expect(progressor.tares, 1);
    expect(recording().recording, isTrue);
    await _tap(tester, _button('Stop'));

    // Already at zero.
    await _startTest(tester, progressor);
    expect(progressor.tares, 1);
    await _tap(tester, _button('Stop'));
    expect(measuring(), isFalse);

    // A tare that fails waits for the user, without starting.
    progressor.tareFails = true;
    await _tap(tester, _button('Start Test'));
    progressor.pull(0.4, 1.2);
    await tester.pumpAndSettle();
    expect(find.textContaining('did not zero'), findsOne);
    expect(recording().recording, isFalse);
    progressor.tareFails = false;
    await tester.tap(find.text('Try Again'));
    await tester.pump();
    progressor.pull(0.4, 1.2);
    await tester.pumpAndSettle();
    expect(progressor.tares, 2);
    expect(recording().recording, isTrue);
    await _tap(tester, _button('Stop'));

    // Not while the load moves, which the user can skip or cancel.
    await _tap(tester, _button('Start Test'));
    for (var i = 0; i < 20; i++) {
      progressor.pull(i.isEven ? 3 : 5, 0.1);
    }
    await tester.pump();
    expect(
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('5.0 kg'),
      ),
      findsOne,
    );
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(recording().recording, isFalse);
    expect(measuring(), isFalse);

    await _tap(tester, _button('Start Test'));
    await tester.tap(find.text('Skip'));
    await tester.pumpAndSettle();
    expect(recording().recording, isTrue);
    expect(progressor.tares, 2);
  });

  testWidgets('tests endurance against the earlier results', (tester) async {
    final (progressor, container) = await _pump(
      tester,
      stored: (
        grips: training.grips,
        maxes: training.maxes,
        templates: const [],
        sessions: const [],
        forceTests: [
          enduranceTest(20),
          enduranceTest(15, seconds: 30, day: 2),
          enduranceTest(18, hand: Hand.right, day: 3),
        ],
      ),
    );
    List<ForceTest> tests() =>
        container.read(customTrainingProvider).requireValue.forceTests;
    await tester.tap(find.widgetWithText(NavigationDestination, 'Measure'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Endurance'));
    // Only those of the same grip, hand and time.
    await _tap(tester, find.text('Left'));
    expect(find.text('15.0 kg over 30 s'), findsOne);
    await _tap(tester, find.text('10 s'));
    expect(find.text('20.0 kg over 10 s'), findsOne);
    expect(find.text('15.0 kg over 30 s'), findsNothing);

    // Let go too soon.
    await _startTest(tester, progressor);
    expect(find.text('Pull to start'), findsOne);
    progressor
      ..pull(0, 0.2)
      ..pull(24, 5);
    await tester.pump();
    expect(find.text('As hard as you can'), findsOne);
    expect(find.text('00:06'), findsOne);
    progressor.pull(0, 1);
    await tester.pumpAndSettle();
    expect(
      find.text('You let go before the end. There is no result.'),
      findsOne,
    );
    expect(container.read(progressorProvider).measurement.isMeasuring, isFalse);

    await _startTest(tester, progressor);
    progressor
      ..pull(0, 0.2)
      ..pull(24, 10.1);
    await tester.pumpAndSettle();
    expect(find.textContaining('Before: 20.0 kg over 10 s'), findsOne);
    await _tap(tester, _button('Save Result'));
    expect(find.text('Saved: 20 mm edge, left hand.'), findsOne);
    expect(tests(), hasLength(4));
    expect(tests().last.hand, Hand.left);
    expect((tests().last.result as EnduranceResult).meanKg, closeTo(24, 1e-6));
    // On to the other hand.
    expect(find.text('18.0 kg over 10 s'), findsOne);

    // The samples stop while the connection stays.
    await _startTest(tester, progressor);
    progressor
      ..pull(24, 5)
      ..stall();
    await tester.pumpAndSettle();
    expect(find.textContaining('Some samples were lost.'), findsOne);
    expect(container.read(progressorProvider).measurement.isMeasuring, isFalse);

    // Leaving stops a test.
    await _startTest(tester, progressor);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(container.read(forceTestProvider).recording, isFalse);
    expect(find.text('My grips'), findsOne);

    await _tap(tester, find.text('Endurance'));
    await _tap(tester, find.text('10 s'));
    await _tap(tester, find.byTooltip('Delete result').first);
    await _tap(tester, find.text('Delete'));
    expect(tests(), hasLength(3));
  });

  testWidgets('tests the Critical Force, apart from tests cut short', (
    tester,
  ) async {
    final (progressor, container) = await _pump(
      tester,
      stored: (
        grips: training.grips,
        maxes: training.maxes,
        templates: const [],
        sessions: const [],
        forceTests: [
          criticalForceTest([for (var rep = 0; rep < 24; rep++) 36.0 - rep]),
          criticalForceTest([30, 29, 28], day: 2),
        ],
      ),
    );
    await tester.tap(find.widgetWithText(NavigationDestination, 'Measure'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Critical Force'));
    await _tap(tester, find.text('Left'));
    expect(find.text('15.5 kg'), findsOne);
    expect(find.text('Not a whole test'), findsOne);
    expect(find.textContaining('3 of 24 reps'), findsOne);
    await _tap(tester, find.text('15.5 kg'));
    expect(find.text('Mean of the last 6'), findsOne);
    await tester.tapAt(const Offset(180, 20));
    await tester.pumpAndSettle();

    await _startTest(tester, progressor);
    progressor.pull(0, 0.2);
    for (var rep = 0; rep < 24; rep++) {
      progressor
        ..pull(20, 7)
        ..pull(0, 1);
      if (rep == 3) {
        await tester.pump();
        expect(find.text('Rep 5 of 24'), findsOne);
        expect(find.text('Let go'), findsOne);
        expect(find.text('00:03'), findsOne);
      }
      progressor.pull(0, 2);
    }
    await tester.pumpAndSettle();
    expect(find.text('24/24'), findsOne);
    // Against the last whole one.
    expect(find.textContaining('Before: 15.5 kg'), findsOne);
    await _tap(tester, _button('Save Result'));
    final saved = container
        .read(customTrainingProvider)
        .requireValue
        .forceTests
        .last;
    expect((saved.result as CriticalForceResult).criticalKg, closeTo(20, 0.3));

    // Stopped, it still shows its reps.
    await _startTest(tester, progressor);
    progressor
      ..pull(0, 0.2)
      ..pull(20, 7)
      ..pull(0, 1);
    await tester.pump();
    await _tap(tester, _button('Stop'));
    expect(find.text('You stopped it.'), findsOne);
    expect(find.text('1/24'), findsOne);
    expect(find.textContaining('Only a whole test'), findsOne);
  });

  testWidgets('tests the rate of force, with enough samples', (tester) async {
    final (progressor, container) = await _pump(
      tester,
      stored: (
        grips: training.grips,
        maxes: training.maxes,
        templates: const [],
        sessions: const [],
        forceTests: [rfdTest],
      ),
    );
    await tester.tap(find.widgetWithText(NavigationDestination, 'Measure'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Rate of force'));
    await _tap(tester, find.text('Left'));
    expect(find.text('210 kg/s from 20% to 80%'), findsOne);

    await _startTest(tester, progressor);
    expect(find.text('Stay still, then pull fast'), findsOne);
    progressor.pull(0, 1);
    await tester.pumpAndSettle();
    expect(find.textContaining('fewer than 60 times a second'), findsOne);

    await _startTest(tester, progressor);
    progressor.pull(0, 1.5, stepMs: 10);
    for (var kg = 1; kg <= 30; kg++) {
      progressor.pull(kg.toDouble(), 0.01, stepMs: 10);
    }
    progressor
      ..pull(30, 0.5, stepMs: 10)
      ..pull(0, 0.3, stepMs: 10);
    await tester.pumpAndSettle();
    expect(find.text('100 kg/s'), findsNWidgets(4));
    // The earlier one had other samples.
    expect(find.textContaining('Before:'), findsNothing);
    await _tap(tester, _button('Save Result'));
    final saved = container
        .read(customTrainingProvider)
        .requireValue
        .forceTests
        .last;
    expect((saved.result as RfdResult).midRate, closeTo(100, 1));
  });

  testWidgets('measures a peak without a grip, then saves it as its max', (
    tester,
  ) async {
    final (progressor, container) = await _pump(tester);
    List<GripMax> maxes() =>
        container.read(customTrainingProvider).requireValue.maxes;
    await tester.tap(find.widgetWithText(NavigationDestination, 'Measure'));
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Peak force'));
    expect(find.text('Current max'), findsNothing);

    Future<void> test(double kg) async {
      await _startTest(tester, progressor);
      progressor
        ..pull(0, 1)
        ..pull(kg, 1);
      await tester.pump();
      await _tap(tester, _button('Stop'));
    }

    await test(38);
    expect(find.text('38.0 kg'), findsWidgets);
    expect(find.textContaining('Use '), findsNothing);
    await _tap(tester, _button('New Grip'));
    await tester.enterText(find.byType(TextField), '20 mm edge');
    await tester.pumpAndSettle();
    await _tap(tester, _button('Save Grip'));

    // The pull stays; the only grip is chosen, the hand is not.
    expect(find.text('Choose the grip and hand to save.'), findsOne);
    final use = _button('Use 38.0 kg');
    expect(tester.widget<ButtonStyleButton>(use).enabled, isFalse);
    await _tap(tester, find.text('Right'));
    expect(
      find.text(
        'Sets the targets of 20 mm edge, right hand, in custom workouts.',
      ),
      findsOne,
    );
    await _tap(tester, use);
    expect(find.text('Saved: 20 mm edge, right hand 38.0 kg.'), findsOne);

    // Then the other hand, with a new pull.
    await test(35);
    // No pull starts while it saves, which clears it once stored.
    final stored = Completer<void>();
    _store.ready = stored.future;
    await _tap(tester, _button('Use 35.0 kg'));
    final retry = _button('Retry');
    expect(tester.widget<ButtonStyleButton>(retry).enabled, isFalse);
    stored.complete();
    await tester.pumpAndSettle();
    final start = _button('Start Test');
    expect(tester.widget<ButtonStyleButton>(start).enabled, isTrue);
    expect(
      [for (final max in maxes()) (max.hand, max.kg)],
      [(Hand.right, 38), (Hand.left, 35)],
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.textContaining('Left 35.0 kg · Right 38.0 kg'), findsOne);
  });

  testWidgets('edits, copies and reorders the blocks', (tester) async {
    final (_, container) = await _pump(tester, stored: training);
    WorkoutTemplate saved() =>
        container.read(customTrainingProvider).requireValue.templates.first;
    await _openCustom(tester);
    expect(find.text('2 blocks · 10 holds · 4:04'), findsOne);
    await _tap(tester, find.byTooltip('Workout actions'));
    await _tap(tester, find.text('Edit'));

    Future<void> act(int block, String action) async {
      await _tap(tester, find.byTooltip('Block actions').at(block));
      await _tap(tester, find.text(action));
    }

    expect(find.text('70% of 40.0 kg = 28.0 kg'), findsOne);
    expect(find.textContaining(', left hand'), findsOne);
    await act(0, 'Duplicate for other hand');
    expect(find.textContaining('No right hand max yet'), findsOne);
    await act(2, 'Move up');
    await _tap(tester, _button('Save Workout'));
    expect(
      [for (final block in saved().blocks) (block.gripId, block.hand)],
      [('edge', Hand.left), ('pocket', Hand.right), ('edge', Hand.right)],
    );
    expect(saved().blocks[2].toJson(), {
      ...edgeBlock.toJson(),
      'hand': 'right',
    });

    // Leaving with changes asks first.
    await _tap(tester, find.byTooltip('Workout actions'));
    await _tap(tester, find.text('Edit'));
    await act(0, 'Remove');
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Discard'));
    expect(saved().blocks, hasLength(3));
    expect(find.text('My Grips'), findsOne);
  });

  testWidgets('keeps a used grip as it is, and relinks an archived one', (
    tester,
  ) async {
    final (_, container) = await _pump(tester, stored: training);
    CustomTraining now() => container.read(customTrainingProvider).requireValue;
    await _openCustom(tester);
    await _tap(tester, _button('My Grips'));
    await _tap(tester, find.text('20 mm edge'));

    // Another name is the same grip, another position or other fingers are
    // not.
    await _tap(tester, find.byTooltip('Edit grip'));
    await tester.enterText(find.widgetWithText(TextField, 'Name'), 'Edge 20');
    await _tap(tester, _button('Save Grip'));
    expect(now().grips.first.id, 'edge');
    expect(now().grips.first.name, 'Edge 20');
    await _tap(tester, find.byTooltip('Edit grip'));
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Full crimp'));
    await _tap(tester, _button('Save Grip'));
    expect(find.text('Save as a new grip?'), findsOne);
    await _tap(tester, _button('Cancel'));
    // A second tap clears the position.
    await _tap(tester, find.widgetWithText(ChoiceChip, 'Full crimp'));
    await _tap(tester, find.widgetWithText(FilterChip, 'Little'));
    await _tap(tester, _button('Save Grip'));
    await _tap(tester, _button('Save as New'));
    expect(now().grips, hasLength(3));
    expect(now().grips.first.fingers, edge.fingers);
    expect(now().grips.last.position, isNull);
    expect(find.text('No max yet'), findsNWidgets(2));

    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    await _tap(tester, find.text('Edge 20').first);
    await _tap(tester, find.byTooltip('Archive grip'));
    expect(find.textContaining('Used by Edge and pockets'), findsOne);
    await _tap(tester, find.text('Choose later'));
    await _tap(tester, find.text('Two-finger pocket').last);
    await _tap(tester, _button('Archive'));
    expect(now().grips.first.archived, isTrue);
    expect(now().templates.single.blocks.first.gripId, 'pocket');
    await _tap(tester, find.text('Archived (1)'));
    await _tap(tester, _button('Restore'));
    expect(now().grips.first.archived, isFalse);
  });

  testWidgets('trains in a range of kg without a max', (tester) async {
    final (progressor, container) = await _pump(
      tester,
      stored: (
        grips: const [edge],
        maxes: const [],
        templates: const [
          WorkoutTemplate(id: 'a', name: 'Edges', blocks: [edgeBlock]),
        ],
        sessions: const [],
        forceTests: const [],
      ),
    );
    await _openCustom(tester);
    await _tap(tester, find.byTooltip('Workout actions'));
    await _tap(tester, find.text('Edit'));
    await _type(tester, _field('Up to (% of max)'), '60');
    expect(find.text('71 to 100'), findsOne);
    await _tap(tester, find.text('kg'));
    await _tap(tester, _button('Save Workout'));
    expect(find.text('Over 0, up to 500'), findsOne);
    await _type(tester, _field('Target (kg)'), '10');
    await _type(tester, _field('Up to (kg)'), '9');
    expect(find.text('Over 10, up to 500'), findsOne);
    await _type(tester, _field('Up to (kg)'), '12,5');
    await _type(tester, _field('Reps'), '1');
    // Past the message over the button.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    await _tap(tester, _button('Save Workout'));

    await _tap(tester, find.text('Edges'));
    expect(find.text('10.0–12.5 kg'), findsOne);
    await _tap(tester, _button('Start Workout'));
    progressor
      ..pull(0, 0.3)
      ..pull(12, 3);
    await tester.pump();
    expect(find.text('On target: 10.0–12.5 kg'), findsOne);
    progressor.pull(9, 1);
    await tester.pump();
    expect(find.text('1.0 kg below 10.0 kg'), findsOne);
    progressor.pull(14, 4);
    await tester.pump();
    expect(find.textContaining('Last set: 2.9 s of 7.0 s in range'), findsOne);
    await _tap(tester, _button('Stop'));
    await _tap(tester, _button('Save Reps'));
    expect(find.text('In range'), findsOne);
    expect(container.read(customTrainingProvider).requireValue.maxes, isEmpty);
  });

  testWidgets('compares the hands on a grip', (tester) async {
    final (_, container) = await _pump(
      tester,
      stored: (
        grips: const [edge],
        maxes: [
          gripMax('edge', Hand.left, 40),
          gripMax('edge', Hand.right, 50, day: 2),
        ],
        templates: const [],
        sessions: const [],
        forceTests: const [],
      ),
      textScale: 1.6,
    );
    await _openCustom(tester);
    await _tap(tester, _button('My Grips'));
    await _tap(tester, find.text(edge.name));
    expect(find.text('Left hand: 80% of the right'), findsOne);
    expect(find.textContaining('days apart'), findsNothing);

    // One of long ago, then one typed in.
    final notifier = container.read(customTrainingProvider.notifier);
    Future<void> add(MaxSource source, DateTime date) async {
      await notifier.addMax(
        GripMax(
          id: '$date',
          gripId: 'edge',
          hand: Hand.right,
          kg: 32,
          source: source,
          date: date,
        ),
      );
      await tester.pumpAndSettle();
    }

    await add(MaxSource.measured, DateTime(2027, 2));
    expect(find.text('Right hand: 80% of the left'), findsOne);
    expect(find.textContaining('Measured 62 days apart'), findsOne);
    await add(MaxSource.entered, DateTime(2027, 2, 2));
    expect(find.textContaining('cannot be compared'), findsOne);
  });

  testWidgets('shows a shared workout and matches its grips', (tester) async {
    final (_, container) = await _pump(
      tester,
      stored: (
        grips: const [edge],
        maxes: training.maxes,
        templates: const [],
        sessions: const [],
        forceTests: const [],
      ),
      textScale: 1.6,
    );
    unawaited(
      Navigator.of(tester.element(find.byType(CrimpdeqScreen))).push(
        MaterialPageRoute<void>(
          builder: (context) => const ImportWorkoutPage(
            file: (template: template, grips: [edge, pocket]),
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Edge and pockets'), findsOne);
    expect(find.text('70% of max'), findsOne);
    expect(find.text('Block 2 · Two-finger pocket'), findsOne);
    // The edge is there already, the pocket is new.
    expect(find.text('Add as a new grip'), findsOne);
    await _tap(tester, _button('Add Workout'));

    final now = container.read(customTrainingProvider).requireValue;
    expect(now.grips.map((grip) => grip.name), [edge.name, pocket.name]);
    expect(now.templates.single.blocks.first.gripId, 'edge');
    await _openCustom(tester);
    expect(find.text('Edge and pockets'), findsOne);
    await _tap(tester, find.byTooltip('Workout actions'));
    expect(find.text('Export'), findsOne);
  });

  for (final scale in [1.0, 1.6]) {
    testWidgets('fits a phone at $scale× text', (tester) async {
      final (progressor, _) = await _pump(
        tester,
        stored: training,
        textScale: scale,
      );
      await _openCustom(tester);
      await _tap(tester, find.byTooltip('Workout actions'));
      await _tap(tester, find.text('Edit'));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Edge and pockets'));
      await _tap(tester, _button('Start Workout'));
      progressor
        ..pull(0, 0.3)
        ..pull(28, 3)
        ..pull(0, 1.2);
      await tester.pump();
      // A short rep can be held again.
      expect(find.byTooltip('rep 1 held 2.9 s of 7 s'), findsOne);
      expect(find.text('Redo Rep 1'), findsOne);
      await _tap(tester, _button('Stop'));
      await _tap(tester, _button('Discard'));
    });

    testWidgets('runs on its timer without a device at $scale× text', (
      tester,
    ) async {
      final (_, container) = await _pump(
        tester,
        stored: (
          grips: training.grips,
          maxes: const [],
          templates: training.templates,
          sessions: const [],
          forceTests: const [],
        ),
        textScale: scale,
        connected: false,
      );
      await _openCustom(tester);
      await _tap(tester, find.text('Edge and pockets'));
      expect(_enabled(tester, 'Start Workout'), isFalse);
      await _tap(tester, _button('Run Timer Only'));
      expect(find.text('READY'), findsOne);
      expect(find.text('Next: Left hand · 20 mm edge'), findsOne);
      await tester.pump(const Duration(seconds: 10));
      expect(find.text('PULL'), findsOne);
      expect(find.text('Hold'), findsOne);
      expect(find.text('00:07'), findsOne);
      await tester.pump(const Duration(seconds: 7));
      expect(find.text('REST'), findsOne);
      await _tap(tester, _button('Stop'));
      await _tap(tester, _button('Save Reps'));
      expect(find.text('Force'), findsNothing);
      container.read(workoutProvider.notifier).rateExertion(5);
      await tester.pumpAndSettle();
      await _tap(tester, _button('Save Results'));
      await _tap(tester, _button('View History'));
      expect(find.textContaining('timer only, not measured'), findsOne);
      await _tap(tester, find.text('Edge and pockets'));
      expect(find.text('Workload'), findsNothing);
    });
  }
}

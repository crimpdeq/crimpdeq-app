import 'package:crimpdeq/analysis/calibration_curve.dart';
import 'package:crimpdeq/analysis/opengrips_curve.dart';
import 'package:crimpdeq/models/custom_models.dart';
import 'package:crimpdeq/models/live_models.dart';
import 'package:crimpdeq/models/progressor_models.dart';
import 'package:crimpdeq/models/training_models.dart';
import 'package:crimpdeq/protocol/progressor_protocol.dart';
import 'package:crimpdeq/providers/custom_provider.dart';
import 'package:crimpdeq/providers/live_provider.dart';
import 'package:crimpdeq/providers/progressor_provider.dart';
import 'package:crimpdeq/providers/recordings_provider.dart';
import 'package:crimpdeq/providers/schedule_provider.dart';
import 'package:crimpdeq/providers/theme_mode_provider.dart';
import 'package:crimpdeq/providers/training_provider.dart';
import 'package:crimpdeq/providers/warmup_provider.dart';
import 'package:crimpdeq/screens/crimpdeq_screen.dart';
import 'package:crimpdeq/theme.dart';
import 'package:crimpdeq/widgets/benchmark_widgets.dart';
import 'package:crimpdeq/widgets/connection_widgets.dart';
import 'package:crimpdeq/widgets/chart_widgets.dart';
import 'package:crimpdeq/widgets/live_widgets.dart';
import 'package:crimpdeq/widgets/measurement_widgets.dart';
import 'package:crimpdeq/widgets/training_charts.dart';
import 'package:crimpdeq/widgets/training_common.dart';
import 'package:fl_chart/fl_chart.dart';

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_riverpod/misc.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/calibration_details.dart';
import '../support/custom_training.dart' show edge, gripMax, pocket;
import '../support/declining_store.dart';
import '../support/fake_notifications.dart';

/// Serves a fixed state and records the commands instead of using Bluetooth.
class _FakeProgressor extends ProgressorNotifier {
  _FakeProgressor(this.initialState);

  final ProgressorState initialState;
  final calls = <String>[];

  @override
  ProgressorState build() => initialState;

  void set(ProgressorState progressor) => state = progressor;

  @override
  Future<CalibrationPointRemoval> removeCalibrationPoint(int index) async {
    calls.add('remove $index');
    return CalibrationPointRemoval.removed;
  }

  @override
  void resetMeasurement() => calls.add('reset');

  @override
  Future<void> startMeasurement() async => calls.add('start');

  @override
  Future<bool> tareScale() async {
    calls.add('tare');
    return true;
  }

  @override
  Future<void> defaultCalibration() async => calls.add('defaultCalibration');

  @override
  Future<CalibrationCommandResult?> selectCalibrationModel(
    CalibrationModel model,
  ) async {
    calls.add('select ${model.name}');
    return (
      opCode: ControlOpCode.setCalibrationModel.value,
      disposition: CalibrationDisposition.rejected,
      error: CalibrationError.notEnoughLoadLevels,
    );
  }

  @override
  Future<CalibrationCommandResult?> setZero() async {
    calls.add('zero');
    return null;
  }

  @override
  Future<void> disconnect() async => calls.add('disconnect');

  @override
  Future<void> startScanning() async => calls.add('scan');
}

/// A finished benchmark pull, or one still recording.
class _Recorded extends BenchmarkRecorder {
  _Recorded(this.bestKg, {this.recording = false, this.missedRange});

  final double bestKg;
  final bool recording;
  final ({double min, double max})? missedRange;

  @override
  BenchmarkRecording build() => (
    recording: recording,
    elapsedSeconds: 6,
    bestKg: bestKg,
    missedRange: missedRange,
    trace: const [],
  );
}

/// A peak already pulled, which opening its page does not clear.
class _KeptPeak extends _Recorded {
  _KeptPeak(super.bestKg, {super.missedRange});

  @override
  void clear() {}
}

/// A live recording in a fixed state that records its resets, finishes,
/// openings and deletions.
class _FixedLive extends LiveRecorder {
  _FixedLive([this.initialState = const LiveState()]);

  final LiveState initialState;
  final calls = <String>[];

  @override
  LiveState build() => initialState;

  void set(LiveState live) => state = live;

  @override
  Future<void> start() async => calls.add('start');

  @override
  void resetPeak() => calls.add('resetPeak');

  @override
  Future<void> finish() async => calls.add('finish');

  @override
  Future<void> open(SavedRecording saved) async =>
      calls.add('open ${saved.id}');

  @override
  Future<void> delete(SavedRecording saved) async =>
      calls.add('delete ${saved.id}');
}

/// Saved live recordings, fixed.
class _FixedSavedRecordings extends SavedRecordingsNotifier {
  _FixedSavedRecordings(this.saved, {this.unreadable = 0});

  final List<SavedRecording> saved;

  @override
  final int unreadable;

  @override
  Future<List<SavedRecording>> build() async => saved;
}

/// A finished live recording, neither saved nor exported.
final _finishedRecording = LiveRecording(
  startedAt: DateTime(2026, 10, 27, 7, 20, 5),
  thresholdKg: 2,
  trace: const [FlSpot(0, 1), FlSpot(64.9, 22.4)],
  peak: const FlSpot(64.9, 22.45),
  attempts: const [
    (startSeconds: 3.2, seconds: 7.5, peakKg: 18),
    (startSeconds: 61.6, seconds: 3.3, peakKg: 22.45),
  ],
  samples: const [
    WeightMeasurement(weightKg: 1, timestampUs: 0),
    WeightMeasurement(weightKg: 22.45, timestampUs: 64900000),
  ],
);

/// The files handed to the share sheet, which answers with [results] in turn,
/// then that it does not know.
List<Map<Object?, Object?>> _mockShare(
  WidgetTester tester, [
  List<String> results = const [],
]) {
  final shared = <Map<Object?, Object?>>[];
  final messenger = tester.binding.defaultBinaryMessenger;
  final temp = Directory.systemTemp.createTempSync('crimpdeq_test');
  addTearDown(() => temp.deleteSync(recursive: true));
  messenger.setMockMethodCallHandler(
    const MethodChannel('plugins.flutter.io/path_provider'),
    (call) async => temp.path,
  );
  messenger.setMockMethodCallHandler(
    const MethodChannel('dev.fluttercommunity.plus/share'),
    (call) async {
      shared.add(call.arguments as Map<Object?, Object?>);
      return results.elementAtOrNull(shared.length - 1) ??
          'dev.fluttercommunity.plus/share/unavailable';
    },
  );
  addTearDown(() {
    for (final channel in [
      'plugins.flutter.io/path_provider',
      'dev.fluttercommunity.plus/share',
    ]) {
      messenger.setMockMethodCallHandler(MethodChannel(channel), null);
    }
  });
  return shared;
}

/// Taps the last Export CSV button, and waits for its file to be shared. It is
/// written outside the fake async zone, like the question that led to it.
Future<void> _tapExport(
  WidgetTester tester,
  List<Map<Object?, Object?>> shared,
) async {
  final before = shared.length;
  await tester.runAsync(() async {
    await tester.tap(find.text('Export CSV').last);
    for (var i = 0; i < 50 && shared.length == before; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
    // For its answer to arrive.
    await Future<void>.delayed(const Duration(milliseconds: 10));
  });
  await tester.pumpAndSettle();
  expect(shared, hasLength(before + 1));
}

const _deviceId = '00:11:22:33:44:55';

final _connected = DeviceConnection(
  device: BluetoothDevice.fromId(_deviceId),
  deviceName: 'Progressor_1A2B',
  writeCharacteristic: BluetoothCharacteristic(
    remoteId: const DeviceIdentifier(_deviceId),
    serviceUuid: Guid(progressorServiceUuid),
    characteristicUuid: Guid(progressorWriteCharUuid),
  ),
  bluetoothReady: true,
  status: 'Connected to Progressor',
);

/// A workout in a fixed state.
class _FixedWorkout extends WorkoutNotifier {
  _FixedWorkout(this.initialState);

  final WorkoutState initialState;

  @override
  WorkoutState build() => initialState;

  void set(WorkoutState workout) => state = workout;
}

/// An idle workout that records its starts instead of measuring.
class _StartedWorkout extends _FixedWorkout {
  _StartedWorkout() : super(const WorkoutState());

  final starts = <({List<WorkoutPlan> plans, bool alternating})>[];

  @override
  Future<void> start(
    List<WorkoutPlan> plans, {
    bool alternating = false,
  }) async => starts.add((plans: plans, alternating: alternating));
}

/// A workout that starts once the device answers.
class _SlowWorkout extends _FixedWorkout {
  _SlowWorkout() : super(const WorkoutState());

  final started = Completer<void>();

  @override
  Future<void> start(
    List<WorkoutPlan> plans, {
    bool alternating = false,
  }) async {
    await started.future;
    state = WorkoutState(plans: plans, phase: WorkoutPhase.hold);
  }
}

/// A workout in a fixed state that records its redone reps.
class _RedoneWorkout extends _FixedWorkout {
  _RedoneWorkout(super.initialState);

  var redone = 0;

  @override
  void redoRep() => redone++;
}

/// A workout in a fixed state that records how it stops.
class _StoppedWorkout extends _FixedWorkout {
  _StoppedWorkout(super.initialState);

  final stops = <String>[];

  @override
  Future<void> stop() async => stops.add('discard');

  @override
  Future<void> stopKeepingReps() async => stops.add('keep');
}

/// A warm-up in a fixed state.
class _FixedWarmup extends WarmupNotifier {
  _FixedWarmup(this.initialState);

  final WarmupState initialState;

  @override
  WarmupState build() => initialState;

  void set(WarmupState warmup) => state = warmup;
}

/// An idle warm-up that records its starts instead of measuring.
class _StartedWarmup extends _FixedWarmup {
  _StartedWarmup() : super(const WarmupState());

  final starts = <WarmupKind>[];

  @override
  Future<void> start(WarmupKind kind, List<WarmupStep> steps) async =>
      starts.add(kind);
}

/// Opens the training pages, or the device tools from the app bar menu.
Future<_FakeProgressor> _pumpScreen(
  WidgetTester tester,
  ProgressorState state, {
  bool deviceTools = true,
  List<Override> overrides = const [],
  FakeNotifications? notifications,
  Directory? recordings,
}) async {
  notifications ??= FakeNotifications();
  final fake = _FakeProgressor(state);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        progressorProvider.overrideWith(() => fake),
        trainingNotificationsProvider.overrideWithValue(notifications),
        // Without one, live recordings are not saved, as on the web.
        recordingsDirectoryProvider.overrideWith((ref) async => recordings),
        ...overrides,
      ],
      child: MaterialApp(theme: buildDarkTheme(), home: const CrimpdeqScreen()),
    ),
  );
  if (deviceTools) {
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Device tools'));
    // Pumps for the route transition, since a pending calibration point
    // animates without settling.
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
  } else {
    // Loads the training log.
    await tester.pump();
  }
  return fake;
}

/// Opens a training page from the navigation bar.
Future<void> _openPage(WidgetTester tester, String label) async {
  await tester.tap(find.widgetWithText(NavigationDestination, label));
  await tester.pumpAndSettle();
}

/// Opens the live force from the Measure page.
Future<void> _openLive(WidgetTester tester) async {
  await _openPage(tester, 'Measure');
  await tester.tap(find.text('Live force'));
  await tester.pumpAndSettle();
}

/// Opens the benchmarks from the Measure page.
Future<void> _openBenchmarks(WidgetTester tester) async {
  await _openPage(tester, 'Measure');
  await tester.tap(find.text('5 s benchmark'));
  await tester.pumpAndSettle();
}

/// Unfolds the benchmark history of the first tool with benchmarks.
Future<void> _openBenchmarkHistory(WidgetTester tester) async {
  final history = find.widgetWithText(ExpansionTile, 'History');
  await tester.ensureVisible(history.first);
  await tester.tap(history.first);
  await tester.pumpAndSettle();
}

/// Taps a segment, such as a tool or hand, of the first selector with it.
Future<void> _select(WidgetTester tester, String label) async {
  await tester.tap(find.text(label).first);
  await tester.pumpAndSettle();
}

/// Opens the choices of the next workout.
Future<void> _changeWorkout(WidgetTester tester) async {
  final change = find.text('Change Workout');
  await tester.ensureVisible(change);
  await tester.pumpAndSettle();
  await tester.tap(change);
  await tester.pumpAndSettle();
}

/// Chooses a workout type in the next workout's choices.
Future<void> _selectType(WidgetTester tester, String label) async {
  await _changeWorkout(tester);
  final type = find.ancestor(
    of: find.textContaining(RegExp('^$label( · suggested)?\$')),
    matching: find.byType(ListTile),
  );
  await tester.ensureVisible(type);
  await tester.pumpAndSettle();
  await tester.tap(type);
  await tester.pumpAndSettle();
  expect(tester.widget<ListTile>(type).selected, isTrue);
  await tester.pageBack();
  await tester.pumpAndSettle();
}

/// Details as the provider assembles them from the firmware notifications.
CalibrationDetails _details({
  CalibrationModel model = CalibrationModel.quadratic,
  CalibrationError? pending,
  List<({double raw, double weightKg, double fittedKg})> points = const [
    (raw: 0, weightKg: 0, fittedKg: 0),
    (raw: 250000, weightKg: 25, fittedKg: 25.1),
    (raw: 500000, weightKg: 50, fittedKg: 49.9),
    (raw: 750000, weightKg: 75, fittedKg: 75),
  ],
}) {
  final reader = CalibrationDetailsReader();
  CalibrationDetails? details;
  for (final frame in calibrationDetailFrames(
    model: model,
    coefficients: model == CalibrationModel.linear
        ? const [0.1, 0, 0, 0]
        : const [1, 99, 0, 0],
    scale: 750000,
    loadMaxKg: 75,
    rmsKg: 0.0707,
    maxAbsKg: 0.1,
    pending: pending,
    points: points,
  )) {
    details = reader.add(
      decodeMessage(parseFrame(frame)!) as CalibrationDetail,
    );
  }
  return details!;
}

CalibrationState _calibrationWith(CalibrationDetails details) =>
    CalibrationState(
      supportsModels: true,
      details: details,
      factor: details.linearFactor,
      points: [
        for (final point in details.points)
          (raw: point.raw, weightKg: point.weightKg),
      ],
    );

const _benchmark =
    '{"date":"2026-10-26T10:00:00.000","tool":"Photon","hand":"right",'
    '"forceKg":30}';

/// A benchmark for every tool and hand, which the warm-ups need.
final _allBenchmarks = [
  for (final (tool, hand, forceKg) in [
    ('Photon', 'left', 20),
    ('Photon', 'right', 30),
    ('Spark', 'left', 40),
    ('Spark', 'right', 50),
  ])
    '{"date":"2026-10-26T10:00:00.000","tool":"$tool","hand":"$hand",'
        '"forceKg":$forceKg}',
].join(',');

void main() {
  // Measure the app bar with the bundled font instead of the test font.
  setUpAll(() async {
    TestWidgetsFlutterBinding.ensureInitialized();
    final inter = FontLoader(interFont);
    for (final weight in ['Regular', 'SemiBold', 'Bold', 'ExtraBold']) {
      inter.addFont(rootBundle.load('assets/fonts/Inter-$weight.ttf'));
    }
    await inter.load();
  });
  setUp(() => SharedPreferences.setMockInitialValues({}));

  testWidgets('shows the device and opens its details', (tester) async {
    final fake = await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        deviceInfo: const DeviceInfo(
          firmwareVersion: '1.2.3',
          batteryMillivolts: 3840,
          sampleRate: 80,
        ),
      ),
      deviceTools: false,
    );

    expect(find.text('Progressor_1A2B'), findsOneWidget);
    expect(find.text('~50% · 3.84 V'), findsOneWidget);
    expect(find.byIcon(Icons.battery_3_bar), findsOneWidget);
    expect(find.text('1.2.3'), findsNothing);

    await tester.tap(find.text('Progressor_1A2B'));
    await tester.pumpAndSettle();
    expect(find.text(_deviceId), findsOneWidget);
    expect(find.text('1.2.3'), findsOneWidget);
    expect(find.text('~50%'), findsOneWidget);
    expect(find.text('3.84 V'), findsOneWidget);
    expect(find.text('80 Hz'), findsOneWidget);
    expect(fake.calls, isEmpty);

    // Disconnecting takes the menu, so a stray tap does not end a workout.
    await tester.tap(find.text('Disconnect'));
    // The menu closes before the action.
    await tester.pump();
    expect(fake.calls, ['disconnect']);
  });

  testWidgets('prefers the fuel gauge charge over the voltage estimate', (
    tester,
  ) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        deviceInfo: const DeviceInfo(
          batteryMillivolts: 3840,
          batteryPercent: 21,
          batteryCharging: true,
        ),
      ),
      deviceTools: false,
    );

    expect(find.text('21% · 3.84 V'), findsOneWidget);
    expect(find.byIcon(Icons.battery_charging_full), findsOneWidget);
    await tester.tap(find.text('Progressor_1A2B'));
    await tester.pumpAndSettle();
    expect(find.text('21%, charging'), findsOneWidget);
  });

  testWidgets('wraps a UUID device ID in the details on a phone', (
    tester,
  ) async {
    // iOS, macOS and Web identify devices by UUID instead of MAC address.
    const uuid = '6E400001-B5A3-F393-E0A9-E50E24DCCA9E';
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected.copyWith(device: BluetoothDevice.fromId(uuid)),
      ),
      deviceTools: false,
    );

    await tester.tap(find.text('Progressor_1A2B'));
    await tester.pumpAndSettle();
    expect(tester.getRect(find.text(uuid)).right, lessThanOrEqualTo(360));
  });

  testWidgets('shows the connection state without a device', (tester) async {
    await _pumpScreen(
      tester,
      const ProgressorState(
        connection: DeviceConnection(bluetoothReady: true, isScanning: true),
      ),
      deviceTools: false,
    );

    expect(find.text('Scanning…'), findsOneWidget);
    expect(find.byIcon(Icons.arrow_drop_down), findsNothing);
  });

  for (final (name, physicalSize, pixelRatio) in [
    ('394 dp phone', const Size(1280, 2772), 3.25),
    ('360 dp phone', const Size(1080, 2340), 3.0),
  ]) {
    testWidgets(
      'fits the status between the logo and the menu button on a $name',
      (tester) async {
        tester.view.physicalSize = physicalSize;
        tester.view.devicePixelRatio = pixelRatio;
        addTearDown(tester.view.reset);
        await _pumpScreen(
          tester,
          ProgressorState(
            connection: _connected,
            deviceInfo: const DeviceInfo(
              firmwareVersion: '2.0.4',
              batteryMillivolts: 3750,
            ),
          ),
          deviceTools: false,
        );

        final logo = tester.getRect(find.byType(Image));
        final menuButton = tester.getRect(find.byTooltip('More'));
        for (final text in ['Progressor_1A2B', '~25%']) {
          final rect = tester.getRect(find.text(text));
          expect(rect.left, greaterThanOrEqualTo(logo.right), reason: text);
          expect(rect.right, lessThanOrEqualTo(menuButton.left), reason: text);
          expect(
            tester
                .renderObject<RenderParagraph>(find.text(text))
                .didExceedMaxLines,
            isFalse,
            reason: '$text is truncated',
          );
        }
      },
    );
  }

  testWidgets('warns when the battery runs out', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        deviceInfo: const DeviceInfo(lowBattery: true),
      ),
    );

    expect(find.textContaining('Battery empty'), findsOneWidget);
  });

  testWidgets('offers the app settings when scanning needs them', (
    tester,
  ) async {
    await _pumpScreen(
      tester,
      const ProgressorState(
        connection: DeviceConnection(
          bluetoothReady: true,
          needsSettings: true,
          status: 'Scan failed: permission denied',
        ),
      ),
    );

    expect(find.text('Open App Settings'), findsOneWidget);
    expect(find.text('Scan failed: permission denied'), findsOneWidget);
    expect(find.byType(TabBar), findsNothing);
  });

  testWidgets('shows the force summary and resets the window', (tester) async {
    final fake = await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        measurement: const MeasurementState(
          isMeasuring: true,
          currentKg: 12.345,
          minKg: -0.5,
          peakKg: 30.1,
          peakRfdKgPerS: 152.34,
          elapsedUs: 4200000,
          receivedData: [WeightMeasurement(weightKg: 12.345, timestampUs: 1)],
        ),
      ),
    );
    await tester.tap(find.text('Measurements'));
    await tester.pumpAndSettle();

    expect(find.text('12.35 kg'), findsOneWidget);
    expect(find.text('-0.50 kg'), findsOneWidget);
    expect(find.text('30.10 kg'), findsOneWidget);
    expect(find.text('152.3 kg/s'), findsOneWidget);
    expect(find.textContaining('Elapsed: 4.2 s'), findsOneWidget);

    await tester.tap(find.text('Tare'));
    await tester.tap(find.text('Reset'));
    expect(fake.calls, ['tare', 'reset']);
  });

  for (final isMeasuring in [false, true]) {
    testWidgets('${isMeasuring ? 'locks' : 'offers'} the sample rate '
        '${isMeasuring ? 'while' : 'when not'} measuring', (tester) async {
      await _pumpScreen(
        tester,
        ProgressorState(
          connection: _connected,
          deviceInfo: const DeviceInfo(sampleRate: 175),
          measurement: MeasurementState(isMeasuring: isMeasuring),
        ),
      );
      await tester.tap(find.text('Measurements'));
      await tester.pumpAndSettle();

      final selector = tester.widget<DropdownButton<int>>(
        find.byType(DropdownButton<int>),
      );
      expect(selector.onChanged == null, isMeasuring);
    });
  }

  testWidgets('draws the measurements once for each reading', (tester) async {
    ProgressorState reading(double intervalMs) => ProgressorState(
      connection: _connected,
      measurement: const MeasurementState(
        isMeasuring: true,
        currentKg: 12,
        receivedData: [WeightMeasurement(weightKg: 12, timestampUs: 1)],
      ),
      performance: PerformanceMetrics(notifyIntervalHistory: [50, intervalMs]),
    );
    final progressor = await _pumpScreen(tester, reading(50));
    await tester.tap(find.text('Measurements'));
    await tester.pumpAndSettle();
    final chart = find.descendant(
      of: find.byType(NotifyIntervalCard),
      matching: find.byType(LineChart),
    );
    // Not built out of view.
    expect(chart, findsNothing);
    await tester.scrollUntilVisible(
      find.byType(NotifyIntervalCard),
      200,
      scrollable: find.descendant(
        of: find.byType(MeasurementTab),
        matching: find.byWidgetPredicate(
          (widget) => widget is Scrollable && widget.axis == Axis.vertical,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(chart, findsOne);

    // An animation would draw every frame, up to the next reading.
    progressor.set(reading(60));
    await tester.pump();
    expect(tester.binding.hasScheduledFrame, isFalse);
  });

  testWidgets('shows dashes before any sample arrives', (tester) async {
    await _pumpScreen(tester, ProgressorState(connection: _connected));
    await tester.tap(find.text('Measurements'));
    await tester.pumpAndSettle();

    expect(find.text('—'), findsNWidgets(4));
  });

  testWidgets('checks the calibration against the device line', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: const CalibrationState(
          factor: 1,
          points: [
            (raw: 0, weightKg: 0),
            (raw: 10000, weightKg: 10.3),
            (raw: 20000, weightKg: 20),
          ],
        ),
      ),
    );

    expect(find.text('1.000000 g/count'), findsOneWidget);
    expect(
      find.textContaining('Calibration-fit residuals: max 0.300 kg (1.50%'),
      findsOneWidget,
    );
    expect(find.text('-0.300'), findsOneWidget);
  });

  testWidgets('shows the calibration-fit residuals the device reports', (
    tester,
  ) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: _calibrationWith(_details()),
      ),
    );

    expect(
      tester
          .widget<SegmentedButton<CalibrationModel>>(
            find.byType(SegmentedButton<CalibrationModel>),
          )
          .selected,
      {CalibrationModel.quadratic},
    );
    expect(find.text('0.00 – 75.00 kg'), findsOneWidget);
    // A nonlinear curve has no single factor.
    expect(find.text('Factor'), findsNothing);
    expect(
      find.text(
        'Calibration-fit residuals: max 0.100 kg (0.13%) · RMS 0.071 kg',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('not the accuracy at other loads'),
      findsOneWidget,
    );
    // Fitted loads and residuals of the device, not of a factor.
    expect(find.text('25.100'), findsOneWidget);
    expect(find.text('0.100'), findsOneWidget);
    expect(find.text('-0.100'), findsOneWidget);
  });

  testWidgets('asks the device for a model and reports its answer', (
    tester,
  ) async {
    final fake = await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: _calibrationWith(_details(model: CalibrationModel.linear)),
      ),
    );

    final segments = find.byType(SegmentedButton<CalibrationModel>);
    expect(
      tester.widget<SegmentedButton<CalibrationModel>>(segments).selected,
      {CalibrationModel.linear},
    );
    for (final label in ['Linear', 'Quadratic', 'Piecewise']) {
      expect(
        find.descendant(of: segments, matching: find.text(label)),
        findsOneWidget,
      );
    }
    expect(find.text('0.100000 g/count'), findsOneWidget);
    // The descriptions are one tap away, not on the card.
    expect(find.textContaining('Needs 6 different loads'), findsNothing);
    await tester.tap(find.byTooltip('About the calibration models'));
    await tester.pumpAndSettle();
    expect(find.textContaining('Needs 6 different loads'), findsOneWidget);
    await tester.tap(find.text('Close'));
    await tester.pumpAndSettle();
    // A linear reading is the same with any zero.
    expect(find.text('Set Unloaded Zero'), findsNothing);

    await tester.tap(find.text('Piecewise'));
    await tester.pumpAndSettle();
    expect(fake.calls, ['select piecewise']);
    // The device keeps the linear model, and the selector shows it.
    expect(
      find.text(
        'Could not use Piecewise linear. ${CalibrationError.notEnoughLoadLevels.message} '
        'The device keeps Linear.',
      ),
      findsOneWidget,
    );
    expect(
      tester.widget<SegmentedButton<CalibrationModel>>(segments).selected,
      {CalibrationModel.linear},
    );
  });

  testWidgets('sets the unloaded zero only after confirmation', (tester) async {
    final fake = await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: _calibrationWith(_details()),
      ),
    );
    final zero = find.widgetWithText(OutlinedButton, 'Set Unloaded Zero');
    await tester.ensureVisible(zero);

    await tester.tap(zero);
    await tester.pumpAndSettle();
    expect(find.text('Set unloaded zero?'), findsOneWidget);
    expect(find.textContaining('use Tare instead'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(fake.calls, isEmpty);

    await tester.tap(zero);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Set Zero'));
    await tester.pumpAndSettle();
    expect(fake.calls, ['zero']);
    expect(
      find.text('The device did not answer, so the zero may not be set.'),
      findsOneWidget,
    );
  });

  testWidgets('fits the calibration model card on a 360 dp phone', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: _calibrationWith(
          _details(
            model: CalibrationModel.piecewise,
            pending: CalibrationError.insufficientSegmentSupport,
          ),
        ),
      ),
    );

    // Rendering would fail on an overflow.
    final selector = find.byType(SegmentedButton<CalibrationModel>);
    expect(tester.getRect(selector).right, lessThanOrEqualTo(360));
  });

  testWidgets('keeps the model and zero while measuring', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: _calibrationWith(_details()),
        measurement: const MeasurementState(isMeasuring: true),
      ),
    );

    final selector = tester.widget<SegmentedButton<CalibrationModel>>(
      find.byType(SegmentedButton<CalibrationModel>),
    );
    expect(selector.onSelectionChanged, isNull);
    expect(
      find.text('Stop the measurement to change the model or the zero.'),
      findsOneWidget,
    );
    final zero = find.widgetWithText(OutlinedButton, 'Set Unloaded Zero');
    await tester.ensureVisible(zero);
    expect(tester.widget<OutlinedButton>(zero).onPressed, isNull);
  });

  testWidgets('offers only the linear model on older firmware', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: const CalibrationState(supportsModels: false, factor: 0.1),
      ),
    );

    expect(
      find.textContaining('This firmware has only the linear model'),
      findsOneWidget,
    );
    final selector = tester.widget<SegmentedButton<CalibrationModel>>(
      find.byType(SegmentedButton<CalibrationModel>),
    );
    expect(selector.onSelectionChanged, isNull);
    expect(
      [for (final segment in selector.segments) segment.enabled],
      [true, false, false],
    );
  });

  testWidgets('explains points that are not applied', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: _calibrationWith(
          _details(
            model: CalibrationModel.piecewise,
            pending: CalibrationError.notEnoughPoints,
          ),
        ),
      ),
    );

    expect(
      find.textContaining(
        'Points not applied yet. The model needs more points.',
      ),
      findsOneWidget,
    );
    expect(
      find.textContaining('previous Piecewise linear calibration'),
      findsOneWidget,
    );
    expect(
      find.textContaining('which was not fit from these points'),
      findsOneWidget,
    );
  });

  testWidgets('flags readings outside the calibrated range', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: _calibrationWith(_details()),
        measurement: const MeasurementState(
          isMeasuring: true,
          currentKg: 40,
          minKg: 0,
          peakKg: 80,
        ),
      ),
    );
    await tester.tap(find.text('Measurements'));
    await tester.pumpAndSettle();

    expect(
      find.text(
        'Outside the calibrated range (0.0 to 75.0 kg): peak. The device '
        'extrapolated these readings.',
      ),
      findsOneWidget,
    );
  });

  testWidgets('asks for a second calibration point', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: const CalibrationState(
          factor: 0.08,
          points: [(raw: 5000, weightKg: 10)],
        ),
      ),
    );

    expect(find.text('Add another point to calibrate.'), findsOneWidget);
    expect(find.text('Fitted (kg)'), findsNothing);
  });

  testWidgets('does not report an error for two weights', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: const CalibrationState(
          factor: 20000,
          points: [(raw: 1000, weightKg: 0), (raw: 1001, weightKg: 20)],
        ),
      ),
    );

    expect(
      find.textContaining('Add a point at a third weight'),
      findsOneWidget,
    );
    expect(find.textContaining('Calibration-fit residuals'), findsNothing);
    expect(find.text('Residual (kg)'), findsNothing);
  });

  testWidgets('stops adding points at the device limit', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: CalibrationState(
          factor: 1,
          points: [
            for (var i = 0; i < maxCalibrationPoints; i++)
              (raw: i * 1000.0, weightKg: i.toDouble()),
          ],
        ),
      ),
    );

    final addButton = find.widgetWithText(
      OutlinedButton,
      'Add Calibration Point',
    );
    await tester.ensureVisible(addButton);
    expect(tester.widget<OutlinedButton>(addButton).onPressed, isNull);
    expect(find.textContaining('The device holds 20 points'), findsOneWidget);
  });

  testWidgets('removes a calibration point only after confirmation', (
    tester,
  ) async {
    final fake = await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: const CalibrationState(
          factor: 20,
          points: [(raw: 0, weightKg: 0), (raw: 500, weightKg: 10)],
        ),
      ),
    );
    final removeButton = find.byTooltip('Remove point 2');
    await tester.ensureVisible(removeButton);

    await tester.tap(removeButton);
    await tester.pumpAndSettle();
    expect(find.text('Remove point 2 (10.000 kg)?'), findsOneWidget);
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(fake.calls, isEmpty);

    await tester.tap(removeButton);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Remove'));
    await tester.pumpAndSettle();
    expect(fake.calls, ['remove 1']);
    expect(find.text('Removed point 2 (10.000 kg).'), findsOneWidget);
  });

  testWidgets('blocks removing points while a point waits for a steady load', (
    tester,
  ) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: const CalibrationState(
          factor: 20,
          points: [(raw: 0, weightKg: 0)],
          waitingForSteadyLoad: true,
        ),
      ),
    );

    final removeButton = find.widgetWithIcon(IconButton, Icons.delete_outline);
    await tester.ensureVisible(removeButton);
    expect(tester.widget<IconButton>(removeButton).onPressed, isNull);
  });

  testWidgets('blocks the reset while a point waits for a steady load', (
    tester,
  ) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: const CalibrationState(waitingForSteadyLoad: true),
      ),
    );

    final resetButton = find.widgetWithText(
      OutlinedButton,
      'Reset Calibration To Default',
    );
    await tester.ensureVisible(resetButton);
    expect(tester.widget<OutlinedButton>(resetButton).onPressed, isNull);
  });

  testWidgets('resets the calibration only after confirmation', (tester) async {
    final fake = await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        calibration: const CalibrationState(factor: 1),
      ),
    );
    final resetButton = find.widgetWithText(
      OutlinedButton,
      'Reset Calibration To Default',
    );
    await tester.ensureVisible(resetButton);

    await tester.tap(resetButton);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Cancel'));
    await tester.pumpAndSettle();
    expect(fake.calls, isEmpty);

    await tester.tap(resetButton);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Reset'));
    await tester.pumpAndSettle();
    expect(fake.calls, ['defaultCalibration']);
  });
  testWidgets('asks for a benchmark before the first workout', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );

    expect(find.text('Set up your workouts'), findsOneWidget);
    await _openPage(tester, 'History');
    expect(find.text('No workouts yet'), findsOneWidget);

    // Each empty page links to the one that fills it.
    await tester.tap(find.text('Go to Workout'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Record a Benchmark'));
    await tester.pumpAndSettle();
    expect(find.text('New benchmark'), findsOneWidget);
    // Back to the page that asked for it.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Live Force'));
    await tester.pumpAndSettle();
    expect(find.byType(LiveScreen), findsOneWidget);
  });

  testWidgets('asks to connect before anything else', (tester) async {
    await _pumpScreen(
      tester,
      const ProgressorState(connection: DeviceConnection(bluetoothReady: true)),
      deviceTools: false,
    );
    await tester.pumpAndSettle();
    // The only main action: a benchmark can still be entered by hand.
    expect(find.bySubtype<FilledButton>(), findsOne);
    expect(find.widgetWithText(FilledButton, 'Scan'), findsOne);
    expect(find.widgetWithText(OutlinedButton, 'Record a Benchmark'), findsOne);
    expect(find.text('Live Force'), findsNothing);

    await _openPage(tester, 'Measure');
    expect(find.bySubtype<FilledButton>(), findsOne);
    for (final title in ['Live force', 'Peak force', '5 s benchmark']) {
      expect(find.widgetWithText(ListTile, title), findsOne);
    }
    expect(find.textContaining('No grips yet.'), findsOne);
  });

  testWidgets('unlocks the workout with the latest benchmark', (tester) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );

    expect(find.text('Endurance'), findsOne);
    expect(find.text('Suggested'), findsOneWidget);
    expect(find.text('Photon · Right hand'), findsOne);
    expect(find.text('6.8 kg'), findsOneWidget);
    expect(find.text('3:13'), findsOneWidget);
    await _changeWorkout(tester);
    expect(find.text('No Endurance workouts yet.'), findsOneWidget);
    expect(find.text('6.8 kg · 3:13 first hold · 4 reps'), findsOne);
    await tester.ensureVisible(find.text('Done'));
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    await _selectType(tester, 'Power');
    expect(find.text('Power'), findsOne);
    expect(find.text('Suggested'), findsNothing);
    expect(find.text('20.0 kg'), findsOneWidget);
    expect(find.widgetWithText(StatTile, '6'), findsOneWidget);
  });

  for (final (bestKg, saves) in [(0.0, false), (3.0, false), (3.1, true)]) {
    testWidgets('${saves ? 'saves' : 'rejects'} a $bestKg kg pull', (
      tester,
    ) async {
      await _pumpScreen(
        tester,
        ProgressorState(connection: _connected),
        deviceTools: false,
        overrides: [
          benchmarkRecorderProvider.overrideWith(() => _Recorded(bestKg)),
        ],
      );
      await _openBenchmarks(tester);
      await _select(tester, 'Photon');
      await _select(tester, 'Right');

      final save = find.widgetWithText(FilledButton, 'Save Benchmark');
      expect(save, saves ? findsOne : findsNothing);
      if (saves) expect(tester.widget<FilledButton>(save).onPressed, isNotNull);
      expect(
        find.text('Pull more than 3.0 kg for at least 5 s.'),
        saves ? findsNothing : findsOne,
      );
    });
  }

  for (final range in [null, (min: 0.0, max: 82.0)]) {
    testWidgets('${range == null ? 'does not warn' : 'warns'} about a pull '
        '${range == null ? 'inside' : 'outside'} the calibrated range', (
      tester,
    ) async {
      final warning = find.textContaining(
        'Outside the calibrated range (0.0 to 82.0 kg)',
      );
      await _pumpScreen(
        tester,
        ProgressorState(connection: _connected),
        deviceTools: false,
        overrides: [
          benchmarkRecorderProvider.overrideWith(
            () => _Recorded(90, missedRange: range),
          ),
          gripMaxRecorderProvider.overrideWith(
            () => _KeptPeak(90, missedRange: range),
          ),
          liveRecorderProvider.overrideWith(
            () => _FixedLive(
              LiveState(current: _finishedRecording, missedRange: range),
            ),
          ),
        ],
      );
      await _openBenchmarks(tester);
      expect(warning, range == null ? findsNothing : findsOne);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Peak force'));
      await tester.pumpAndSettle();
      expect(warning, range == null ? findsNothing : findsOne);
      await tester.pageBack();
      await tester.pumpAndSettle();
      await _openLive(tester);
      expect(warning, range == null ? findsNothing : findsOne);
    });
  }

  testWidgets('blocks a workout whose target cannot start a hold', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks':
          '[{"date":"2026-10-26T10:00:00.000","tool":"Photon",'
          '"hand":"right","forceKg":6}]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await tester.pumpAndSettle();
    final start = find.widgetWithText(FilledButton, 'Start Workout');

    // The Endurance target of a 6 kg benchmark is 1.36 kg.
    // With what to change in the card, and why beside the button.
    expect(find.textContaining('target is too light'), findsNWidgets(2));
    expect(tester.widget<FilledButton>(start).onPressed, isNull);

    await _selectType(tester, 'Power');
    expect(find.textContaining('target is too light'), findsNothing);
    expect(tester.widget<FilledButton>(start).onPressed, isNotNull);

    // A lower threshold lets the light target start a hold.
    await _selectType(tester, 'Endurance');
    await ProviderScope.containerOf(tester.element(find.byType(CrimpdeqScreen)))
        .read(holdThresholdProvider.notifier)
        .set(1);
    await tester.pumpAndSettle();
    expect(find.textContaining('target is too light'), findsNothing);
    expect(tester.widget<FilledButton>(start).onPressed, isNotNull);
  });

  testWidgets('keeps the benchmark tool and hand across the parts', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await _openBenchmarks(tester);
    await _select(tester, 'Spark');
    await _select(tester, 'Left');

    // A pull recorded here saves under them after a visit to the workout
    // and the device tools.
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _openPage(tester, 'Workout');
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Device tools'));
    await tester.pumpAndSettle();
    await tester.pageBack();
    await tester.pumpAndSettle();
    await _openBenchmarks(tester);
    final tool = tester.widget<SegmentedButton<String?>>(
      find.byType(SegmentedButton<String?>).first,
    );
    final hand = tester.widget<SegmentedButton<Hand>>(
      find.byType(SegmentedButton<Hand>),
    );
    expect(tool.selected, {'Spark'});
    expect(hand.selected, {Hand.left});
  });

  for (final (date, bothHands, workout) in [
    // Before the benchmark, which moves the default to its own hand.
    ('2026-10-25', false, 'Photon · Right hand'),
    ('2026-10-27', false, 'Photon · Left hand'),
    ('2026-10-27', true, 'Photon · Left hand, then right'),
  ]) {
    testWidgets('repeats the hands of the last workout: $workout', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'training.benchmarks':
            '[{"date":"2026-10-24T10:00:00.000","tool":"Photon",'
            '"hand":"left","forceKg":30},$_benchmark]',
        'training.workouts': [
          for (final hand in ['left', if (bothHands) 'right'])
            '{"date":"${date}T18:00:00.000","tool":"Photon",'
                '"hand":"$hand","section":"strength","targetForceKg":12,'
                '"forceKg":12,"restSeconds":20,"targetSeconds":[50,36],'
                '"actualSeconds":[50,36],"perceivedExertion":7,"notes":""}',
        ].toString(),
      });
      tester.view.physicalSize = const Size(1080, 2340);
      tester.view.devicePixelRatio = 3.0;
      addTearDown(tester.view.reset);
      await _pumpScreen(
        tester,
        ProgressorState(connection: _connected),
        deviceTools: false,
      );
      await tester.pumpAndSettle();
      expect(find.text(workout), findsOne);
      // The whole workout, without scrolling to the button above the bar.
      expect(
        tester.getRect(find.text('Change Workout')).bottom,
        lessThan(tester.getRect(find.text('Start Workout')).top),
      );
    });
  }

  testWidgets('opens the Workout page in its last mode', (tester) async {
    for (final mode in ['OpenGrips', 'Custom', 'OpenGrips']) {
      await _pumpScreen(
        tester,
        ProgressorState(connection: _connected),
        deviceTools: false,
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Custom workouts'),
        mode == 'Custom' ? findsOne : findsNothing,
      );
      await _select(tester, mode == 'Custom' ? 'OpenGrips' : 'Custom');
      await tester.pumpWidget(const SizedBox());
    }
  });

  testWidgets('shapes the rep targets by energy systems once switched on', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(CrimpdeqScreen)),
    );
    EnergySystems? energySystems() =>
        container.read(workoutSetupProvider).plan?.energySystems;
    Future<void> tap(Finder finder) async {
      await tester.ensureVisible(finder);
      await tester.tap(finder);
      await tester.pumpAndSettle();
    }

    await _changeWorkout(tester);
    await tap(find.text('Customize'));
    // The template, without the sliders that would change it.
    expect(find.textContaining('Power: '), findsNothing);

    final shape = find.text('Shape by energy systems');
    await tap(shape);
    expect(energySystems(), isNotNull);
    expect(find.textContaining('Power: '), findsOne);

    await tap(shape);
    expect(energySystems(), isNull);
    expect(find.textContaining('Power: '), findsNothing);
  });

  testWidgets('drops an edited plan when the default tool or hand moves', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(CrimpdeqScreen)),
    );
    container
        .read(workoutSetupProvider.notifier)
        .updatePlan(
          WorkoutPlan.forSection(
            tool: 'Photon',
            hand: Hand.right,
            section: CurveSection.endurance,
            benchmarkKg: 30,
          ).copyWith(reps: 17),
        );
    await tester.pump();
    expect(find.widgetWithText(StatTile, '17'), findsOneWidget);

    // The latest benchmark sets the default tool and hand.
    await container
        .read(trainingLogProvider.notifier)
        .addBenchmark(
          Benchmark(
            date: DateTime(2026, 10, 27),
            tool: 'Spark',
            hand: Hand.left,
            forceKg: 30,
          ),
        );
    await tester.pumpAndSettle();
    expect(find.widgetWithText(StatTile, '17'), findsNothing);
  });

  testWidgets('falls back to a tool with benchmarks left', (tester) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks':
          '[{"date":"2026-10-25T10:00:00.000","tool":"Spark",'
          '"hand":"right","forceKg":30},$_benchmark]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(CrimpdeqScreen)),
    );
    container.read(workoutSetupProvider.notifier).selectTool('Spark');
    await tester.pump();

    final log = await container.read(trainingLogProvider.future);
    await container
        .read(trainingLogProvider.notifier)
        .deleteBenchmark(log.benchmarks.first);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(find.text('Photon · Right hand'), findsOneWidget);
  });

  for (final (benchmarks, tool, hand) in [
    // The missing hand of a tool trained, not of the others.
    ([('Spark', 'left')], 'Spark', Hand.right),
    // Else the other hand of the latest.
    ([('Spark', 'left'), ('Spark', 'right')], 'Spark', Hand.left),
  ]) {
    testWidgets('defaults a benchmark after $benchmarks to $tool $hand', (
      tester,
    ) async {
      SharedPreferences.setMockInitialValues({
        'training.benchmarks': [
          for (final (tool, hand) in benchmarks)
            '{"date":"2026-10-26T10:00:00.000","tool":"$tool",'
                '"hand":"$hand","forceKg":30}',
        ].toString(),
      });
      await _pumpScreen(
        tester,
        ProgressorState(connection: _connected),
        deviceTools: false,
      );
      await _openBenchmarks(tester);
      expect(
        tester
            .widget<SegmentedButton<String?>>(
              find.byType(SegmentedButton<String?>),
            )
            .selected,
        {tool},
      );
      expect(
        tester
            .widget<SegmentedButton<Hand>>(find.byType(SegmentedButton<Hand>))
            .selected,
        {hand},
      );
    });
  }

  testWidgets('saves a benchmark once for a second tap', (tester) async {
    final store = DecliningStore.install();
    // Both taps come before the first one is stored and shown.
    Future<void> tapTwice(Finder button) async {
      final stored = Completer<void>();
      store.ready = stored.future;
      await tester.tap(button);
      await tester.tap(button);
      await tester.pump();
      // Nor a pull, which the save clears once stored.
      expect(
        tester
            .widget<ButtonStyleButton>(
              find.ancestor(
                of: find.textContaining(RegExp(r'^(Pull Again|Start Pull)$')),
                matching: find.bySubtype<ButtonStyleButton>(),
              ),
            )
            .onPressed,
        isNull,
      );
      stored.complete();
    }

    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [benchmarkRecorderProvider.overrideWith(() => _Recorded(30))],
    );
    await _openBenchmarks(tester);
    await _select(tester, 'Photon');
    await _select(tester, 'Right');
    final log = ProviderScope.containerOf(
      tester.element(find.byType(BenchmarkScreen)),
    );
    Future<List<Benchmark>> benchmarks() async =>
        (await log.read(trainingLogProvider.future)).benchmarks;

    final pull = find.widgetWithText(FilledButton, 'Save Benchmark');
    await tester.ensureVisible(pull);
    await tapTwice(pull);
    await tester.pumpAndSettle(const Duration(seconds: 5));
    expect(await benchmarks(), hasLength(1));

    await tester.ensureVisible(find.text('Enter a held weight instead'));
    await tester.tap(find.text('Enter a held weight instead'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Weight (kg)'), '30');
    await tester.pumpAndSettle();
    final hold = find.widgetWithText(OutlinedButton, 'Save Hold');
    await tester.ensureVisible(hold);
    await tester.pumpAndSettle();
    await tapTwice(hold);
    await tester.pumpAndSettle();
    expect(await benchmarks(), hasLength(2));
  });

  testWidgets('moves to the next missing benchmark after a save', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': [
        for (final tool in ['Photon', 'Spark'])
          '{"date":"2026-10-26T10:00:00.000","tool":"$tool",'
              '"hand":"left","forceKg":30}',
      ].toString(),
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await _openBenchmarks(tester);
    // Photon's right hand is missing first.
    await tester.ensureVisible(find.text('Enter a held weight instead'));
    await tester.tap(find.text('Enter a held weight instead'));
    await tester.pumpAndSettle();
    await tester.enterText(find.widgetWithText(TextField, 'Weight (kg)'), '30');
    await tester.pump();
    final save = find.widgetWithText(OutlinedButton, 'Save Hold');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();

    // Then Spark's, as a pair, not the left hand of Spark.
    expect(
      tester
          .widget<SegmentedButton<String?>>(
            find.byType(SegmentedButton<String?>),
          )
          .selected,
      {'Spark'},
    );
    expect(
      tester
          .widget<SegmentedButton<Hand>>(find.byType(SegmentedButton<Hand>))
          .selected,
      {Hand.right},
    );
  });

  testWidgets('saves a held weight as a benchmark and opens its workout', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await _openBenchmarks(tester);
    await _select(tester, 'Spark');
    await _select(tester, 'Left');
    // Folded while a device is connected.
    await tester.ensureVisible(find.text('Enter a held weight instead'));
    await tester.tap(find.text('Enter a held weight instead'));
    await tester.pumpAndSettle();
    final weight = find.widgetWithText(TextField, 'Weight (kg)');
    final save = find.widgetWithText(OutlinedButton, 'Save Hold');
    await tester.ensureVisible(save);
    // Off until a weight is entered.
    expect(tester.widget<OutlinedButton>(save).onPressed, isNull);
    await tester.enterText(weight, 'abc');
    await tester.pump();
    expect(tester.widget<OutlinedButton>(save).onPressed, isNull);
    // Too light for even the Power target to start a hold.
    await tester.enterText(weight, '0.5');
    await tester.pump();
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pump();
    expect(find.textContaining('A workout needs more than 3.0 kg'), findsOne);

    // 30 kg for 10 s is a 32.92 kg 5 s max.
    await tester.enterText(weight, '30');
    await tester.pump();
    await tester.enterText(find.widgetWithText(TextField, 'Held (s)'), '10');
    await tester.pump();
    await tester.ensureVisible(save);
    await tester.pumpAndSettle();
    await tester.tap(save);
    await tester.pumpAndSettle();
    // The left hand's best, the right hand without one.
    expect(find.widgetWithText(Card, '1 benchmark'), findsOne);
    expect(find.text('32.9 kg'), findsOneWidget);
    expect(find.text('No benchmark yet'), findsOne);
    // The other hand pulls next.
    expect(
      tester
          .widget<SegmentedButton<Hand>>(find.byType(SegmentedButton<Hand>))
          .selected,
      {Hand.right},
    );

    await tester.tap(find.text('Open Workout'));
    await tester.pumpAndSettle();
    expect(find.text('Endurance'), findsOne);
    expect(find.text('7.5 kg'), findsOneWidget);
  });

  testWidgets('hides the saved benchmark message after a while', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({});
    await _pumpScreen(
      tester,
      const ProgressorState(connection: DeviceConnection(bluetoothReady: true)),
      deviceTools: false,
    );
    await _openBenchmarks(tester);
    await _select(tester, 'Photon');
    await _select(tester, 'Right');
    await tester.enterText(find.widgetWithText(TextField, 'Weight (kg)'), '30');
    await tester.pump();
    final save = find.widgetWithText(OutlinedButton, 'Save Hold');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.textContaining('Benchmark saved'), findsOne);

    // Its action does not keep it on screen.
    await tester.pump(const Duration(seconds: 5));
    await tester.pumpAndSettle();
    expect(find.textContaining('Benchmark saved'), findsNothing);
  });

  testWidgets('compares benchmarks with the previous and best ones', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks':
          '[$_benchmark,'
          '{"date":"2026-10-27T10:00:00.000","tool":"Photon",'
          '"hand":"right","forceKg":28}]',
      // Logged after the first benchmark's day, so only the second has it.
      'training.bodyWeights': '[{"day":"2026-10-27T00:00:00.000","kg":56}]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await _openBenchmarks(tester);
    // The right hand's best, its latest and none for the left hand.
    expect(find.text('30.0 kg'), findsOne);
    expect(find.text('26 Oct 2026'), findsOne);
    expect(find.text('Latest 28.0 kg · 27 Oct'), findsOne);
    expect(find.text('No benchmark yet'), findsOne);
    expect(find.byType(BenchmarkProgressGraph), findsOne);

    await _openBenchmarkHistory(tester);
    expect(find.text('28.0 kg · 50% BW'), findsOne);
    expect(find.textContaining('-2.0 kg vs previous'), findsOne);
    expect(find.byTooltip('Personal best'), findsOne);
  });

  testWidgets('logs body weights from the app bar menu', (tester) async {
    SharedPreferences.setMockInitialValues({});
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Body weight'));
    await tester.pumpAndSettle();
    expect(find.text('No body weights yet.'), findsOne);

    final field = find.widgetWithText(TextField, 'Weight (kg)');
    // The day as tall as the weight.
    expect(
      tester.getSize(find.byType(OutlinedButton).first).height,
      tester.getSize(field).height,
    );
    final save = find.text('Save Body Weight');
    for (final invalid in ['5', 'NaN']) {
      await tester.enterText(field, invalid);
      await tester.pump();
      await tester.tap(save);
      await tester.pumpAndSettle();
      expect(find.textContaining('from 20 to 300 kg'), findsOne);
    }
    expect(find.text('No body weights yet.'), findsOne);

    await tester.enterText(field, '61,5');
    await tester.pump();
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('61.5 kg'), findsOne);

    await tester.tap(find.byTooltip('Delete body weight'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('No body weights yet.'), findsOne);
  });

  testWidgets('shows each workout with its hands and reps', (tester) async {
    String workout(
      String date,
      String hand,
      double forceKg,
      List<num> actual, {
      String details = '',
    }) =>
        '{"date":"$date","tool":"Photon","hand":"$hand",'
        '"section":"strength","targetForceKg":11.97,"forceKg":$forceKg,'
        '"restSeconds":20,"targetSeconds":[50,36],"actualSeconds":$actual,'
        '$details"perceivedExertion":7,"notes":"Felt good"}';
    const tuesday = '2026-10-27T10:00:00.000';
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
      // The first one is from before the rep forces and durations were
      // stored; the next one trained both hands.
      'training.workouts':
          '[${workout('2026-10-26T10:00:00.000', 'right', 11.8, [40, 30])},'
          '${workout(tuesday, 'right', 12.1, [46, 36], details: '"repForcesKg":[12.3,11.9],"durationSeconds":754,')},'
          '${workout(tuesday, 'left', 8, [50, 36], details: '"repForcesKg":[8.1,7.9],"durationSeconds":754,')}]',
      'training.bodyWeights': '[{"day":"2026-10-27T00:00:00.000","kg":60.5}]',
    });
    // As tall as both cards, since only those in sight are built.
    tester.view.physicalSize = const Size(2400, 4200);
    addTearDown(tester.view.reset);
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await _openPage(tester, 'History');

    // One card per workout, with the totals of its hands.
    expect(find.text('Photon · #1 in Oct'), findsOne);
    expect(find.text('Photon · #2 in Oct'), findsOne);
    expect(find.text('Right hand'), findsNWidgets(2));
    // The mean hold against the mean target. The totals are in the details.
    expect(find.text('Avg hold'), findsNWidgets(3));
    expect(find.text('Left hand'), findsOne);
    expect(find.text('Workload'), findsNothing);
    // The latest workout comes first, and the curves behind a tap.
    expect(
      tester.getTopLeft(find.text('Photon · #2 in Oct')).dy,
      lessThan(tester.getTopLeft(find.text('Photon · #1 in Oct')).dy),
    );
    expect(find.byType(ForceCurveGraph), findsNothing);
    // Mean deltas of -8 s and -2 s for the right hand, 0 s for the left.
    expect(find.text('-8.0 s'), findsOne);
    expect(find.text('-2.0 s'), findsOne);
    expect(find.text('0.0 s'), findsOne);
    // Only the latest right hand has a previous workout to compare with.
    expect(find.text('+0.3 kg, holds +6.0 s vs previous'), findsOne);

    final latest = find.text('Tue 27 Oct · 10:00');
    await tester.ensureVisible(latest);
    await tester.tap(latest);
    await tester.pumpAndSettle();
    expect(find.text('Strength · Photon'), findsOne);
    expect(find.text('Tue 27 Oct · 10:00 · Photon · #2 in Oct'), findsOne);
    expect(find.text('Felt good'), findsOne);
    expect(find.text('12:34'), findsOne);
    expect(find.text('2:48'), findsOne);
    expect(find.text('1680 kg·s'), findsOne);
    expect(find.text('Reps held'), findsNWidgets(2));
    expect(
      find.text('20% BW · 20 s rest · under load 1:22 · 992 kg·s'),
      findsOne,
    );
    expect(
      find.text(
        'vs Mon 26 Oct · 10:00: force +0.3 kg, holds +6.0 s, '
        'workload +166 kg·s',
      ),
      findsOne,
    );
    // The force of each rep, and its time held in tenths, like every hold.
    for (final kg in ['12.3 kg', '11.9 kg', '8.1 kg', '7.9 kg']) {
      expect(find.text(kg), findsOne);
    }
    expect(find.text('46.0 s'), findsOne);
    expect(find.text('36.0 s'), findsNWidgets(2));
    expect(find.text('-4.0 s'), findsOne);

    await tester.tap(find.byTooltip('Delete'));
    await tester.pumpAndSettle();
    expect(
      find.text(
        'The results of both hands leave the history and the force curve.',
      ),
      findsOne,
    );
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(latest, findsNothing);
    expect(find.text('Photon · #1 in Oct'), findsOne);
    expect(find.text('Left hand'), findsNothing);
  });

  testWidgets('shows the planned first target of a saved workout', (
    tester,
  ) async {
    String workout(int day, String planned) =>
        '{"date":"2026-10-${day}T10:00:00.000","tool":"Photon",'
        '"hand":"right","section":"strength","targetForceKg":12,'
        '"forceKg":12,"restSeconds":20,"targetSeconds":[56,36],$planned'
        '"actualSeconds":[50,36],"perceivedExertion":7,"notes":""}';
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
      // The first one is from app 4.2, which did not keep the planned target.
      'training.workouts':
          '[${workout(26, '')},${workout(27, '"plannedFirstSeconds":50,')}]',
    });
    tester.view.physicalSize = const Size(2400, 4200);
    addTearDown(tester.view.reset);
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await _openPage(tester, 'History');
    // 50 and 36 s held of 50 and 36 s planned; of 56 and 36 s expected.
    expect(find.text('0.0 s'), findsOne);
    expect(find.text('-3.0 s'), findsOne);
    // Their deltas are against different targets, so only the force compares.
    expect(find.text('0.0 kg vs previous'), findsOne);

    await tester.tap(find.text('Tue 27 Oct · 10:00'));
    await tester.pumpAndSettle();
    expect(
      find.text('At 12.0 kg, the force curve expects a first hold of 56 s.'),
      findsOne,
    );
    expect(
      find.text('vs Mon 26 Oct · 10:00: force 0.0 kg, workload 0 kg·s'),
      findsOne,
    );
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Mon 26 Oct · 10:00'));
    await tester.pumpAndSettle();
    expect(find.textContaining('the planned one was not kept'), findsOne);
  });

  testWidgets('draws each tool on the curve of its own benchmark', (
    tester,
  ) async {
    String workout(String tool, String date) =>
        '{"date":"$date","tool":"$tool","hand":"right",'
        '"section":"strength","targetForceKg":12,"forceKg":12,'
        '"restSeconds":20,"targetSeconds":[50],"actualSeconds":[50],'
        '"perceivedExertion":7,"notes":""}';
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
      'training.workouts':
          '[${workout('Photon', '2026-10-26T10:00:00.000')},'
          '${workout('Spark', '2026-10-27T10:00:00.000')}]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await _openPage(tester, 'History');
    await tester.tap(find.text('Force curves'));
    await tester.pumpAndSettle();

    expect(find.text('Photon force curve'), findsOne);
    expect(find.text('Spark force curve'), findsOne);
    expect(
      find.text('Record a Spark benchmark to draw its force curve.'),
      findsOne,
    );

    await tester.pageBack();
    await tester.pumpAndSettle();
    await _select(tester, 'Photon');
    await tester.tap(find.text('Force curve'));
    await tester.pumpAndSettle();
    expect(find.text('Photon force curve'), findsOne);
    expect(find.text('Spark force curve'), findsNothing);
  });

  testWidgets('builds only the workouts in sight of a long history', (
    tester,
  ) async {
    const count = 500;
    final start = DateTime(2024, 1, 1, 10);
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
      'training.workouts': [
        for (var day = 0; day < count; day++)
          '{"date":"${start.add(Duration(days: day)).toIso8601String()}",'
              '"tool":"Photon","hand":"right","section":"strength",'
              '"targetForceKg":12,"forceKg":12,"restSeconds":20,'
              '"targetSeconds":[50],"actualSeconds":[${day == 0 ? 40 : 50}],'
              '"perceivedExertion":7,"notes":"Day $day"}',
      ].toString(),
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await _openPage(tester, 'History');
    // Newest first.
    await tester.scrollUntilVisible(
      find.text('Day ${count - 1}'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.byType(StripedCard).evaluate().length, lessThan(12));

    // Down to the first one, against which the second compares.
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position;
    // The extent is an estimate until the end is laid out.
    while (position.pixels != position.maxScrollExtent) {
      position.jumpTo(position.maxScrollExtent);
      await tester.pumpAndSettle();
    }
    expect(find.text('Day 0'), findsOne);
    expect(find.text('0.0 kg, holds +10.0 s vs previous'), findsOne);
    expect(find.byType(StripedCard).evaluate().length, lessThan(12));
  });

  testWidgets('counts the rest down before the other gripper', (tester) async {
    final saved = DateTime.now().subtract(const Duration(minutes: 15));
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_allBenchmarks]',
      'training.workouts':
          '[{"date":"${saved.toIso8601String()}","tool":"Photon",'
          '"hand":"right","section":"strength","targetForceKg":12,'
          '"forceKg":12,"restSeconds":20,"targetSeconds":[50,36],'
          '"actualSeconds":[50,36],"perceivedExertion":7,"notes":""}]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await tester.pump();

    // The next workout on Photon needs no rest.
    expect(find.textContaining('Rest before'), findsNothing);
    // One on Spark waits for an hour after it.
    await _changeWorkout(tester);
    await _select(tester, 'Spark');
    await tester.pageBack();
    // Not until it settles: the rest counts down.
    await tester.pump(const Duration(seconds: 1));
    await tester.pump(const Duration(seconds: 1));
    expect(find.text('Rest before Spark'), findsOne);
    expect(find.textContaining(RegExp(r'^4[45]:\d\d$')), findsOne);
  });

  testWidgets('schedules reminders and the end of the rest', (tester) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final notifications = FakeNotifications();
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      notifications: notifications,
    );
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Schedule'));
    await tester.pumpAndSettle();
    expect(find.text('Rest: 60 min'), findsOne);

    final add = find.text('Add Reminder');
    await tester.tap(add);
    await tester.pumpAndSettle();
    await tester.ensureVisible(add);
    await tester.tap(add);
    await tester.pumpAndSettle();
    expect(notifications.calls, [
      'request',
      'reminders Photon [1, 3, 5] 10:0',
      'request',
      'reminders Photon [1, 3, 5] 10:0, Spark [1, 3, 5] 10:0',
    ]);
    // Each gripper's name on one line, on a 360 dp phone.
    for (final element in find.text('Photon').evaluate()) {
      final name = element.renderObject! as RenderParagraph;
      expect(
        name.getBoxesForSelection(
          const TextSelection(baseOffset: 0, extentOffset: 6),
        ),
        hasLength(1),
      );
    }

    notifications.calls.clear();
    await tester.tap(find.text('Tue').first);
    await tester.pumpAndSettle();
    final delete = find.byTooltip('Delete reminder').last;
    await tester.ensureVisible(delete);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    expect(notifications.calls, [
      'reminders Photon [1, 2, 3, 5] 10:0, Spark [1, 3, 5] 10:0',
      'reminders Photon [1, 2, 3, 5] 10:0',
    ]);
    // A deletion can be undone, back in its place.
    await tester.tap(find.text('Undo'));
    await tester.pumpAndSettle();
    expect(
      notifications.calls.last,
      'reminders Photon [1, 2, 3, 5] 10:0, Spark [1, 3, 5] 10:0',
    );

    notifications.calls.clear();
    final notify = find.text('Notify when the rest is over');
    await tester.ensureVisible(notify);
    await tester.tap(notify);
    await tester.pumpAndSettle();
    expect(notifications.calls, ['request', 'cancel rest']);
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isTrue,
    );
  });

  testWidgets('keeps the rest notice off without permission', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      notifications: FakeNotifications(allowed: false),
    );
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Schedule'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Notify when the rest is over'));
    await tester.pumpAndSettle();
    expect(
      tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
      isFalse,
    );
    expect(find.textContaining('Notifications are off'), findsOne);
  });

  testWidgets('warns while reminders cannot notify', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      notifications: FakeNotifications(allowed: false),
    );
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Schedule'));
    await tester.pumpAndSettle();
    const warning =
        'Notifications are off for Crimpdeq, so the reminders and the rest '
        'notice do not show.';
    // Nothing to notify yet.
    expect(find.text(warning), findsNothing);

    await tester.tap(find.text('Add Reminder'));
    await tester.pumpAndSettle();
    // The reminder is kept, and the warning stays with it.
    expect(find.text('10:00'), findsOne);
    expect(find.text(warning), findsOne);
    expect(find.text('Open App Settings'), findsOne);
  });

  testWidgets('keeps the training available without a device', (tester) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
    });
    await _pumpScreen(
      tester,
      const ProgressorState(connection: DeviceConnection(bluetoothReady: true)),
      deviceTools: false,
    );
    await tester.pumpAndSettle();

    expect(find.text('Connect your Crimpdeq'), findsOneWidget);
    expect(find.text('Scan'), findsOneWidget);
    expect(find.text('Endurance'), findsOne);
    final start = find.widgetWithText(FilledButton, 'Start Workout');
    await tester.ensureVisible(start);
    expect(tester.widget<FilledButton>(start).onPressed, isNull);
    // Saying why.
    expect(find.text('Connect your Crimpdeq to start.'), findsOne);

    // Without a device, a held weight, and the way to connect one.
    await _openBenchmarks(tester);
    expect(find.text('Connect your Crimpdeq'), findsOneWidget);
    expect(find.text('Start Pull'), findsNothing);
    expect(find.text('Save Hold'), findsOneWidget);

    // Deleting asks first.
    await _openBenchmarkHistory(tester);
    final delete = find.byTooltip('Delete benchmark');
    await tester.ensureVisible(delete);
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    // The best and the history entry.
    expect(find.text('30.0 kg'), findsNWidgets(2));
    await tester.tap(delete);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(find.text('30.0 kg'), findsNothing);
  });

  testWidgets('keeps the workout setup and defaults the benchmark form', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await tester.pumpAndSettle();
    await _selectType(tester, 'Power');
    expect(find.text('Power'), findsOne);

    await _openBenchmarks(tester);
    await tester.ensureVisible(find.text('Enter a held weight instead'));
    await tester.tap(find.text('Enter a held weight instead'));
    await tester.pumpAndSettle();
    // A suggested tool and hand, so a hold saves once its weight is in.
    await tester.enterText(find.widgetWithText(TextField, 'Weight (kg)'), '20');
    await tester.pump();
    final save = find.widgetWithText(OutlinedButton, 'Save Hold');
    await tester.ensureVisible(save);
    expect(tester.widget<OutlinedButton>(save).onPressed, isNotNull);

    await tester.pageBack();
    await tester.pumpAndSettle();
    await _openPage(tester, 'Workout');
    expect(find.text('Power'), findsOne);
  });

  final strength = WorkoutPlan.forSection(
    tool: 'Photon',
    hand: Hand.right,
    section: CurveSection.strength,
    benchmarkKg: 30,
  );

  /// Checks that a reading reaches the graph of a timer without rebuilding
  /// the rest of it, and that [trace] does.
  Future<void> checkReadings(
    WidgetTester tester,
    _FakeProgressor progressor,
    void Function(List<FlSpot> trace) trace,
  ) async {
    LiveForceGraph graph() => tester.widget(find.byType(LiveForceGraph));
    final pill = tester.widget(find.byType(PhasePill));
    progressor.set(
      progressor.initialState.copyWith.measurement(currentKg: 1.2),
    );
    await tester.pump();
    expect(graph().currentKg, 1.2);
    trace(const [FlSpot(0, 0), FlSpot(0.1, 1.2)]);
    await tester.pump();
    expect(graph().trace, hasLength(2));
    expect(tester.widget(find.byType(PhasePill)), same(pill));
  }

  testWidgets('rebuilds only the force of the workout timer with a reading', (
    tester,
  ) async {
    final resting = WorkoutState(
      plans: [strength],
      phase: WorkoutPhase.rest,
      restRemainingSeconds: 90,
      actualSeconds: const [98],
      repForcesKg: const [12],
    );
    final workout = _FixedWorkout(resting);
    final progressor = await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        measurement: const MeasurementState(isMeasuring: true, currentKg: 0),
      ),
      deviceTools: false,
      overrides: [workoutProvider.overrideWith(() => workout)],
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('unloaded'), findsNothing);
    await checkReadings(
      tester,
      progressor,
      (trace) => workout.set(resting.copyWith(forceTrace: trace)),
    );
    // The warning follows the force too.
    expect(find.textContaining('It reads 1.2 kg unloaded'), findsOne);
    progressor.set(progressor.initialState.copyWith.measurement(currentKg: 5));
    await tester.pump();
    expect(find.textContaining('Over 2.0 kg at rest'), findsOne);

    // The clock still counts.
    workout.set(resting.copyWith(restRemainingSeconds: 89));
    await tester.pump();
    expect(find.text(formatClock(89)), findsOne);
  });

  testWidgets('rebuilds only the force of the warm-up timer with a reading', (
    tester,
  ) async {
    const step = (
      tool: 'Spark',
      hand: Hand.left,
      benchmarkKg: 40.0,
      forceKg: 16.0,
      seconds: 20,
      restSeconds: 30,
    );
    const resting = WarmupState(
      kind: WarmupKind.climbing,
      steps: [step, step],
      step: 1,
      phase: WorkoutPhase.rest,
      restRemainingSeconds: 10,
    );
    final warmup = _FixedWarmup(const WarmupState());
    final progressor = await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        measurement: const MeasurementState(isMeasuring: true, currentKg: 0),
      ),
      deviceTools: false,
      overrides: [warmupProvider.overrideWith(() => warmup)],
    );
    // Started from the Warm-up page, the timer opens it.
    warmup.set(resting);
    await tester.pumpAndSettle();
    await checkReadings(
      tester,
      progressor,
      (trace) => warmup.set(resting.copyWith(forceTrace: trace)),
    );
  });

  testWidgets('keeps the whole screen for a running workout', (tester) async {
    // A phone, whose screen the timer fits.
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final fake = await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        measurement: const MeasurementState(isMeasuring: true, currentKg: 1.2),
      ),
      deviceTools: false,
      overrides: [
        workoutProvider.overrideWith(
          () => _FixedWorkout(
            WorkoutState(
              plans: [strength],
              phase: WorkoutPhase.hold,
              actualSeconds: const [101],
              // The latest 15 s, 72.3 s into the workout.
              forceTrace: [
                for (var i = 573; i <= 723; i++) FlSpot(i / 10, 1.2),
              ],
            ),
          ),
        ),
      ],
    );

    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('READY'), findsOneWidget);
    expect(find.text('Right hand · Rep 2 of 5'), findsOneWidget);
    expect(find.text('Pull more than 2.0 kg to start'), findsOneWidget);
    expect(find.text('2.0 kg: timer starts'), findsOne);
    expect(find.text('Skip Rep'), findsOne);
    // The graph shows the force over the time since the start, and tares.
    expect(find.text('1.2 kg'), findsOneWidget);
    for (final label in ['1:00', '1:05', '1:10']) {
      expect(find.text(label), findsOne);
    }
    await tester.tap(find.text('Tare'));
    await tester.pump();
    expect(fake.calls, ['tare']);
  });

  testWidgets('waits for a lost Crimpdeq above the gesture bar', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    tester.view.padding = const FakeViewPadding(bottom: 144);
    addTearDown(tester.view.reset);
    final fake = await _pumpScreen(
      tester,
      const ProgressorState(
        connection: DeviceConnection(
          bluetoothReady: true,
          lost: true,
          status: 'Device disconnected',
        ),
      ),
      deviceTools: false,
      overrides: [
        workoutProvider.overrideWith(
          () => _FixedWorkout(
            WorkoutState(
              plans: [strength],
              phase: WorkoutPhase.hold,
              actualSeconds: const [101],
            ),
          ),
        ),
      ],
    );

    // The workout goes on, with the reconnection in place of the graph.
    expect(find.text('READY'), findsOneWidget);
    expect(find.byType(LiveForceGraph), findsNothing);
    expect(find.textContaining('holds count again once it'), findsOne);
    await tester.tap(find.widgetWithText(FilledButton, 'Scan'));
    expect(fake.calls, ['scan']);

    // Its controls stay above the gesture bar, 48 logical pixels high.
    final screenHeight = tester.view.physicalSize.height / 3;
    expect(
      tester.getBottomLeft(find.text('Skip Rep')).dy,
      lessThan(screenHeight - 48),
    );

    // So does the chip, which lists the devices found on any page.
    await tester.tap(find.text('Not connected'));
    await tester.pumpAndSettle();
    expect(fake.calls, ['scan', 'scan']);
    expect(find.byType(ConnectCard), findsNWidgets(2));
  });

  testWidgets('saves no workout without a rep held, and asks the effort', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final workout = _FixedWorkout(
      WorkoutState(
        plans: [strength],
        phase: WorkoutPhase.done,
        actualSeconds: const [0],
        repForcesKg: const [null],
        endedEarly: WorkoutEnd.stopped,
        startedAt: DateTime(2026, 12, 15, 10),
        endedAt: DateTime(2026, 12, 15, 10, 5),
      ),
    );
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [workoutProvider.overrideWith(() => workout)],
    );
    FilledButton save() => tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Save Results'),
    );

    expect(find.text('You stopped after rep 1 of 5.'), findsOne);
    expect(
      find.text('No rep was held, so there is nothing to save.'),
      findsOne,
    );
    expect(find.text('Rate the effort to save.'), findsNothing);
    expect(save().onPressed, isNull);

    workout.set(
      workout.state.copyWith(actualSeconds: const [40], repForcesKg: [12]),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('You can still save the reps done.'), findsOne);
    expect(find.text('Rate the effort to save.'), findsOne);
    // Beside the planned target, as the history shows it once saved.
    expect(
      find.textContaining('At 12.0 kg, the force curve expects a first hold'),
      findsOne,
    );
    expect(save().onPressed, isNull);
  });

  testWidgets('says when the device sends no readings, to restart them', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(1080, 1920);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    final fake = await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        measurement: const MeasurementState(isMeasuring: true, stalled: true),
      ),
      deviceTools: false,
      overrides: [
        workoutProvider.overrideWith(
          () => _FixedWorkout(
            WorkoutState(
              plans: [strength],
              phase: WorkoutPhase.hold,
              holding: true,
              heldSeconds: 5,
            ),
          ),
        ),
      ],
    );
    expect(
      find.textContaining('No force readings from the Crimpdeq.'),
      findsOne,
    );
    // The last force is not the one now.
    expect(find.byType(LineChart), findsNothing);
    final restart = find.text('Restart Readings');
    await tester.ensureVisible(restart);
    await tester.tap(restart);
    expect(fake.calls, ['start']);
  });

  testWidgets('says in the device tools that there are no readings', (
    tester,
  ) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        measurement: const MeasurementState(isMeasuring: true, stalled: true),
      ),
    );
    await tester.tap(find.widgetWithText(Tab, 'Measurements'));
    await tester.pumpAndSettle();
    expect(find.text('Restart Readings'), findsOne);
  });

  testWidgets('keeps a reading below zero in the force graph', (tester) async {
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          progressorProvider.overrideWith(
            () => _FakeProgressor(const ProgressorState()),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: LiveForceGraph(
              trace: [for (var i = 0; i < 20; i++) FlSpot(i / 10, -0.2)],
              currentKg: -0.2,
            ),
          ),
        ),
      ),
    );
    final data = tester.widget<LineChart>(find.byType(LineChart)).data;
    expect(data.minY, lessThan(-0.2));
    expect(find.text('0'), findsOne);
  });

  for (final (held, notice) in [
    (1.0, 'rep 1 held 1 s of 101 s'),
    (0.0, 'rep 1 held 0 s of 101 s'),
    // Short by more than the tolerance before rounding, as the scaling is.
    (97.6, 'rep 1 held 98 s of 101 s'),
    (99.0, null),
  ]) {
    testWidgets('offers to redo a first rep held $held s', (tester) async {
      final workout = _RedoneWorkout(
        WorkoutState(
          plans: [strength],
          phase: WorkoutPhase.rest,
          actualSeconds: [held],
          repForcesKg: [held > 0 ? 12 : null],
          restRemainingSeconds: 15,
        ),
      );
      await _pumpScreen(
        tester,
        ProgressorState(connection: _connected),
        deviceTools: false,
        overrides: [workoutProvider.overrideWith(() => workout)],
      );

      if (notice == null) {
        expect(find.textContaining('Redo Rep'), findsNothing);
        return;
      }
      expect(find.byTooltip(notice), findsOne);
      await tester.ensureVisible(find.text('Redo Rep 1'));
      await tester.tap(find.text('Redo Rep 1'));
      expect(workout.redone, 1);
    });
  }

  testWidgets('keeps the tare off while a hold counts', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        measurement: const MeasurementState(isMeasuring: true, currentKg: 12),
      ),
      deviceTools: false,
      overrides: [
        workoutProvider.overrideWith(
          () => _FixedWorkout(
            WorkoutState(
              plans: [strength],
              phase: WorkoutPhase.hold,
              holding: true,
              heldSeconds: 20,
            ),
          ),
        ),
      ],
    );

    final tare = tester.widget<ButtonStyleButton>(
      find.ancestor(
        of: find.text('Tare'),
        matching: find.bySubtype<ButtonStyleButton>(),
      ),
    );
    expect(tare.onPressed, isNull);
  });

  for (final (name, workout, message) in [
    (
      'a running workout',
      WorkoutState(plans: [strength], phase: WorkoutPhase.hold),
      'Stop the workout or warm-up to leave.',
    ),
    (
      'unsaved results',
      WorkoutState(
        plans: [strength],
        phase: WorkoutPhase.done,
        actualSeconds: const [98, 34, 30, 22, 20],
        repForcesKg: const [12, 12, 12, 12, 12],
      ),
      'Save or discard the workout to leave.',
    ),
  ]) {
    testWidgets('keeps $name from the back gesture', (tester) async {
      await _pumpScreen(
        tester,
        ProgressorState(connection: _connected),
        deviceTools: false,
        overrides: [workoutProvider.overrideWith(() => _FixedWorkout(workout))],
      );

      // Handled by the app, so the system does not close it.
      expect(await tester.binding.handlePopRoute(), isTrue);
      await tester.pump();
      expect(find.text(message), findsOne);
      expect(find.byType(CrimpdeqScreen), findsOne);
    });
  }

  testWidgets('keeps the live screen while recording', (tester) async {
    final live = _FixedLive();
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        measurement: const MeasurementState(isMeasuring: true, currentKg: 30),
      ),
      deviceTools: false,
      overrides: [liveRecorderProvider.overrideWith(() => live)],
    );
    await _openLive(tester);
    expect(find.text('Start'), findsOne);
    expect(find.textContaining('Each pull above 2.0 kg'), findsOne);
    // Nor while it starts, which would record out of sight.
    live.set(const LiveState(starting: true));
    await tester.pump();
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.byType(LiveScreen), findsOne);
    tester
        .state<ScaffoldMessengerState>(find.byType(ScaffoldMessenger))
        .removeCurrentSnackBar();

    live.set(
      LiveState(
        recording: true,
        current: LiveRecording(
          startedAt: DateTime(2026, 10, 27, 7, 20),
          thresholdKg: 2,
          // The latest 15 s, 72.3 s in, at 30 kg after a 32.5 kg peak.
          trace: [for (var i = 573; i <= 723; i++) FlSpot(i / 10, 30)],
          peak: const FlSpot(40, 32.5),
          attempts: const [(startSeconds: 35, seconds: 9.2, peakKg: 32.5)],
          attempt: const (startSeconds: 60, seconds: 12.3, peakKg: 30.4),
        ),
      ),
    );
    await tester.pump();
    expect(find.text('LIVE'), findsOne);
    expect(find.text('01:12'), findsOne);
    expect(find.text('30.0 kg'), findsOne);
    expect(find.text('32.5 kg'), findsOne);
    // The attempt still pulling, the second.
    expect(find.text('Attempt 2'), findsOne);
    expect(find.text('30.4 kg · 12.3 s'), findsOne);
    // The peak is marked though it is before the latest 15 s.
    final graph = tester.widget<LiveForceGraph>(find.byType(LiveForceGraph));
    expect(graph.peak, const FlSpot(40, 32.5));

    await tester.tap(find.text('Reset Max'));
    await tester.tap(find.text('Finish'));
    expect(live.calls, ['resetPeak', 'finish']);
    // Neither the back button nor the gesture leaves the recording.
    await tester.tap(find.byType(BackButton));
    await tester.pumpAndSettle();
    expect(await tester.binding.handlePopRoute(), isTrue);
    await tester.pumpAndSettle();
    expect(find.text('Finish the recording to leave.'), findsOne);
    expect(find.byType(LiveScreen), findsOne);
  });

  testWidgets('blocks a live recording during a workout', (tester) async {
    final workout = _FixedWorkout(const WorkoutState());
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [workoutProvider.overrideWith(() => workout)],
    );
    await _openLive(tester);
    workout.set(WorkoutState(plans: [strength], phase: WorkoutPhase.hold));
    await tester.pumpAndSettle();
    expect(find.text('Finish the workout or warm-up to start.'), findsOne);
    expect(
      tester
          .widget<ButtonStyleButton>(
            find.ancestor(
              of: find.text('Start'),
              matching: find.byWidgetPredicate(
                (widget) => widget is ButtonStyleButton,
              ),
            ),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets('exports a finished live recording as CSV', (tester) async {
    final shared = _mockShare(tester);
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [
        liveRecorderProvider.overrideWith(
          () => _FixedLive(LiveState(current: _finishedRecording)),
        ),
      ],
    );
    await _openLive(tester);

    expect(find.text('Tue 27 Oct · 07:20'), findsOne);
    expect(find.text('1:05'), findsOne);
    // The samples, and the attempts.
    expect(find.text('2'), findsNWidgets(2));
    // The max, the best attempt's in the stats and the table, and the average.
    expect(find.text('22.4 kg'), findsNWidgets(3));
    expect(find.text('20.2 kg'), findsOne);
    for (final cell in ['#1', '00:03', '7.5 s', '18.0 kg', '01:01', '3.3 s']) {
      expect(find.text(cell), findsOne, reason: cell);
    }
    expect(
      tester.widget<RecordedForceGraph>(find.byType(RecordedForceGraph)).peak,
      const FlSpot(64.9, 22.45),
    );

    await tester.ensureVisible(find.text('Export CSV'));
    await tester.pumpAndSettle();
    await _tapExport(tester, shared);
    final path = (shared.single['paths']! as List).single as String;
    expect(path, endsWith('/crimpdeq-2026-10-27-072005.csv'));
    expect(shared.single['mimeTypes'], ['text/csv']);
    expect(
      File(path).readAsStringSync(),
      'time_s,force_kg\n0.000000,1.000\n64.900000,22.450\n',
    );
  });

  testWidgets('saves an attempt as a max, or ignores it', (tester) async {
    SharedPreferences.setMockInitialValues({
      'custom.grips': jsonEncode([edge, pocket]),
      'custom.gripMaxes': jsonEncode([gripMax('edge', Hand.left, 20, day: 1)]),
    });
    final recorder = _FixedLive(LiveState(current: _finishedRecording));
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [liveRecorderProvider.overrideWith(() => recorder)],
    );
    await _openLive(tester);
    Future<void> openAttempt(String number) async {
      await tester.ensureVisible(find.text(number));
      await tester.pumpAndSettle();
      await tester.tap(find.text(number));
      await tester.pumpAndSettle();
    }

    // It follows the latest max: its grip, the other hand.
    await openAttempt('#2');
    expect(find.text('Attempt 2 · 22.4 kg'), findsOne);
    expect(find.text('New max: 22.4 kg'), findsOne);
    await tester.tap(find.text('Left'));
    await tester.pumpAndSettle();
    // The recording is of October, the max of December.
    expect(find.textContaining('is later and stays in use'), findsOne);
    await tester.tap(find.text('Right'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Use as Max'));
    await tester.pumpAndSettle();
    expect(find.text('Saved: 20 mm edge, right hand 22.4 kg.'), findsOne);
    final container = ProviderScope.containerOf(
      tester.element(find.byType(LiveScreen)),
    );
    final max = container.read(customTrainingProvider).value!.maxes.first;
    expect(
      (max.hand, max.kg, max.source),
      (Hand.right, 22.45, MaxSource.measured),
    );
    expect(max.date, DateTime(2026, 10, 27, 7, 21, 6, 600));
    // Never a benchmark.
    final log = await container.read(trainingLogProvider.future);
    expect(log.benchmarks, isEmpty);

    // Ignored, it leaves the best and the average, not the samples.
    await openAttempt('#2');
    await tester.tap(find.text('Ignore Attempt'));
    await tester.pumpAndSettle();
    expect(find.text('18.0 kg'), findsNWidgets(3));
    expect(recorder.state.current!.samples, hasLength(2));
    expect(recorder.state.current!.attempts, hasLength(2));
    await openAttempt('#2');
    await tester.tap(find.text('Count Attempt'));
    await tester.pumpAndSettle();
    expect(find.text('20.2 kg'), findsOne);
  });

  testWidgets('asks before a recording that is not exported is replaced', (
    tester,
  ) async {
    final shared = _mockShare(tester, ['']);
    final live = _FixedLive(LiveState(current: _finishedRecording));
    // Without saved recordings, as on the web.
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [liveRecorderProvider.overrideWith(() => live)],
    );
    await _openLive(tester);
    final notice = find.textContaining('Export the recording to keep it');
    final question = find.text('Replace the recording?');
    Future<void> startNew({bool toExport = false}) async {
      await tester.ensureVisible(find.text('New Recording'));
      await tester.pumpAndSettle();
      Future<void> tap() => tester.tap(find.text('New Recording'));
      await (toExport ? tester.runAsync(tap) : tap());
      await tester.pumpAndSettle();
    }

    expect(notice, findsOne);
    await startNew();
    expect(question, findsOne);
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(live.calls, isEmpty);

    // Closing the share sheet keeps the recording.
    await startNew(toExport: true);
    await _tapExport(tester, shared);
    expect(live.calls, isEmpty);
    expect(notice, findsOne);

    // It zeroes the device first.
    Future<void> skipZero() async {
      await tester.runAsync(() => tester.tap(find.text('Skip')));
      await tester.pumpAndSettle();
    }

    await startNew(toExport: true);
    await _tapExport(tester, shared);
    await skipZero();
    expect(live.calls, ['start']);
    expect(notice, findsNothing);

    // Exported, it starts without asking.
    await startNew();
    expect(question, findsNothing);
    await skipZero();
    expect(live.calls, ['start', 'start']);

    live.set(LiveState(current: _finishedRecording));
    await tester.pumpAndSettle();
    await startNew();
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    await skipZero();
    expect(live.calls, ['start', 'start', 'start']);

    live.set(const LiveState());
    await tester.pumpAndSettle();
    expect(find.textContaining('Only the latest recording is kept'), findsOne);
  });

  testWidgets('asks before a recording that could not be saved is replaced', (
    tester,
  ) async {
    final live = _FixedLive(LiveState(current: _finishedRecording));
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      recordings: Directory.systemTemp,
      overrides: [
        liveRecorderProvider.overrideWith(() => live),
        savedRecordingsProvider.overrideWith(
          () => _FixedSavedRecordings([
            (
              id: '1',
              startedAt: DateTime(2026, 10, 26, 18, 5),
              thresholdKg: 2,
              seconds: 42,
              peak: null,
              ignored: const {},
            ),
          ]),
        ),
      ],
    );
    await _openLive(tester);
    expect(
      find.textContaining('Export the recording to keep it'),
      findsNothing,
    );
    final saved = find.text('Mon 26 Oct · 18:05');
    Future<void> open() async {
      await tester.ensureVisible(saved);
      await tester.pumpAndSettle();
      await tester.tap(saved);
      await tester.pumpAndSettle();
    }

    live.set(LiveState(current: _finishedRecording, saveError: 'Full'));
    await tester.pumpAndSettle();
    await open();
    expect(find.text('Replace the recording?'), findsOne);
    expect(live.calls, isEmpty);
    await tester.tap(find.text('Discard'));
    await tester.pumpAndSettle();
    expect(live.calls, ['open 1']);

    // A saved one is in the list, so nothing is lost.
    live.set(LiveState(current: _finishedRecording.copyWith(id: '2')));
    await tester.pumpAndSettle();
    await open();
    expect(live.calls, ['open 1', 'open 1']);
  });

  testWidgets('says that a damaged live recording is not listed', (
    tester,
  ) async {
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [
        savedRecordingsProvider.overrideWith(
          () => _FixedSavedRecordings([], unreadable: 1),
        ),
      ],
    );
    await _openLive(tester);
    expect(find.text('Saved recordings'), findsOne);
    expect(
      find.text(
        '1 recording is damaged and is not shown. Its files stay on this '
        'device.',
      ),
      findsOne,
    );
  });

  testWidgets('lists the saved live recordings to open and delete', (
    tester,
  ) async {
    final live = _FixedLive();
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [
        liveRecorderProvider.overrideWith(() => live),
        savedRecordingsProvider.overrideWith(
          () => _FixedSavedRecordings([
            (
              id: '2',
              startedAt: DateTime(2026, 10, 27, 7, 20),
              thresholdKg: 2,
              seconds: 107,
              peak: const FlSpot(95, 5.3),
              ignored: const {},
            ),
            (
              id: '1',
              startedAt: DateTime(2026, 10, 26, 18, 5),
              thresholdKg: 2,
              seconds: 42,
              peak: null,
              ignored: const {},
            ),
          ]),
        ),
      ],
    );
    await _openLive(tester);

    expect(find.text('Saved recordings'), findsOne);
    expect(find.text('1:47 · Max 5.3 kg'), findsOne);
    expect(find.text('42 s · Max —'), findsOne);
    await tester.tap(find.text('Tue 27 Oct · 07:20'));
    await tester.pump();
    expect(live.calls, ['open 2']);

    await tester.tap(find.byTooltip('Delete recording').last);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(live.calls, ['open 2', 'delete 1']);
  });

  for (final (size, ratio, scale) in [
    (const Size(1080, 2340), 3.0, 1.0),
    (const Size(1280, 2772), 3.25, 1.3),
  ]) {
    testWidgets('keeps the timer controls on a phone at $scale× text', (
      tester,
    ) async {
      final workout = _FixedWorkout(
        WorkoutState(
          plans: [strength],
          phase: WorkoutPhase.rest,
          actualSeconds: const [1],
          repForcesKg: const [12],
          restRemainingSeconds: 15,
        ),
      );
      // A load at rest adds the longest message, and the short rep its redo.
      await _pumpScreen(
        tester,
        ProgressorState(
          connection: _connected,
          measurement: const MeasurementState(isMeasuring: true, currentKg: 3),
        ),
        deviceTools: false,
        overrides: [workoutProvider.overrideWith(() => workout)],
      );
      tester.view.physicalSize = size;
      tester.view.devicePixelRatio = ratio;
      tester.view.padding = FakeViewPadding(
        top: 24 * ratio,
        bottom: 16 * ratio,
      );
      tester.platformDispatcher.textScaleFactorTestValue = scale;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);

      for (final state in [
        workout.initialState,
        WorkoutState(
          plans: [strength],
          phase: WorkoutPhase.hold,
          actualSeconds: const [101],
          holding: true,
          heldSeconds: 10,
        ),
      ]) {
        workout.set(state);
        await tester.pumpAndSettle();
        // Above the gesture bar, without scrolling.
        expect(
          tester.getRect(find.text('Stop')).bottom,
          lessThanOrEqualTo(size.height / ratio - 16),
        );
      }
    });
  }

  for (final (repsDone, action) in [
    (0, 'Stop'),
    (1, 'Discard'),
    (1, 'Save Reps'),
  ]) {
    testWidgets('stops a workout with $repsDone reps done: $action', (
      tester,
    ) async {
      final workout = _StoppedWorkout(
        WorkoutState(
          plans: [strength],
          phase: WorkoutPhase.hold,
          actualSeconds: [for (var rep = 0; rep < repsDone; rep++) 101],
          repForcesKg: [for (var rep = 0; rep < repsDone; rep++) 12],
        ),
      );
      await _pumpScreen(
        tester,
        ProgressorState(connection: _connected),
        deviceTools: false,
        overrides: [workoutProvider.overrideWith(() => workout)],
      );
      expect(find.text('Skip Rep'), findsOne);
      expect(find.text('End Rep'), findsNothing);
      final stop = find.widgetWithText(OutlinedButton, 'Stop');
      await tester.ensureVisible(stop);
      await tester.tap(stop);
      await tester.pumpAndSettle();
      expect(find.text('Save Reps'), repsDone == 0 ? findsNothing : findsOne);

      await tester.tap(find.widgetWithText(TextButton, action));
      await tester.pumpAndSettle();
      expect(workout.stops, [action == 'Save Reps' ? 'keep' : 'discard']);
    });
  }

  for (final (repsDone, offer, action) in [
    (0, 'Save this pull, or discard the workout.', 'Save Pull'),
    (
      2,
      'Save the 2 reps done and this pull, or discard the workout.',
      'Save Reps',
    ),
  ]) {
    testWidgets('keeps the pull of a workout stopped in rep ${repsDone + 1}', (
      tester,
    ) async {
      final workout = _StoppedWorkout(
        WorkoutState(
          plans: [strength],
          phase: WorkoutPhase.hold,
          actualSeconds: List.filled(repsDone, 101),
          repForcesKg: List.filled(repsDone, 12),
          holding: true,
          heldSeconds: 3,
        ),
      );
      await _pumpScreen(
        tester,
        ProgressorState(
          connection: _connected,
          measurement: const MeasurementState(isMeasuring: true, currentKg: 14),
        ),
        deviceTools: false,
        overrides: [workoutProvider.overrideWith(() => workout)],
      );
      // Ending the rep keeps the pull, which skipping it would lose.
      expect(find.text('PULL'), findsOne);
      expect(find.text('End Rep'), findsOne);
      expect(find.text('Skip Rep'), findsNothing);
      expect(find.text('2.0 kg above 12.0 kg'), findsOne);
      expect(find.textContaining('timer starts'), findsNothing);

      await tester.tap(find.widgetWithText(OutlinedButton, 'Stop'));
      await tester.pumpAndSettle();
      expect(find.text(offer), findsOne);
      await tester.tap(find.text(action));
      await tester.pumpAndSettle();
      expect(workout.stops, ['keep']);
    });
  }

  testWidgets('shows the workout that starts on another page', (tester) async {
    final workout = _SlowWorkout();
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [workoutProvider.overrideWith(() => workout)],
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Start Workout'));
    // The start awaits the device, meanwhile the user opens another page.
    await _openBenchmarks(tester);
    workout.started.complete();
    await tester.pumpAndSettle();

    expect(find.byType(BenchmarkScreen), findsNothing);
    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('READY'), findsOneWidget);
  });

  testWidgets('discards the results only after confirmation', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [
        workoutProvider.overrideWith(
          () => _FixedWorkout(
            WorkoutState(
              plans: [strength],
              phase: WorkoutPhase.done,
              actualSeconds: const [98, 34, 30, 22, 20],
              repForcesKg: const [12, 12, 12, 12, 12],
            ),
          ),
        ),
      ],
    );
    expect(find.byType(NavigationBar), findsOneWidget);
    final discard = find.widgetWithText(OutlinedButton, 'Discard');
    await tester.ensureVisible(discard);

    await tester.tap(discard);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.text('Workout complete'), findsOneWidget);

    await tester.tap(discard);
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(TextButton, 'Discard'));
    await tester.pumpAndSettle();
    expect(find.text('Workout complete'), findsNothing);
  });

  testWidgets('saves the results and opens them in the history', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [
        workoutProvider.overrideWith(
          () => _FixedWorkout(
            WorkoutState(
              plans: [strength],
              phase: WorkoutPhase.done,
              actualSeconds: const [98, 34, 30, 22, 20],
              repForcesKg: const [12, 12, 12, 12, 12],
              startedAt: DateTime(2026, 10, 27, 10),
              endedAt: DateTime(2026, 10, 27, 10, 6, 40),
            ),
          ),
        ),
      ],
    );
    await tester.pumpAndSettle();
    // The mean delta of the reps against their targets.
    expect(find.text('-2.2 s'), findsOneWidget);
    final save = find.widgetWithText(FilledButton, 'Save Results');
    await tester.ensureVisible(save);
    // Saving waits for the effort.
    expect(tester.widget<FilledButton>(save).onPressed, isNull);
    final effort = find.byType(Slider);
    await tester.ensureVisible(effort);
    await tester.tap(effort);
    await tester.pumpAndSettle();
    expect(find.textContaining(RegExp(r'^Effort: \d+/10 · ')), findsOne);
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Saved to your history.'), findsOneWidget);

    await tester.tap(find.text('View History'));
    await tester.pumpAndSettle();
    // Saved at the end of its last rep, in October.
    final saved = find.text('Photon · #1 in Oct');
    expect(saved, findsOne);
    await tester.tap(saved);
    await tester.pumpAndSettle();
    expect(find.text('6:40'), findsOne);
  });

  testWidgets('says that the history leaves out a damaged entry', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.workouts': '[{"tool": "Photon"}]',
    });
    await _pumpScreen(tester, const ProgressorState(), deviceTools: false);
    await _openPage(tester, 'History');
    expect(find.text('No workouts yet'), findsOne);
    expect(
      find.text(
        '1 stored entry is damaged and is not shown. It stays on this device.',
      ),
      findsOne,
    );
  });

  testWidgets('shows the effort and notes kept with the results', (
    tester,
  ) async {
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [
        workoutProvider.overrideWith(
          () => _FixedWorkout(
            WorkoutState(
              plans: [strength],
              phase: WorkoutPhase.done,
              actualSeconds: const [98],
              repForcesKg: const [12],
              perceivedExertion: 7,
              notes: 'Left pinky',
            ),
          ),
        ),
      ],
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('Effort: 7/10'), findsOne);
    expect(find.text('Left pinky'), findsOne);

    // Kept through a visit to another page.
    await tester.ensureVisible(find.byType(TextField));
    await tester.enterText(find.byType(TextField), 'Left pinky sore');
    await _openPage(tester, 'History');
    await _openPage(tester, 'Workout');
    expect(find.text('Left pinky sore'), findsOne);
    expect(find.textContaining('Effort: 7/10'), findsOne);
  });

  testWidgets('says when the results are not stored, to save them again', (
    tester,
  ) async {
    final store = DecliningStore.install({
      'training.benchmarks': '[$_benchmark]',
    })..declined.add('training.workouts');
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [
        workoutProvider.overrideWith(
          () => _FixedWorkout(
            WorkoutState(
              plans: [strength],
              phase: WorkoutPhase.done,
              actualSeconds: const [98],
              repForcesKg: const [12],
              startedAt: DateTime(2026, 10, 27, 10),
              endedAt: DateTime(2026, 10, 27, 10, 6, 40),
            ),
          ),
        ),
      ],
    );
    await tester.pumpAndSettle();
    final effort = find.byType(Slider);
    await tester.ensureVisible(effort);
    await tester.tap(effort);
    await tester.pumpAndSettle();
    final save = find.widgetWithText(FilledButton, 'Save Results');
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(
      find.text('Could not save the workout: the device did not store it.'),
      findsOne,
    );
    expect(find.text('Saved to your history.'), findsNothing);

    store.declined.clear();
    // The message, over the button, leaves.
    await tester.pumpAndSettle(const Duration(seconds: 5));
    await tester.ensureVisible(save);
    await tester.tap(save);
    await tester.pumpAndSettle();
    expect(find.text('Saved to your history.'), findsOne);
  });

  testWidgets('starts a workout of both hands at their benchmarks', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
    });
    final workout = _StartedWorkout();
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [workoutProvider.overrideWith(() => workout)],
    );
    await tester.pumpAndSettle();
    final start = find.widgetWithText(FilledButton, 'Start Workout');

    await _changeWorkout(tester);
    await _select(tester, 'Both in turn');
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(
      find.text(
        'Record a benchmark for Photon with the Left hand to train both '
        'hands.',
      ),
      findsOne,
    );
    expect(tester.widget<FilledButton>(start).onPressed, isNull);

    await ProviderScope.containerOf(tester.element(find.byType(CrimpdeqScreen)))
        .read(trainingLogProvider.notifier)
        .addBenchmark(
          Benchmark(
            date: DateTime(2026, 10, 25),
            tool: 'Photon',
            hand: Hand.left,
            forceKg: 20,
          ),
        );
    await tester.pumpAndSettle();
    // The new benchmark is the latest, which moves the default hand.
    await _changeWorkout(tester);
    await _select(tester, 'Right');
    // The 193 s Endurance first hold does not fit in the 20 s rest.
    bool alternateEnabled() => tester
        .widget<SegmentedButton<WorkoutHands>>(
          find.byType(SegmentedButton<WorkoutHands>),
        )
        .segments
        .last
        .enabled;
    expect(alternateEnabled(), isFalse);
    expect(find.textContaining('Alternate needs at least 203 s'), findsOne);

    final setup = ProviderScope.containerOf(
      tester.element(find.byType(CrimpdeqScreen, skipOffstage: false)),
    ).read(workoutSetupProvider.notifier);
    final fits = WorkoutPlan.forSection(
      tool: 'Photon',
      hand: Hand.right,
      section: CurveSection.endurance,
      benchmarkKg: 30,
    ).copyWith(firstHangSeconds: 40, restSeconds: 50);
    setup.updatePlan(fits);
    await tester.pumpAndSettle();
    expect(alternateEnabled(), isTrue);
    await _select(tester, 'Alternate');
    expect(
      find.text(
        'Each rep with the Right hand, then the Left: the other hand holds '
        'during each rest.',
      ),
      findsOne,
    );
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.text('Photon · Alternating hands, right first'), findsOne);
    // The Endurance targets of 30 and 20 kg benchmarks.
    expect(find.text('Right force'), findsOne);
    expect(find.text('6.8 kg'), findsOne);
    expect(find.text('4.5 kg'), findsOne);
    expect(
      find.text('23% of your best 5 s: right 30.0 kg, left 20.0 kg.'),
      findsOne,
    );

    // A rest that no longer fits blocks the start.
    setup.updatePlan(fits.copyWith(restSeconds: 49));
    await tester.pumpAndSettle();
    expect(find.text('Alternate needs a longer rest to start.'), findsOne);
    expect(tester.widget<FilledButton>(start).onPressed, isNull);

    setup.updatePlan(fits);
    await tester.pumpAndSettle();
    await tester.ensureVisible(start);
    await tester.tap(start);
    final started = workout.starts.single;
    expect(started.alternating, isTrue);
    expect(
      [for (final plan in started.plans) plan.hand],
      [Hand.right, Hand.left],
    );
    expect(started.plans.last.benchmarkKg, 20);
  });

  testWidgets('shows each hand of a workout of both hands', (tester) async {
    // A rest that fits the 101 s first hold.
    final right = strength.copyWith(restSeconds: 120);
    final left = right.copyWith(hand: Hand.left, benchmarkKg: 20);
    final workout = _FixedWorkout(
      WorkoutState(
        plans: [right, left],
        alternating: true,
        phase: WorkoutPhase.rest,
        restRemainingSeconds: 3,
        actualSeconds: const [101, 90],
        repForcesKg: const [12, 8],
      ),
    );
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [workoutProvider.overrideWith(() => workout)],
    );
    expect(find.text('Right hand · Rep 1 of 5 done'), findsOne);
    expect(find.textContaining('Next: Right hand, rep 2,'), findsOne);

    workout.set(
      workout.state.copyWith(
        phase: WorkoutPhase.done,
        actualSeconds: const [101, 90, 34],
        repForcesKg: const [12, 8, 12],
        endedEarly: WorkoutEnd.disconnected,
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('after rep 3 of 10.'), findsOne);
    for (final hand in ['Right', 'Left']) {
      expect(find.text('Strength · Photon · $hand hand'), findsOne);
    }
  });

  test('fills the buttons with each theme\'s primary', () {
    for (final theme in [buildDarkTheme(), buildLightTheme()]) {
      final style = theme.filledButtonTheme.style!;
      expect(style.backgroundColor!.resolve({}), theme.colorScheme.primary);
      expect(style.foregroundColor!.resolve({}), theme.colorScheme.onPrimary);
    }
  });

  test('shows the inactive slider and switch tracks on a card', () {
    for (final theme in [buildDarkTheme(), buildLightTheme()]) {
      final track = theme.colorScheme.surfaceContainerHighest;
      expect(track, isNot(theme.colorScheme.surface));
      expect(track, isNot(theme.cardTheme.color));
    }
  });

  test('tells a progress bar track from its fill', () {
    for (final theme in [buildDarkTheme(), buildLightTheme()]) {
      expect(
        theme.progressIndicatorTheme.linearTrackColor,
        theme.colorScheme.outlineVariant,
      );
    }
  });

  testWidgets('keeps the threshold of a running workout', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [
        workoutProvider.overrideWith(
          () => _FixedWorkout(
            WorkoutState(plans: [strength], phase: WorkoutPhase.hold),
          ),
        ),
      ],
    );
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    expect(tester.widget<Slider>(find.byType(Slider)).onChanged, isNull);
    expect(find.text('Stop the workout or warm-up to change it.'), findsOne);
    // Nor does an import change the log it saves into, though an export can.
    OutlinedButton button(String label) => tester.widget<OutlinedButton>(
      find.widgetWithText(OutlinedButton, label),
    );
    await tester.scrollUntilVisible(find.text('Import'), 200);
    expect(find.text('Your data'), findsOne);
    expect(button('Import').onPressed, isNull);
    expect(button('Export').onPressed, isNotNull);
  });

  testWidgets('stores the theme and threshold in the settings', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await tester.tap(find.byTooltip('More'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Settings'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('System'));
    await tester.pumpAndSettle();
    final container = ProviderScope.containerOf(
      tester.element(find.byType(SettingsScreen)),
    );
    expect(container.read(themeModeProvider), ThemeMode.system);
    // A new start reads it back before its first frame.
    expect(await ThemeModeNotifier.load(), ThemeMode.system);

    expect(find.text('Hold threshold: 2.0 kg'), findsOne);
    await tester.drag(find.byType(Slider), const Offset(-1000, 0));
    await tester.pumpAndSettle();
    expect(find.text('Hold threshold: 0.5 kg'), findsOne);
    expect(await container.read(holdThresholdProvider.future), 0.5);

    // The sounds to learn show once they are on.
    await tester.ensureVisible(find.text('Sound off target'));
    expect(find.text('Above'), findsNothing);
    await tester.tap(find.text('Sound off target'));
    await tester.pumpAndSettle();
    expect(find.text('Above'), findsOne);
    expect(find.text('Below'), findsOne);
    expect(
      (await SharedPreferences.getInstance()).getBool('training.targetSounds'),
      isTrue,
    );
  });

  testWidgets('asks for every benchmark a warm-up needs', (tester) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_benchmark]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await _openPage(tester, 'Warm-up');

    expect(
      find.text(
        'The forces are fractions of your benchmarks. Record one for '
        'Photon Left, Spark Left, Spark Right.',
      ),
      findsOne,
    );
    await _select(tester, 'Before training');
    expect(
      find.text(
        'The forces are fractions of your benchmarks. Record one for '
        'Photon Left.',
      ),
      findsOne,
    );
    expect(
      find.text(
        'No readiness checks yet. Run one after a climbing '
        'warm-up.',
      ),
      findsOne,
    );
  });

  testWidgets('shows the holds of each warm-up before it starts', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_allBenchmarks]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await _openPage(tester, 'Warm-up');

    // Before climbing: Spark, then Photon, 2:55 with the hand changes.
    expect(find.text('10'), findsOne);
    expect(find.text('02:55'), findsOne);
    expect(find.text('Photon · 5 s at 75%'), findsOne);
    expect(find.text('Right 22.5 kg'), findsOne);
    final start = find.widgetWithText(FilledButton, 'Start Warm-up');
    await tester.ensureVisible(start);
    expect(tester.widget<FilledButton>(start).onPressed, isNotNull);

    // Before training a heavy session: 85% for 3 s more.
    await tester.ensureVisible(find.text('Before training'));
    await _select(tester, 'Before training');
    await _select(tester, 'Spark');
    expect(find.widgetWithText(StatTile, '6'), findsOne);
    expect(find.text('Spark · 3 s at 85%'), findsNothing);
    await tester.tap(find.text('Heavy session'));
    await tester.pumpAndSettle();
    expect(find.text('8'), findsOne);
    expect(find.text('Spark · 3 s at 85%'), findsOne);
    expect(find.text('Right 42.5 kg'), findsOne);
  });

  testWidgets('warms up for the tool of the next workout', (tester) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_allBenchmarks]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    final container = ProviderScope.containerOf(
      tester.element(find.byType(CrimpdeqScreen)),
    );
    container.read(workoutSetupProvider.notifier).selectTool('Photon');
    await _openPage(tester, 'Warm-up');
    await _select(tester, 'Before training');
    SegmentedButton<String?> tools() =>
        tester.widget(find.byType(SegmentedButton<String?>));
    expect(tools().selected, {'Photon'});

    // And the workout follows the warm-up's tool.
    await _select(tester, 'Spark');
    expect(container.read(workoutSetupProvider).tool, 'Spark');
  });

  testWidgets('compares the best benchmark of each hand', (tester) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_allBenchmarks]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    final context = tester.element(find.byType(CrimpdeqScreen));
    openBenchmark(context);
    await tester.pumpAndSettle();
    // Photon at 20 and 30 kg, Spark at 40 and 50 kg.
    for (final percent in [67, 80]) {
      await tester.scrollUntilVisible(
        find.text('Left hand: $percent% of the right'),
        200,
        scrollable: find
            .descendant(
              of: find.byType(BenchmarkScreen),
              matching: find.byType(Scrollable),
            )
            .first,
      );
    }
  });

  for (final tool in trainingTools) {
    testWidgets('warms up for a repeated workout with $tool', (tester) async {
      SharedPreferences.setMockInitialValues({
        'training.benchmarks': '[$_allBenchmarks]',
        // Later than the benchmarks.
        'training.workouts':
            '[{"date":"2026-12-24T18:00:00.000","tool":"$tool",'
            '"hand":"left","section":"strength","targetForceKg":12,'
            '"forceKg":12,"restSeconds":20,"targetSeconds":[50,36],'
            '"actualSeconds":[50,36],"perceivedExertion":7,"notes":""}]',
      });
      await _pumpScreen(
        tester,
        ProgressorState(connection: _connected),
        deviceTools: false,
      );
      await _openPage(tester, 'Warm-up');
      await _select(tester, 'Before training');
      expect(
        tester
            .widget<SegmentedButton<String?>>(
              find.byType(SegmentedButton<String?>),
            )
            .selected,
        {tool},
      );
    });
  }

  testWidgets('makes the warm-up heavy before a heavy workout', (tester) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_allBenchmarks]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    final setup = ProviderScope.containerOf(
      tester.element(find.byType(CrimpdeqScreen)),
    ).read(workoutSetupProvider.notifier);
    bool heavy() => tester
        .widget<SwitchListTile>(
          find.widgetWithText(SwitchListTile, 'Heavy session'),
        )
        .value;

    setup.selectSection(CurveSection.power);
    await _openPage(tester, 'Warm-up');
    await _select(tester, 'Before training');
    expect(heavy(), isTrue);
    expect(find.textContaining('On for your next Power workout.'), findsOne);

    setup.selectSection(CurveSection.endurance);
    await tester.pumpAndSettle();
    expect(heavy(), isFalse);

    // A choice of its own stays.
    await tester.tap(find.text('Heavy session'));
    await tester.pumpAndSettle();
    setup.selectSection(CurveSection.strength);
    await tester.pumpAndSettle();
    expect(heavy(), isTrue);
  });

  testWidgets('blocks a warm-up whose lightest hold cannot start', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_allBenchmarks]',
      'training.holdThresholdKg': 7.0,
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await _openPage(tester, 'Warm-up');
    await _select(tester, 'Before training');
    await _select(tester, 'Photon');

    expect(
      find.text(
        'The lightest hold, 6.0 kg, is too light to start above 7.0 kg. '
        'Lower the threshold in Settings, in the menu.',
      ),
      findsOne,
    );
    final start = find.widgetWithText(FilledButton, 'Start Warm-up');
    await tester.ensureVisible(start);
    expect(tester.widget<FilledButton>(start).onPressed, isNull);
  });

  const warmupStep = (
    tool: 'Spark',
    hand: Hand.left,
    benchmarkKg: 40.0,
    forceKg: 16.0,
    seconds: 20,
    restSeconds: 0,
  );

  testWidgets('keeps the whole screen for a running warm-up', (tester) async {
    final warmup = _FixedWarmup(const WarmupState());
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        measurement: const MeasurementState(isMeasuring: true, currentKg: 19),
      ),
      deviceTools: false,
      overrides: [warmupProvider.overrideWith(() => warmup)],
    );
    // Started from the Warm-up page, the timer opens it.
    warmup.set(
      const WarmupState(
        kind: WarmupKind.climbing,
        steps: [warmupStep, warmupStep],
        phase: WorkoutPhase.hold,
        holding: true,
        heldSeconds: 4,
        overshooting: true,
      ),
    );
    await tester.pump();

    expect(find.byType(NavigationBar), findsNothing);
    expect(find.text('PULL'), findsOne);
    expect(find.text('Before climbing · step 1 of 2'), findsOne);
    expect(find.text('Spark · Left hand'), findsOne);
    expect(find.text('00:16'), findsOne);
    expect(find.text('Hold 00:20 at 16.0 kg (40%)'), findsOne);
    expect(
      find.text('Ease off to 16.0 kg: a warm-up stays far from your max.'),
      findsOne,
    );

    // Before the pull, the tool and hand to take.
    warmup.set(
      const WarmupState(
        kind: WarmupKind.climbing,
        steps: [warmupStep, warmupStep],
        phase: WorkoutPhase.hold,
      ),
    );
    await tester.pump();
    expect(
      find.text(
        'Take Spark. Left hand: pull more than 2.0 kg to start the timer',
      ),
      findsOne,
    );
  });

  testWidgets('fits the warm-up and its timer on a 360 dp phone', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({
      'training.benchmarks': '[$_allBenchmarks]',
      'training.readiness':
          '[{"date":"2026-10-26T18:00:00.000","tool":"Photon","pulls":['
          '{"hand":"left","forceKg":19,"benchmarkKg":20},'
          '{"hand":"right","forceKg":27,"benchmarkKg":30}]}]',
    });
    final warmup = _FixedWarmup(const WarmupState());
    await _pumpScreen(
      tester,
      ProgressorState(
        connection: _connected,
        measurement: const MeasurementState(isMeasuring: true, currentKg: 19),
      ),
      deviceTools: false,
      overrides: [warmupProvider.overrideWith(() => warmup)],
    );
    await _openPage(tester, 'Warm-up');
    // Rendering would fail on an overflow.
    tester.view.physicalSize = const Size(1080, 2340);
    tester.view.devicePixelRatio = 3.0;
    addTearDown(tester.view.reset);
    await tester.pumpAndSettle();
    await _select(tester, 'Before training');
    await tester.tap(find.text('Heavy session'));
    await tester.pumpAndSettle();

    for (final phase in [WorkoutPhase.rest, WorkoutPhase.hold]) {
      warmup.set(
        WarmupState(
          kind: WarmupKind.climbing,
          steps: const [warmupStep, warmupStep],
          phase: phase,
          step: 1,
          restRemainingSeconds: 10,
          holding: true,
        ),
      );
      await tester.pump();
    }
    expect(find.text('Spark · Left hand'), findsOne);
  });

  for (final recording in [false, true]) {
    testWidgets(
      '${recording ? 'blocks' : 'offers'} a readiness check after a climbing '
      'warm-up${recording ? ' while a benchmark records' : ''}',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'training.benchmarks': '[$_allBenchmarks]',
        });
        await _pumpScreen(
          tester,
          ProgressorState(connection: _connected),
          deviceTools: false,
          overrides: [
            benchmarkRecorderProvider.overrideWith(
              () => _Recorded(20, recording: recording),
            ),
            warmupProvider.overrideWith(
              () => _FixedWarmup(
                const WarmupState(
                  kind: WarmupKind.climbing,
                  steps: [warmupStep],
                  phase: WorkoutPhase.done,
                  bestKg: [null],
                ),
              ),
            ),
          ],
        );

        expect(find.byType(NavigationBar), findsOne);
        await _openPage(tester, 'Warm-up');
        expect(find.text('Warm-up complete'), findsOne);
        final check = find.widgetWithText(FilledButton, 'Readiness Check');
        await tester.ensureVisible(check);
        expect(
          tester.widget<FilledButton>(check).onPressed != null,
          !recording,
        );
      },
    );
  }

  for (final (benchmarks, enabled) in [(_allBenchmarks, true), ('', false)]) {
    testWidgets(
      '${enabled ? 'checks' : 'asks for benchmarks to check'} readiness on '
      'its own',
      (tester) async {
        SharedPreferences.setMockInitialValues({
          'training.benchmarks': '[$benchmarks]',
        });
        final warmup = _StartedWarmup();
        await _pumpScreen(
          tester,
          ProgressorState(connection: _connected),
          deviceTools: false,
          overrides: [warmupProvider.overrideWith(() => warmup)],
        );
        await _openPage(tester, 'Warm-up');
        final check = find.widgetWithText(OutlinedButton, 'Check Readiness');
        await tester.ensureVisible(check);
        if (!enabled) {
          expect(tester.widget<OutlinedButton>(check).onPressed, isNull);
          expect(
            find.text(
              'Record a Photon benchmark with each hand to check readiness.',
            ),
            findsOne,
          );
          return;
        }
        await tester.tap(check);
        await tester.pump();
        expect(warmup.starts, [WarmupKind.readiness]);
      },
    );
  }

  for (final (remaining, message, clock) in [
    (75, 'Rest before your workout', '01:15'),
    (0, 'Rested: start your workout.', '00:00'),
  ]) {
    testWidgets('shows the rest before the workout at $clock', (tester) async {
      await _pumpScreen(
        tester,
        ProgressorState(connection: _connected),
        deviceTools: false,
        overrides: [
          warmupProvider.overrideWith(
            () => _FixedWarmup(
              WarmupState(
                kind: WarmupKind.training,
                steps: const [warmupStep],
                phase: WorkoutPhase.done,
                bestKg: const [null],
                restRemainingSeconds: remaining,
              ),
            ),
          ),
        ],
      );
      await _openPage(tester, 'Warm-up');

      expect(find.text('Warm-up complete'), findsOne);
      expect(find.text(message), findsOne);
      expect(find.text(clock), findsOne);

      // The rest keeps counting on the Workout page, while there is one.
      await tester.tap(find.text('Go to Workout'));
      await tester.pumpAndSettle();
      expect(
        find.text('Rest after the warm-up'),
        remaining > 0 ? findsOne : findsNothing,
      );
      if (remaining > 0) expect(find.text(clock), findsOne);
    });
  }

  testWidgets('shows a readiness check result', (tester) async {
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
      overrides: [
        warmupProvider.overrideWith(
          () => _FixedWarmup(
            WarmupState(
              kind: WarmupKind.readiness,
              steps: [
                for (final hand in Hand.values)
                  (
                    tool: 'Photon',
                    hand: hand,
                    benchmarkKg: 30.0,
                    forceKg: null,
                    seconds: 6,
                    restSeconds: 15,
                  ),
              ],
              phase: WorkoutPhase.done,
              bestKg: const [28.5, null],
              saved: true,
            ),
          ),
        ),
      ],
    );

    await _openPage(tester, 'Warm-up');
    expect(find.text('Readiness check complete'), findsOne);
    expect(
      find.text('Left: 95% of your benchmark, 28.5 kg of 30.0 kg'),
      findsOne,
    );
    expect(find.text('Right: held under 5 s, not measured'), findsOne);
    expect(find.text('Saved to your readiness history.'), findsOne);
  });

  testWidgets('lists the readiness checks and deletes one', (tester) async {
    String check(String date, double left, double right) =>
        '{"date":"$date","tool":"Photon","pulls":['
        '{"hand":"left","forceKg":$left,"benchmarkKg":20},'
        '{"hand":"right","forceKg":$right,"benchmarkKg":30}]}';
    SharedPreferences.setMockInitialValues({
      'training.readiness':
          '[${check('2026-10-26T18:00:00.000', 19, 27)},'
          '${check('2026-10-27T18:00:00.000', 18, 30)}]',
    });
    await _pumpScreen(
      tester,
      ProgressorState(connection: _connected),
      deviceTools: false,
    );
    await _openPage(tester, 'Warm-up');

    // The newest first, against the previous check.
    final latest = find.text(
      'Left 90% (18.0 kg) · -5 pts vs previous\n'
      'Right 100% (30.0 kg) · +10 pts vs previous',
    );
    await tester.ensureVisible(latest);
    expect(latest, findsOne);
    expect(find.text('Left 95% (19.0 kg)\nRight 90% (27.0 kg)'), findsOne);
    expect(find.textContaining(RegExp(r'^Photon · ')), findsNWidgets(2));

    await tester.tap(find.byTooltip('Delete readiness check').first);
    await tester.pumpAndSettle();
    expect(find.text('Delete the readiness check?'), findsOne);
    await tester.tap(find.text('Delete'));
    await tester.pumpAndSettle();
    expect(latest, findsNothing);
    final readiness = (await ProviderScope.containerOf(
      tester.element(find.byType(CrimpdeqScreen)),
    ).read(trainingLogProvider.future)).readiness;
    expect(readiness.single.date, DateTime(2026, 10, 26, 18));
  });
}

import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:fl_chart/fl_chart.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../analysis/calibration_check.dart';
import '../analysis/calibration_curve.dart';
import '../analysis/force_stats.dart';
import '../analysis/steady_load.dart';
import '../analysis/timestamp_unwrapper.dart';
import '../constants/progressor_constants.dart';
import '../models/progressor_models.dart';
import '../protocol/progressor_protocol.dart';

part 'progressor_provider.g.dart';

enum CalibrationPointResult {
  /// Sent to firmware that does not confirm points, or whose confirmation did
  /// not arrive.
  added,

  /// The device fit the points and uses the new calibration.
  applied,

  /// The device stored the point, but keeps the previous calibration until the
  /// points can be fit.
  pending,

  /// The device discarded the point.
  rejected,
  notSteady,
  readingUnchanged,
  noMeasurements,
  limitReached,
  sendFailed,
  disconnected,
}

/// Result of adding a point, with the reason the device gave for a pending or
/// rejected point.
typedef CalibrationPointOutcome = ({
  CalibrationPointResult result,
  CalibrationError? error,
});

enum CalibrationPointRemoval {
  removed,
  rejected,
  unsupported,
  sendFailed,
  disconnected,
}

@riverpod
class ProgressorNotifier extends _$ProgressorNotifier {
  static const _uiUpdateInterval = Duration(milliseconds: 66);
  static const _commandResponseTimeout = Duration(seconds: 2);
  // The removal answer follows the new factor and up to 19 points.
  static const _removalResponseTimeout = Duration(seconds: 5);
  // The details follow the queued load cell commands, such as a 1.25 s
  // calibration point, and take up to 26 notifications.
  static const _calibrationDetailsTimeout = Duration(seconds: 5);
  static const _batteryPollInterval = Duration(minutes: 1);
  // The firmware sends the samples taken before a tare, then pauses 200 ms to
  // tare. Clearing after that keeps those samples out of the new window.
  static const _tareSettleDelay = Duration(milliseconds: 300);
  // Firmware before 2.1 stops measuring after a tare and ignores a start that
  // arrives while it still tares, up to 1.6 s. Restart until samples follow.
  static const _tareResumeTimeout = Duration(milliseconds: 700);
  static const _tareResumeAttempts = 3;

  /// Longer than the pause of a tare, and than a few lost packets: the
  /// device sends one at least every 50 ms.
  static const _stallTimeout = Duration(seconds: 2);
  static const _steadyLoadTimeout = Duration(seconds: 15);
  // The device clock restarts at each start and passes half its u32 range,
  // where a jump back starts to look like a wrap, only after this long.
  static const _clockRestartWindow = Duration(microseconds: 0x80000000);

  static const _lastDeviceKey = 'device.lastId';

  /// The device connected last, which a scan connects to when it finds it.
  String? _lastDeviceId;

  /// Off once the user disconnects or a connection fails, until the next
  /// connection: the scan then lists the devices, to choose another one.
  bool _reconnect = true;

  /// Set by a scan the user stops, which found nothing to report.
  bool _scanStopped = false;

  StreamSubscription<BluetoothAdapterState>? _adapterStateSubscription;
  StreamSubscription<bool>? _isScanningSubscription;
  StreamSubscription<List<ScanResult>>? _scanSubscription;
  StreamSubscription<List<int>>? _notifySubscription;
  StreamSubscription<BluetoothConnectionState>? _connectionSubscription;
  Timer? _batteryTimer;
  // Counts closed connections, so a read that outlives its connection stops
  // instead of continuing on the next one.
  int _connectionId = 0;

  var _frameReader = FrameReader();
  // Requests whose responses share one response code, answered in order.
  final _commandResponses = Queue<Completer<Uint8List>>();

  var _timestamps = TimestampUnwrapper();
  final _sinceStart = Stopwatch();
  // Device time of the latest sample, and of the start of the window, which a
  // tare or reset moves without restarting the device clock.
  int _lastDeviceUs = 0;
  int _windowStartUs = 0;
  var _stats = ForceStats();
  final _pendingSamples = <WeightMeasurement>[];
  final _sampleBatches = StreamController<List<WeightMeasurement>>.broadcast();
  final _lastSecondTimestamps = Queue<int>();
  final _notifyIntervalsMs = <double>[];
  DateTime? _lastNotifyTime;
  DateTime? _lastPublishTime;
  // Runs out when no samples arrive while measuring.
  Timer? _stallTimer;
  int _packetCount = 0;

  SteadyLoadDetector? _steadyLoad;
  Completer<bool>? _steadyLoadReached;
  // Steady reading of the last point sent, in tared ADC counts, to catch a
  // weight that was not hung.
  ({double weightKg, double counts})? _lastPointReading;
  // Completed with whether the device removed the requested point.
  Completer<bool>? _pointRemoved;
  // Set once the device leaves a removal unanswered, so a late answer cannot be
  // taken for the next removal on this connection.
  bool _removalUnanswered = false;
  var _calibrationDetails = CalibrationDetailsReader();
  // Requests answered by the calibration details, in order.
  final _calibrationDetailsRequests = Queue<Completer<CalibrationDetails?>>();

  @override
  ProgressorState build() {
    ref.onDispose(() {
      _adapterStateSubscription?.cancel();
      _isScanningSubscription?.cancel();
      _scanSubscription?.cancel();
      _closeConnection();
      _sampleBatches.close();
    });

    _initializeBle();
    return const ProgressorState();
  }

  /// Every batch of samples as it arrives, unlike the throttled state. The
  /// timestamps move back at a start, tare or reset.
  Stream<List<WeightMeasurement>> get sampleBatches => _sampleBatches.stream;

  void _log(String message) {
    debugPrint('[ProgressorNotifier] $message');
  }

  Future<void> _initializeBle() async {
    // The plugin's debug log takes two lines per notification, dozens a
    // second while measuring.
    await FlutterBluePlus.setLogLevel(LogLevel.warning);
    if (!await FlutterBluePlus.isSupported) {
      state = state.copyWith.connection(
        status: 'Bluetooth not supported on this device',
      );
      return;
    }

    _lastDeviceId = (await SharedPreferences.getInstance()).getString(
      _lastDeviceKey,
    );
    _isScanningSubscription = FlutterBluePlus.isScanning.listen(
      (scanning) => state = state.copyWith.connection(isScanning: scanning),
    );
    _adapterStateSubscription = FlutterBluePlus.adapterState.listen(
      _onAdapterStateChanged,
    );
  }

  void _onAdapterStateChanged(BluetoothAdapterState adapterState) {
    switch (adapterState) {
      case BluetoothAdapterState.on:
        final connection = state.connection;
        state = state.copyWith.connection(
          bluetoothReady: true,
          needsSettings: false,
          status: connection.device == null
              ? 'Turn on the Crimpdeq, then scan for it.'
              : connection.status,
        );
        // At the start, or back on after it turned off.
        _scanForLastDevice();
      case BluetoothAdapterState.unauthorized:
        _resetConnection(
          'Bluetooth permission denied. Allow it in the app settings.',
          bluetoothReady: false,
          needsSettings: true,
        );
      case BluetoothAdapterState.unknown || BluetoothAdapterState.turningOn:
        _resetConnection('Initializing Bluetooth...', bluetoothReady: false);
      case BluetoothAdapterState.unavailable:
        _resetConnection('Bluetooth unavailable', bluetoothReady: false);
      case BluetoothAdapterState.off || BluetoothAdapterState.turningOff:
        final connection = state.connection;
        _resetConnection(
          'Please turn on Bluetooth',
          bluetoothReady: false,
          lost: connection.lost || connection.isConnected,
        );
    }
  }

  /// Scans for the last device, which the scan connects to, unless the user
  /// disconnected it or a connection to it failed. The web asks for the
  /// device on a tap instead.
  void _scanForLastDevice() {
    if (_lastDeviceId != null && _reconnect && !kIsWeb) {
      unawaited(startScanning());
    }
  }

  /// Scans for devices advertising the Progressor service. flutter_blue_plus
  /// requests the Bluetooth permissions each Android version needs.
  Future<void> startScanning() async {
    final connection = state.connection;
    if (!connection.bluetoothReady ||
        connection.isScanning ||
        connection.device != null) {
      return;
    }

    _scanStopped = false;
    state = state.copyWith.connection(
      discoveredDevices: const [],
      needsSettings: false,
      status: 'Scanning for devices...',
    );
    _scanSubscription ??= FlutterBluePlus.onScanResults.listen(_onScanResults);

    try {
      await FlutterBluePlus.startScan(
        timeout: AppConstants.scanTimeout,
        withServices: [Guid(progressorServiceUuid)],
        webOptionalServices: [Guid(progressorServiceUuid)],
      );
      await FlutterBluePlus.isScanning.firstWhere((scanning) => !scanning);
    } catch (e) {
      if (!ref.mounted) return;
      state = state.copyWith.connection(
        needsSettings: !kIsWeb,
        status: 'Scan failed: $e',
      );
      return;
    }
    if (!ref.mounted) return;

    // Bluetooth turned off or a connection started during the scan.
    final afterScan = state.connection;
    if (!afterScan.bluetoothReady ||
        afterScan.device != null ||
        afterScan.isConnecting) {
      return;
    }
    state = state.copyWith.connection(
      status: afterScan.discoveredDevices.isNotEmpty
          ? 'Scan complete. Select a device to connect.'
          : _scanStopped
          ? 'Turn on the Crimpdeq, then scan for it.'
          : 'No Crimpdeq found. Turn it on, keep it near the phone, and '
                'disconnect it from other phones and apps, then scan again.',
    );
  }

  /// Stops a scan before its timeout, keeping the devices found.
  Future<void> stopScanning() async {
    _scanStopped = true;
    await FlutterBluePlus.stopScan();
  }

  void _onScanResults(List<ScanResult> results) {
    if (state.connection.device != null || state.connection.isConnecting) {
      return;
    }

    // Sorted by name and ID so the list does not reorder as the RSSI changes.
    final devices = [for (final result in results) _toDiscoveredDevice(result)]
      ..sort((a, b) {
        final byName = a.name.compareTo(b.name);
        return byName != 0 ? byName : a.id.compareTo(b.id);
      });
    final last = devices.where((device) => device.id == _lastDeviceId);
    if (_reconnect && last.isNotEmpty) {
      unawaited(connect(last.first));
      return;
    }
    state = state.copyWith.connection(
      discoveredDevices: devices,
      status: devices.isEmpty
          ? 'Scanning for devices...'
          : 'Found ${devices.length} device${devices.length == 1 ? '' : 's'}. '
                'Select one to connect.',
    );
  }

  DiscoveredDevice _toDiscoveredDevice(ScanResult result) {
    final name = [
      result.device.platformName,
      result.advertisementData.advName,
    ].map((name) => name.trim()).where((name) => name.isNotEmpty).firstOrNull;
    return DiscoveredDevice(
      id: result.device.remoteId.str,
      name: name ?? 'Unknown device',
      rssi: result.rssi,
      device: result.device,
    );
  }

  Future<void> connect(DiscoveredDevice discovered) async {
    if (state.connection.device != null || state.connection.isConnecting) {
      return;
    }

    state = state.copyWith.connection(
      isConnecting: true,
      status: 'Connecting to ${discovered.name}...',
    );
    final device = discovered.device;
    try {
      await FlutterBluePlus.stopScan();
      await device.connect(license: License.nonprofit);
      state = state.copyWith(
        connection: state.connection.copyWith(
          device: device,
          deviceName: discovered.name,
          status: 'Discovering services...',
        ),
        deviceInfo: const DeviceInfo(),
      );

      final service = (await device.discoverServices())
          .where((service) => service.uuid == Guid(progressorServiceUuid))
          .firstOrNull;
      BluetoothCharacteristic? characteristic(String uuid) => service
          ?.characteristics
          .where((characteristic) => characteristic.uuid == Guid(uuid))
          .firstOrNull;
      final notifyChar = characteristic(progressorNotifyCharUuid);
      final writeChar = characteristic(progressorWriteCharUuid);
      if (notifyChar == null || writeChar == null) {
        await _failConnection(device, 'Progressor service not found');
        return;
      }

      _connectionSubscription = device.connectionState.listen((
        connectionState,
      ) {
        if (connectionState == BluetoothConnectionState.disconnected) {
          // Lost, unless the user disconnected it.
          _resetConnection('Device disconnected', lost: _reconnect);
          _scanForLastDevice();
        }
      });
      await _subscribeToNotifications(device, notifyChar);
      state = state.copyWith.connection(
        writeCharacteristic: writeChar,
        isConnecting: false,
        lost: false,
        status: 'Connected to ${discovered.name}',
      );
      _lastDeviceId = discovered.id;
      _reconnect = true;
      await (await SharedPreferences.getInstance()).setString(
        _lastDeviceKey,
        discovered.id,
      );
    } catch (e) {
      await _failConnection(device, 'Connection failed: $e');
      return;
    }

    await _readDeviceInfo();
  }

  Future<void> _failConnection(BluetoothDevice device, String status) async {
    // The next scan lists the devices instead of trying this one again.
    _reconnect = false;
    _resetConnection(status);
    await device.disconnect().catchError(
      (Object e) => _log('Disconnect after failed setup: $e'),
    );
  }

  Future<void> disconnect() async {
    final device = state.connection.device;
    if (device == null) return;
    _reconnect = false;

    try {
      await device.disconnect();
    } catch (e) {
      state = state.copyWith.connection(status: 'Disconnect failed: $e');
      return;
    }
    _resetConnection('Disconnected', lost: false);
  }

  /// Drops the connection and every value read from the device, except the
  /// low battery warning: the device turns off after it, until it is charged.
  /// [lost] replaces whether the connection was lost, kept by default.
  void _resetConnection(
    String status, {
    bool? bluetoothReady,
    bool needsSettings = false,
    bool? lost,
  }) {
    _closeConnection();
    state = ProgressorState(
      connection: DeviceConnection(
        bluetoothReady: bluetoothReady ?? state.connection.bluetoothReady,
        needsSettings: needsSettings,
        status: status,
        lost: lost ?? state.connection.lost,
      ),
      deviceInfo: DeviceInfo(lowBattery: state.deviceInfo.lowBattery),
    );
  }

  void _closeConnection() {
    _connectionId++;
    _notifySubscription?.cancel();
    _notifySubscription = null;
    _connectionSubscription?.cancel();
    _connectionSubscription = null;
    _batteryTimer?.cancel();
    _batteryTimer = null;
    // Pending requests time out.
    _commandResponses.clear();
    final steadyLoadReached = _steadyLoadReached;
    if (steadyLoadReached != null && !steadyLoadReached.isCompleted) {
      steadyLoadReached.complete(false);
    }
    // Ends a pending removal before a reconnect can start another one.
    _pointRemoved?.complete(false);
    _pointRemoved = null;
    _removalUnanswered = false;
    for (final request in _calibrationDetailsRequests) {
      request.complete(null);
    }
    _calibrationDetailsRequests.clear();
    _calibrationDetails = CalibrationDetailsReader();
    _lastPointReading = null;
    _frameReader = FrameReader();
    _resetMeasurementRuntime();
  }

  Future<void> _subscribeToNotifications(
    BluetoothDevice device,
    BluetoothCharacteristic characteristic,
  ) async {
    // Listen before enabling notifications to avoid missing early packets.
    final notifications = kIsWeb
        ? _webNotifications(device, characteristic)
        : characteristic.onValueReceived;
    _notifySubscription = notifications.listen(_onNotification);
    await characteristic.setNotifyValue(true);
  }

  /// Web Bluetooth does not match the characteristic instance reliably, so
  /// match the notifications by device, service and characteristic UUIDs.
  Stream<List<int>> _webNotifications(
    BluetoothDevice device,
    BluetoothCharacteristic characteristic,
  ) => FlutterBluePlus.events.onCharacteristicReceived
      .where(
        (event) =>
            event.error == null &&
            event.device.remoteId == device.remoteId &&
            event.characteristic.serviceUuid == characteristic.serviceUuid &&
            event.characteristic.uuid == characteristic.uuid,
      )
      .map((event) => event.value);

  void _onNotification(List<int> notification) {
    // Native platforms deliver one frame per notification, so a malformed one
    // is dropped alone instead of swallowing the next ones.
    final List<Frame> frames;
    if (kIsWeb) {
      frames = _frameReader.add(notification);
    } else if (parseFrame(notification) case final frame?) {
      frames = [frame];
    } else {
      _log('Ignoring malformed notification: $notification');
      return;
    }
    for (final frame in frames) {
      final ProgressorMessage message;
      try {
        message = decodeMessage(frame);
      } on FormatException catch (e) {
        _log('Ignoring frame: ${e.message}');
        continue;
      }
      _handleMessage(message);
    }
  }

  void _handleMessage(ProgressorMessage message) {
    switch (message) {
      case WeightSamples(:final samples):
        _onWeightSamples(samples);
      case CommandResponse(:final payload):
        if (_commandResponses.isEmpty) {
          _log('Ignoring unrequested command response: $payload');
          return;
        }
        _commandResponses.removeFirst().complete(payload);
      case LowPowerWarning():
        state = state.copyWith.deviceInfo(lowBattery: true);
      // The details describe the calibration fully, so the linear-only
      // messages that firmware with calibration models also sends are ignored.
      case CalibrationFactor() || CalibrationPointMessage()
          when state.calibration.supportsModels ?? false:
        return;
      case CalibrationFactor(:final factor):
        // The stored points follow the factor.
        state = state.copyWith.calibration(
          factor: factor.isFinite ? factor : null,
          points: const [],
        );
      case CalibrationPointMessage(:final raw, :final weightKg):
        state = state.copyWith.calibration(
          points: [...state.calibration.points, (raw: raw, weightKg: weightKg)],
        );
      case CalibrationDetail():
        _onCalibrationDetail(message);
      case CalibrationPointRemoved(:final removed):
        final pointRemoved = _pointRemoved;
        if (pointRemoved == null) {
          _log('Ignoring unrequested calibration point removal: $removed');
          return;
        }
        _pointRemoved = null;
        pointRemoved.complete(removed);
      case SampleRate(:final samplesPerSecond):
        state = state.copyWith.deviceInfo(sampleRate: samplesPerSecond);
      case BatteryStatus(:final percent, :final charging):
        state = state.copyWith.deviceInfo(
          batteryPercent: percent,
          batteryCharging: charging,
        );
    }
  }

  void _onCalibrationDetail(CalibrationDetail detail) {
    if (state.calibration.supportsModels != true) {
      state = state.copyWith.calibration(supportsModels: true);
    }
    final details = _calibrationDetails.add(detail);
    if (details != null) {
      state = state.copyWith.calibration(
        details: details,
        factor: details.linearFactor,
        points: [
          for (final point in details.points)
            (raw: point.raw, weightKg: point.weightKg),
        ],
      );
    }
    // Each request gets one answer, complete or not.
    if (detail is CalibrationDetailsEnd) {
      if (_calibrationDetailsRequests.isEmpty) {
        _log('Ignoring unrequested calibration details');
        return;
      }
      _calibrationDetailsRequests.removeFirst().complete(details);
    }
  }

  void _onWeightSamples(List<RawWeightSample> rawSamples) {
    // Drop the samples still in flight after a stop.
    if (rawSamples.isEmpty || !state.measurement.isMeasuring) return;
    _watchForStall();

    final now = DateTime.now();
    final lastNotifyTime = _lastNotifyTime;
    if (lastNotifyTime != null) {
      _notifyIntervalsMs.add(
        now.difference(lastNotifyTime).inMicroseconds /
            Duration.microsecondsPerMillisecond,
      );
      if (_notifyIntervalsMs.length > AppConstants.maxIntervalHistorySize) {
        _notifyIntervalsMs.removeAt(0);
      }
    }
    _lastNotifyTime = now;
    _packetCount++;

    final samples = <WeightMeasurement>[];
    for (final rawSample in rawSamples) {
      // Soon after a start, a jump back is the device restarting its clock,
      // not a wrap: the samples so far were still in flight from the previous
      // measurement.
      final lastRawUs = _timestamps.lastRawUs;
      if (lastRawUs != null &&
          rawSample.timestampUs < lastRawUs &&
          _sinceStart.elapsed < _clockRestartWindow) {
        _resetTimeline();
        samples.clear();
        state = state.copyWith(
          measurement: const MeasurementState(isMeasuring: true),
        );
      }
      _lastDeviceUs = _timestamps.unwrap(rawSample.timestampUs);
      _lastSecondTimestamps.addLast(_lastDeviceUs);
      final sample = WeightMeasurement(
        weightKg: rawSample.weightKg,
        timestampUs: _lastDeviceUs - _windowStartUs,
      );
      _stats.add(sample);
      samples.add(sample);
    }
    while (_lastDeviceUs - _lastSecondTimestamps.first >
        Duration.microsecondsPerSecond) {
      _lastSecondTimestamps.removeFirst();
    }

    _sampleBatches.add(samples);
    final steadyLoadReached = _steadyLoadReached;
    if (steadyLoadReached != null &&
        !steadyLoadReached.isCompleted &&
        _steadyLoad!.add(samples)) {
      steadyLoadReached.complete(true);
    }

    // Process every sample, but publish state on a throttled cadence.
    _pendingSamples.addAll(samples);
    final lastPublishTime = _lastPublishTime;
    if (lastPublishTime != null &&
        now.difference(lastPublishTime) < _uiUpdateInterval) {
      return;
    }
    _lastPublishTime = now;
    _publishSamples();
    state = state.copyWith(
      performance: PerformanceMetrics(
        currentHz: _lastSecondTimestamps.length.toDouble(),
        currentNotifyIntervalMs: _notifyIntervalsMs.lastOrNull ?? 0,
        dataPacketCount: _packetCount,
        samplesPerPacket: samples.length,
        notifyIntervalHistory: List.of(_notifyIntervalsMs),
      ),
    );
  }

  /// Marks the measurement stalled unless samples arrive meanwhile, so the
  /// last force does not pass for the current one.
  void _watchForStall() {
    _stallTimer?.cancel();
    _stallTimer = Timer(_stallTimeout, () {
      if (!state.measurement.isMeasuring) return;
      _log('No samples for ${_stallTimeout.inSeconds} s');
      _publishSamples();
      // The next samples show at once.
      _lastPublishTime = null;
      state = state.copyWith(
        measurement: state.measurement.copyWith(stalled: true, currentKg: null),
        performance: state.performance.copyWith(
          currentHz: 0,
          currentNotifyIntervalMs: 0,
        ),
      );
    });
  }

  /// Moves the throttled samples into the measurement state. The stats cover
  /// every sample, and the chart plots each batch mean so it does not alias.
  void _publishSamples() {
    if (_pendingSamples.isEmpty) return;

    final samples = List.of(_pendingSamples);
    _pendingSamples.clear();
    double mean(Iterable<double> values) =>
        values.reduce((a, b) => a + b) / samples.length;

    final measurement = state.measurement;
    final history = [
      ...measurement.weightHistory,
      FlSpot(
        mean(samples.map((sample) => sample.timestampSec)),
        mean(samples.map((sample) => sample.weightKg)),
      ),
    ];
    final excess = history.length - AppConstants.maxHistorySize;
    state = state.copyWith(
      measurement: measurement.copyWith(
        stalled: false,
        currentKg: samples.last.weightKg,
        minKg: _stats.minKg,
        peakKg: _stats.peakKg,
        peakRfdKgPerS: _stats.peakRfdKgPerS,
        elapsedUs: samples.last.timestampUs,
        weightHistory: excess > 0 ? history.sublist(excess) : history,
        receivedData: [
          ...samples.reversed,
          ...measurement.receivedData,
        ].take(AppConstants.maxReceivedDataSize).toList(),
      ),
    );
  }

  void _resetTimeline() {
    _timestamps = TimestampUnwrapper();
    _lastDeviceUs = 0;
    _windowStartUs = 0;
    _stats = ForceStats();
    _pendingSamples.clear();
    _lastSecondTimestamps.clear();
  }

  void _resetMeasurementRuntime() {
    _resetTimeline();
    _stallTimer?.cancel();
    _stallTimer = null;
    _notifyIntervalsMs.clear();
    _lastNotifyTime = null;
    _lastPublishTime = null;
    _packetCount = 0;
  }

  Future<bool> _send(
    ControlOpCode opCode, [
    List<int> payload = const [],
  ]) async {
    final writeChar = state.connection.writeCharacteristic;
    if (writeChar == null) {
      _log('Cannot send ${opCode.name}: not connected');
      return false;
    }

    try {
      // Prefer acknowledged writes, which the Crimpdeq firmware supports.
      await writeChar.write([
        opCode.value,
        ...payload,
      ], withoutResponse: !writeChar.properties.write);
      return true;
    } catch (e) {
      _log('Failed to send ${opCode.name}: $e');
      if (state.connection.writeCharacteristic == writeChar) {
        state = state.copyWith.connection(
          status: 'Failed to send ${opCode.name}: $e',
        );
      }
      return false;
    }
  }

  /// Sends a request answered by a command response. Returns null when the
  /// request fails or the device does not answer.
  Future<Uint8List?> _request(ControlOpCode opCode) async {
    final response = Completer<Uint8List>();
    _commandResponses.add(response);
    if (!await _send(opCode)) {
      _commandResponses.remove(response);
      return null;
    }

    try {
      return await response.future.timeout(_commandResponseTimeout);
    } on TimeoutException {
      _commandResponses.remove(response);
      _log('No response to ${opCode.name}');
      return null;
    }
  }

  /// Sends a command answered by the calibration details. Returns null when the
  /// request fails, the device does not answer, or a notification was lost.
  Future<CalibrationDetails?> _requestCalibrationDetails(
    ControlOpCode opCode, [
    List<int> payload = const [],
  ]) async {
    final response = Completer<CalibrationDetails?>();
    _calibrationDetailsRequests.add(response);
    if (!await _send(opCode, payload)) {
      _calibrationDetailsRequests.remove(response);
      return null;
    }
    try {
      return await response.future.timeout(_calibrationDetailsTimeout);
    } on TimeoutException {
      _calibrationDetailsRequests.remove(response);
      _log('No calibration details after ${opCode.name}');
      return null;
    }
  }

  /// Result of [opCode] reported by the details, null when they report another
  /// command.
  static CalibrationCommandResult? _resultOf(
    CalibrationDetails? details,
    ControlOpCode opCode,
  ) {
    final last = details?.info.lastCommand;
    return last != null && last.opCode == opCode.value ? last : null;
  }

  Future<void> _readDeviceInfo() async {
    final connectionId = _connectionId;
    final version = await _request(ControlOpCode.getAppVersion);
    if (connectionId != _connectionId) return;
    if (version != null) {
      state = state.copyWith.deviceInfo(
        firmwareVersion: utf8.decode(version, allowMalformed: true).trim(),
      );
    }
    await _readBattery();
    if (connectionId != _connectionId) return;
    await _send(ControlOpCode.getSampleRate);
    if (connectionId != _connectionId) return;
    _batteryTimer = Timer.periodic(_batteryPollInterval, (_) => _readBattery());
    // Last, as firmware without calibration models leaves the first request
    // unanswered.
    await getCalibration();
  }

  Future<void> _readBattery() async {
    // A Tindeq Progressor must stop measuring before it samples the battery.
    // The Crimpdeq fuel gauge status needs no sample, so long workouts keep
    // it current.
    if (state.measurement.isMeasuring) return _readBatteryStatus();
    final connectionId = _connectionId;
    final payload = await _request(ControlOpCode.sampleBattery);
    if (payload == null || connectionId != _connectionId) return;

    // Before the next await, so a reconnect cannot receive this reading.
    try {
      state = state.copyWith.deviceInfo(
        batteryMillivolts: decodeBatteryMillivolts(payload),
      );
    } on FormatException catch (e) {
      _log('Invalid battery response: ${e.message}');
    }
    // A measurement can have started while the device sampled the battery.
    await _readBatteryStatus();
  }

  /// Asks for the fuel gauge status, unless it could stop the measurement.
  /// The command came with the sample rate one, which the connection asks
  /// for: a Tindeq Progressor knows neither, and stops streaming after the
  /// status command (issue #47).
  Future<void> _readBatteryStatus() async {
    if (state.measurement.isMeasuring && state.deviceInfo.sampleRate == null) {
      return;
    }
    await _send(ControlOpCode.getBatteryStatus);
  }

  Future<void> startMeasurement() async {
    // Mark it started before the write, so a second tap cannot start again.
    state = state.copyWith.measurement(isMeasuring: true);
    if (!await _send(ControlOpCode.startMeasurement)) {
      state = state.copyWith.measurement(isMeasuring: false);
      return;
    }
    // The device restarts its clock, so start a new timeline. Samples that
    // arrive before the write completes belong to the previous measurement,
    // and so do any that arrive after it until the clock moves back.
    _resetMeasurementRuntime();
    _watchForStall();
    _sinceStart
      ..reset()
      ..start();
    state = state.copyWith(
      measurement: const MeasurementState(isMeasuring: true),
      performance: const PerformanceMetrics(),
    );
  }

  Future<void> stopMeasurement() async {
    if (!await _send(ControlOpCode.stopMeasurement)) return;
    _stallTimer?.cancel();
    _stallTimer = null;
    _publishSamples();
    // The rates describe a stream, which no longer flows.
    state = state.copyWith(
      measurement: state.measurement.copyWith(
        isMeasuring: false,
        stalled: false,
      ),
      performance: state.performance.copyWith(
        currentHz: 0,
        currentNotifyIntervalMs: 0,
      ),
    );
  }

  /// Tares on the device, which keeps measuring, and starts a new window.
  /// Returns whether the device got it.
  Future<bool> tareScale() async {
    if (!await _send(ControlOpCode.tareScale)) return false;
    // The load at the tare places the readings in the calibrated range.
    if (state.calibration.supportsModels ?? false) {
      _forgetTareLoad();
      unawaited(
        _requestCalibrationDetails(ControlOpCode.getCalibrationDetails),
      );
    }
    // The tare moves the readings.
    _lastPointReading = null;
    await Future<void>.delayed(_tareSettleDelay);
    resetMeasurement();

    for (var attempt = 0; attempt < _tareResumeAttempts; attempt++) {
      final packets = _packetCount;
      await Future<void>.delayed(_tareResumeTimeout);
      if (!state.measurement.isMeasuring || _packetCount != packets) break;
      _log('No samples after the tare, restarting the measurement');
      await startMeasurement();
    }
    return true;
  }

  /// Starts a new measurement window without changing the device.
  void resetMeasurement() {
    _windowStartUs = _lastDeviceUs;
    _stats = ForceStats();
    _pendingSamples.clear();
    state = state.copyWith(
      measurement: MeasurementState(
        isMeasuring: state.measurement.isMeasuring,
        stalled: state.measurement.stalled,
      ),
    );
  }

  /// Waits for the load to hold steady, then adds the calibration point. The
  /// firmware samples the point itself, after the steady check.
  Future<CalibrationPointOutcome> addCalibrationPoint(double weightKg) async {
    _checkCalibrationIdle();
    if (state.calibration.points.length >= maxCalibrationPoints) {
      return (result: CalibrationPointResult.limitReached, error: null);
    }

    // Lock until the point is sent, so a second point or a reset cannot
    // interleave with it.
    state = state.copyWith.calibration(waitingForSteadyLoad: true);
    try {
      return await _addSteadyCalibrationPoint(weightKg);
    } finally {
      state = state.copyWith.calibration(waitingForSteadyLoad: false);
    }
  }

  /// Ends the measurement after the steady check, also one the user started:
  /// firmware before 2.1 stops streaming to sample the point.
  Future<CalibrationPointOutcome> _addSteadyCalibrationPoint(
    double weightKg,
  ) async {
    CalibrationPointOutcome outcome(CalibrationPointResult result) =>
        (result: result, error: null);
    if (!state.measurement.isMeasuring) {
      await startMeasurement();
      if (!state.measurement.isMeasuring) {
        return outcome(CalibrationPointResult.sendFailed);
      }
    }
    final steadyLoad = _steadyLoad = SteadyLoadDetector();
    final steadyLoadReached = _steadyLoadReached = Completer<bool>();
    final steady = await steadyLoadReached.future.timeout(
      _steadyLoadTimeout,
      onTimeout: () => false,
    );
    _steadyLoad = null;
    _steadyLoadReached = null;

    if (!state.connection.isConnected) {
      return outcome(CalibrationPointResult.disconnected);
    }
    await stopMeasurement();
    if (!steady) {
      return outcome(
        steadyLoad.receivedSamples
            ? CalibrationPointResult.notSteady
            : CalibrationPointResult.noMeasurements,
      );
    }

    // The device reports kg = counts * factor / 1000, and a nonlinear curve
    // close to its average sensitivity. Without a factor yet, the readings
    // cannot be compared.
    final factor =
        state.calibration.details?.gramsPerCount ?? state.calibration.factor;
    final counts = factor == null
        ? null
        : steadyLoad.steadyLoadKg! * 1000 / factor;
    final previous = _lastPointReading;
    if (previous != null &&
        factor != null &&
        counts != null &&
        isReadingUnchanged(
          previousWeightKg: previous.weightKg,
          previousCounts: previous.counts,
          weightKg: weightKg,
          counts: counts,
          factor: factor,
        )) {
      return outcome(CalibrationPointResult.readingUnchanged);
    }

    if (!await _send(
      ControlOpCode.addCalibrationPoint,
      encodeFloat32(weightKg),
    )) {
      return outcome(CalibrationPointResult.sendFailed);
    }
    _lastPointReading = counts == null
        ? null
        : (weightKg: weightKg, counts: counts);
    // Firmware without calibration models reports the points only once two of
    // them define a calibration, so read them back.
    if (!(state.calibration.supportsModels ?? false)) {
      await getCalibration();
      return outcome(CalibrationPointResult.added);
    }
    final result = _resultOf(
      await _requestCalibrationDetails(ControlOpCode.getCalibrationDetails),
      ControlOpCode.addCalibrationPoint,
    );
    return switch (result?.disposition) {
      null => outcome(CalibrationPointResult.added),
      CalibrationDisposition.applied => outcome(CalibrationPointResult.applied),
      CalibrationDisposition.pending => (
        result: CalibrationPointResult.pending,
        error: result?.error,
      ),
      CalibrationDisposition.rejected => (
        result: CalibrationPointResult.rejected,
        error: result?.error,
      ),
    };
  }

  /// Marks the load at the tare unknown until the details report it again, so a
  /// lost answer cannot leave readings checked against an old tare.
  void _forgetTareLoad() {
    final details = state.calibration.details;
    if (details != null) {
      state = state.copyWith.calibration(
        details: details.withUnknownTareLoad(),
      );
    }
  }

  void _checkCalibrationIdle() {
    final calibration = state.calibration;
    if (calibration.waitingForSteadyLoad ||
        calibration.removingPoint ||
        calibration.changingModel) {
      throw StateError('A calibration change is in progress');
    }
  }

  /// Removes the point at [index] from the device, which refits the model to
  /// the remaining points and answers after sending the new calibration.
  /// Firmware without the command does not answer.
  Future<CalibrationPointRemoval> removeCalibrationPoint(int index) async {
    _checkCalibrationIdle();
    if (_removalUnanswered) return CalibrationPointRemoval.unsupported;

    final connectionId = _connectionId;
    state = state.copyWith.calibration(removingPoint: true);
    final pointRemoved = _pointRemoved = Completer<bool>();
    try {
      if (!await _send(ControlOpCode.removeCalibrationPoint, [index])) {
        return connectionId == _connectionId
            ? CalibrationPointRemoval.sendFailed
            : CalibrationPointRemoval.disconnected;
      }
      final removed = await pointRemoved.future.timeout(
        _removalResponseTimeout,
      );
      // Disposing the notifier also closes the connection.
      if (connectionId != _connectionId) {
        return CalibrationPointRemoval.disconnected;
      }
      if (!removed) return CalibrationPointRemoval.rejected;
      // The removal shifted the indexes of the later points, and firmware
      // with calibration models reports the new points only in the details,
      // so the lock holds until they arrive.
      if (state.calibration.supportsModels ?? false) {
        final details = await _requestCalibrationDetails(
          ControlOpCode.getCalibrationDetails,
        );
        if (connectionId != _connectionId) {
          return CalibrationPointRemoval.disconnected;
        }
        // Without them, the points shown no longer match the device, so drop
        // them until the next read.
        if (details == null) {
          state = state.copyWith.calibration(
            details: null,
            factor: null,
            points: const [],
          );
        }
      }
    } on TimeoutException {
      _removalUnanswered = true;
      return CalibrationPointRemoval.unsupported;
    } finally {
      if (_pointRemoved == pointRemoved) _pointRemoved = null;
      // Closing the connection cleared the lock, which a removal on the next
      // connection may hold by now.
      if (connectionId == _connectionId) {
        state = state.copyWith.calibration(removingPoint: false);
      }
    }
    // The previous reading may belong to the removed point.
    _lastPointReading = null;
    return CalibrationPointRemoval.removed;
  }

  /// Reads the calibration: the details from firmware with calibration models,
  /// otherwise the linear factor and points. Firmware without the models does
  /// not answer the details request.
  Future<void> getCalibration() async {
    if (state.calibration.supportsModels != false) {
      final connectionId = _connectionId;
      final details = await _requestCalibrationDetails(
        ControlOpCode.getCalibrationDetails,
      );
      if (details != null || connectionId != _connectionId) return;
      // A detail that arrived marks the models supported, also when a lost
      // notification left the details incomplete.
      if (state.calibration.supportsModels == null) {
        state = state.copyWith.calibration(supportsModels: false);
      }
      if (state.calibration.supportsModels ?? false) return;
    }
    await _send(ControlOpCode.getCalibration);
  }

  /// Reads the calibration back, because the firmware clears its points even
  /// when it fails to store the default factor and skips the notification.
  Future<void> defaultCalibration() async {
    if (!await _send(ControlOpCode.defaultCalibration)) return;
    _lastPointReading = null;
    await getCalibration();
  }

  /// Asks the device to fit [model] to its points and use it. The device keeps
  /// the calibration in use when the model does not fit, so the result, not
  /// the request, tells which model is active. Null when the device did not
  /// answer. Not while measuring, which would mix two curves in one window.
  Future<CalibrationCommandResult?> selectCalibrationModel(
    CalibrationModel model,
  ) {
    if (state.measurement.isMeasuring) {
      throw StateError('Stop the measurement to change the model');
    }
    return _changeCalibration(ControlOpCode.setCalibrationModel, [model.code]);
  }

  /// Takes the unloaded reading as the zero of the calibration curve, which
  /// follows the drift of the unloaded baseline. Unlike a tare, it is
  /// rejected when a load is attached. Null when the device did not answer.
  /// Not while measuring: the zero moves the readings, so one window would
  /// mix two zeros, also when its answer is lost.
  Future<CalibrationCommandResult?> setZero() async {
    if (state.measurement.isMeasuring) {
      throw StateError('Stop the measurement to set the zero');
    }
    // The zero may move the readings even when its answer is lost.
    _lastPointReading = null;
    return _changeCalibration(ControlOpCode.setZero);
  }

  Future<CalibrationCommandResult?> _changeCalibration(
    ControlOpCode opCode, [
    List<int> payload = const [],
  ]) async {
    _checkCalibrationIdle();
    final connectionId = _connectionId;
    // A zero moves the tare, and a model changes the load at it.
    _forgetTareLoad();
    state = state.copyWith.calibration(changingModel: true);
    try {
      return _resultOf(
        await _requestCalibrationDetails(opCode, payload),
        opCode,
      );
    } finally {
      if (connectionId == _connectionId) {
        state = state.copyWith.calibration(changingModel: false);
      }
    }
  }

  Future<void> setSampleRate(int samplesPerSecond) =>
      _send(ControlOpCode.setSampleRate, encodeUint16(samplesPerSecond));
}

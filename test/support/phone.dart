import 'dart:io';

import 'package:crimpdeq/models/progressor_models.dart';
import 'package:crimpdeq/protocol/progressor_protocol.dart';
import 'package:crimpdeq/providers/progressor_provider.dart';
import 'package:crimpdeq/providers/recordings_provider.dart';
import 'package:crimpdeq/providers/schedule_provider.dart';
import 'package:crimpdeq/screens/crimpdeq_screen.dart';
import 'package:crimpdeq/theme.dart';
import 'package:flutter/services.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'fake_notifications.dart';

const _deviceId = '00:11:22:33:44:55';

/// Connected, without Bluetooth.
class _Connected extends ProgressorNotifier {
  @override
  ProgressorState build() => ProgressorState(
    connection: DeviceConnection(
      device: BluetoothDevice.fromId(_deviceId),
      deviceName: 'Progressor_1A2B',
      writeCharacteristic: BluetoothCharacteristic(
        remoteId: const DeviceIdentifier(_deviceId),
        serviceUuid: Guid(progressorServiceUuid),
        characteristicUuid: Guid(progressorWriteCharUuid),
      ),
      bluetoothReady: true,
    ),
  );
}

/// Loads the bundled fonts, for labels as wide as on a phone: the default
/// test font is much wider.
Future<void> loadFonts() async {
  for (final (family, prefix) in [
    (interFont, 'Inter'),
    (spaceGroteskFont, 'SpaceGrotesk'),
  ]) {
    final loader = FontLoader(family);
    for (final file in Directory('assets/fonts').listSync().whereType<File>()) {
      final name = file.uri.pathSegments.last;
      if (name.startsWith('$prefix-') && name.endsWith('.ttf')) {
        loader.addFont(
          file.readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      }
    }
    await loader.load();
  }
}

/// Opens the app on a phone of [size] with a [textScale], with [stored]
/// preferences and a connected device.
Future<void> pumpPhone(
  WidgetTester tester, {
  required Size size,
  required double textScale,
  Map<String, Object> stored = const {},
  ThemeData? theme,
}) async {
  SharedPreferences.setMockInitialValues(stored);
  tester.view.devicePixelRatio = 1;
  tester.view.physicalSize = size;
  tester.platformDispatcher.textScaleFactorTestValue = textScale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
  await tester.pumpWidget(
    ProviderScope(
      overrides: [
        progressorProvider.overrideWith(_Connected.new),
        trainingNotificationsProvider.overrideWithValue(FakeNotifications()),
        recordingsDirectoryProvider.overrideWith((ref) async => null),
      ],
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: theme ?? buildDarkTheme(),
        home: const CrimpdeqScreen(),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

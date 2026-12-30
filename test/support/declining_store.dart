import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// Comes with shared_preferences, at the version it pins.
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

/// A storage that declines the writes of [declined], like a full one.
class DecliningStore extends InMemorySharedPreferencesStore {
  DecliningStore(Map<String, Object> values)
    : super.withData({
        for (final MapEntry(:key, :value) in values.entries)
          'flutter.$key': value,
      });

  /// Replaces the storage of the test, which starts with [values].
  factory DecliningStore.install([Map<String, Object> values = const {}]) {
    SharedPreferences.resetStatic();
    final store = DecliningStore(values);
    SharedPreferencesStorePlatform.instance = store;
    addTearDown(() => SharedPreferences.setMockInitialValues({}));
    return store;
  }

  final declined = <String>{};

  /// The keys written, in order, also when declined.
  final written = <String>[];

  /// What the writes wait for, such as to act before one is stored.
  Future<void> ready = Future.value();

  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    final name = key.substring('flutter.'.length);
    written.add(name);
    await ready;
    return !declined.contains(name) &&
        await super.setValue(valueType, key, value);
  }

  /// What is stored for [key], not what shared_preferences has cached.
  Future<Object?> stored(String key) async => (await getAll())['flutter.$key'];
}

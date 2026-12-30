import 'package:shared_preferences/shared_preferences.dart';

/// The platform declined a write, such as with a full storage.
class StorageException implements Exception {
  const StorageException();

  @override
  String toString() => 'the device did not store it';
}

/// Stores [values] by key, all or none: when one fails, the ones before it
/// get their previous values back. Throws then, also for a write that only
/// returns false, so a caller never takes it for stored.
Future<void> storeStrings(Map<String, String> values) async {
  final prefs = await SharedPreferences.getInstance();
  final previous = <String, String?>{};
  try {
    for (final MapEntry(:key, :value) in values.entries) {
      previous[key] = prefs.getString(key);
      if (!await prefs.setString(key, value)) throw const StorageException();
    }
  } catch (_) {
    for (final MapEntry(:key, :value) in previous.entries) {
      try {
        await (value == null ? prefs.remove(key) : prefs.setString(key, value));
      } catch (_) {
        // The first failure is the one to report.
      }
    }
    rethrow;
  }
}

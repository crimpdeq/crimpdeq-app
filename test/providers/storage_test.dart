import 'package:crimpdeq/providers/storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../support/declining_store.dart';

void main() {
  test('stores every value', () async {
    final store = DecliningStore.install({'a': 'old'});
    await storeStrings({'a': 'new', 'b': 'first'});
    expect(await store.stored('a'), 'new');
    expect(await store.stored('b'), 'first');
  });

  test('puts the values back when one is declined', () async {
    final store = DecliningStore.install({'a': 'old', 'c': 'old'})
      ..declined.add('c');
    await expectLater(
      storeStrings({'a': 'new', 'b': 'first', 'c': 'new'}),
      throwsA(isA<StorageException>()),
    );
    expect(await store.stored('a'), 'old');
    expect(await store.stored('b'), isNull);
    // Also the cache, which takes a declined value.
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString('a'), 'old');
    expect(prefs.getString('b'), isNull);
    expect(prefs.getString('c'), 'old');
  });
}

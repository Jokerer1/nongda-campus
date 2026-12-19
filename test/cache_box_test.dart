import 'package:flutter_test/flutter_test.dart';
import 'package:nongda/core/cache_box.dart';
import 'package:nongda_core/nongda_core.dart';

void main() {
  group('CacheBox', () {
    test('读空返回 null；写后可读回并带写入时间', () async {
      final store = InMemoryKeyValueStore();
      final cache = CacheBox(store, user: () => '202440620216');

      expect(await cache.read('scores.1', (j) => j), isNull);

      await cache.write('scores.1', {'avg': '92.00', 'n': 1});
      final hit = await cache.read('scores.1', (j) => j as Map);
      expect(hit, isNotNull);
      expect(hit!.value['avg'], '92.00');
      expect(hit.value['n'], 1);
      expect(DateTime.now().difference(hit.at).inSeconds < 5, isTrue);
    });

    test('损坏的内容返回 null，不抛错', () async {
      final store = InMemoryKeyValueStore();
      final cache = CacheBox(store);
      await store.setString(cache.fullKey('exams'), 'not-json');
      expect(await cache.read('exams', (j) => j), isNull);

      await store.setString(cache.fullKey('exams'), '{"data":[]}');
      expect(await cache.read('exams', (j) => j), isNull);
    });

    test('不同账号互相隔离', () async {
      final store = InMemoryKeyValueStore();
      var user = 'A';
      final cache = CacheBox(store, user: () => user);
      await cache.write('homework', [1, 2, 3]);

      final a = await cache.read('homework', (j) => j as List);
      expect(a!.value, [1, 2, 3]);

      user = 'B';
      expect(await cache.read('homework', (j) => j as List), isNull);
      await cache.write('homework', [9]);
      expect((await cache.read('homework', (j) => j as List))!.value, [9]);

      user = 'A';
      expect((await cache.read('homework', (j) => j as List))!.value, [1, 2, 3]);
    });

    test('remove 删单条，clear 清全部', () async {
      final store = InMemoryKeyValueStore();
      final cache = CacheBox(store, user: () => 'A');
      await cache.write('exams', {'x': 1});
      await cache.write('homework', {'y': 2});

      await cache.remove('exams');
      expect(await cache.read('exams', (j) => j), isNull);
      expect(await cache.read('homework', (j) => j), isNotNull);

      await cache.clear();
      expect(await cache.read('homework', (j) => j), isNull);
      expect(
        store.snapshot.keys.where((k) => k.startsWith(CacheBox.prefix)),
        isEmpty,
      );
    });

    test('超过 maxEntries 淘汰最早写入的条目', () async {
      final store = InMemoryKeyValueStore();
      final cache = CacheBox(store);
      for (var i = 0; i < CacheBox.maxEntries + 5; i++) {
        await cache.write('k$i', i);
      }
      expect(await cache.read('k0', (j) => j), isNull);
      expect(await cache.read('k4', (j) => j), isNull);
      expect((await cache.read('k5', (j) => j))!.value, 5);
      expect(
        (await cache.read('k${CacheBox.maxEntries + 4}', (j) => j))!.value,
        CacheBox.maxEntries + 4,
      );
    });
  });
}

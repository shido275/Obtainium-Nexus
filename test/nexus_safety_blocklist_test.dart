import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/safety/blocklist.dart';

void main() {
  group('BlocklistStore', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('nexus_safety_block_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('persists entries and reloads them', () async {
      final now = DateTime.utc(2026, 12, 26, 10);
      final store = BlocklistStore(tempDir);
      await store.load();
      expect(store.entries, isEmpty);
      final entry = await store.add(
        'https://Bad.Example.com/malware/setup.exe',
        reason: 'redirect ad',
        now: now,
      );
      expect(entry.host, 'bad.example.com');
      expect(entry.reason, 'redirect ad');
      final file = File(
        '${tempDir.path}${Platform.pathSeparator}blocklist.json',
      );
      expect(await file.exists(), isTrue);
      final reloaded = BlocklistStore(tempDir);
      await reloaded.load();
      expect(reloaded.entries.length, 1);
      expect(
        reloaded.entries.first.url,
        'https://bad.example.com/malware/setup.exe',
      );
      expect(reloaded.entries.first.reason, 'redirect ad');
      expect(reloaded.entries.first.blockedAt, now);
      expect(
        reloaded.isBlocked('https://bad.example.com/malware/setup.exe#part'),
        isTrue,
      );
      expect(reloaded.isBlocked('https://bad.example.com/other'), isTrue);
      expect(reloaded.isBlocked('https://good.example.com/other'), isFalse);
    });

    test('normalizes urls and ignores duplicates', () async {
      final store = BlocklistStore(tempDir);
      await store.add('HTTPS://Example.COM/');
      final again = await store.add('https://example.com');
      expect(store.entries.length, 1);
      expect(again.url, 'https://example.com');
      expect(store.isBlocked('http://example.com/anything'), isTrue);
      expect(
        BlocklistStore.normalizeUrl('https://Example.com/a?x=1#frag'),
        'https://example.com/a?x=1',
      );
    });

    test('removes entries by url and host and clears', () async {
      final store = BlocklistStore(tempDir);
      await store.add('https://one.example/a');
      await store.add('https://two.example/b');
      expect(await store.remove('https://missing.example/x'), isFalse);
      expect(await store.remove('https://one.example/a'), isTrue);
      expect(store.entries.length, 1);
      expect(await store.removeHost('TWO.example'), 1);
      expect(store.entries, isEmpty);
      await store.add('https://three.example/c');
      await store.clear();
      expect(store.entries, isEmpty);
      final reloaded = BlocklistStore(tempDir);
      await reloaded.load();
      expect(reloaded.entries, isEmpty);
    });

    test('tolerates missing and corrupt files', () async {
      final missing = BlocklistStore(tempDir);
      await missing.load();
      expect(missing.entries, isEmpty);
      final file = File(
        '${tempDir.path}${Platform.pathSeparator}blocklist.json',
      );
      await file.writeAsString('not json');
      final corrupt = BlocklistStore(tempDir);
      await corrupt.load();
      expect(corrupt.entries, isEmpty);
      await file.writeAsString(
        '{"version":1,"entries":[{"url":"https://x.test/a","host":"x.test","blockedAt":"2026-01-01T00:00:00Z"}]}',
      );
      final legacy = BlocklistStore(tempDir);
      await legacy.load();
      expect(legacy.entries.length, 1);
      expect(legacy.isBlocked('https://x.test/b'), isTrue);
    });
  });
}

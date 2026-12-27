import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obtainium/nexus/safety/blocklist.dart';
import 'package:obtainium/nexus/safety/link_finder_ui_controller.dart';
import 'package:obtainium/nexus/safety/quarantine.dart';
import 'package:obtainium/nexus/safety/remote_blocklist.dart';

RemoteBlocklistClient _client(
  MockClient mock, {
  int maxBytes = 1024 * 1024,
  int maxEntries = 5000,
}) {
  return RemoteBlocklistClient(
    client: mock,
    timeout: const Duration(seconds: 1),
    maxBytes: maxBytes,
    maxEntries: maxEntries,
  );
}

void main() {
  group('RemoteBlocklistClient', () {
    test('fetches HTTPS blocklist and parses mixed JSON entries', () async {
      late http.Request captured;
      final mock = MockClient((request) async {
        captured = request;
        return http.Response(
          jsonEncode({
            'entries': [
              'https://One.Example/bad#frag',
              {'url': 'https://Two.Example/evil', 'reason': '  redirect ad  '},
              'ftp://ignored.example/x',
              'https://one.example/bad',
              'not a url',
              {'url': 'https://three.example/x', 'reason': ''},
            ],
          }),
          200,
        );
      });
      final entries = await _client(
        mock,
      ).fetch('https://lists.example.test/blocklist.json');
      expect(
        captured.url.toString(),
        'https://lists.example.test/blocklist.json',
      );
      expect(captured.headers['User-Agent'], isNotEmpty);
      expect(entries, hasLength(3));
      expect(entries[0].url, 'https://one.example/bad');
      expect(entries[0].reason, isNull);
      expect(entries[1].url, 'https://two.example/evil');
      expect(entries[1].reason, 'redirect ad');
      expect(entries[2].url, 'https://three.example/x');
      expect(entries[2].reason, isNull);
    });

    test('parses JSON lists and plain text lists', () {
      final client = _client(
        MockClient((request) async => http.Response('', 200)),
      );
      final jsonList = client.parse(
        jsonEncode([
          'https://a.example/x',
          {'url': 'https://b.example/y', 'reason': 'spam'},
        ]),
      );
      expect(jsonList.map((e) => e.url).toList(), [
        'https://a.example/x',
        'https://b.example/y',
      ]);
      expect(jsonList[1].reason, 'spam');
      final text = client.parse(
        '# comment\n\nhttps://c.example/z\n  # indented comment\n'
        'https://d.example/w\n',
      );
      expect(text.map((e) => e.url).toList(), [
        'https://c.example/z',
        'https://d.example/w',
      ]);
    });

    test('truncates long reasons and caps entries', () {
      final client = _client(
        MockClient((request) async => http.Response('', 200)),
        maxEntries: 2,
      );
      final parsed = client.parse(
        jsonEncode({
          'entries': [
            {'url': 'https://a.example', 'reason': 'x' * 500},
            'https://b.example',
          ],
        }),
      );
      expect(parsed.first.reason, hasLength(300));
      expect(
        () => client.parse(
          'https://a.example\nhttps://b.example\nhttps://c.example',
        ),
        throwsA(isA<RemoteBlocklistException>()),
      );
      expect(
        () => client.parse(
          jsonEncode({
            'entries': [
              'https://a.example',
              'https://b.example',
              'https://c.example',
            ],
          }),
        ),
        throwsA(isA<RemoteBlocklistException>()),
      );
    });

    test(
      'rejects non-HTTPS sources, failures, oversize bodies and bad JSON',
      () async {
        var calls = 0;
        final mock = MockClient((request) async {
          calls++;
          return http.Response('[]', 200);
        });
        final client = _client(mock);
        await expectLater(
          client.fetch('http://lists.example.test/block.json'),
          throwsA(isA<RemoteBlocklistException>()),
        );
        await expectLater(
          client.fetch('not a url'),
          throwsA(isA<RemoteBlocklistException>()),
        );
        expect(calls, 0);

        final failing = _client(
          MockClient((request) async => http.Response('nope', 500)),
        );
        await expectLater(
          failing.fetch('https://lists.example.test/block.json'),
          throwsA(isA<RemoteBlocklistException>()),
        );

        final tooLarge = _client(
          MockClient((request) async => http.Response('x' * 100, 200)),
          maxBytes: 20,
        );
        await expectLater(
          tooLarge.fetch('https://lists.example.test/block.json'),
          throwsA(isA<RemoteBlocklistException>()),
        );

        for (final body in [
          '',
          '{}',
          '{"entries":"bad"}',
          '123',
          '["ok", 5]',
          '{"entries":[{"reason":"x"}]}',
        ]) {
          expect(
            () => client.parse(body),
            throwsA(isA<RemoteBlocklistException>()),
            reason: body,
          );
        }
      },
    );

    test('enforces HTTPS on redirects', () async {
      final redirect = _client(
        MockClient((request) async {
          if (request.url.host == 'lists.example.test') {
            return http.Response(
              '',
              302,
              headers: {'location': 'http://insecure.example.test/list.json'},
            );
          }
          return http.Response('[]', 200);
        }),
      );
      await expectLater(
        redirect.fetch('https://lists.example.test/list.json'),
        throwsA(isA<RemoteBlocklistException>()),
      );
      final secure = _client(
        MockClient((request) async {
          if (request.url.host == 'lists.example.test') {
            return http.Response(
              '',
              302,
              headers: {'location': 'https://cdn.example.test/list.json'},
            );
          }
          return http.Response('["https://blocked.example/x"]', 200);
        }),
      );
      final entries = await secure.fetch(
        'https://lists.example.test/list.json',
      );
      expect(entries.single.url, 'https://blocked.example/x');
    });
  });

  group('BlocklistStore.addAll', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('nexus_remote_block_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test(
      'merges new entries, keeps existing ones and stores the remote URL',
      () async {
        final now = DateTime.utc(2026, 12, 27, 8);
        final store = BlocklistStore(tempDir);
        await store.add(
          'https://existing.example/a',
          reason: 'local reason',
          now: DateTime.utc(2026, 1, 1),
        );
        final added = await store.addAll(
          const [
            RemoteBlocklistEntry(
              url: 'https://existing.example/a',
              reason: 'remote',
            ),
            RemoteBlocklistEntry(
              url: 'HTTPS://New.Example/Path#frag',
              reason: 'bad',
            ),
            RemoteBlocklistEntry(url: 'ftp://ignored.example/file'),
            RemoteBlocklistEntry(url: 'https://new.example/Path#other'),
          ],
          now: now,
          remoteUrl: 'https://lists.example.test/list.json',
        );
        expect(added, 1);
        expect(store.entries, hasLength(2));
        final existing = store.entries.firstWhere(
          (e) => e.url == 'https://existing.example/a',
        );
        expect(existing.reason, 'local reason');
        expect(existing.blockedAt, DateTime.utc(2026, 1, 1));
        final addedEntry = store.entries.firstWhere(
          (e) => e.url == 'https://new.example/Path',
        );
        expect(addedEntry.host, 'new.example');
        expect(addedEntry.reason, 'bad');
        expect(addedEntry.blockedAt, now);
        expect(store.remoteUrl, 'https://lists.example.test/list.json');

        final reloaded = BlocklistStore(tempDir);
        await reloaded.load();
        expect(reloaded.entries, hasLength(2));
        expect(reloaded.remoteUrl, 'https://lists.example.test/list.json');
        expect(await reloaded.addAll(const []), 0);
        expect(
          await reloaded.addAll(const [
            RemoteBlocklistEntry(url: 'HTTPS://NEW.example/Path#again'),
          ]),
          0,
        );
      },
    );
  });

  group('LinkFinderController remote blocklist', () {
    test('updates blocked sites from a remote list', () async {
      final temp = Directory.systemTemp.createTempSync('nexus_remote_ctrl');
      addTearDown(() => temp.deleteSync(recursive: true));
      final blocklist = BlocklistStore(
        Directory('${temp.path}${Platform.pathSeparator}blocklist'),
      );
      final requested = <String>[];
      final controller = LinkFinderController(
        blocklist: blocklist,
        quarantine: QuarantineService(
          directory: Directory('${temp.path}${Platform.pathSeparator}q'),
        ),
        releaseDirectory: Directory('${temp.path}${Platform.pathSeparator}r'),
        scanExecutor: (request) async => throw UnimplementedError(),
        remoteBlocklistFetcher: (url) async {
          requested.add(url);
          return const [
            RemoteBlocklistEntry(url: 'https://bad.example/a', reason: 'bad'),
            RemoteBlocklistEntry(url: 'https://other.example/b'),
          ];
        },
      );
      final added = await controller.updateBlocklistFromUrl(
        ' https://lists.example.test/list.json ',
      );
      expect(added, 2);
      expect(requested, ['https://lists.example.test/list.json']);
      expect(controller.blockedSites, hasLength(2));
      expect(
        controller.blocklist.remoteUrl,
        'https://lists.example.test/list.json',
      );
      expect(blocklist.isBlocked('https://bad.example/other'), isTrue);
      await expectLater(
        controller.updateBlocklistFromUrl(
          'http://lists.example.test/list.json',
        ),
        throwsA(isA<RemoteBlocklistException>()),
      );
      expect(requested, hasLength(1));
      final failing = LinkFinderController(
        blocklist: blocklist,
        quarantine: QuarantineService(
          directory: Directory('${temp.path}${Platform.pathSeparator}q2'),
        ),
        releaseDirectory: Directory('${temp.path}${Platform.pathSeparator}r2'),
        scanExecutor: (request) async => throw UnimplementedError(),
        remoteBlocklistFetcher: (url) async =>
            throw const RemoteBlocklistException('offline'),
      );
      await expectLater(
        failing.updateBlocklistFromUrl('https://lists.example.test/list.json'),
        throwsA(isA<RemoteBlocklistException>()),
      );
      expect(controller.blockedSites, hasLength(2));
    });
  });
}

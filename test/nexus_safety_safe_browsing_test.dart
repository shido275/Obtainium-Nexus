import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obtainium/nexus/safety/safe_browsing_feed.dart';

void main() {
  group('GoogleSafeBrowsingFeed', () {
    test('sends the expected lookup request and reports a hit', () async {
      late http.Request captured;
      final client = MockClient((request) async {
        captured = request;
        return http.Response(
          jsonEncode({
            'matches': [
              {
                'threatType': 'MALWARE',
                'platformType': 'ANY_PLATFORM',
                'threat': {'url': 'https://bad.example/app'},
              },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final feed = GoogleSafeBrowsingFeed(apiKey: ' test-key ', client: client);
      final unsafe = await feed.isUnsafe(Uri.parse('https://bad.example/app'));
      expect(unsafe, isTrue);
      expect(captured.method, 'POST');
      expect(captured.url.scheme, 'https');
      expect(captured.url.host, 'safebrowsing.googleapis.com');
      expect(captured.url.path, '/v4/threatMatches:find');
      expect(captured.url.queryParameters['key'], 'test-key');
      expect(captured.headers['Content-Type'], 'application/json');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['client'], {
        'clientId': 'obtainium-nexus',
        'clientVersion': '1.0.0',
      });
      final info = body['threatInfo'] as Map<String, dynamic>;
      expect(info['threatTypes'], [
        'MALWARE',
        'SOCIAL_ENGINEERING',
        'UNWANTED_SOFTWARE',
        'POTENTIALLY_HARMFUL_APPLICATION',
      ]);
      expect(info['platformTypes'], ['ANY_PLATFORM']);
      expect(info['threatEntryTypes'], ['URL']);
      expect(info['threatEntries'], [
        {'url': 'https://bad.example/app'},
      ]);
    });

    test('returns false for absent or empty matches', () async {
      for (final body in ['{}', '{"matches":[]}']) {
        final feed = GoogleSafeBrowsingFeed(
          apiKey: 'key',
          client: MockClient((request) async => http.Response(body, 200)),
        );
        expect(
          await feed.isUnsafe(Uri.parse('https://ok.example/app')),
          isFalse,
        );
      }
    });

    test('supports a custom base URL', () async {
      late Uri requested;
      final feed = GoogleSafeBrowsingFeed(
        apiKey: 'key',
        baseUrl: 'https://safe.example.test/custom/v5/',
        client: MockClient((request) async {
          requested = request.url;
          return http.Response('{}', 200);
        }),
      );
      await feed.isUnsafe(Uri.parse('https://ok.example/app'));
      expect(requested.path, '/custom/v5/threatMatches:find');
      expect(requested.queryParameters['key'], 'key');
    });

    test('throws on non-200 responses', () async {
      final feed = GoogleSafeBrowsingFeed(
        apiKey: 'key',
        client: MockClient(
          (request) async => http.Response('{"error":{}}', 403),
        ),
      );
      await expectLater(
        feed.isUnsafe(Uri.parse('https://bad.example/app')),
        throwsA(isA<SafeBrowsingFeedException>()),
      );
    });

    test('throws on malformed responses', () async {
      for (final body in ['not json', '[]', '{"matches":"nope"}']) {
        final feed = GoogleSafeBrowsingFeed(
          apiKey: 'key',
          client: MockClient((request) async => http.Response(body, 200)),
        );
        await expectLater(
          feed.isUnsafe(Uri.parse('https://bad.example/app')),
          throwsA(isA<SafeBrowsingFeedException>()),
        );
      }
    });

    test('throws on timeout and network failures', () async {
      final slow = GoogleSafeBrowsingFeed(
        apiKey: 'key',
        timeout: const Duration(milliseconds: 20),
        client: MockClient((request) async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return http.Response('{}', 200);
        }),
      );
      await expectLater(
        slow.isUnsafe(Uri.parse('https://bad.example/app')),
        throwsA(isA<SafeBrowsingFeedException>()),
      );
      final failing = GoogleSafeBrowsingFeed(
        apiKey: 'key',
        client: MockClient(
          (request) async => throw http.ClientException('offline'),
        ),
      );
      await expectLater(
        failing.isUnsafe(Uri.parse('https://bad.example/app')),
        throwsA(isA<SafeBrowsingFeedException>()),
      );
    });

    test('rejects empty keys, bad base URLs and bad target URLs', () async {
      expect(() => GoogleSafeBrowsingFeed(apiKey: '   '), throwsArgumentError);
      expect(
        () => GoogleSafeBrowsingFeed(apiKey: 'key', baseUrl: 'not-a-url'),
        throwsArgumentError,
      );
      final feed = GoogleSafeBrowsingFeed(
        apiKey: 'key',
        client: MockClient((request) async => http.Response('{}', 200)),
      );
      await expectLater(
        feed.isUnsafe(Uri.parse('ftp://example.com/file')),
        throwsA(isA<SafeBrowsingFeedException>()),
      );
    });
  });
}

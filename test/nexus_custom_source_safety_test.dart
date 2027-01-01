import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obtainium/nexus/sources/custom_source_errors.dart';
import 'package:obtainium/nexus/sources/custom_source_safety.dart';

Matcher _customError(String code) => throwsA(
  isA<CustomSourceException>().having((e) => e.errorCode, 'errorCode', code),
);

void main() {
  final translations =
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(translations),
    );
  });

  group('isPrivateOrLocalHost', () {
    test('flags loopback, private, link-local and reserved hosts', () {
      for (final host in [
        'localhost',
        'foo.localhost',
        'localhost.localdomain',
        'printer.local',
        'metadata.google.internal',
        '127.0.0.1',
        '127.1',
        '10.0.0.1',
        '172.16.0.1',
        '172.31.255.255',
        '192.168.1.1',
        '169.254.1.1',
        '100.64.0.1',
        '100.127.255.254',
        '0.0.0.0',
        '224.0.0.1',
        '255.255.255.255',
        '::1',
        '[::1]',
        'fc00::1',
        'fd12:3456::1',
        'fe80::1',
        'fec0::1',
        'ff02::1',
        '::ffff:127.0.0.1',
        '::ffff:10.0.0.1',
        '2130706433',
        '0x7f000001',
        '',
      ]) {
        expect(isPrivateOrLocalHost(host), isTrue, reason: host);
      }
    });

    test('allows public hostnames and addresses', () {
      for (final host in [
        'example.com',
        'api.github.com',
        'github.com',
        '8.8.8.8',
        '1.1.1.1',
        '172.32.0.1',
        '100.128.0.1',
        '2606:4700:4700::1111',
        'local.example.com',
      ]) {
        expect(isPrivateOrLocalHost(host), isFalse, reason: host);
      }
    });
  });

  group('HostAllowList', () {
    test('matches exact hosts and wildcard subdomains', () {
      final list = HostAllowList([
        'Example.com',
        '*.cdn.example.net',
        'api.github.com',
      ]);
      expect(list.allows('example.com'), isTrue);
      expect(list.allows('EXAMPLE.COM'), isTrue);
      expect(list.allows('example.com.'), isTrue);
      expect(list.allows('www.example.com'), isFalse);
      expect(list.allows('a.cdn.example.net'), isTrue);
      expect(list.allows('a.b.cdn.example.net'), isTrue);
      expect(list.allows('cdn.example.net'), isFalse);
      expect(list.allows('evilcdn.example.net'), isFalse);
      expect(list.allows('api.github.com'), isTrue);
      expect(list.allows('github.com'), isFalse);
      expect(list.allows(''), isFalse);
      expect(list.allows('[::1]'), isFalse);
    });

    test('validates patterns', () {
      expect(HostAllowList.validatePattern('example.com'), isNull);
      expect(HostAllowList.validatePattern('*.example.com'), isNull);
      expect(HostAllowList.validatePattern('https://example.com'), isNotNull);
      expect(HostAllowList.validatePattern(''), isNotNull);
      expect(HostAllowList.validatePattern('*'), isNotNull);
      expect(HostAllowList.validatePattern('a.*.example.com'), isNotNull);
    });
  });

  group('SafeHttpFetcher', () {
    test('fetches a public URL with headers, method and body', () async {
      http.Request? captured;
      final client = MockClient((request) async {
        captured = request;
        return http.Response(
          '{"ok":true}',
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final fetcher = SafeHttpFetcher(
        client: client,
        allowedHosts: ['example.com'],
      );
      final response = await fetcher.fetch(
        Uri.parse('https://example.com/api'),
        method: 'POST',
        headers: {'X-Test': 'value', 'Content-Type': 'application/json'},
        body: '{"a":1}',
      );
      expect(response.statusCode, 200);
      expect(response.body, '{"ok":true}');
      expect(response.finalUri.toString(), 'https://example.com/api');
      expect(response.redirectChain, isEmpty);
      expect(captured!.method, 'POST');
      expect(captured!.url.toString(), 'https://example.com/api');
      expect(captured!.headers['X-Test'], 'value');
      expect(captured!.body, '{"a":1}');
    });

    test('blocks non-http schemes and missing hosts', () async {
      final client = MockClient((request) async => http.Response('ok', 200));
      final fetcher = SafeHttpFetcher(client: client);
      await expectLater(
        fetcher.fetch(Uri.parse('ftp://example.com/file')),
        _customError(CustomSourceErrorCodes.invalidScheme),
      );
      await expectLater(
        fetcher.fetch(Uri.parse('file:///etc/passwd')),
        _customError(CustomSourceErrorCodes.invalidScheme),
      );
      await expectLater(
        fetcher.fetch(Uri.parse('https:///path')),
        _customError(CustomSourceErrorCodes.invalidUrl),
      );
    });

    test('enforces the host allow-list and private host blocking', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response('ok', 200);
      });
      await expectLater(
        SafeHttpFetcher(
          client: client,
          allowedHosts: ['example.com'],
        ).fetch(Uri.parse('https://other.example/app')),
        _customError(CustomSourceErrorCodes.hostNotAllowed),
      );
      expect(calls, 0);
      await expectLater(
        SafeHttpFetcher(
          client: client,
          allowedHosts: ['localhost'],
        ).fetch(Uri.parse('http://localhost:8080/app')),
        _customError(CustomSourceErrorCodes.privateHostBlocked),
      );
      await expectLater(
        SafeHttpFetcher(
          client: client,
          allowedHosts: ['127.0.0.1'],
        ).fetch(Uri.parse('http://127.0.0.1/app')),
        _customError(CustomSourceErrorCodes.privateHostBlocked),
      );
      expect(calls, 0);
      final allowed = await SafeHttpFetcher(
        client: client,
        allowedHosts: ['localhost'],
        allowPrivateHosts: true,
      ).fetch(Uri.parse('http://localhost:8080/app'));
      expect(allowed.body, 'ok');
      expect(calls, 1);
      final anyPublic = await SafeHttpFetcher(
        client: client,
      ).fetch(Uri.parse('https://any-public.example/app'));
      expect(anyPublic.body, 'ok');
      expect(calls, 2);
    });

    test(
      'follows same-host redirects and validates redirect targets',
      () async {
        final requested = <String>[];
        final client = MockClient((request) async {
          requested.add(request.url.toString());
          if (request.url.path == '/start') {
            return http.Response('', 302, headers: {'Location': '/final'});
          }
          if (request.url.path == '/final') {
            return http.Response('done', 200);
          }
          return http.Response('missing', 404);
        });
        final fetcher = SafeHttpFetcher(
          client: client,
          allowedHosts: ['example.com'],
        );
        final response = await fetcher.fetch(
          Uri.parse('https://example.com/start'),
        );
        expect(response.body, 'done');
        expect(response.finalUri.toString(), 'https://example.com/final');
        expect(response.redirectChain, [
          Uri.parse('https://example.com/final'),
        ]);
        expect(requested, [
          'https://example.com/start',
          'https://example.com/final',
        ]);

        requested.clear();
        final evilClient = MockClient((request) async {
          requested.add(request.url.toString());
          if (request.url.path == '/start') {
            return http.Response(
              '',
              301,
              headers: {'LOCATION': 'https://evil.example/steal'},
            );
          }
          return http.Response('evil', 200);
        });
        await expectLater(
          SafeHttpFetcher(
            client: evilClient,
            allowedHosts: ['example.com'],
          ).fetch(Uri.parse('https://example.com/start')),
          _customError(CustomSourceErrorCodes.hostNotAllowed),
        );
        expect(requested, ['https://example.com/start']);

        requested.clear();
        final privateRedirect = MockClient((request) async {
          requested.add(request.url.toString());
          if (request.url.path == '/start') {
            return http.Response(
              '',
              302,
              headers: {'Location': 'http://127.0.0.1/admin'},
            );
          }
          return http.Response('internal', 200);
        });
        await expectLater(
          SafeHttpFetcher(
            client: privateRedirect,
            allowedHosts: ['example.com', '127.0.0.1'],
          ).fetch(Uri.parse('https://example.com/start')),
          _customError(CustomSourceErrorCodes.privateHostBlocked),
        );
        expect(requested, ['https://example.com/start']);
      },
    );

    test('rejects too many redirects and missing Location headers', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        final step = int.tryParse(request.url.queryParameters['n'] ?? '0') ?? 0;
        return http.Response(
          '',
          302,
          headers: {'Location': '/loop?n=${step + 1}'},
        );
      });
      await expectLater(
        SafeHttpFetcher(
          client: client,
          allowedHosts: ['example.com'],
          policy: const CustomSourceSafetyPolicy(maxRedirects: 2),
        ).fetch(Uri.parse('https://example.com/loop?n=0')),
        _customError(CustomSourceErrorCodes.tooManyRedirects),
      );
      expect(calls, 3);

      final missingLocation = MockClient(
        (request) async => http.Response('', 302),
      );
      await expectLater(
        SafeHttpFetcher(
          client: missingLocation,
          allowedHosts: ['example.com'],
        ).fetch(Uri.parse('https://example.com/start')),
        _customError(CustomSourceErrorCodes.httpError),
      );
    });

    test('changes POST to GET on 303 and keeps it on 307', () async {
      final requests = <String>[];
      final client = MockClient((request) async {
        requests.add('${request.method} ${request.url.path} ${request.body}');
        if (request.url.path == '/start') {
          return http.Response('', 303, headers: {'Location': '/done'});
        }
        if (request.url.path == '/done') {
          return http.Response('done', 200);
        }
        if (request.url.path == '/keep') {
          return http.Response('', 307, headers: {'Location': '/kept'});
        }
        return http.Response('kept', 200);
      });
      final fetcher = SafeHttpFetcher(
        client: client,
        allowedHosts: ['example.com'],
      );
      await fetcher.fetch(
        Uri.parse('https://example.com/start'),
        method: 'POST',
        body: 'payload',
      );
      await fetcher.fetch(
        Uri.parse('https://example.com/keep'),
        method: 'POST',
        body: 'payload',
      );
      expect(requests, [
        'POST /start payload',
        'GET /done ',
        'POST /keep payload',
        'POST /kept payload',
      ]);
    });

    test('reports HTTP errors with the status code', () async {
      final client = MockClient(
        (request) async => http.Response('not found', 404),
      );
      final fetcher = SafeHttpFetcher(
        client: client,
        allowedHosts: ['example.com'],
      );
      await expectLater(
        fetcher.fetch(Uri.parse('https://example.com/missing')),
        throwsA(
          isA<CustomSourceException>()
              .having(
                (e) => e.errorCode,
                'errorCode',
                CustomSourceErrorCodes.httpError,
              )
              .having((e) => e.data['statusCode'], 'statusCode', 404)
              .having((e) => e.message, 'message', contains('HTTP 404')),
        ),
      );
    });

    test('enforces the response size limit', () async {
      final client = MockClient(
        (request) async => http.Response('x' * 11, 200),
      );
      final fetcher = SafeHttpFetcher(
        client: client,
        allowedHosts: ['example.com'],
        policy: const CustomSourceSafetyPolicy(maxResponseBytes: 10),
      );
      await expectLater(
        fetcher.fetch(Uri.parse('https://example.com/big')),
        _customError(CustomSourceErrorCodes.responseTooLarge),
      );
      final exactClient = MockClient(
        (request) async => http.Response('x' * 10, 200),
      );
      final exact = await SafeHttpFetcher(
        client: exactClient,
        allowedHosts: ['example.com'],
        policy: const CustomSourceSafetyPolicy(maxResponseBytes: 10),
      ).fetch(Uri.parse('https://example.com/small'));
      expect(exact.body, 'x' * 10);
    });

    test('times out slow requests and wraps network failures', () async {
      final slowClient = MockClient((request) async {
        await Future<void>.delayed(const Duration(milliseconds: 150));
        return http.Response('late', 200);
      });
      final fetcher = SafeHttpFetcher(
        client: slowClient,
        allowedHosts: ['example.com'],
        policy: const CustomSourceSafetyPolicy(
          requestTimeout: Duration(milliseconds: 20),
        ),
      );
      await expectLater(
        fetcher.fetch(Uri.parse('https://example.com/slow')),
        _customError(CustomSourceErrorCodes.timeout),
      );

      final failingClient = MockClient((request) async {
        throw http.ClientException('connection refused');
      });
      await expectLater(
        SafeHttpFetcher(
          client: failingClient,
          allowedHosts: ['example.com'],
        ).fetch(Uri.parse('https://example.com/fail')),
        throwsA(
          isA<CustomSourceException>()
              .having(
                (e) => e.errorCode,
                'errorCode',
                CustomSourceErrorCodes.networkError,
              )
              .having(
                (e) => e.message,
                'message',
                contains('connection refused'),
              ),
        ),
      );
    });

    test('decodes latin1 responses and validates policy values', () async {
      final client = MockClient(
        (request) async => http.Response.bytes(
          latin1.encode('café'),
          200,
          headers: {'content-type': 'text/plain; charset=ISO-8859-1'},
        ),
      );
      final response = await SafeHttpFetcher(
        client: client,
        allowedHosts: ['example.com'],
      ).fetch(Uri.parse('https://example.com/latin'));
      expect(response.body, 'café');
      expect(
        () => SafeHttpFetcher(
          client: client,
          policy: const CustomSourceSafetyPolicy(requestTimeout: Duration.zero),
        ),
        throwsArgumentError,
      );
      expect(
        () => SafeHttpFetcher(
          client: client,
          policy: const CustomSourceSafetyPolicy(maxResponseBytes: 0),
        ),
        throwsArgumentError,
      );
    });
  });
}

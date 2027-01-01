import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obtainium/nexus/cloud/cloud.dart';

String _b64(Map<String, dynamic> value) =>
    base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

final SupabaseConfig _config = SupabaseConfig(
  projectUrl: 'https://abc.supabase.co',
  anonKey: '${_b64({'alg': 'HS256'})}.${_b64({'role': 'anon'})}.sig',
);

http.Response _json(Object? body, [int status = 200]) => http.Response(
  body == null ? '' : jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  group('community catalog', () {
    test('lists published configs with anon headers', () async {
      late http.Request captured;
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient((request) async {
          captured = request;
          return _json([
            {
              'id': 'cfg-1',
              'created_by': 'mod-1',
              'name': 'Example App',
              'description': 'Config for Example App',
              'config': {
                'url': 'https://example.com/app',
                'name': 'Example App',
              },
              'platform': 'android',
              'tags': ['github'],
              'status': 'published',
              'created_at': '2026-12-01T00:00:00Z',
              'updated_at': '2026-12-20T00:00:00Z',
            },
          ]);
        }),
      );
      final configs = await client.listCommunityConfigs();
      expect(captured.method, 'GET');
      expect(captured.url.path, '/rest/v1/community_configs');
      expect(captured.url.queryParameters['status'], 'eq.published');
      expect(captured.url.queryParameters['limit'], '50');
      expect(captured.url.queryParameters['offset'], '0');
      expect(captured.headers['apikey'], _config.anonKey);
      expect(captured.headers['Authorization'], 'Bearer ${_config.anonKey}');
      expect(configs, hasLength(1));
      expect(configs.single.id, 'cfg-1');
      expect(configs.single.name, 'Example App');
      expect(configs.single.config['url'], 'https://example.com/app');
      expect(configs.single.tags, ['github']);
      expect(configs.single.status, 'published');
    });

    test('uses the user token when signed in and validates paging', () async {
      late http.Request captured;
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient((request) async {
          captured = request;
          return _json(<Object>[]);
        }),
      );
      await client.listCommunityConfigs(
        accessToken: 'user-token',
        limit: 25,
        offset: 50,
      );
      expect(captured.headers['Authorization'], 'Bearer user-token');
      expect(captured.url.queryParameters['limit'], '25');
      expect(captured.url.queryParameters['offset'], '50');
      await expectLater(
        client.listCommunityConfigs(limit: 0),
        throwsArgumentError,
      );
      await expectLater(
        client.listCommunityConfigs(limit: 101),
        throwsArgumentError,
      );
      await expectLater(
        client.listCommunityConfigs(offset: -1),
        throwsArgumentError,
      );
    });

    test('rejects malformed catalog responses', () async {
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient((request) async => _json({'not': 'a list'})),
      );
      await expectLater(
        client.listCommunityConfigs(),
        throwsA(isA<CloudApiException>()),
      );
      final badRow = SupabaseSyncClient(
        config: _config,
        client: MockClient(
          (request) async => _json([
            {'id': 'cfg-1', 'name': 'Missing config'},
          ]),
        ),
      );
      await expectLater(
        badRow.listCommunityConfigs(),
        throwsA(isA<CloudApiException>()),
      );
    });
  });

  group('community reports', () {
    test('submits an own report for a signed-in user', () async {
      late http.Request captured;
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient((request) async {
          captured = request;
          return _json([
            {
              'id': 'report-1',
              'config_id': 'cfg-1',
              'reason': 'Malicious link',
              'details': 'Points to an unknown host',
              'status': 'open',
              'created_at': '2026-12-26T12:00:00Z',
            },
          ], 201);
        }),
      );
      final report = await client.submitCommunityReport(
        accessToken: 'user-token',
        userId: 'user-1',
        configId: 'cfg-1',
        reason: ' Malicious link ',
        details: ' Points to an unknown host ',
      );
      expect(captured.method, 'POST');
      expect(captured.url.path, '/rest/v1/community_config_reports');
      expect(captured.headers['Authorization'], 'Bearer user-token');
      expect(captured.headers['Prefer'], 'return=representation');
      expect(jsonDecode(captured.body), {
        'config_id': 'cfg-1',
        'reporter_id': 'user-1',
        'reason': 'Malicious link',
        'details': 'Points to an unknown host',
      });
      expect(report.id, 'report-1');
      expect(report.configId, 'cfg-1');
      expect(report.reason, 'Malicious link');
      expect(report.status, 'open');
    });

    test('requires sign-in and validates reason and ids', () async {
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient((request) async => throw StateError('no network')),
      );
      await expectLater(
        client.submitCommunityReport(
          accessToken: '',
          userId: 'user-1',
          configId: 'cfg-1',
          reason: 'spam',
        ),
        throwsA(isA<CloudAuthException>()),
      );
      await expectLater(
        client.submitCommunityReport(
          accessToken: 't',
          userId: '',
          configId: 'cfg-1',
          reason: 'spam',
        ),
        throwsA(isA<CloudAuthException>()),
      );
      await expectLater(
        client.submitCommunityReport(
          accessToken: 't',
          userId: 'u',
          configId: '',
          reason: 'spam',
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.submitCommunityReport(
          accessToken: 't',
          userId: 'u',
          configId: 'cfg-1',
          reason: '   ',
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.submitCommunityReport(
          accessToken: 't',
          userId: 'u',
          configId: 'cfg-1',
          reason: 'x' * 201,
        ),
        throwsArgumentError,
      );
    });

    test('maps authorization errors from report inserts', () async {
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient(
          (request) async => _json({
            'code': '42501',
            'message': 'new row violates row-level security policy',
          }, 403),
        ),
      );
      await expectLater(
        client.submitCommunityReport(
          accessToken: 't',
          userId: 'u',
          configId: 'cfg-1',
          reason: 'spam',
        ),
        throwsA(
          isA<CloudApiException>()
              .having((e) => e.statusCode, 'status', 403)
              .having((e) => e.code, 'code', '42501'),
        ),
      );
    });
  });
}

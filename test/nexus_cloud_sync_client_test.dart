import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obtainium/nexus/cloud/cloud.dart';
import 'package:obtainium/nexus/sync/sync_models.dart';

String _b64(Map<String, dynamic> value) =>
    base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

final SupabaseConfig _config = SupabaseConfig(
  projectUrl: 'https://abc.supabase.co',
  anonKey: '${_b64({'alg': 'HS256'})}.${_b64({'role': 'anon'})}.sig',
);
final DateTime _now = DateTime.utc(2026, 12, 26, 12);

http.Response _json(Object? body, [int status = 200]) => http.Response(
  body == null ? '' : jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  group('pushRecord', () {
    test('sends expected revision and parses applied record', () async {
      late http.Request captured;
      final client = SupabaseSyncClient(
        config: _config,
        clock: () => _now,
        client: MockClient((request) async {
          captured = request;
          return _json([
            {
              'status': 'applied',
              'kind': 'app',
              'record_id': 'com.example.app',
              'revision': 2,
              'updated_at': '2026-12-26T12:00:00Z',
              'deleted_at': null,
              'payload': {
                'id': 'com.example.app',
                'url': 'https://example.com',
              },
            },
          ]);
        }),
      );
      final outcome = await client.pushRecord(
        accessToken: 'user-token',
        kind: CloudRecordKind.app,
        id: 'com.example.app',
        expectedRevision: 1,
        payload: {'id': 'com.example.app', 'url': 'https://example.com'},
      );
      expect(captured.method, 'POST');
      expect(captured.url.path, '/rest/v1/rpc/nexus_push_record');
      expect(captured.headers['Authorization'], 'Bearer user-token');
      expect(jsonDecode(captured.body), {
        'p_kind': 'app',
        'p_record_id': 'com.example.app',
        'p_expected_revision': 1,
        'p_payload': {'id': 'com.example.app', 'url': 'https://example.com'},
        'p_deleted': false,
      });
      expect(outcome.applied, isTrue);
      expect(outcome.conflict, isFalse);
      expect(outcome.record!.revision, 2);
      expect(outcome.record!.payload, {
        'id': 'com.example.app',
        'url': 'https://example.com',
      });
      final syncRecord = outcome.record!.toSyncRecord();
      expect(syncRecord.revision, 2);
      expect(syncRecord.updatedAt, '2026-12-26T12:00:00Z');
      expect(syncRecord.isDeleted, isFalse);
      expect(syncRecord.payload, outcome.record!.payload);
    });

    test('pushes a tombstone and a new record', () async {
      final bodies = <Map<String, dynamic>>[];
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          bodies.add(body);
          final deleted = body['p_deleted'] as bool;
          return _json([
            {
              'status': 'applied',
              'kind': body['p_kind'],
              'record_id': body['p_record_id'],
              'revision': body['p_expected_revision'] + 1,
              'updated_at': '2026-12-26T12:00:00Z',
              'deleted_at': deleted ? '2026-12-26T12:00:00Z' : null,
              'payload': body['p_payload'],
            },
          ]);
        }),
      );
      final created = await client.pushRecord(
        accessToken: 't',
        kind: CloudRecordKind.setting,
        id: 'themeMode',
        expectedRevision: 0,
        payload: 'dark',
      );
      expect(created.applied, isTrue);
      expect(created.record!.revision, 1);
      expect(bodies[0]['p_expected_revision'], 0);
      expect(bodies[0]['p_payload'], 'dark');

      final deleted = await client.pushRecord(
        accessToken: 't',
        kind: CloudRecordKind.source,
        id: 'custom-1',
        expectedRevision: 3,
        deleted: true,
      );
      expect(deleted.applied, isTrue);
      expect(deleted.record!.isDeleted, isTrue);
      expect(deleted.record!.payload, isNull);
      expect(bodies[1]['p_kind'], 'source');
      expect(bodies[1]['p_payload'], isNull);
      expect(bodies[1]['p_deleted'], true);
    });

    test('returns conflict with the server copy', () async {
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient(
          (request) async => _json([
            {
              'status': 'conflict',
              'kind': 'app',
              'record_id': 'com.example.app',
              'revision': 5,
              'updated_at': '2026-12-26T11:00:00Z',
              'deleted_at': null,
              'payload': {'id': 'com.example.app', 'name': 'Server'},
            },
          ]),
        ),
      );
      final outcome = await client.pushRecord(
        accessToken: 't',
        kind: CloudRecordKind.app,
        id: 'com.example.app',
        expectedRevision: 2,
        payload: {'id': 'com.example.app', 'name': 'Local'},
      );
      expect(outcome.conflict, isTrue);
      expect(outcome.applied, isFalse);
      expect(outcome.record!.revision, 5);
      expect(outcome.record!.payload, {
        'id': 'com.example.app',
        'name': 'Server',
      });
    });

    test('reports conflict when the record is missing server-side', () async {
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient(
          (request) async => _json([
            {
              'status': 'conflict',
              'kind': 'setting',
              'record_id': 'themeMode',
              'revision': 0,
              'updated_at': null,
              'deleted_at': null,
              'payload': null,
            },
          ]),
        ),
      );
      final outcome = await client.pushRecord(
        accessToken: 't',
        kind: CloudRecordKind.setting,
        id: 'themeMode',
        expectedRevision: 4,
        payload: 'dark',
      );
      expect(outcome.conflict, isTrue);
      expect(outcome.record, isNull);
      expect(outcome.kind, CloudRecordKind.setting);
      expect(outcome.id, 'themeMode');
    });

    test('rejects invalid push requests', () async {
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient(
          (request) async => throw StateError('should not call network'),
        ),
      );
      await expectLater(
        client.pushRecord(
          accessToken: 't',
          kind: CloudRecordKind.app,
          id: '',
          expectedRevision: 0,
          payload: {},
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.pushRecord(
          accessToken: 't',
          kind: CloudRecordKind.app,
          id: 'a',
          expectedRevision: -1,
          payload: {},
        ),
        throwsArgumentError,
      );
      await expectLater(
        client.pushRecord(
          accessToken: 't',
          kind: CloudRecordKind.app,
          id: 'a',
          expectedRevision: 0,
          deleted: true,
          payload: {},
        ),
        throwsArgumentError,
      );
    });

    test('rejects malformed push responses', () async {
      for (final response in <Object>[
        <String, dynamic>{},
        <Object>[],
        [
          {'status': 'weird', 'revision': 1},
          {'status': 'applied', 'revision': null},
        ],
      ]) {
        final client = SupabaseSyncClient(
          config: _config,
          client: MockClient((request) async => _json(response)),
        );
        await expectLater(
          client.pushRecord(
            accessToken: 't',
            kind: CloudRecordKind.app,
            id: 'a',
            expectedRevision: 0,
            payload: {},
          ),
          throwsA(isA<CloudApiException>()),
        );
      }
    });
  });

  group('pullSince', () {
    test('parses rows across kinds and advances the cursor', () async {
      late http.Request captured;
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient((request) async {
          captured = request;
          return _json([
            {
              'kind': 'app',
              'record_id': 'com.example.app',
              'revision': 2,
              'updated_at': '2026-12-26T12:00:00Z',
              'deleted_at': null,
              'payload': {'id': 'com.example.app'},
              'change_seq': 10,
            },
            {
              'kind': 'setting',
              'record_id': 'themeMode',
              'revision': 3,
              'updated_at': '2026-12-26T12:01:00Z',
              'deleted_at': '2026-12-26T12:01:00Z',
              'payload': null,
              'change_seq': 11,
            },
            {
              'kind': 'source',
              'record_id': 'custom-1',
              'revision': 1,
              'updated_at': '2026-12-26T12:02:00Z',
              'deleted_at': null,
              'payload': {'id': 'custom-1'},
              'change_seq': 14,
            },
          ]);
        }),
      );
      final page = await client.pullSince(
        accessToken: 't',
        cursor: 7,
        limit: 3,
      );
      expect(captured.url.path, '/rest/v1/rpc/nexus_pull_records');
      expect(jsonDecode(captured.body), {'p_cursor': 7, 'p_limit': 3});
      expect(page.records, hasLength(3));
      expect(page.records[0].kind, CloudRecordKind.app);
      expect(page.records[0].revision, 2);
      expect(page.records[1].kind, CloudRecordKind.setting);
      expect(page.records[1].isDeleted, isTrue);
      expect(page.records[1].toSyncRecord().isDeleted, isTrue);
      expect(page.records[2].kind, CloudRecordKind.source);
      expect(page.records[2].payload, {'id': 'custom-1'});
      expect(page.nextCursor, 14);
      expect(page.hasMore, isTrue);
    });

    test('keeps cursor when empty and validates arguments', () async {
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient((request) async => _json(<Object>[])),
      );
      final page = await client.pullSince(accessToken: 't', cursor: 25);
      expect(page.records, isEmpty);
      expect(page.nextCursor, 25);
      expect(page.hasMore, isFalse);
      await expectLater(
        client.pullSince(accessToken: 't', cursor: -1),
        throwsArgumentError,
      );
      await expectLater(
        client.pullSince(accessToken: 't', limit: 0),
        throwsArgumentError,
      );
      await expectLater(
        client.pullSince(accessToken: 't', limit: 1001),
        throwsArgumentError,
      );
    });
  });

  group('devices and cursors', () {
    test('upserts a device with merge-duplicates preference', () async {
      late http.Request captured;
      final client = SupabaseSyncClient(
        config: _config,
        clock: () => _now,
        client: MockClient((request) async {
          captured = request;
          return _json([
            {
              'id': 'device-1',
              'name': 'Laptop',
              'platform': 'linux',
              'app_version': '1.7.6',
              'last_seen_at': '2026-12-26T12:00:00Z',
            },
          ]);
        }),
      );
      final device = await client.upsertDevice(
        accessToken: 't',
        userId: 'user-1',
        device: const CloudDevice(
          id: 'device-1',
          name: 'Laptop',
          platform: 'linux',
          appVersion: '1.7.6',
        ),
      );
      expect(captured.method, 'POST');
      expect(captured.url.path, '/rest/v1/devices');
      expect(captured.url.queryParameters['on_conflict'], 'user_id,id');
      expect(
        captured.headers['Prefer'],
        'resolution=merge-duplicates,return=representation',
      );
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['user_id'], 'user-1');
      expect(body['id'], 'device-1');
      expect(body['last_seen_at'], '2026-12-26T12:00:00.000Z');
      expect(device.name, 'Laptop');
    });

    test('saves and reads the sync cursor', () async {
      final requests = <http.Request>[];
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path.endsWith('/nexus_save_cursor')) {
            return _json(42);
          }
          return _json([
            {'last_cursor': 42},
          ]);
        }),
      );
      final saved = await client.saveCursor(
        accessToken: 't',
        deviceId: 'device-1',
        cursor: 42,
      );
      expect(saved, 42);
      expect(requests[0].url.path, '/rest/v1/rpc/nexus_save_cursor');
      expect(jsonDecode(requests[0].body), {
        'p_device_id': 'device-1',
        'p_cursor': 42,
      });

      final read = await client.readCursor(
        accessToken: 't',
        deviceId: 'device-1',
      );
      expect(read, 42);
      expect(requests[1].method, 'GET');
      expect(requests[1].url.path, '/rest/v1/sync_state');
      expect(requests[1].url.queryParameters['device_id'], 'eq.device-1');
      expect(requests[1].url.queryParameters['select'], 'last_cursor');
    });

    test('readCursor returns zero when no row exists', () async {
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient((request) async => _json(<Object>[])),
      );
      expect(
        await client.readCursor(accessToken: 't', deviceId: 'device-1'),
        0,
      );
    });
  });

  group('deleteAccount and errors', () {
    test('calls the delete-account edge function with bearer token', () async {
      late http.Request captured;
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient((request) async {
          captured = request;
          return _json({'deleted': true});
        }),
      );
      await client.deleteAccount(accessToken: 'user-token');
      expect(captured.method, 'POST');
      expect(captured.url.path, '/functions/v1/delete-account');
      expect(captured.headers['Authorization'], 'Bearer user-token');
      expect(captured.headers['apikey'], _config.anonKey);
    });

    test('requires a token for deleteAccount', () async {
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient((request) async => throw StateError('no network')),
      );
      await expectLater(
        client.deleteAccount(accessToken: ''),
        throwsA(isA<CloudAuthException>()),
      );
    });

    test('maps API errors with status, message and code', () async {
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient(
          (request) async =>
              _json({'message': 'relation missing', 'code': '42P01'}, 500),
        ),
      );
      await expectLater(
        client.pullSince(accessToken: 't'),
        throwsA(
          isA<CloudApiException>()
              .having((e) => e.statusCode, 'status', 500)
              .having((e) => e.message, 'message', 'relation missing')
              .having((e) => e.code, 'code', '42P01'),
        ),
      );
    });

    test('maps network errors and timeouts', () async {
      final client = SupabaseSyncClient(
        config: _config,
        client: MockClient(
          (request) async => throw http.ClientException('offline'),
        ),
      );
      await expectLater(
        client.pullSince(accessToken: 't'),
        throwsA(
          isA<CloudApiException>().having(
            (e) => e.message,
            'message',
            contains('offline'),
          ),
        ),
      );
    });

    test('CloudRecord converts to the existing sync record model', () {
      const cloud = CloudRecord(
        kind: CloudRecordKind.app,
        id: 'com.example.app',
        revision: 3,
        updatedAt: '2026-12-26T12:00:00Z',
        payload: {'id': 'com.example.app'},
      );
      final SyncRecord record = cloud.toSyncRecord();
      expect(record.revision, 3);
      expect(record.payload, {'id': 'com.example.app'});
      final roundTrip = CloudRecord.fromSyncRecord(
        kind: CloudRecordKind.app,
        id: 'com.example.app',
        record: record,
      );
      expect(roundTrip.revision, 3);
      expect(roundTrip.toSyncRecord().payload, {'id': 'com.example.app'});
    });
  });
}

import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obtainium/nexus/cloud/cloud.dart';
import 'package:obtainium/nexus/sync/sync_local_adapter.dart';

String _b64(Map<String, dynamic> value) =>
    base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

String testJwt({String role = 'anon'}) =>
    '${_b64({'alg': 'HS256', 'typ': 'JWT'})}.${_b64({'role': role})}.c2ln';

final SupabaseConfig testCloudConfig = SupabaseConfig(
  projectUrl: 'https://abc.supabase.co',
  anonKey: testJwt(),
);

CloudSession testCloudSession({
  String userId = 'user-1',
  String email = 'user@example.com',
}) => CloudSession(
  accessToken: 'access-1',
  refreshToken: 'refresh-1',
  expiresAt: DateTime.utc(2035, 1, 1),
  userId: userId,
  email: email,
);

Map<String, dynamic> testSharedApp(String id, {bool pinned = false}) => {
  'id': id,
  'url': 'https://example.com/$id',
  'overrideSource': null,
  'preferredApkIndex': 0,
  'pinned': pinned,
  'disabled': false,
  'categories': <String>[],
  'skippedVersion': null,
  'additionalSettings': '{}',
};

class FakeSyncLocalAdapter implements SyncLocalAdapter {
  final Map<String, Map<String, dynamic>> apps = {};
  final Map<String, Object?> settings = {};

  @override
  Map<String, Map<String, dynamic>> readApps() => {
    for (final entry in apps.entries)
      entry.key: Map<String, dynamic>.from(
        jsonDecode(jsonEncode(entry.value)) as Map,
      ),
  };

  @override
  Map<String, Object?> readSettings() => Map<String, Object?>.from(settings);

  @override
  Future<void> applyApps({
    required Map<String, Map<String, dynamic>> upserts,
    required List<String> deletes,
  }) async {
    for (final entry in upserts.entries) {
      apps[entry.key] = Map<String, dynamic>.from(entry.value);
    }
    for (final id in deletes) {
      apps.remove(id);
    }
  }

  @override
  Future<void> applySettings({
    required Map<String, Object?> upserts,
    required List<String> deletes,
  }) async {
    settings.addAll(upserts);
    for (final key in deletes) {
      settings.remove(key);
    }
  }
}

class FakeCloudServer {
  final Map<String, Map<String, dynamic>> records = {};
  final List<http.Request> requests = [];
  int _seq = 0;
  int _clock = 0;
  Map<String, dynamic>? authUser;

  static String keyFor(String kind, String id) => '$kind:$id';

  String _nextTime() {
    final second = (_clock++ % 60).toString().padLeft(2, '0');
    return '2026-12-27T12:00:${second}Z';
  }

  Map<String, dynamic> _storeRow({
    required String kind,
    required String id,
    required int revision,
    required bool deleted,
    required Object? payload,
    String? updatedAt,
  }) {
    final row = <String, dynamic>{
      'kind': kind,
      'record_id': id,
      'revision': revision,
      'updated_at': updatedAt ?? _nextTime(),
      'deleted_at': deleted ? _nextTime() : null,
      'payload': payload == null ? null : jsonDecode(jsonEncode(payload)),
      'change_seq': ++_seq,
    };
    records[keyFor(kind, id)] = row;
    return row;
  }

  void seed({
    required String kind,
    required String id,
    required Object? payload,
    bool deleted = false,
    int revision = 1,
  }) {
    _storeRow(
      kind: kind,
      id: id,
      revision: revision,
      deleted: deleted,
      payload: payload,
    );
  }

  void mutate({
    required String kind,
    required String id,
    required Object? payload,
    bool deleted = false,
  }) {
    final current = records[keyFor(kind, id)]!;
    _storeRow(
      kind: kind,
      id: id,
      revision: (current['revision'] as int) + 1,
      deleted: deleted,
      payload: payload,
    );
  }

  bool hasRecord(String kind, String id) =>
      records.containsKey(keyFor(kind, id));

  Map<String, dynamic>? record(String kind, String id) =>
      records[keyFor(kind, id)];

  http.Client get client => MockClient((request) async {
    requests.add(request);
    final path = request.url.path;
    if (path == '/rest/v1/rpc/nexus_pull_records') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final cursor = (body['p_cursor'] as num).toInt();
      final limit = (body['p_limit'] as num).toInt();
      final rows =
          records.values
              .where((row) => (row['change_seq'] as int) > cursor)
              .toList()
            ..sort(
              (a, b) =>
                  (a['change_seq'] as int).compareTo(b['change_seq'] as int),
            );
      return _json(rows.take(limit).toList());
    }
    if (path == '/rest/v1/rpc/nexus_push_record') {
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      final kind = body['p_kind'] as String;
      final id = body['p_record_id'] as String;
      final expected = (body['p_expected_revision'] as num).toInt();
      final deleted = body['p_deleted'] as bool;
      final payload = body['p_payload'];
      final current = records[keyFor(kind, id)];
      if (current == null) {
        if (expected != 0) {
          return _json([
            {
              'status': 'conflict',
              'kind': kind,
              'record_id': id,
              'revision': 0,
              'updated_at': null,
              'deleted_at': null,
              'payload': null,
            },
          ]);
        }
        final row = _storeRow(
          kind: kind,
          id: id,
          revision: 1,
          deleted: deleted,
          payload: deleted ? null : payload,
        );
        return _json([
          {'status': 'applied', ...row},
        ]);
      }
      if ((current['revision'] as int) != expected) {
        return _json([
          {'status': 'conflict', ...current},
        ]);
      }
      final row = _storeRow(
        kind: kind,
        id: id,
        revision: expected + 1,
        deleted: deleted,
        payload: deleted ? null : payload,
      );
      return _json([
        {'status': 'applied', ...row},
      ]);
    }
    if (path == '/rest/v1/rpc/nexus_erase_data') {
      records.clear();
      return http.Response('', 204);
    }
    if (path == '/auth/v1/logout') {
      final auth = request.headers['Authorization'];
      if (auth != null && auth.startsWith('Bearer ')) {
        final token = auth.substring('Bearer '.length);
        if (token != testCloudConfig.anonKey) {
          authUser = null;
        }
      }
      return http.Response('', 204);
    }
    if (path == '/auth/v1/otp') {
      return _json(<String, dynamic>{});
    }
    if (path == '/auth/v1/verify') {
      return _json({
        'access_token': 'access-1',
        'refresh_token': 'refresh-1',
        'expires_in': 3600,
        'token_type': 'bearer',
        'user': {'id': 'user-1', 'email': 'user@example.com'},
      });
    }
    if (path == '/rest/v1/community_configs') {
      return _json(<Map<String, dynamic>>[]);
    }
    return _json({'message': 'unexpected $path'}, 500);
  });

  static http.Response _json(Object? body, [int status = 200]) => http.Response(
    body == null ? '' : jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
  );
}

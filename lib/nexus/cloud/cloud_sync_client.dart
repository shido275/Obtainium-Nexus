import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/cloud/cloud_http.dart';
import 'package:obtainium/nexus/cloud/cloud_models.dart';
import 'package:obtainium/nexus/cloud/supabase_config.dart';

class SupabaseSyncClient {
  SupabaseSyncClient({
    required this.config,
    required http.Client client,
    DateTime Function()? clock,
  }) : _http = CloudHttp(client),
       _clock = clock ?? DateTime.now;

  final SupabaseConfig config;
  final CloudHttp _http;
  final DateTime Function() _clock;

  Map<String, String> _headers(
    String? accessToken, {
    bool json = false,
    Map<String, String>? extra,
  }) => {...config.headers(accessToken: accessToken, json: json), ...?extra};

  Uri _rpc(String name) => Uri.parse('${config.restUrl}/rpc/$name');

  Future<CloudDevice> upsertDevice({
    required String accessToken,
    required String userId,
    required CloudDevice device,
  }) async {
    if (userId.trim().isEmpty || device.id.trim().isEmpty) {
      throw ArgumentError('User ID and device ID are required.');
    }
    final uri = Uri.parse(
      '${config.restUrl}/devices',
    ).replace(queryParameters: {'on_conflict': 'user_id,id'});
    final decoded = await _http.send(
      method: 'POST',
      url: uri,
      headers: _headers(
        accessToken,
        json: true,
        extra: {'Prefer': 'resolution=merge-duplicates,return=representation'},
      ),
      body: device.toJson(
        userId: userId,
        lastSeenAt: _clock().toUtc().toIso8601String(),
      ),
      expectedStatus: const {200, 201},
    );
    if (decoded is List && decoded.isNotEmpty) {
      return CloudDevice.fromJson(decoded.first);
    }
    return CloudDevice.fromJson(decoded);
  }

  Future<int> saveCursor({
    required String accessToken,
    required String deviceId,
    required int cursor,
  }) async {
    if (deviceId.trim().isEmpty) {
      throw ArgumentError('Device ID is required.');
    }
    if (cursor < 0) throw ArgumentError('Cursor must not be negative.');
    final decoded = await _http.send(
      method: 'POST',
      url: _rpc('nexus_save_cursor'),
      headers: _headers(accessToken, json: true),
      body: {'p_device_id': deviceId, 'p_cursor': cursor},
    );
    if (decoded is num) return decoded.toInt();
    throw const CloudApiException('Invalid cursor response from server.');
  }

  Future<int> readCursor({
    required String accessToken,
    required String deviceId,
  }) async {
    if (deviceId.trim().isEmpty) {
      throw ArgumentError('Device ID is required.');
    }
    final uri = Uri.parse('${config.restUrl}/sync_state').replace(
      queryParameters: {
        'select': 'last_cursor',
        'device_id': 'eq.$deviceId',
        'limit': '1',
      },
    );
    final decoded = await _http.send(
      method: 'GET',
      url: uri,
      headers: _headers(accessToken),
    );
    if (decoded is! List) {
      throw const CloudApiException('Invalid cursor response from server.');
    }
    if (decoded.isEmpty) return 0;
    final first = decoded.first;
    if (first is Map && first['last_cursor'] is num) {
      return (first['last_cursor'] as num).toInt();
    }
    throw const CloudApiException('Invalid cursor response from server.');
  }

  Future<CloudPushOutcome> pushRecord({
    required String accessToken,
    required CloudRecordKind kind,
    required String id,
    required int expectedRevision,
    Object? payload,
    bool deleted = false,
  }) async {
    if (id.trim().isEmpty) throw ArgumentError('Record ID is required.');
    if (expectedRevision < 0) {
      throw ArgumentError('Expected revision must not be negative.');
    }
    if (deleted && payload != null) {
      throw ArgumentError('A deleted record cannot carry a payload.');
    }
    if (!deleted && payload == null) {
      throw ArgumentError('A live record needs a payload.');
    }
    final decoded = await _http.send(
      method: 'POST',
      url: _rpc('nexus_push_record'),
      headers: _headers(accessToken, json: true),
      body: {
        'p_kind': kind.wireName,
        'p_record_id': id,
        'p_expected_revision': expectedRevision,
        'p_payload': payload,
        'p_deleted': deleted,
      },
    );
    if (decoded is! List || decoded.isEmpty || decoded.first is! Map) {
      throw const CloudApiException('Invalid push response from server.');
    }
    final row = Map<String, dynamic>.from(decoded.first as Map);
    final status = row['status'];
    final revision = row['revision'];
    final updatedAt = row['updated_at'];
    final deletedAt = row['deleted_at'];
    if (status != 'applied' && status != 'conflict') {
      throw const CloudApiException('Invalid push response from server.');
    }
    final revisionValue = revision is num ? revision.toInt() : null;
    if (revisionValue == null) {
      throw const CloudApiException('Invalid push response from server.');
    }
    CloudRecord? record;
    if (revisionValue > 0) {
      record = CloudRecord(
        kind: CloudRecordKind.fromWire(row['kind']) ?? kind,
        id: row['record_id'] is String ? row['record_id'] as String : id,
        revision: revisionValue,
        updatedAt: updatedAt is String ? updatedAt : '',
        deletedAt: deletedAt is String ? deletedAt : null,
        payload: row['payload'],
        changeSeq: row['change_seq'] is num
            ? (row['change_seq'] as num).toInt()
            : 0,
      );
    }
    return CloudPushOutcome(
      status: status == 'applied'
          ? CloudPushStatus.applied
          : CloudPushStatus.conflict,
      kind: kind,
      id: id,
      record: record,
    );
  }

  Future<CloudPullPage> pullSince({
    required String accessToken,
    int cursor = 0,
    int limit = 500,
  }) async {
    if (cursor < 0) throw ArgumentError('Cursor must not be negative.');
    if (limit < 1 || limit > 1000) {
      throw ArgumentError('Limit must be between 1 and 1000.');
    }
    final decoded = await _http.send(
      method: 'POST',
      url: _rpc('nexus_pull_records'),
      headers: _headers(accessToken, json: true),
      body: {'p_cursor': cursor, 'p_limit': limit},
    );
    if (decoded is! List) {
      throw const CloudApiException('Invalid pull response from server.');
    }
    final records = <CloudRecord>[];
    var nextCursor = cursor;
    for (final raw in decoded) {
      final record = CloudRecord.fromRpcRow(raw);
      records.add(record);
      if (record.changeSeq > nextCursor) nextCursor = record.changeSeq;
    }
    return CloudPullPage(
      records: records,
      nextCursor: nextCursor,
      hasMore: decoded.length == limit,
    );
  }

  Future<void> deleteAccount({required String accessToken}) async {
    if (accessToken.trim().isEmpty) {
      throw const CloudAuthException('Not signed in.', statusCode: 401);
    }
    await _http.send(
      method: 'POST',
      url: Uri.parse('${config.functionsUrl}/delete-account'),
      headers: _headers(accessToken, json: true),
      body: const <String, Object?>{},
      expectedStatus: const {200, 204},
    );
  }

  Future<void> eraseCloudData({required String accessToken}) async {
    if (accessToken.trim().isEmpty) {
      throw const CloudAuthException('Not signed in.', statusCode: 401);
    }
    await _http.send(
      method: 'POST',
      url: _rpc('nexus_erase_data'),
      headers: _headers(accessToken, json: true),
      body: const <String, Object?>{},
      expectedStatus: const {200, 204},
    );
  }

  Future<List<CommunityConfig>> listCommunityConfigs({
    String? accessToken,
    int limit = 50,
    int offset = 0,
  }) async {
    if (limit < 1 || limit > 100) {
      throw ArgumentError('Limit must be between 1 and 100.');
    }
    if (offset < 0) throw ArgumentError('Offset must not be negative.');
    final uri = Uri.parse('${config.restUrl}/community_configs').replace(
      queryParameters: {
        'select':
            'id,created_by,name,description,config,platform,tags,status,created_at,updated_at',
        'status': 'eq.published',
        'order': 'updated_at.desc',
        'limit': '$limit',
        'offset': '$offset',
      },
    );
    final decoded = await _http.send(
      method: 'GET',
      url: uri,
      headers: _headers(accessToken),
    );
    if (decoded is! List) {
      throw const CloudApiException(
        'Invalid community catalog response from server.',
      );
    }
    return decoded.map(CommunityConfig.fromJson).toList();
  }

  Future<CommunityReport> submitCommunityReport({
    required String accessToken,
    required String userId,
    required String configId,
    required String reason,
    String details = '',
  }) async {
    if (accessToken.trim().isEmpty || userId.trim().isEmpty) {
      throw const CloudAuthException(
        'Sign in to report a config.',
        statusCode: 401,
      );
    }
    if (configId.trim().isEmpty) {
      throw ArgumentError('Config ID is required.');
    }
    final trimmedReason = reason.trim();
    if (trimmedReason.isEmpty || trimmedReason.length > 200) {
      throw ArgumentError('Reason must be between 1 and 200 characters.');
    }
    final decoded = await _http.send(
      method: 'POST',
      url: Uri.parse('${config.restUrl}/community_config_reports'),
      headers: _headers(
        accessToken,
        json: true,
        extra: {'Prefer': 'return=representation'},
      ),
      body: {
        'config_id': configId,
        'reporter_id': userId,
        'reason': trimmedReason,
        'details': details.trim(),
      },
      expectedStatus: const {200, 201},
    );
    if (decoded is List && decoded.isNotEmpty) {
      return CommunityReport.fromJson(decoded.first);
    }
    return CommunityReport.fromJson(decoded);
  }
}

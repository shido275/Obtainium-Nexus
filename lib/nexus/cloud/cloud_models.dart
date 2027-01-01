import 'package:obtainium/nexus/sync/sync_models.dart';

enum CloudRecordKind {
  app('app'),
  setting('setting'),
  source('source');

  const CloudRecordKind(this.wireName);

  final String wireName;

  static CloudRecordKind? fromWire(Object? value) {
    for (final kind in values) {
      if (kind.wireName == value) return kind;
    }
    return null;
  }
}

class CloudApiException implements Exception {
  const CloudApiException(this.message, {this.statusCode, this.code});

  final String message;
  final int? statusCode;
  final String? code;

  bool get isUnauthorized => statusCode == 401;

  bool get isRateLimited => statusCode == 429;

  @override
  String toString() =>
      'CloudApiException(${statusCode ?? '-'}${code != null ? ' $code' : ''}): $message';
}

class CloudAuthException extends CloudApiException {
  const CloudAuthException(super.message, {super.statusCode, super.code});
}

class CloudConfigException implements Exception {
  const CloudConfigException(this.message);

  final String message;

  @override
  String toString() => 'CloudConfigException: $message';
}

int? _intOrNull(Object? value) {
  if (value is int) return value;
  if (value is num) return value.toInt();
  return null;
}

class CloudRecord {
  const CloudRecord({
    required this.kind,
    required this.id,
    required this.revision,
    required this.updatedAt,
    this.deletedAt,
    this.payload,
    this.changeSeq = 0,
  });

  final CloudRecordKind kind;
  final String id;
  final int revision;
  final String updatedAt;
  final String? deletedAt;
  final Object? payload;
  final int changeSeq;

  bool get isDeleted => deletedAt != null;

  static CloudRecord fromRpcRow(Object? raw) {
    if (raw is! Map) {
      throw const CloudApiException('Invalid record row from server');
    }
    final row = Map<String, dynamic>.from(raw);
    final kind = CloudRecordKind.fromWire(row['kind']);
    final id = row['record_id'];
    final revision = _intOrNull(row['revision']);
    final updatedAt = row['updated_at'];
    final deletedAt = row['deleted_at'];
    if (kind == null ||
        id is! String ||
        id.isEmpty ||
        revision == null ||
        updatedAt is! String ||
        updatedAt.isEmpty ||
        (deletedAt != null && deletedAt is! String)) {
      throw const CloudApiException('Invalid record row from server');
    }
    return CloudRecord(
      kind: kind,
      id: id,
      revision: revision,
      updatedAt: updatedAt,
      deletedAt: deletedAt as String?,
      payload: row['payload'],
      changeSeq: _intOrNull(row['change_seq']) ?? 0,
    );
  }

  static CloudRecord fromSyncRecord({
    required CloudRecordKind kind,
    required String id,
    required SyncRecord record,
  }) => CloudRecord(
    kind: kind,
    id: id,
    revision: record.revision,
    updatedAt: record.updatedAt,
    deletedAt: record.deletedAt,
    payload: record.isDeleted ? null : record.payload,
  );

  SyncRecord toSyncRecord() {
    if (updatedAt.isEmpty) {
      throw const CloudApiException('Record has no timestamp');
    }
    return SyncRecord(
      revision: revision < 1 ? 1 : revision,
      updatedAt: updatedAt,
      payload: isDeleted ? null : payload,
      deletedAt: deletedAt,
    );
  }
}

enum CloudPushStatus { applied, conflict }

class CloudPushOutcome {
  const CloudPushOutcome({
    required this.status,
    required this.kind,
    required this.id,
    this.record,
  });

  final CloudPushStatus status;
  final CloudRecordKind kind;
  final String id;
  final CloudRecord? record;

  bool get applied => status == CloudPushStatus.applied;

  bool get conflict => status == CloudPushStatus.conflict;
}

class CloudPullPage {
  const CloudPullPage({
    required this.records,
    required this.nextCursor,
    required this.hasMore,
  });

  final List<CloudRecord> records;
  final int nextCursor;
  final bool hasMore;
}

class CloudDevice {
  const CloudDevice({
    required this.id,
    required this.name,
    required this.platform,
    required this.appVersion,
    this.lastSeenAt,
  });

  final String id;
  final String name;
  final String platform;
  final String appVersion;
  final String? lastSeenAt;

  Map<String, dynamic> toJson({
    required String userId,
    required String lastSeenAt,
  }) => {
    'user_id': userId,
    'id': id,
    'name': name,
    'platform': platform,
    'app_version': appVersion,
    'last_seen_at': lastSeenAt,
  };

  static CloudDevice fromJson(Object? raw) {
    if (raw is! Map) {
      throw const CloudApiException('Invalid device response from server');
    }
    final row = Map<String, dynamic>.from(raw);
    final id = row['id'];
    if (id is! String || id.isEmpty) {
      throw const CloudApiException('Invalid device response from server');
    }
    return CloudDevice(
      id: id,
      name: row['name'] is String ? row['name'] as String : '',
      platform: row['platform'] is String ? row['platform'] as String : '',
      appVersion: row['app_version'] is String
          ? row['app_version'] as String
          : '',
      lastSeenAt: row['last_seen_at'] is String
          ? row['last_seen_at'] as String
          : null,
    );
  }
}

class CommunityConfig {
  const CommunityConfig({
    required this.id,
    required this.name,
    required this.description,
    required this.config,
    required this.platform,
    required this.tags,
    required this.status,
    this.createdBy,
    this.createdAt,
    this.updatedAt,
  });

  final String id;
  final String name;
  final String description;
  final Map<String, dynamic> config;
  final String platform;
  final List<String> tags;
  final String status;
  final String? createdBy;
  final String? createdAt;
  final String? updatedAt;

  static CommunityConfig fromJson(Object? raw) {
    if (raw is! Map) {
      throw const CloudApiException('Invalid community config from server');
    }
    final row = Map<String, dynamic>.from(raw);
    final id = row['id'];
    final name = row['name'];
    final config = row['config'];
    if (id is! String ||
        id.isEmpty ||
        name is! String ||
        name.isEmpty ||
        config is! Map) {
      throw const CloudApiException('Invalid community config from server');
    }
    final tagsRaw = row['tags'];
    return CommunityConfig(
      id: id,
      name: name,
      description: row['description'] is String
          ? row['description'] as String
          : '',
      config: Map<String, dynamic>.from(config),
      platform: row['platform'] is String ? row['platform'] as String : '',
      tags: tagsRaw is List ? tagsRaw.whereType<String>().toList() : const [],
      status: row['status'] is String ? row['status'] as String : 'published',
      createdBy: row['created_by'] is String
          ? row['created_by'] as String
          : null,
      createdAt: row['created_at'] is String
          ? row['created_at'] as String
          : null,
      updatedAt: row['updated_at'] is String
          ? row['updated_at'] as String
          : null,
    );
  }
}

class CommunityReport {
  const CommunityReport({
    required this.id,
    required this.configId,
    required this.reason,
    required this.details,
    required this.status,
    required this.createdAt,
  });

  final String id;
  final String configId;
  final String reason;
  final String details;
  final String status;
  final String createdAt;

  static CommunityReport fromJson(Object? raw) {
    if (raw is! Map) {
      throw const CloudApiException('Invalid report response from server');
    }
    final row = Map<String, dynamic>.from(raw);
    final id = row['id'];
    final configId = row['config_id'];
    final reason = row['reason'];
    final createdAt = row['created_at'];
    if (id is! String ||
        id.isEmpty ||
        configId is! String ||
        configId.isEmpty ||
        reason is! String ||
        createdAt is! String) {
      throw const CloudApiException('Invalid report response from server');
    }
    return CommunityReport(
      id: id,
      configId: configId,
      reason: reason,
      details: row['details'] is String ? row['details'] as String : '',
      status: row['status'] is String ? row['status'] as String : 'open',
      createdAt: createdAt,
    );
  }
}

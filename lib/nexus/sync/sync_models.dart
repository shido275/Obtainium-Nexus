import 'dart:convert';

import 'package:obtainium/nexus/sync/sync_payload.dart';
import 'package:obtainium/utils/app_id_utils.dart';

class SyncFormatException implements Exception {
  const SyncFormatException(this.message);

  final String message;

  @override
  String toString() => 'SyncFormatException: $message';
}

class SyncRecord {
  const SyncRecord({
    required this.revision,
    required this.updatedAt,
    this.payload,
    this.deletedAt,
  });

  final int revision;
  final String updatedAt;
  final Object? payload;
  final String? deletedAt;

  bool get isDeleted => deletedAt != null;

  Map<String, dynamic> toJson() => {
    'revision': revision,
    'updatedAt': updatedAt,
    if (isDeleted) 'deletedAt': deletedAt,
    if (!isDeleted) 'payload': payload,
  };
}

class SyncDocument {
  const SyncDocument({
    required this.documentRevision,
    required this.updatedAt,
    required this.apps,
    required this.settings,
  });

  static const String dataFormat = 'obtainium-nexus-sync-data';
  static const int schemaVersion = 1;

  final int documentRevision;
  final String updatedAt;
  final Map<String, SyncRecord> apps;
  final Map<String, SyncRecord> settings;

  factory SyncDocument.empty(DateTime now) => SyncDocument(
    documentRevision: 0,
    updatedAt: now.toUtc().toIso8601String(),
    apps: const {},
    settings: const {},
  );

  factory SyncDocument.fromJson(Map<String, dynamic> json) {
    if (json['format'] != dataFormat) {
      throw const SyncFormatException('Not a sync document');
    }
    if (json['schemaVersion'] != schemaVersion) {
      throw const SyncFormatException('Unsupported sync schema');
    }
    final documentRevision = json['documentRevision'] ?? 0;
    final updatedAt = json['updatedAt'];
    if (documentRevision is! int || documentRevision < 0) {
      throw const SyncFormatException('Invalid document revision');
    }
    if (updatedAt is! String || updatedAt.isEmpty) {
      throw const SyncFormatException('Invalid document timestamp');
    }
    final rawApps = json['apps'] ?? const {};
    final rawSettings = json['settings'] ?? const {};
    if (rawApps is! Map || rawSettings is! Map) {
      throw const SyncFormatException('Invalid document maps');
    }
    final apps = <String, SyncRecord>{};
    for (final entry in rawApps.entries) {
      final id = entry.key;
      if (id is! String || !isValidAppId(id)) {
        throw const SyncFormatException('Invalid app ID in document');
      }
      final record = _recordFromJson(entry.value);
      if (!record.isDeleted) {
        final payload = record.payload;
        if (payload is! Map) {
          throw const SyncFormatException('Invalid app payload');
        }
        Map<String, dynamic> normalized;
        try {
          normalized = normalizeSharedAppJson(
            Map<String, dynamic>.from(payload),
          );
        } on FormatException catch (e) {
          throw SyncFormatException(e.message);
        }
        if (normalized['id'] != id) {
          throw const SyncFormatException('App ID mismatch');
        }
        apps[id] = SyncRecord(
          revision: record.revision,
          updatedAt: record.updatedAt,
          payload: normalized,
        );
      } else {
        apps[id] = record;
      }
    }
    final settings = <String, SyncRecord>{};
    for (final entry in rawSettings.entries) {
      final key = entry.key;
      if (key is! String || key.isEmpty) {
        throw const SyncFormatException('Invalid setting key');
      }
      final record = _recordFromJson(entry.value);
      if (!record.isDeleted) {
        if (record.payload == null || !isJsonSafeSyncValue(record.payload)) {
          throw const SyncFormatException('Invalid setting payload');
        }
        if (normalizePortableSettingValue(record.payload) == null) {
          throw const SyncFormatException('Invalid setting payload type');
        }
      }
      settings[key] = record;
    }
    return SyncDocument(
      documentRevision: documentRevision,
      updatedAt: updatedAt,
      apps: apps,
      settings: settings,
    );
  }

  factory SyncDocument.fromJsonString(String source) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException {
      throw const SyncFormatException('Invalid JSON');
    }
    if (decoded is! Map<String, dynamic>) {
      throw const SyncFormatException('Invalid document');
    }
    return SyncDocument.fromJson(decoded);
  }

  static SyncRecord _recordFromJson(Object? raw) {
    if (raw is! Map) {
      throw const SyncFormatException('Invalid record');
    }
    final revision = raw['revision'];
    final updatedAt = raw['updatedAt'];
    if (revision is! int || revision < 1) {
      throw const SyncFormatException('Invalid record revision');
    }
    if (updatedAt is! String || updatedAt.isEmpty) {
      throw const SyncFormatException('Invalid record timestamp');
    }
    final deletedAt = raw['deletedAt'];
    if (deletedAt != null && (deletedAt is! String || deletedAt.isEmpty)) {
      throw const SyncFormatException('Invalid deletion timestamp');
    }
    return SyncRecord(
      revision: revision,
      updatedAt: updatedAt,
      payload: raw['payload'],
      deletedAt: deletedAt as String?,
    );
  }

  SyncDocument copyWith({
    int? documentRevision,
    String? updatedAt,
    Map<String, SyncRecord>? apps,
    Map<String, SyncRecord>? settings,
  }) => SyncDocument(
    documentRevision: documentRevision ?? this.documentRevision,
    updatedAt: updatedAt ?? this.updatedAt,
    apps: apps ?? Map<String, SyncRecord>.from(this.apps),
    settings: settings ?? Map<String, SyncRecord>.from(this.settings),
  );

  Map<String, dynamic> toJson() {
    final appKeys = apps.keys.toList()..sort();
    final settingKeys = settings.keys.toList()..sort();
    return {
      'format': dataFormat,
      'schemaVersion': schemaVersion,
      'documentRevision': documentRevision,
      'updatedAt': updatedAt,
      'apps': {for (final key in appKeys) key: apps[key]!.toJson()},
      'settings': {for (final key in settingKeys) key: settings[key]!.toJson()},
    };
  }

  String toJsonString() => jsonEncode(toJson());
}

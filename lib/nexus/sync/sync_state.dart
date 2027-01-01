import 'dart:convert';
import 'dart:io';

import 'package:obtainium/core/logging/app_logger.dart';

enum SyncRecordKind { app, setting }

class SyncBaseRecord {
  const SyncBaseRecord({
    required this.present,
    this.payload,
    required this.revision,
  });

  final bool present;
  final Object? payload;
  final int revision;

  Map<String, dynamic> toJson() => {
    'present': present,
    'revision': revision,
    if (present) 'payload': payload,
  };

  static SyncBaseRecord? fromJson(Object? raw) {
    if (raw == null) return null;
    if (raw is! Map) return null;
    final present = raw['present'];
    final revision = raw['revision'];
    if (present is! bool || revision is! int) return null;
    return SyncBaseRecord(
      present: present,
      payload: present ? raw['payload'] : null,
      revision: revision,
    );
  }
}

class SyncConflict {
  const SyncConflict({
    required this.kind,
    required this.id,
    required this.localPresent,
    required this.localPayload,
    required this.cloudPresent,
    required this.cloudPayload,
    required this.baseRevision,
    required this.cloudRevision,
    required this.detectedAt,
  });

  final SyncRecordKind kind;
  final String id;
  final bool localPresent;
  final Object? localPayload;
  final bool cloudPresent;
  final Object? cloudPayload;
  final int baseRevision;
  final int cloudRevision;
  final String detectedAt;

  Map<String, dynamic> toJson() => {
    'kind': kind.name,
    'id': id,
    'localPresent': localPresent,
    'localPayload': localPresent ? localPayload : null,
    'cloudPresent': cloudPresent,
    'cloudPayload': cloudPresent ? cloudPayload : null,
    'baseRevision': baseRevision,
    'cloudRevision': cloudRevision,
    'detectedAt': detectedAt,
  };

  static SyncConflict? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final kindName = raw['kind'];
    SyncRecordKind? kind;
    for (final value in SyncRecordKind.values) {
      if (value.name == kindName) kind = value;
    }
    final id = raw['id'];
    final localPresent = raw['localPresent'];
    final cloudPresent = raw['cloudPresent'];
    final baseRevision = raw['baseRevision'];
    final cloudRevision = raw['cloudRevision'];
    final detectedAt = raw['detectedAt'];
    if (kind == null ||
        id is! String ||
        localPresent is! bool ||
        cloudPresent is! bool ||
        baseRevision is! int ||
        cloudRevision is! int ||
        detectedAt is! String) {
      return null;
    }
    return SyncConflict(
      kind: kind,
      id: id,
      localPresent: localPresent,
      localPayload: localPresent ? raw['localPayload'] : null,
      cloudPresent: cloudPresent,
      cloudPayload: cloudPresent ? raw['cloudPayload'] : null,
      baseRevision: baseRevision,
      cloudRevision: cloudRevision,
      detectedAt: detectedAt,
    );
  }
}

class SyncState {
  SyncState({
    Map<String, SyncBaseRecord>? apps,
    Map<String, SyncBaseRecord>? settings,
    List<SyncConflict>? conflicts,
    this.lastRemoteRevision,
    this.lastSyncedAt,
    this.ownerUserId,
  }) : apps = apps ?? {},
       settings = settings ?? {},
       conflicts = conflicts ?? [];

  static const String stateFormat = 'obtainium-nexus-sync-state';
  static const int schemaVersion = 1;

  final Map<String, SyncBaseRecord> apps;
  final Map<String, SyncBaseRecord> settings;
  List<SyncConflict> conflicts;
  String? lastRemoteRevision;
  String? lastSyncedAt;
  String? ownerUserId;

  SyncState copy() => SyncState(
    apps: Map<String, SyncBaseRecord>.from(apps),
    settings: Map<String, SyncBaseRecord>.from(settings),
    conflicts: List<SyncConflict>.from(conflicts),
    lastRemoteRevision: lastRemoteRevision,
    lastSyncedAt: lastSyncedAt,
    ownerUserId: ownerUserId,
  );

  Map<String, dynamic> toJson() {
    final appKeys = apps.keys.toList()..sort();
    final settingKeys = settings.keys.toList()..sort();
    return {
      'format': stateFormat,
      'schemaVersion': schemaVersion,
      'apps': {for (final key in appKeys) key: apps[key]!.toJson()},
      'settings': {for (final key in settingKeys) key: settings[key]!.toJson()},
      'conflicts': conflicts.map((conflict) => conflict.toJson()).toList(),
      'lastRemoteRevision': lastRemoteRevision,
      'lastSyncedAt': lastSyncedAt,
      if (ownerUserId != null) 'ownerUserId': ownerUserId,
    };
  }

  factory SyncState.fromJson(Map<String, dynamic> json) {
    if (json['format'] != stateFormat ||
        json['schemaVersion'] != schemaVersion) {
      throw const FormatException('Invalid sync state');
    }
    final rawApps = json['apps'];
    final rawSettings = json['settings'];
    final rawConflicts = json['conflicts'];
    if (rawApps is! Map || rawSettings is! Map || rawConflicts is! List) {
      throw const FormatException('Invalid sync state');
    }
    final apps = <String, SyncBaseRecord>{};
    for (final entry in rawApps.entries) {
      final record = SyncBaseRecord.fromJson(entry.value);
      if (entry.key is String && record != null) {
        apps[entry.key as String] = record;
      }
    }
    final settings = <String, SyncBaseRecord>{};
    for (final entry in rawSettings.entries) {
      final record = SyncBaseRecord.fromJson(entry.value);
      if (entry.key is String && record != null) {
        settings[entry.key as String] = record;
      }
    }
    final conflicts = <SyncConflict>[];
    for (final raw in rawConflicts) {
      final conflict = SyncConflict.fromJson(raw);
      if (conflict != null) conflicts.add(conflict);
    }
    return SyncState(
      apps: apps,
      settings: settings,
      conflicts: conflicts,
      lastRemoteRevision: json['lastRemoteRevision'] as String?,
      lastSyncedAt: json['lastSyncedAt'] as String?,
      ownerUserId: json['ownerUserId'] is String
          ? json['ownerUserId'] as String
          : null,
    );
  }
}

abstract class SyncStateStore {
  Future<SyncState> load();
  Future<void> save(SyncState state);
}

class SyncMemoryStateStore implements SyncStateStore {
  SyncMemoryStateStore([SyncState? initial]) : _state = initial ?? SyncState();

  SyncState _state;

  @override
  Future<SyncState> load() async => _state.copy();

  @override
  Future<void> save(SyncState state) async {
    _state = state.copy();
  }
}

class SyncFileStateStore implements SyncStateStore {
  SyncFileStateStore(this.file);

  final File file;

  @override
  Future<SyncState> load() async {
    if (!await file.exists()) return SyncState();
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map<String, dynamic>) {
        throw const FormatException('Invalid sync state');
      }
      return SyncState.fromJson(decoded);
    } catch (error) {
      AppLogger.warn('Ignoring unreadable local sync state: $error');
      return SyncState();
    }
  }

  @override
  Future<void> save(SyncState state) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(jsonEncode(state.toJson()), flush: true);
    if (await file.exists()) await file.delete();
    await temp.rename(file.path);
  }
}

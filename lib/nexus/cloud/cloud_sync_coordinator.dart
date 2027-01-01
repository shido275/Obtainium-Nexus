import 'package:obtainium/nexus/cloud/cloud_models.dart';
import 'package:obtainium/nexus/cloud/cloud_sync_client.dart';
import 'package:obtainium/nexus/cloud/supabase_auth_client.dart';
import 'package:obtainium/nexus/sync/sync_engine.dart';
import 'package:obtainium/nexus/sync/sync_local_adapter.dart';
import 'package:obtainium/nexus/sync/sync_models.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';

class CloudSyncAccountMismatchException implements Exception {
  const CloudSyncAccountMismatchException();

  @override
  String toString() => 'CloudSyncAccountMismatchException';
}

class CloudSyncRunResult {
  const CloudSyncRunResult({
    required this.state,
    required this.pushedCount,
    required this.appliedCount,
    required this.remotePulledCount,
    required this.conflictCount,
  });

  final SyncState state;
  final int pushedCount;
  final int appliedCount;
  final int remotePulledCount;
  final int conflictCount;
}

class CloudSyncCoordinator {
  CloudSyncCoordinator({
    required this.adapter,
    required this.stateStore,
    required this.client,
    this.engine = const SyncEngine(),
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final SyncLocalAdapter adapter;
  final SyncStateStore stateStore;
  final SupabaseSyncClient client;
  final SyncEngine engine;
  final DateTime Function() _clock;

  Future<List<CloudRecord>> _pullAll(String accessToken) async {
    final records = <String, CloudRecord>{};
    var cursor = 0;
    while (true) {
      final page = await client.pullSince(
        accessToken: accessToken,
        cursor: cursor,
        limit: 500,
      );
      for (final record in page.records) {
        records['${record.kind.wireName}:${record.id}'] = record;
      }
      if (!page.hasMore) break;
      if (page.nextCursor <= cursor) {
        throw const CloudApiException('Invalid pull cursor from server.');
      }
      cursor = page.nextCursor;
    }
    return records.values.toList();
  }

  SyncDocument _remoteDocument(List<CloudRecord> records, DateTime now) {
    final appRecords = <String, dynamic>{};
    final settingRecords = <String, dynamic>{};
    for (final record in records) {
      if (record.kind == CloudRecordKind.app) {
        appRecords[record.id] = record.toSyncRecord().toJson();
      } else if (record.kind == CloudRecordKind.setting) {
        settingRecords[record.id] = record.toSyncRecord().toJson();
      }
    }
    if (appRecords.isEmpty && settingRecords.isEmpty) {
      return SyncDocument.empty(now);
    }
    try {
      return SyncDocument.fromJson({
        'format': SyncDocument.dataFormat,
        'schemaVersion': SyncDocument.schemaVersion,
        'documentRevision': 0,
        'updatedAt': now.toUtc().toIso8601String(),
        'apps': appRecords,
        'settings': settingRecords,
      });
    } on SyncFormatException catch (error) {
      throw CloudApiException(
        'Invalid sync data from server: ${error.message}',
      );
    }
  }

  Future<CloudSyncRunResult> sync({required CloudSession session}) async {
    final state = await stateStore.load();
    if (state.ownerUserId != null && state.ownerUserId != session.userId) {
      throw const CloudSyncAccountMismatchException();
    }
    final now = _clock().toUtc();
    final nowIso = now.toIso8601String();
    final records = await _pullAll(session.accessToken);
    final remote = _remoteDocument(records, now);
    final plan = engine.plan(
      localApps: adapter.readApps(),
      localSettings: adapter.readSettings(),
      remote: remote,
      state: state,
      now: now,
    );
    final nextState = plan.state;
    nextState.ownerUserId ??= session.userId;
    var pushedCount = 0;

    Future<void> pushAppUpsert(String id, Map<String, dynamic> payload) async {
      final oldBase = state.apps[id];
      final expectedRevision = oldBase?.revision ?? 0;
      final outcome = await client.pushRecord(
        accessToken: session.accessToken,
        kind: CloudRecordKind.app,
        id: id,
        expectedRevision: expectedRevision,
        payload: payload,
      );
      if (outcome.applied && outcome.record != null) {
        nextState.apps[id] = SyncBaseRecord(
          present: true,
          payload: _cloneJson(payload),
          revision: outcome.record!.revision,
        );
        pushedCount++;
        return;
      }
      _restoreAppBase(nextState, id, oldBase);
      final server = outcome.record;
      final serverPresent = server != null && !server.isDeleted;
      nextState.conflicts.add(
        SyncConflict(
          kind: SyncRecordKind.app,
          id: id,
          localPresent: true,
          localPayload: _cloneJson(payload),
          cloudPresent: serverPresent,
          cloudPayload: serverPresent ? _cloneJson(server.payload) : null,
          baseRevision: expectedRevision,
          cloudRevision: server?.revision ?? 0,
          detectedAt: nowIso,
        ),
      );
    }

    Future<void> pushAppDelete(String id) async {
      final oldBase = state.apps[id];
      final expectedRevision = oldBase?.revision ?? 0;
      final outcome = await client.pushRecord(
        accessToken: session.accessToken,
        kind: CloudRecordKind.app,
        id: id,
        expectedRevision: expectedRevision,
        deleted: true,
      );
      if (outcome.applied && outcome.record != null) {
        nextState.apps[id] = SyncBaseRecord(
          present: false,
          revision: outcome.record!.revision,
        );
        pushedCount++;
        return;
      }
      _restoreAppBase(nextState, id, oldBase);
      final server = outcome.record;
      final serverPresent = server != null && !server.isDeleted;
      nextState.conflicts.add(
        SyncConflict(
          kind: SyncRecordKind.app,
          id: id,
          localPresent: false,
          localPayload: null,
          cloudPresent: serverPresent,
          cloudPayload: serverPresent ? _cloneJson(server.payload) : null,
          baseRevision: expectedRevision,
          cloudRevision: server?.revision ?? 0,
          detectedAt: nowIso,
        ),
      );
    }

    Future<void> pushSettingUpsert(String key, Object? payload) async {
      final oldBase = state.settings[key];
      final expectedRevision = oldBase?.revision ?? 0;
      final outcome = await client.pushRecord(
        accessToken: session.accessToken,
        kind: CloudRecordKind.setting,
        id: key,
        expectedRevision: expectedRevision,
        payload: payload,
      );
      if (outcome.applied && outcome.record != null) {
        nextState.settings[key] = SyncBaseRecord(
          present: true,
          payload: _cloneJson(payload),
          revision: outcome.record!.revision,
        );
        pushedCount++;
        return;
      }
      _restoreSettingBase(nextState, key, oldBase);
      final server = outcome.record;
      final serverPresent = server != null && !server.isDeleted;
      nextState.conflicts.add(
        SyncConflict(
          kind: SyncRecordKind.setting,
          id: key,
          localPresent: true,
          localPayload: _cloneJson(payload),
          cloudPresent: serverPresent,
          cloudPayload: serverPresent ? _cloneJson(server.payload) : null,
          baseRevision: expectedRevision,
          cloudRevision: server?.revision ?? 0,
          detectedAt: nowIso,
        ),
      );
    }

    Future<void> pushSettingDelete(String key) async {
      final oldBase = state.settings[key];
      final expectedRevision = oldBase?.revision ?? 0;
      final outcome = await client.pushRecord(
        accessToken: session.accessToken,
        kind: CloudRecordKind.setting,
        id: key,
        expectedRevision: expectedRevision,
        deleted: true,
      );
      if (outcome.applied && outcome.record != null) {
        nextState.settings[key] = SyncBaseRecord(
          present: false,
          revision: outcome.record!.revision,
        );
        pushedCount++;
        return;
      }
      _restoreSettingBase(nextState, key, oldBase);
      final server = outcome.record;
      final serverPresent = server != null && !server.isDeleted;
      nextState.conflicts.add(
        SyncConflict(
          kind: SyncRecordKind.setting,
          id: key,
          localPresent: false,
          localPayload: null,
          cloudPresent: serverPresent,
          cloudPayload: serverPresent ? _cloneJson(server.payload) : null,
          baseRevision: expectedRevision,
          cloudRevision: server?.revision ?? 0,
          detectedAt: nowIso,
        ),
      );
    }

    for (final entry in plan.pushedAppUpserts.entries) {
      await pushAppUpsert(entry.key, entry.value);
    }
    for (final id in plan.pushedAppDeletes) {
      await pushAppDelete(id);
    }
    for (final entry in plan.pushedSettingUpserts.entries) {
      await pushSettingUpsert(entry.key, entry.value);
    }
    for (final key in plan.pushedSettingDeletes) {
      await pushSettingDelete(key);
    }

    if (plan.appUpserts.isNotEmpty || plan.appDeletes.isNotEmpty) {
      await adapter.applyApps(
        upserts: plan.appUpserts,
        deletes: plan.appDeletes,
      );
    }
    if (plan.settingUpserts.isNotEmpty || plan.settingDeletes.isNotEmpty) {
      await adapter.applySettings(
        upserts: plan.settingUpserts,
        deletes: plan.settingDeletes,
      );
    }

    nextState.lastSyncedAt = nowIso;
    nextState.lastRemoteRevision = 'cloud:${now.millisecondsSinceEpoch}';
    await stateStore.save(nextState);
    return CloudSyncRunResult(
      state: nextState,
      pushedCount: pushedCount,
      appliedCount: plan.appliedCount,
      remotePulledCount: plan.remotePulledCount,
      conflictCount: nextState.conflicts.length,
    );
  }

  Future<SyncState> resolveConflict({
    required SyncConflict conflict,
    required bool keepLocal,
  }) async {
    final state = await stateStore.load();
    SyncConflict? current;
    for (final existing in state.conflicts) {
      if (existing.kind == conflict.kind && existing.id == conflict.id) {
        current = existing;
        break;
      }
    }
    if (current == null) return state;
    if (!keepLocal) {
      if (current.kind == SyncRecordKind.app) {
        if (current.cloudPresent) {
          final payload = current.cloudPayload;
          if (payload is! Map) {
            throw const SyncFormatException('Invalid cloud app payload');
          }
          await adapter.applyApps(
            upserts: {current.id: Map<String, dynamic>.from(payload)},
            deletes: const [],
          );
        } else {
          await adapter.applyApps(upserts: const {}, deletes: [current.id]);
        }
      } else if (current.cloudPresent) {
        await adapter.applySettings(
          upserts: {current.id: current.cloudPayload},
          deletes: const [],
        );
      } else {
        await adapter.applySettings(upserts: const {}, deletes: [current.id]);
      }
    }
    final next = engine.stateWithResolvedConflict(
      state: state,
      conflict: current,
    );
    await stateStore.save(next);
    return next;
  }

  void _restoreAppBase(SyncState state, String id, SyncBaseRecord? oldBase) {
    if (oldBase == null) {
      state.apps.remove(id);
    } else {
      state.apps[id] = oldBase;
    }
  }

  void _restoreSettingBase(
    SyncState state,
    String key,
    SyncBaseRecord? oldBase,
  ) {
    if (oldBase == null) {
      state.settings.remove(key);
    } else {
      state.settings[key] = oldBase;
    }
  }
}

Object? _cloneJson(Object? value) {
  if (value is Map) {
    return {
      for (final entry in value.entries) entry.key: _cloneJson(entry.value),
    };
  }
  if (value is List) return value.map(_cloneJson).toList();
  return value;
}

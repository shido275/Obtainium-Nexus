import 'package:obtainium/nexus/sync/sync_models.dart';
import 'package:obtainium/nexus/sync/sync_payload.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';
import 'package:obtainium/utils/app_id_utils.dart';

bool syncDeepEquals(Object? a, Object? b) {
  if (identical(a, b)) return true;
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final entry in a.entries) {
      if (!b.containsKey(entry.key) ||
          !syncDeepEquals(entry.value, b[entry.key])) {
        return false;
      }
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!syncDeepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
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

class SyncPlan {
  const SyncPlan({
    required this.appUpserts,
    required this.appDeletes,
    required this.settingUpserts,
    required this.settingDeletes,
    required this.pushedAppUpserts,
    required this.pushedAppDeletes,
    required this.pushedSettingUpserts,
    required this.pushedSettingDeletes,
    required this.document,
    required this.hasRemoteChanges,
    required this.state,
    required this.pushedCount,
    required this.remotePulledCount,
  });

  final Map<String, Map<String, dynamic>> appUpserts;
  final List<String> appDeletes;
  final Map<String, Object?> settingUpserts;
  final List<String> settingDeletes;
  final Map<String, Map<String, dynamic>> pushedAppUpserts;
  final List<String> pushedAppDeletes;
  final Map<String, Object?> pushedSettingUpserts;
  final List<String> pushedSettingDeletes;
  final SyncDocument document;
  final bool hasRemoteChanges;
  final SyncState state;
  final int pushedCount;
  final int remotePulledCount;

  int get appliedCount =>
      appUpserts.length +
      appDeletes.length +
      settingUpserts.length +
      settingDeletes.length;

  int get conflictCount => state.conflicts.length;
}

class SyncEngine {
  const SyncEngine({this.allowedSettingKeys = portableSettingKeys});

  final Set<String> allowedSettingKeys;

  SyncPlan plan({
    required Map<String, Map<String, dynamic>> localApps,
    required Map<String, Object?> localSettings,
    required SyncDocument? remote,
    required SyncState state,
    required DateTime now,
  }) {
    final nowIso = now.toUtc().toIso8601String();
    final normalizedLocalApps = <String, Map<String, dynamic>>{};
    for (final entry in localApps.entries) {
      if (!isValidAppId(entry.key)) continue;
      try {
        final normalized = normalizeSharedAppJson(entry.value);
        if (normalized['id'] != entry.key) continue;
        normalizedLocalApps[entry.key] = normalized;
      } on FormatException {
        continue;
      }
    }
    final normalizedLocalSettings = <String, Object?>{};
    for (final entry in localSettings.entries) {
      if (!allowedSettingKeys.contains(entry.key)) continue;
      final value = normalizePortableSettingValue(entry.value);
      if (value != null) normalizedLocalSettings[entry.key] = value;
    }

    final nextState = state.copy();
    nextState.conflicts = [];
    final sourceDoc = remote ?? SyncDocument.empty(now);
    final doc = SyncDocument(
      documentRevision: sourceDoc.documentRevision,
      updatedAt: sourceDoc.updatedAt,
      apps: Map<String, SyncRecord>.from(sourceDoc.apps),
      settings: Map<String, SyncRecord>.from(sourceDoc.settings),
    );

    final appUpserts = <String, Map<String, dynamic>>{};
    final appDeletes = <String>[];
    final settingUpserts = <String, Object?>{};
    final settingDeletes = <String>[];
    final pushedAppUpserts = <String, Map<String, dynamic>>{};
    final pushedAppDeletes = <String>[];
    final pushedSettingUpserts = <String, Object?>{};
    final pushedSettingDeletes = <String>[];
    var pushedCount = 0;
    var remotePulledCount = 0;

    final appIds = <String>{
      ...state.apps.keys,
      ...normalizedLocalApps.keys,
      ...doc.apps.keys,
    };
    for (final id in appIds) {
      if (!isValidAppId(id)) continue;
      final b = state.apps[id];
      final bPresent = b?.present ?? false;
      final bPayload = b != null && bPresent ? b.payload : null;
      final bRev = b?.revision ?? 0;
      final lPresent = normalizedLocalApps.containsKey(id);
      final lPayload = lPresent ? normalizedLocalApps[id] : null;
      final r = doc.apps[id];
      final rPresent = r != null && !r.isDeleted;
      final rPayload = rPresent ? r.payload : null;
      final rRev = r?.revision ?? 0;
      final localChanged =
          lPresent != bPresent ||
          (lPresent && !syncDeepEquals(lPayload, bPayload));
      final remoteChanged =
          rRev != bRev ||
          rPresent != bPresent ||
          (rPresent && !syncDeepEquals(rPayload, bPayload));
      if (!localChanged && !remoteChanged) continue;
      if (!localChanged && remoteChanged) {
        if (rPresent) {
          final payload = Map<String, dynamic>.from(
            _cloneJson(rPayload) as Map,
          );
          appUpserts[id] = payload;
          nextState.apps[id] = SyncBaseRecord(
            present: true,
            payload: _cloneJson(payload),
            revision: rRev,
          );
        } else {
          if (lPresent) appDeletes.add(id);
          nextState.apps[id] = SyncBaseRecord(present: false, revision: rRev);
        }
        if (lPresent != rPresent ||
            (lPresent && !syncDeepEquals(lPayload, rPayload))) {
          remotePulledCount++;
        }
      } else if (localChanged && !remoteChanged) {
        final nextRev = (r?.revision ?? 0) + 1;
        if (lPresent) {
          final payload = Map<String, dynamic>.from(
            _cloneJson(lPayload) as Map,
          );
          doc.apps[id] = SyncRecord(
            revision: nextRev,
            updatedAt: nowIso,
            payload: payload,
          );
          nextState.apps[id] = SyncBaseRecord(
            present: true,
            payload: _cloneJson(payload),
            revision: nextRev,
          );
          pushedAppUpserts[id] = Map<String, dynamic>.from(
            _cloneJson(payload) as Map,
          );
        } else {
          doc.apps[id] = SyncRecord(
            revision: nextRev,
            updatedAt: nowIso,
            deletedAt: nowIso,
          );
          nextState.apps[id] = SyncBaseRecord(
            present: false,
            revision: nextRev,
          );
          pushedAppDeletes.add(id);
        }
        pushedCount++;
      } else if (lPresent == rPresent &&
          (!lPresent || syncDeepEquals(lPayload, rPayload))) {
        nextState.apps[id] = SyncBaseRecord(
          present: rPresent,
          payload: rPresent ? _cloneJson(rPayload) : null,
          revision: rRev,
        );
      } else {
        nextState.conflicts.add(
          SyncConflict(
            kind: SyncRecordKind.app,
            id: id,
            localPresent: lPresent,
            localPayload: lPresent ? _cloneJson(lPayload) : null,
            cloudPresent: rPresent,
            cloudPayload: rPresent ? _cloneJson(rPayload) : null,
            baseRevision: bRev,
            cloudRevision: rRev,
            detectedAt: nowIso,
          ),
        );
      }
    }

    final settingKeys = <String>{
      ...state.settings.keys.where(allowedSettingKeys.contains),
      ...normalizedLocalSettings.keys,
      ...doc.settings.keys.where(allowedSettingKeys.contains),
    };
    for (final key in settingKeys) {
      final b = state.settings[key];
      final bPresent = b?.present ?? false;
      final bPayload = b != null && bPresent ? b.payload : null;
      final bRev = b?.revision ?? 0;
      final lPresent = normalizedLocalSettings.containsKey(key);
      final lPayload = lPresent ? normalizedLocalSettings[key] : null;
      final r = doc.settings[key];
      final rPresent = r != null && !r.isDeleted;
      final rPayload = rPresent ? r.payload : null;
      final rRev = r?.revision ?? 0;
      final localChanged =
          lPresent != bPresent ||
          (lPresent && !syncDeepEquals(lPayload, bPayload));
      final remoteChanged =
          rRev != bRev ||
          rPresent != bPresent ||
          (rPresent && !syncDeepEquals(rPayload, bPayload));
      if (!localChanged && !remoteChanged) continue;
      if (!localChanged && remoteChanged) {
        if (rPresent) {
          final value = _cloneJson(rPayload);
          settingUpserts[key] = value;
          nextState.settings[key] = SyncBaseRecord(
            present: true,
            payload: _cloneJson(value),
            revision: rRev,
          );
        } else {
          if (lPresent) settingDeletes.add(key);
          nextState.settings[key] = SyncBaseRecord(
            present: false,
            revision: rRev,
          );
        }
        if (lPresent != rPresent ||
            (lPresent && !syncDeepEquals(lPayload, rPayload))) {
          remotePulledCount++;
        }
      } else if (localChanged && !remoteChanged) {
        final nextRev = (r?.revision ?? 0) + 1;
        if (lPresent) {
          final value = _cloneJson(lPayload);
          doc.settings[key] = SyncRecord(
            revision: nextRev,
            updatedAt: nowIso,
            payload: value,
          );
          nextState.settings[key] = SyncBaseRecord(
            present: true,
            payload: _cloneJson(value),
            revision: nextRev,
          );
          pushedSettingUpserts[key] = _cloneJson(value);
        } else {
          doc.settings[key] = SyncRecord(
            revision: nextRev,
            updatedAt: nowIso,
            deletedAt: nowIso,
          );
          nextState.settings[key] = SyncBaseRecord(
            present: false,
            revision: nextRev,
          );
          pushedSettingDeletes.add(key);
        }
        pushedCount++;
      } else if (lPresent == rPresent &&
          (!lPresent || syncDeepEquals(lPayload, rPayload))) {
        nextState.settings[key] = SyncBaseRecord(
          present: rPresent,
          payload: rPresent ? _cloneJson(rPayload) : null,
          revision: rRev,
        );
      } else {
        nextState.conflicts.add(
          SyncConflict(
            kind: SyncRecordKind.setting,
            id: key,
            localPresent: lPresent,
            localPayload: lPresent ? _cloneJson(lPayload) : null,
            cloudPresent: rPresent,
            cloudPayload: rPresent ? _cloneJson(rPayload) : null,
            baseRevision: bRev,
            cloudRevision: rRev,
            detectedAt: nowIso,
          ),
        );
      }
    }

    final document = pushedCount > 0
        ? doc.copyWith(
            documentRevision: doc.documentRevision + 1,
            updatedAt: nowIso,
          )
        : doc;
    return SyncPlan(
      appUpserts: appUpserts,
      appDeletes: appDeletes,
      settingUpserts: settingUpserts,
      settingDeletes: settingDeletes,
      pushedAppUpserts: pushedAppUpserts,
      pushedAppDeletes: pushedAppDeletes,
      pushedSettingUpserts: pushedSettingUpserts,
      pushedSettingDeletes: pushedSettingDeletes,
      document: document,
      hasRemoteChanges: pushedCount > 0,
      state: nextState,
      pushedCount: pushedCount,
      remotePulledCount: remotePulledCount,
    );
  }

  SyncState stateWithResolvedConflict({
    required SyncState state,
    required SyncConflict conflict,
  }) {
    final next = state.copy();
    final record = SyncBaseRecord(
      present: conflict.cloudPresent,
      payload: conflict.cloudPresent ? _cloneJson(conflict.cloudPayload) : null,
      revision: conflict.cloudRevision,
    );
    if (conflict.kind == SyncRecordKind.app) {
      next.apps[conflict.id] = record;
    } else {
      next.settings[conflict.id] = record;
    }
    next.conflicts.removeWhere(
      (existing) =>
          existing.kind == conflict.kind && existing.id == conflict.id,
    );
    return next;
  }
}

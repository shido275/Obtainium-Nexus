import 'dart:convert';
import 'dart:typed_data';

import 'package:obtainium/nexus/sync/sync_crypto.dart';
import 'package:obtainium/nexus/sync/sync_engine.dart';
import 'package:obtainium/nexus/sync/sync_local_adapter.dart';
import 'package:obtainium/nexus/sync/sync_models.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';
import 'package:obtainium/nexus/sync/sync_transport.dart';

class SyncConflictRetryException implements Exception {
  const SyncConflictRetryException();
}

class SyncRunResult {
  const SyncRunResult({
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

class SyncCoordinator {
  SyncCoordinator({
    required this.adapter,
    required this.stateStore,
    this.engine = const SyncEngine(),
    this.crypto = const SyncCrypto(),
  });

  final SyncLocalAdapter adapter;
  final SyncStateStore stateStore;
  final SyncEngine engine;
  final SyncCrypto crypto;

  Future<SyncState> loadState() => stateStore.load();

  Future<SyncRunResult> sync({
    required SyncTransport transport,
    required String passphrase,
    DateTime Function()? clock,
  }) async {
    const maxAttempts = 3;
    for (var attempt = 0; attempt < maxAttempts; attempt++) {
      final now = (clock ?? DateTime.now)();
      final state = await stateStore.load();
      final localApps = adapter.readApps();
      final localSettings = adapter.readSettings();
      final remoteFile = await transport.read();
      SyncDocument? remoteDocument;
      if (remoteFile != null) {
        final String remoteText;
        try {
          remoteText = utf8.decode(remoteFile.bytes);
        } on FormatException {
          throw const SyncCryptoException(SyncCryptoError.notSyncFile);
        }
        final plain = await crypto.decryptJson(remoteText, passphrase);
        remoteDocument = SyncDocument.fromJson(plain);
      }
      final plan = engine.plan(
        localApps: localApps,
        localSettings: localSettings,
        remote: remoteDocument,
        state: state,
        now: now,
      );
      final nowIso = now.toUtc().toIso8601String();
      if (!plan.hasRemoteChanges) {
        await _applyLocal(plan);
        final nextState = plan.state
          ..lastRemoteRevision = remoteFile?.revision
          ..lastSyncedAt = nowIso;
        await stateStore.save(nextState);
        return SyncRunResult(
          state: nextState,
          pushedCount: 0,
          appliedCount: plan.appliedCount,
          remotePulledCount: plan.remotePulledCount,
          conflictCount: plan.conflictCount,
        );
      }
      final Uint8List encryptedBytes;
      try {
        final envelope = await crypto.encryptJson(
          plan.document.toJson(),
          passphrase,
        );
        encryptedBytes = Uint8List.fromList(utf8.encode(envelope));
      } on SyncCryptoException {
        rethrow;
      }
      final RemoteSyncFile written;
      try {
        written = await transport.write(
          encryptedBytes,
          expectedRevision: remoteFile?.revision,
        );
      } on SyncRevisionConflictException {
        if (attempt == maxAttempts - 1) {
          throw const SyncConflictRetryException();
        }
        continue;
      }
      await _applyLocal(plan);
      final nextState = plan.state
        ..lastRemoteRevision = written.revision
        ..lastSyncedAt = nowIso;
      await stateStore.save(nextState);
      return SyncRunResult(
        state: nextState,
        pushedCount: plan.pushedCount,
        appliedCount: plan.appliedCount,
        remotePulledCount: plan.remotePulledCount,
        conflictCount: plan.conflictCount,
      );
    }
    throw const SyncConflictRetryException();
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

  Future<void> _applyLocal(SyncPlan plan) async {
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
  }
}

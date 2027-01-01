import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/sync/sync_payload.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('nexus_sync_state_');
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('saves and loads sync state from a file', () async {
    final file = File(
      '${tempDir.path}${Platform.pathSeparator}sync_state.json',
    );
    final store = SyncFileStateStore(file);
    expect((await store.load()).apps, isEmpty);
    final state = SyncState(
      apps: {
        'com.example.one': const SyncBaseRecord(
          present: true,
          payload: {
            'id': 'com.example.one',
            'url': 'https://example.com/one',
            'overrideSource': null,
            'preferredApkIndex': 0,
            'pinned': true,
            'disabled': false,
            'categories': <String>['tools'],
            'skippedVersion': null,
            'additionalSettings': '{}',
          },
          revision: 2,
        ),
        'com.example.deleted': const SyncBaseRecord(
          present: false,
          revision: 3,
        ),
      },
      settings: {
        'themeColor': const SyncBaseRecord(
          present: true,
          payload: 7,
          revision: 1,
        ),
      },
      conflicts: const [
        SyncConflict(
          kind: SyncRecordKind.app,
          id: 'com.example.conflict',
          localPresent: true,
          localPayload: {
            'id': 'com.example.conflict',
            'url': 'https://example.com/local',
            'overrideSource': null,
            'preferredApkIndex': 0,
            'pinned': true,
            'disabled': false,
            'categories': <String>[],
            'skippedVersion': null,
            'additionalSettings': '{}',
          },
          cloudPresent: false,
          cloudPayload: null,
          baseRevision: 1,
          cloudRevision: 2,
          detectedAt: '2026-01-01T00:00:00.000Z',
        ),
      ],
      lastRemoteRevision: 'sha256:abc',
      lastSyncedAt: '2026-01-02T00:00:00.000Z',
    );
    await store.save(state);
    expect(await file.exists(), isTrue);
    final loaded = await store.load();
    expect(loaded.apps['com.example.one']!.present, isTrue);
    expect(loaded.apps['com.example.one']!.revision, 2);
    expect(
      loaded.apps['com.example.one']!.payload,
      state.apps['com.example.one']!.payload,
    );
    expect(loaded.apps['com.example.deleted']!.present, isFalse);
    expect(loaded.settings['themeColor']!.payload, 7);
    expect(loaded.conflicts.single.id, 'com.example.conflict');
    expect(loaded.conflicts.single.kind, SyncRecordKind.app);
    expect(loaded.conflicts.single.cloudPresent, isFalse);
    expect(loaded.lastRemoteRevision, 'sha256:abc');
    expect(loaded.lastSyncedAt, '2026-01-02T00:00:00.000Z');
    for (final key in loaded.settings.keys) {
      expect(isPortableSettingKey(key), isTrue);
    }
  });

  test('returns an empty state when the local state file is corrupt', () async {
    final file = File(
      '${tempDir.path}${Platform.pathSeparator}sync_state.json',
    );
    await file.writeAsString('{not valid json');
    final store = SyncFileStateStore(file);
    final loaded = await store.load();
    expect(loaded.apps, isEmpty);
    expect(loaded.settings, isEmpty);
    expect(loaded.conflicts, isEmpty);
    expect(loaded.lastRemoteRevision, isNull);
  });
}

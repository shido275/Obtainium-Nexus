import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/sync/sync_coordinator.dart';
import 'package:obtainium/nexus/sync/sync_crypto.dart';
import 'package:obtainium/nexus/sync/sync_local_adapter.dart';
import 'package:obtainium/nexus/sync/sync_models.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';
import 'package:obtainium/nexus/sync/sync_transport.dart';

Map<String, dynamic> _sharedApp(
  String id, {
  bool pinned = false,
  List<String> categories = const [],
  Map<String, dynamic> settings = const {},
}) => {
  'id': id,
  'url': 'https://example.com/$id',
  'overrideSource': null,
  'preferredApkIndex': 0,
  'pinned': pinned,
  'disabled': false,
  'categories': categories,
  'skippedVersion': null,
  'additionalSettings': jsonEncode(settings),
};

Map<String, dynamic> _cloneMap(Map<String, dynamic> value) =>
    Map<String, dynamic>.from(jsonDecode(jsonEncode(value)) as Map);

Object? _cloneValue(Object? value) =>
    value == null ? null : jsonDecode(jsonEncode(value));

class FakeSyncAdapter implements SyncLocalAdapter {
  FakeSyncAdapter({
    Map<String, Map<String, dynamic>>? apps,
    Map<String, Object?>? settings,
  }) : apps = apps ?? {},
       settings = settings ?? {};

  final Map<String, Map<String, dynamic>> apps;
  final Map<String, Object?> settings;
  int appApplyCalls = 0;
  int settingApplyCalls = 0;

  @override
  Map<String, Map<String, dynamic>> readApps() => {
    for (final entry in apps.entries) entry.key: _cloneMap(entry.value),
  };

  @override
  Map<String, Object?> readSettings() => {
    for (final entry in settings.entries) entry.key: _cloneValue(entry.value),
  };

  @override
  Future<void> applyApps({
    required Map<String, Map<String, dynamic>> upserts,
    required List<String> deletes,
  }) async {
    appApplyCalls++;
    for (final entry in upserts.entries) {
      apps[entry.key] = _cloneMap(entry.value);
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
    settingApplyCalls++;
    for (final entry in upserts.entries) {
      settings[entry.key] = _cloneValue(entry.value);
    }
    for (final key in deletes) {
      settings.remove(key);
    }
  }
}

class _HookTransport implements SyncTransport {
  _HookTransport(this.inner, {this.afterRead});

  final SyncTransport inner;
  Future<void> Function(RemoteSyncFile? file)? afterRead;
  bool _fired = false;

  @override
  String get description => inner.description;

  @override
  Future<RemoteSyncFile?> read() async {
    final file = await inner.read();
    if (!_fired && afterRead != null) {
      _fired = true;
      await afterRead!(file);
    }
    return file;
  }

  @override
  Future<RemoteSyncFile> write(
    Uint8List bytes, {
    required String? expectedRevision,
  }) => inner.write(bytes, expectedRevision: expectedRevision);

  @override
  Future<void> close() => inner.close();
}

class _SwitchTransport implements SyncTransport {
  _SwitchTransport(this.inner);

  final FolderSyncTransport inner;
  bool offline = false;

  @override
  String get description => inner.description;

  @override
  Future<RemoteSyncFile?> read() async {
    if (offline) {
      throw const SyncTransportException(
        'offline',
        kind: SyncTransportErrorKind.network,
      );
    }
    return inner.read();
  }

  @override
  Future<RemoteSyncFile> write(
    Uint8List bytes, {
    required String? expectedRevision,
  }) async {
    if (offline) {
      throw const SyncTransportException(
        'offline',
        kind: SyncTransportErrorKind.network,
      );
    }
    return inner.write(bytes, expectedRevision: expectedRevision);
  }

  @override
  Future<void> close() => inner.close();
}

void main() {
  const passphrase = 'correct horse battery staple';
  const crypto = SyncCrypto(iterations: 1000);
  late Directory tempDir;
  late FolderSyncTransport folder;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('nexus_sync_coord_');
    folder = FolderSyncTransport(tempDir.path);
  });

  tearDown(() async {
    await folder.close();
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  SyncCoordinator coordinator(
    FakeSyncAdapter adapter,
    SyncMemoryStateStore store,
  ) => SyncCoordinator(adapter: adapter, stateStore: store, crypto: crypto);

  test(
    'encrypts the file and syncs apps and settings between devices',
    () async {
      final adapterA = FakeSyncAdapter(
        apps: {
          'com.example.one': _sharedApp(
            'com.example.one',
            pinned: true,
            categories: const ['tools'],
            settings: const {'trackOnly': true, 'github-creds': 'ghp_secret'},
          ),
        },
        settings: {
          'themeColor': 111,
          'categories': '{"tools":1}',
          'exportDir': '/home/alice/exports',
          'github-creds': 'source-token',
        },
      );
      final storeA = SyncMemoryStateStore();
      final coordA = coordinator(adapterA, storeA);
      final resultA = await coordA.sync(
        transport: folder,
        passphrase: passphrase,
        clock: () => DateTime.utc(2026, 2, 1),
      );
      expect(resultA.pushedCount, 3);
      expect(resultA.appliedCount, 0);
      expect(resultA.conflictCount, 0);
      expect(adapterA.appApplyCalls, 0);
      expect(adapterA.settingApplyCalls, 0);
      final file = File(
        '${tempDir.path}${Platform.pathSeparator}obtainium-nexus-sync.obtainium',
      );
      expect(await file.exists(), isTrue);
      final rawText = await file.readAsString();
      expect(rawText, contains('obtainium-nexus-sync'));
      expect(rawText, isNot(contains('com.example.one')));
      expect(rawText, isNot(contains('example.com')));
      expect(rawText, isNot(contains('ghp_secret')));
      expect(rawText, isNot(contains('themeColor')));
      expect(rawText, isNot(contains(passphrase)));
      final envelope = jsonDecode(rawText) as Map<String, dynamic>;
      expect((envelope['cipher'] as Map).containsKey('ciphertext'), isTrue);
      final decrypted = await crypto.decryptJson(rawText, passphrase);
      final document = SyncDocument.fromJson(decrypted);
      expect(document.documentRevision, 1);
      final record = document.apps['com.example.one']!;
      expect(record.revision, 1);
      final payload = record.payload as Map<String, dynamic>;
      expect(payload['pinned'], isTrue);
      expect(payload.keys.toSet(), {
        'id',
        'url',
        'overrideSource',
        'preferredApkIndex',
        'pinned',
        'disabled',
        'categories',
        'skippedVersion',
        'additionalSettings',
      });
      final settings =
          jsonDecode(payload['additionalSettings'] as String) as Map;
      expect(settings, {'trackOnly': true});
      expect(document.settings.keys.toSet(), {'themeColor', 'categories'});
      final stateA = await storeA.load();
      expect(stateA.lastRemoteRevision, isNotNull);
      expect(stateA.lastSyncedAt, '2026-02-01T00:00:00.000Z');

      final bytesAfterA = await file.readAsBytes();
      final adapterB = FakeSyncAdapter();
      final storeB = SyncMemoryStateStore();
      final coordB = coordinator(adapterB, storeB);
      final resultB = await coordB.sync(
        transport: folder,
        passphrase: passphrase,
        clock: () => DateTime.utc(2026, 2, 2),
      );
      expect(resultB.pushedCount, 0);
      expect(resultB.appliedCount, 3);
      expect(resultB.conflictCount, 0);
      expect(adapterB.apps.keys, ['com.example.one']);
      expect(adapterB.apps['com.example.one']!['pinned'], isTrue);
      expect(adapterB.settings, {
        'themeColor': 111,
        'categories': '{"tools":1}',
      });
      expect(await file.readAsBytes(), bytesAfterA);

      final settledA = await coordA.sync(
        transport: folder,
        passphrase: passphrase,
        clock: () => DateTime.utc(2026, 2, 3),
      );
      expect(settledA.pushedCount, 0);
      expect(settledA.appliedCount, 0);
      expect(settledA.conflictCount, 0);
      expect(await file.readAsBytes(), bytesAfterA);
    },
  );

  test(
    'rejects a wrong passphrase without changing local or remote data',
    () async {
      final adapterA = FakeSyncAdapter(
        apps: {'com.example.one': _sharedApp('com.example.one')},
      );
      final coordA = coordinator(adapterA, SyncMemoryStateStore());
      await coordA.sync(
        transport: folder,
        passphrase: passphrase,
        clock: () => DateTime.utc(2026, 2, 1),
      );
      final file = File(
        '${tempDir.path}${Platform.pathSeparator}obtainium-nexus-sync.obtainium',
      );
      final remoteBefore = await file.readAsBytes();
      final adapterB = FakeSyncAdapter(
        apps: {'com.example.local': _sharedApp('com.example.local')},
      );
      final storeB = SyncMemoryStateStore();
      final coordB = coordinator(adapterB, storeB);
      await expectLater(
        coordB.sync(
          transport: folder,
          passphrase: 'wrong horse battery staple',
          clock: () => DateTime.utc(2026, 2, 2),
        ),
        throwsA(
          isA<SyncCryptoException>().having(
            (e) => e.code,
            'code',
            SyncCryptoError.wrongPassphraseOrDamaged,
          ),
        ),
      );
      expect(adapterB.apps.keys, ['com.example.local']);
      expect(await file.readAsBytes(), remoteBefore);
      final stateB = await storeB.load();
      expect(stateB.apps, isEmpty);
      expect(stateB.lastRemoteRevision, isNull);
    },
  );

  test('rejects plaintext files in the sync location', () async {
    final file = File(
      '${tempDir.path}${Platform.pathSeparator}obtainium-nexus-sync.obtainium',
    );
    await file.writeAsString('{"schemaVersion":2,"apps":[]}');
    final adapter = FakeSyncAdapter(
      apps: {'com.example.one': _sharedApp('com.example.one')},
    );
    final coord = coordinator(adapter, SyncMemoryStateStore());
    await expectLater(
      coord.sync(transport: folder, passphrase: passphrase),
      throwsA(
        isA<SyncCryptoException>().having(
          (e) => e.code,
          'code',
          SyncCryptoError.notSyncFile,
        ),
      ),
    );
    expect(adapter.apps.keys, ['com.example.one']);
    expect(await file.readAsString(), contains('"schemaVersion":2'));
  });

  test(
    'retries and merges when the remote file changes between read and write',
    () async {
      final adapterB = FakeSyncAdapter(
        apps: {'com.example.b': _sharedApp('com.example.b')},
      );
      final storeB = SyncMemoryStateStore();
      final coordB = coordinator(adapterB, storeB);
      await coordB.sync(
        transport: folder,
        passphrase: passphrase,
        clock: () => DateTime.utc(2026, 3, 1, 10),
      );

      final adapterA = FakeSyncAdapter(
        apps: {'com.example.a': _sharedApp('com.example.a')},
      );
      final storeA = SyncMemoryStateStore();
      final coordA = coordinator(adapterA, storeA);
      final racingTransport = _HookTransport(
        FolderSyncTransport(tempDir.path),
        afterRead: (_) async {
          adapterB.apps['com.example.b'] = _sharedApp(
            'com.example.b',
            pinned: true,
            categories: const ['news'],
          );
          await coordB.sync(
            transport: FolderSyncTransport(tempDir.path),
            passphrase: passphrase,
            clock: () => DateTime.utc(2026, 3, 1, 10, 5),
          );
        },
      );
      final result = await coordA.sync(
        transport: racingTransport,
        passphrase: passphrase,
        clock: () => DateTime.utc(2026, 3, 1, 10, 6),
      );
      expect(result.conflictCount, 0);
      expect(result.pushedCount, 1);
      expect(result.appliedCount, 1);
      expect(adapterA.apps.keys.toSet(), {'com.example.a', 'com.example.b'});
      expect(adapterA.apps['com.example.b']!['pinned'], isTrue);
      expect(adapterA.apps['com.example.b']!['categories'], ['news']);
      final remote = await folder.read();
      final document = SyncDocument.fromJson(
        await crypto.decryptJson(utf8.decode(remote!.bytes), passphrase),
      );
      expect(document.documentRevision, 3);
      expect(document.apps.keys.toSet(), {'com.example.a', 'com.example.b'});
      expect(document.apps['com.example.b']!.revision, 2);
      expect(document.apps['com.example.a']!.revision, 1);

      final pullB = await coordB.sync(
        transport: FolderSyncTransport(tempDir.path),
        passphrase: passphrase,
        clock: () => DateTime.utc(2026, 3, 1, 10, 7),
      );
      expect(pullB.conflictCount, 0);
      expect(pullB.appliedCount, 1);
      expect(adapterB.apps.keys.toSet(), {'com.example.a', 'com.example.b'});
    },
  );

  test(
    'keeps local changes pending while offline and retries them later',
    () async {
      final adapter = FakeSyncAdapter(
        apps: {'com.example.one': _sharedApp('com.example.one')},
        settings: {'themeColor': 9},
      );
      final store = SyncMemoryStateStore();
      final coord = coordinator(adapter, store);
      final transport = _SwitchTransport(FolderSyncTransport(tempDir.path))
        ..offline = true;
      await expectLater(
        coord.sync(
          transport: transport,
          passphrase: passphrase,
          clock: () => DateTime.utc(2026, 4, 1),
        ),
        throwsA(isA<SyncTransportException>()),
      );
      expect(adapter.apps.keys, ['com.example.one']);
      expect(await transport.inner.read(), isNull);
      final pendingState = await store.load();
      expect(pendingState.apps, isEmpty);
      expect(pendingState.lastRemoteRevision, isNull);

      transport.offline = false;
      final result = await coord.sync(
        transport: transport,
        passphrase: passphrase,
        clock: () => DateTime.utc(2026, 4, 2),
      );
      expect(result.pushedCount, 2);
      expect(result.conflictCount, 0);
      expect(await transport.inner.read(), isNotNull);
    },
  );

  test('resolves a conflict by keeping the cloud copy', () async {
    final adapterA = FakeSyncAdapter(
      apps: {'com.example.one': _sharedApp('com.example.one')},
    );
    final storeA = SyncMemoryStateStore();
    final coordA = coordinator(adapterA, storeA);
    await coordA.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 5, 1),
    );
    final adapterB = FakeSyncAdapter();
    final storeB = SyncMemoryStateStore();
    final coordB = coordinator(adapterB, storeB);
    await coordB.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 5, 1, 0, 1),
    );
    adapterA.apps['com.example.one'] = _sharedApp(
      'com.example.one',
      pinned: true,
    );
    adapterB.apps['com.example.one'] = _sharedApp(
      'com.example.one',
      categories: const ['game'],
    );
    await coordB.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 5, 1, 0, 2),
    );
    final conflicted = await coordA.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 5, 1, 0, 3),
    );
    expect(conflicted.conflictCount, 1);
    expect(conflicted.pushedCount, 0);
    expect(adapterA.apps['com.example.one']!['pinned'], isTrue);
    final state = await storeA.load();
    final conflict = state.conflicts.single;
    await coordA.resolveConflict(conflict: conflict, keepLocal: false);
    expect(adapterA.apps['com.example.one']!['pinned'], isFalse);
    expect(adapterA.apps['com.example.one']!['categories'], ['game']);
    final afterResolve = await coordA.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 5, 1, 0, 4),
    );
    expect(afterResolve.conflictCount, 0);
    expect(afterResolve.pushedCount, 0);
    expect(afterResolve.appliedCount, 0);
  });

  test('resolves a conflict by keeping and pushing the local copy', () async {
    final adapterA = FakeSyncAdapter(
      apps: {'com.example.one': _sharedApp('com.example.one')},
    );
    final storeA = SyncMemoryStateStore();
    final coordA = coordinator(adapterA, storeA);
    await coordA.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 6, 1),
    );
    final adapterB = FakeSyncAdapter();
    final storeB = SyncMemoryStateStore();
    final coordB = coordinator(adapterB, storeB);
    await coordB.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 6, 1, 0, 1),
    );
    adapterA.apps['com.example.one'] = _sharedApp(
      'com.example.one',
      pinned: true,
    );
    adapterB.apps['com.example.one'] = _sharedApp(
      'com.example.one',
      categories: const ['game'],
    );
    await coordB.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 6, 1, 0, 2),
    );
    final conflicted = await coordA.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 6, 1, 0, 3),
    );
    expect(conflicted.conflictCount, 1);
    final state = await storeA.load();
    await coordA.resolveConflict(
      conflict: state.conflicts.single,
      keepLocal: true,
    );
    expect(adapterA.apps['com.example.one']!['pinned'], isTrue);
    final pushed = await coordA.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 6, 1, 0, 4),
    );
    expect(pushed.conflictCount, 0);
    expect(pushed.pushedCount, 1);
    final pullB = await coordB.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 6, 1, 0, 5),
    );
    expect(pullB.appliedCount, 1);
    expect(adapterB.apps['com.example.one']!['pinned'], isTrue);
    expect(adapterB.apps['com.example.one']!['categories'], isEmpty);
  });

  test('propagates app deletions through encrypted tombstones', () async {
    final adapterA = FakeSyncAdapter(
      apps: {
        'com.example.one': _sharedApp('com.example.one'),
        'com.example.two': _sharedApp('com.example.two'),
      },
    );
    final coordA = coordinator(adapterA, SyncMemoryStateStore());
    await coordA.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 7, 1),
    );
    final adapterB = FakeSyncAdapter();
    final coordB = coordinator(adapterB, SyncMemoryStateStore());
    await coordB.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 7, 1, 0, 1),
    );
    adapterA.apps.remove('com.example.one');
    final push = await coordA.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 7, 1, 0, 2),
    );
    expect(push.pushedCount, 1);
    expect(push.conflictCount, 0);
    final pull = await coordB.sync(
      transport: folder,
      passphrase: passphrase,
      clock: () => DateTime.utc(2026, 7, 1, 0, 3),
    );
    expect(pull.appliedCount, 1);
    expect(pull.conflictCount, 0);
    expect(adapterB.apps.keys, ['com.example.two']);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/sync/sync_crypto.dart';
import 'package:obtainium/nexus/sync/sync_local_adapter.dart';
import 'package:obtainium/nexus/sync/sync_provider.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _sharedApp(String id, {bool pinned = false}) => {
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

class _FakeAdapter implements SyncLocalAdapter {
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

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const passphrase = 'correct horse battery staple';
  late Directory tempDir;
  late SettingsProvider settingsProvider;
  late AppsProvider appsProvider;
  late _FakeAdapter adapter;
  late SyncMemoryStateStore store;
  late SyncProvider provider;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = await Directory.systemTemp.createTemp('nexus_sync_provider_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    settingsProvider = SettingsProvider();
    settingsProvider.prefs = await SharedPreferences.getInstance();
    appsProvider = AppsProvider(settingsProvider: settingsProvider);
    await appsProvider.ready;
    adapter = _FakeAdapter()
      ..apps['com.example.one'] = _sharedApp('com.example.one');
    store = SyncMemoryStateStore();
    provider = SyncProvider(
      settingsProvider: settingsProvider,
      appsProvider: appsProvider,
      localAdapter: adapter,
      syncStateStore: store,
      syncCrypto: const SyncCrypto(iterations: 1000),
    );
  });

  tearDown(() async {
    provider.dispose();
    appsProvider.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  test('requires enabling sync and a valid folder and passphrase', () async {
    await expectLater(
      provider.syncNow(passphrase: passphrase),
      throwsA(
        isA<SyncConfigurationException>().having(
          (e) => e.messageKey,
          'messageKey',
          'syncErrorDisabled',
        ),
      ),
    );
    provider.setEnabled(true);
    await expectLater(
      provider.syncNow(passphrase: passphrase),
      throwsA(
        isA<SyncConfigurationException>().having(
          (e) => e.messageKey,
          'messageKey',
          'syncErrorNoFolder',
        ),
      ),
    );
    provider.setFolderPath(tempDir.path);
    await expectLater(
      provider.syncNow(passphrase: 'short'),
      throwsA(
        isA<SyncConfigurationException>().having(
          (e) => e.messageKey,
          'messageKey',
          'syncErrorPassphraseLength',
        ),
      ),
    );
    await expectLater(
      provider.syncNow(),
      throwsA(
        isA<SyncConfigurationException>().having(
          (e) => e.messageKey,
          'messageKey',
          'syncErrorPassphrase',
        ),
      ),
    );
    expect(provider.pendingAppCount, 1);
    expect(provider.appSyncStatus('com.example.one'), SyncAppStatus.localOnly);
  });

  test(
    'syncs with folder settings and reuses the passphrase for the session',
    () async {
      provider.setEnabled(true);
      provider.setFolderPath(tempDir.path);
      final result = await provider.syncNow(passphrase: passphrase);
      expect(result.pushedCount, 1);
      expect(result.conflictCount, 0);
      expect(provider.lastSyncedAt, isNotNull);
      expect(provider.lastRunResult, isNotNull);
      expect(provider.hasSessionPassphrase, isTrue);
      expect(provider.pendingAppCount, 0);
      expect(provider.appSyncStatus('com.example.one'), SyncAppStatus.synced);

      final reused = await provider.syncNow();
      expect(reused.pushedCount, 0);
      expect(reused.appliedCount, 0);

      adapter.apps['com.example.one'] = _sharedApp(
        'com.example.one',
        pinned: true,
      );
      expect(provider.appSyncStatus('com.example.one'), SyncAppStatus.pending);
      adapter.apps['com.example.two'] = _sharedApp('com.example.two');
      expect(
        provider.appSyncStatus('com.example.two'),
        SyncAppStatus.localOnly,
      );
      expect(provider.pendingAppCount, 2);

      provider.setEnabled(false);
      expect(provider.hasSessionPassphrase, isFalse);
      provider.setEnabled(true);
      await expectLater(
        provider.syncNow(),
        throwsA(
          isA<SyncConfigurationException>().having(
            (e) => e.messageKey,
            'messageKey',
            'syncErrorPassphrase',
          ),
        ),
      );
    },
  );

  test('validates WebDAV configuration without storing secrets', () async {
    await provider.initialize();
    provider.setEnabled(true);
    provider.setTransportMode('webdav');
    expect(provider.transportMode, 'webdav');
    provider.setTransportMode('invalid');
    expect(provider.transportMode, 'webdav');
    await expectLater(
      provider.syncNow(passphrase: passphrase),
      throwsA(
        isA<SyncConfigurationException>().having(
          (e) => e.messageKey,
          'messageKey',
          'syncErrorNoServer',
        ),
      ),
    );
    provider.setWebdavUrl('ftp://dav.example.com/sync');
    await expectLater(
      provider.syncNow(passphrase: passphrase),
      throwsA(
        isA<SyncConfigurationException>().having(
          (e) => e.messageKey,
          'messageKey',
          'syncErrorInvalidUrl',
        ),
      ),
    );
    provider.setWebdavUrl('https://dav.example.com/sync.obtainium');
    provider.setWebdavUsername('alice');
    expect(provider.webdavUrl, 'https://dav.example.com/sync.obtainium');
    expect(provider.webdavUsername, 'alice');
    final storedKeys = settingsProvider.prefs!.getKeys();
    expect(storedKeys, isNot(contains('syncWebdavPassword')));
    expect(storedKeys, isNot(contains('syncPassphrase')));
    expect(provider.hasSessionWebdavPassword, isFalse);
  });

  test('folder transport errors surface as sync exceptions', () async {
    provider.setEnabled(true);
    provider.setFolderPath('${tempDir.path}${Platform.pathSeparator}missing');
    await expectLater(
      provider.syncNow(passphrase: passphrase),
      throwsA(isA<Exception>()),
    );
    expect(provider.syncing, isFalse);
  });
}

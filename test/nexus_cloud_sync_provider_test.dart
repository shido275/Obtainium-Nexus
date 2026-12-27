import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/cloud/cloud.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'nexus_cloud_sync_test_support.dart';

Future<void> _waitFor(bool Function() condition) async {
  for (var i = 0; i < 200; i++) {
    if (condition()) return;
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
  fail('Timed out waiting for condition');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late Directory tempDir;
  late SettingsProvider settingsProvider;
  late AppsProvider appsProvider;
  late FakeCloudServer server;
  late FakeSyncLocalAdapter adapter;
  late SyncMemoryStateStore stateStore;
  late CloudAccountService service;
  late CloudSyncProvider provider;

  Future<void> createProvider({
    bool autoSync = false,
    String ownerUserId = 'user-1',
    String sessionUserId = 'user-1',
    SyncState? initialState,
  }) async {
    server = FakeCloudServer();
    adapter = FakeSyncLocalAdapter();
    stateStore = SyncMemoryStateStore(
      initialState ?? SyncState(ownerUserId: ownerUserId),
    );
    service = CloudAccountService(
      config: testCloudConfig,
      client: server.client,
      sessionStore: MemoryCloudSessionStore(
        testCloudSession(userId: sessionUserId),
      ),
    );
    provider = CloudSyncProvider(
      settingsProvider: settingsProvider,
      appsProvider: appsProvider,
      accountService: service,
      stateStore: stateStore,
      localAdapter: adapter,
      autoSync: autoSync,
      pushDebounce: const Duration(milliseconds: 10),
      pollInterval: const Duration(hours: 1),
    );
  }

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = await Directory.systemTemp.createTemp(
      'nexus_cloud_sync_provider_',
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    settingsProvider = SettingsProvider();
    settingsProvider.prefs = await SharedPreferences.getInstance();
    appsProvider = AppsProvider(settingsProvider: settingsProvider);
    await appsProvider.ready;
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

  test('restores a signed-in session and syncs on demand', () async {
    await createProvider();
    adapter.apps['com.example.one'] = testSharedApp('com.example.one');

    await provider.initialize();
    expect(provider.isSignedIn, isTrue);
    expect(provider.otherAccount, isFalse);
    expect(provider.status, CloudSyncStatus.synced);
    expect(server.requests, isEmpty);

    await provider.syncNow();
    expect(provider.status, CloudSyncStatus.synced);
    expect(provider.lastError, isNull);
    expect(server.hasRecord('app', 'com.example.one'), isTrue);
    expect(provider.lastSyncedAt, isNotNull);
    expect(provider.pendingAppCount, 0);
  });

  test(
    'erase cloud copy clears the cloud, signs out and keeps local data',
    () async {
      await createProvider();
      adapter.apps['com.example.one'] = testSharedApp('com.example.one');
      await provider.initialize();
      await provider.syncNow();
      expect(server.hasRecord('app', 'com.example.one'), isTrue);

      await provider.eraseCloudCopy();

      expect(server.records, isEmpty);
      expect(
        server.requests.where(
          (request) => request.url.path == '/rest/v1/rpc/nexus_erase_data',
        ),
        hasLength(1),
      );
      expect(
        server.requests.where(
          (request) => request.url.path == '/auth/v1/logout',
        ),
        hasLength(1),
      );
      expect(provider.isSignedIn, isFalse);
      expect(provider.status, CloudSyncStatus.signedOut);
      expect(provider.lastSyncedAt, isNull);
      expect((await stateStore.load()).ownerUserId, isNull);
      expect(adapter.apps.containsKey('com.example.one'), isTrue);
    },
  );

  test(
    'warns on a different account and uploads when keeping this device',
    () async {
      await createProvider(ownerUserId: 'user-1', sessionUserId: 'user-2');
      adapter.apps['com.example.local'] = testSharedApp('com.example.local');
      server.seed(
        kind: 'app',
        id: 'com.example.remote',
        payload: testSharedApp('com.example.remote'),
      );

      await provider.initialize();
      expect(provider.otherAccount, isTrue);
      expect(server.requests, isEmpty);
      expect(server.hasRecord('app', 'com.example.local'), isFalse);

      await provider.resolveOtherAccount(keepLocal: true);
      expect(provider.otherAccount, isFalse);
      expect(server.hasRecord('app', 'com.example.local'), isTrue);
      expect(server.hasRecord('app', 'com.example.remote'), isTrue);
      expect(adapter.apps.containsKey('com.example.remote'), isTrue);
      expect((await stateStore.load()).ownerUserId, 'user-2');
    },
  );

  test(
    'can replace local data with the account library on account mismatch',
    () async {
      await createProvider(ownerUserId: 'user-1', sessionUserId: 'user-2');
      adapter.apps['com.example.local'] = testSharedApp('com.example.local');
      server.seed(
        kind: 'app',
        id: 'com.example.remote',
        payload: testSharedApp('com.example.remote'),
      );

      await provider.initialize();
      expect(provider.otherAccount, isTrue);

      await provider.resolveOtherAccount(keepLocal: false);
      expect(provider.otherAccount, isFalse);
      expect(adapter.apps.keys.toSet(), {'com.example.remote'});
      expect(server.hasRecord('app', 'com.example.local'), isFalse);
      expect(server.hasRecord('app', 'com.example.remote'), isTrue);
      expect((await stateStore.load()).ownerUserId, 'user-2');
    },
  );

  test('sign out clears the session but keeps cloud and local data', () async {
    await createProvider();
    adapter.apps['com.example.one'] = testSharedApp('com.example.one');
    await provider.initialize();
    await provider.syncNow();

    await provider.signOutAllDevices();

    expect(provider.isSignedIn, isFalse);
    expect(provider.status, CloudSyncStatus.signedOut);
    expect(service.isSignedIn, isFalse);
    expect(server.hasRecord('app', 'com.example.one'), isTrue);
    expect(adapter.apps.containsKey('com.example.one'), isTrue);
    expect((await stateStore.load()).ownerUserId, 'user-1');
    expect(
      server.requests.where((request) => request.url.path == '/auth/v1/logout'),
      hasLength(1),
    );
  });

  test('auto sync runs at sign-in and after debounced local changes', () async {
    await createProvider(autoSync: true);
    adapter.apps['com.example.one'] = testSharedApp('com.example.one');

    await provider.initialize();
    await _waitFor(
      () =>
          provider.status == CloudSyncStatus.synced &&
          server.hasRecord('app', 'com.example.one'),
    );

    adapter.apps['com.example.one'] = testSharedApp(
      'com.example.one',
      pinned: true,
    );
    settingsProvider.notifySettingsChanged();
    await _waitFor(
      () =>
          server.hasRecord('app', 'com.example.one') &&
          server.record('app', 'com.example.one')!['payload']['pinned'] == true,
    );
    expect(provider.status, CloudSyncStatus.synced);
  });
}

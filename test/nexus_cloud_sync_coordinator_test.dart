import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/cloud/cloud.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';

import 'nexus_cloud_sync_test_support.dart';

void main() {
  final fixedNow = DateTime.utc(2026, 12, 27, 12);
  late FakeCloudServer server;
  late FakeSyncLocalAdapter adapter;
  late SyncMemoryStateStore store;
  late CloudSyncCoordinator coordinator;

  setUp(() {
    server = FakeCloudServer();
    adapter = FakeSyncLocalAdapter();
    store = SyncMemoryStateStore();
    coordinator = CloudSyncCoordinator(
      adapter: adapter,
      stateStore: store,
      client: SupabaseSyncClient(
        config: testCloudConfig,
        client: server.client,
        clock: () => fixedNow,
      ),
      clock: () => fixedNow,
    );
  });

  test(
    'pushes local changes and applies cloud changes on first sync',
    () async {
      adapter.apps['com.example.local'] = testSharedApp('com.example.local');
      adapter.settings['theme'] = 'dark';
      server.seed(
        kind: 'app',
        id: 'com.example.remote',
        payload: testSharedApp('com.example.remote'),
      );
      server.seed(kind: 'setting', id: 'themeColor', payload: 123);

      final result = await coordinator.sync(session: testCloudSession());

      expect(result.pushedCount, 2);
      expect(result.appliedCount, 2);
      expect(result.conflictCount, 0);
      expect(server.hasRecord('app', 'com.example.local'), isTrue);
      expect(server.record('app', 'com.example.local')!['payload'], {
        ...testSharedApp('com.example.local'),
      });
      expect(server.record('setting', 'theme')!['payload'], 'dark');
      expect(adapter.apps.containsKey('com.example.remote'), isTrue);
      expect(adapter.settings['themeColor'], 123);
      expect(result.state.apps['com.example.local']!.revision, 1);
      expect(result.state.apps['com.example.remote']!.revision, 1);
      expect(result.state.settings['theme']!.revision, 1);
      expect(result.state.settings['themeColor']!.revision, 1);
      expect(result.state.lastSyncedAt, fixedNow.toIso8601String());
      expect(result.state.ownerUserId, 'user-1');

      final second = await coordinator.sync(session: testCloudSession());
      expect(second.pushedCount, 0);
      expect(second.appliedCount, 0);
      expect(second.conflictCount, 0);
    },
  );

  test(
    'keeps both copies on a push conflict and resolves keep local',
    () async {
      adapter.apps['com.example.one'] = testSharedApp('com.example.one');
      await coordinator.sync(session: testCloudSession());

      server.mutate(
        kind: 'app',
        id: 'com.example.one',
        payload: testSharedApp('com.example.one', pinned: false)
          ..['url'] = 'https://example.com/remote',
      );
      adapter.apps['com.example.one'] = testSharedApp(
        'com.example.one',
        pinned: true,
      );

      final conflicted = await coordinator.sync(session: testCloudSession());
      expect(conflicted.conflictCount, 1);
      expect(conflicted.pushedCount, 0);
      final conflict = conflicted.state.conflicts.single;
      expect(conflict.kind, SyncRecordKind.app);
      expect(conflict.id, 'com.example.one');
      expect((conflict.localPayload as Map)['pinned'], isTrue);
      expect(
        (conflict.cloudPayload as Map)['url'],
        'https://example.com/remote',
      );
      expect(conflict.baseRevision, 1);
      expect(conflict.cloudRevision, 2);
      expect(adapter.apps['com.example.one']!['pinned'], isTrue);
      expect(conflicted.state.apps['com.example.one']!.revision, 1);
      expect(
        server.record('app', 'com.example.one')!['payload']['url'],
        'https://example.com/remote',
      );

      final resolved = await coordinator.resolveConflict(
        conflict: conflict,
        keepLocal: true,
      );
      expect(resolved.conflicts, isEmpty);
      expect(resolved.apps['com.example.one']!.revision, 2);

      final settled = await coordinator.sync(session: testCloudSession());
      expect(settled.conflictCount, 0);
      expect(settled.pushedCount, 1);
      expect(server.record('app', 'com.example.one')!['revision'], 3);
      expect(
        server.record('app', 'com.example.one')!['payload']['pinned'],
        true,
      );
      expect(adapter.apps['com.example.one']!['pinned'], isTrue);
    },
  );

  test('resolves keep cloud by applying the cloud copy locally', () async {
    adapter.apps['com.example.one'] = testSharedApp('com.example.one');
    await coordinator.sync(session: testCloudSession());
    server.mutate(
      kind: 'app',
      id: 'com.example.one',
      payload: testSharedApp('com.example.one')
        ..['url'] = 'https://example.com/remote',
    );
    adapter.apps['com.example.one'] = testSharedApp(
      'com.example.one',
      pinned: true,
    );

    final conflicted = await coordinator.sync(session: testCloudSession());
    final conflict = conflicted.state.conflicts.single;
    await coordinator.resolveConflict(conflict: conflict, keepLocal: false);
    expect(
      adapter.apps['com.example.one']!['url'],
      'https://example.com/remote',
    );
    final settled = await coordinator.sync(session: testCloudSession());
    expect(settled.conflictCount, 0);
    expect(settled.pushedCount, 0);
  });

  test(
    'propagates local deletions as tombstones and applies remote deletes',
    () async {
      adapter.apps['com.example.one'] = testSharedApp('com.example.one');
      adapter.apps['com.example.two'] = testSharedApp('com.example.two');
      await coordinator.sync(session: testCloudSession());

      adapter.apps.remove('com.example.one');
      server.mutate(
        kind: 'app',
        id: 'com.example.two',
        payload: null,
        deleted: true,
      );
      final result = await coordinator.sync(session: testCloudSession());

      expect(result.pushedCount, 1);
      expect(result.appliedCount, 1);
      final deleted = server.record('app', 'com.example.one')!;
      expect(deleted['deleted_at'], isNotNull);
      expect(deleted['payload'], isNull);
      expect(deleted['revision'], 2);
      expect(adapter.apps.containsKey('com.example.two'), isFalse);
      expect(result.state.apps['com.example.one']!.present, isFalse);
      expect(result.state.apps['com.example.two']!.present, isFalse);
    },
  );

  test('refuses to sync local data into a different account', () async {
    await store.save(SyncState(ownerUserId: 'user-1'));
    adapter.apps['com.example.one'] = testSharedApp('com.example.one');

    await expectLater(
      coordinator.sync(
        session: testCloudSession(userId: 'user-2', email: 'two@example.com'),
      ),
      throwsA(isA<CloudSyncAccountMismatchException>()),
    );
    expect(server.requests, isEmpty);
    expect(server.records, isEmpty);
  });
}

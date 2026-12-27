import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/nexus/cloud/cloud.dart';
import 'package:obtainium/nexus/cloud/cloud_account_page.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'nexus_cloud_sync_test_support.dart';

void _useTallView(WidgetTester tester) {
  tester.view.physicalSize = const Size(1200, 6000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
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

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>,
      ),
    );
  });

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = await Directory.systemTemp.createTemp('nexus_cloud_sync_page_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    settingsProvider = SettingsProvider();
    settingsProvider.prefs = await SharedPreferences.getInstance();
    appsProvider = AppsProvider(settingsProvider: settingsProvider);
    await appsProvider.ready;
    server = FakeCloudServer();
    adapter = FakeSyncLocalAdapter();
    stateStore = SyncMemoryStateStore(SyncState(ownerUserId: 'user-1'));
    service = CloudAccountService(
      config: testCloudConfig,
      client: server.client,
      sessionStore: MemoryCloudSessionStore(testCloudSession()),
    );
    provider = CloudSyncProvider(
      settingsProvider: settingsProvider,
      appsProvider: appsProvider,
      accountService: service,
      stateStore: stateStore,
      localAdapter: adapter,
      autoSync: false,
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

  testWidgets(
    'signed-in page matches FlowState controls and erases cloud copy',
    (tester) async {
      _useTallView(tester);
      adapter.apps['com.example.one'] = testSharedApp('com.example.one');
      await tester.pumpWidget(
        MaterialApp(home: CloudAccountPage(cloudSync: provider)),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(tr('cloudSignedInAs', args: ['user@example.com'])),
        findsOneWidget,
      );
      expect(find.text(tr('cloudSyncStatusReady')), findsOneWidget);
      expect(find.text(tr('syncNow')), findsOneWidget);
      expect(find.text(tr('cloudSyncSignOut')), findsOneWidget);
      expect(find.text(tr('cloudSyncEraseCloudCopy')), findsOneWidget);
      expect(find.text(tr('cloudSyncEraseHelp')), findsOneWidget);

      await tester.tap(find.text(tr('syncNow')));
      await tester.pumpAndSettle();
      expect(server.hasRecord('app', 'com.example.one'), isTrue);
      expect(
        find.text(
          tr('cloudSyncStatusSynced', args: [tr('cloudSyncSyncedJustNow')]),
        ),
        findsOneWidget,
      );

      await tester.tap(find.text(tr('cloudSyncEraseCloudCopy')));
      await tester.pumpAndSettle();
      expect(find.text(tr('cloudSyncEraseCloudCopyConfirm')), findsOneWidget);
      expect(server.hasRecord('app', 'com.example.one'), isTrue);

      await tester.tap(find.text(tr('cloudSyncEraseCloudCopyConfirm')));
      await tester.pumpAndSettle();
      expect(server.records, isEmpty);
      expect(find.text(tr('cloudSyncCloudCopyErased')), findsOneWidget);
      expect(find.text(tr('cloudSignInDescription')), findsOneWidget);
      expect(provider.isSignedIn, isFalse);
      expect(adapter.apps.containsKey('com.example.one'), isTrue);
    },
  );

  testWidgets('email code sign-in uses the controller and starts signed in', (
    tester,
  ) async {
    _useTallView(tester);
    provider.dispose();
    provider = CloudSyncProvider(
      settingsProvider: settingsProvider,
      appsProvider: appsProvider,
      accountService: CloudAccountService(
        config: testCloudConfig,
        client: server.client,
        sessionStore: MemoryCloudSessionStore(),
      ),
      stateStore: SyncMemoryStateStore(),
      localAdapter: adapter,
      autoSync: false,
    );
    await tester.pumpWidget(
      MaterialApp(home: CloudAccountPage(cloudSync: provider)),
    );
    await tester.pumpAndSettle();

    expect(find.text(tr('cloudSyncSignInTitle')), findsOneWidget);
    expect(find.text(tr('cloudSyncSignInOnlyAddsCopy')), findsOneWidget);
    await tester.enterText(
      find.widgetWithText(TextField, tr('cloudEmail')),
      'user@example.com',
    );
    await tester.tap(find.text(tr('cloudSendCode')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.widgetWithText(TextField, tr('cloudCode')),
      '123456',
    );
    await tester.tap(find.text(tr('cloudVerifyCode')));
    await tester.pumpAndSettle();

    expect(provider.isSignedIn, isTrue);
    expect(find.text(tr('cloudSyncSignedInTitle')), findsOneWidget);
    expect(
      find.text(tr('cloudSignedInAs', args: ['user@example.com'])),
      findsOneWidget,
    );
    expect(find.text(tr('cloudSyncStatusReady')), findsOneWidget);
    expect(find.text(tr('syncNow')), findsOneWidget);
  });

  testWidgets('other account warning blocks sync until the user chooses', (
    tester,
  ) async {
    _useTallView(tester);
    await stateStore.save(SyncState(ownerUserId: 'user-1'));
    final otherService = CloudAccountService(
      config: testCloudConfig,
      client: server.client,
      sessionStore: MemoryCloudSessionStore(
        testCloudSession(userId: 'user-2', email: 'two@example.com'),
      ),
    );
    provider.dispose();
    provider = CloudSyncProvider(
      settingsProvider: settingsProvider,
      appsProvider: appsProvider,
      accountService: otherService,
      stateStore: stateStore,
      localAdapter: adapter,
      autoSync: false,
    );
    adapter.apps['com.example.local'] = testSharedApp('com.example.local');
    server.seed(
      kind: 'app',
      id: 'com.example.remote',
      payload: testSharedApp('com.example.remote'),
    );

    await tester.pumpWidget(
      MaterialApp(home: CloudAccountPage(cloudSync: provider)),
    );
    await tester.pumpAndSettle();

    expect(find.text(tr('cloudSyncOtherAccount')), findsOneWidget);
    expect(find.text(tr('cloudSyncKeepDevice')), findsOneWidget);
    expect(find.text(tr('cloudSyncUseAccountLibrary')), findsOneWidget);
    expect(server.hasRecord('app', 'com.example.local'), isFalse);

    await tester.tap(find.text(tr('cloudSyncKeepDevice')));
    await tester.pumpAndSettle();
    expect(server.hasRecord('app', 'com.example.local'), isTrue);
    expect(find.text(tr('cloudSyncOtherAccount')), findsNothing);
  });
}

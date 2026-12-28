import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/nexus/social/social_feed_page.dart';
import 'package:obtainium/pages/home.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
  @override
  Map<String, AppInMemory> apps = {};

  @override
  bool loadingApps = false;

  @override
  final ValueNotifier<double?> refreshProgress = ValueNotifier<double?>(null);

  @override
  Iterable<AppInMemory> getAppValues() => apps.values;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 10; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  final translations =
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;

  late Directory tempDir;

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(translations),
    );
  });

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('nexus_home_social_feed_');
    await File(
      '${tempDir.path}${Platform.pathSeparator}nexus_social_feeds.json',
    ).writeAsString(jsonEncode({'version': 1, 'feeds': [], 'entries': []}));
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  testWidgets('home social feed button opens the feed and back returns', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);

    SharedPreferences.setMockInitialValues({
      'welcomeShown': true,
      'googleVerificationWarningShown': true,
      'tactileFeedbackEnabled': false,
      'checkOnStart': false,
    });

    const pathProviderChannel = MethodChannel(
      'plugins.flutter.io/path_provider',
    );
    const appLinksMessagesChannel = MethodChannel(
      'com.llfbandit.app_links/messages',
    );
    const appLinksEventsChannel = MethodChannel(
      'com.llfbandit.app_links/events',
    );
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    addTearDown(() {
      messenger.setMockMethodCallHandler(pathProviderChannel, null);
      messenger.setMockMethodCallHandler(appLinksMessagesChannel, null);
      messenger.setMockMethodCallHandler(appLinksEventsChannel, null);
    });
    messenger.setMockMethodCallHandler(
      pathProviderChannel,
      (_) async => tempDir.path,
    );
    messenger.setMockMethodCallHandler(
      appLinksMessagesChannel,
      (_) async => null,
    );
    messenger.setMockMethodCallHandler(
      appLinksEventsChannel,
      (_) async => null,
    );

    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    final appsProvider = _FakeAppsProvider();
    addTearDown(settings.dispose);
    addTearDown(appsProvider.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          ChangeNotifierProvider<AppsProvider>.value(value: appsProvider),
          Provider<SourceProvider>.value(value: SourceProvider()),
        ],
        child: const MaterialApp(home: HomePage()),
      ),
    );
    await _settle(tester);

    expect(find.text('Apps'), findsOneWidget);
    expect(find.byType(SocialFeedPage), findsNothing);
    expect(find.byType(FloatingActionButton), findsNWidgets(2));

    final feedButton = find.widgetWithText(FloatingActionButton, 'Social feed');
    expect(feedButton, findsOneWidget);
    await tester.tap(feedButton);
    await _settle(tester);

    expect(find.byType(SocialFeedPage), findsOneWidget);
    expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 0);
    expect(find.byType(FloatingActionButton), findsNothing);
    final backButton = find.byType(BackButton);
    expect(backButton, findsOneWidget);

    await tester.tap(backButton);
    await _settle(tester);

    expect(tester.widget<IndexedStack>(find.byType(IndexedStack)).index, 1);
    expect(find.text('Apps'), findsOneWidget);
    expect(find.widgetWithText(FloatingActionButton, 'Add'), findsOneWidget);
    expect(
      find.widgetWithText(FloatingActionButton, 'Social feed'),
      findsOneWidget,
    );
  });
}

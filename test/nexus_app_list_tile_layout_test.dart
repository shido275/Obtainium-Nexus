import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/app_list_tile.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/theme.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _FakeAppsProvider extends ChangeNotifier implements AppsProvider {
  _FakeAppsProvider(this.app, this.settingsProvider);

  final AppInMemory app;
  @override
  final SettingsProvider settingsProvider;

  @override
  Map<String, AppInMemory> get apps => {app.app.id: app};

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>,
      ),
    );
  });

  testWidgets('standard app rows keep long names and versions readable', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(360, 800);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({'tactileFeedbackEnabled': false});
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    addTearDown(settings.dispose);
    final app = AppInMemory(
      const App(
        id: 'app.organicmaps',
        url: 'https://github.com/organicmaps/organicmaps',
        author: 'Organic Maps',
        name: 'Organic Maps Offline Hike and Bike',
        installedVersion: '2026.11.18',
        latestVersion: '2026.12.20',
        apkUrls: [
          MapEntry('organicmaps.apk', 'https://example.com/organicmaps.apk'),
        ],
        preferredApkIndex: 0,
        additionalSettings: {},
      ),
      null,
      null,
      null,
    );
    final appsProvider = _FakeAppsProvider(app, settings);
    addTearDown(appsProvider.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          Provider<NotificationsProvider>(
            create: (_) => NotificationsProvider(),
          ),
        ],
        child: MaterialApp(
          theme: buildObtainiumTheme(
            ColorScheme.fromSeed(seedColor: obtainiumThemeColor),
            'Montserrat',
          ),
          home: Scaffold(
            body: ListView(
              padding: const EdgeInsets.all(12),
              children: [
                AppListRowCard(
                  child: AppListTile(
                    appInMemory: app,
                    settingsProvider: settings,
                    appsProvider: appsProvider,
                    multiSelected: false,
                    detailSelected: false,
                    autofocus: false,
                    onTap: () {},
                    onToggleSelected: () {},
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    expect(find.text('Organic Maps Offline Hike and Bike'), findsOneWidget);
    expect(find.text('By Organic Maps'), findsOneWidget);
    expect(find.text('2026.11.18 → 2026.12.20'), findsOneWidget);
    expect(find.byTooltip('Update'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('standard rows show the version below the author', (
    tester,
  ) async {
    SharedPreferences.setMockInitialValues({'tactileFeedbackEnabled': false});
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    addTearDown(settings.dispose);
    final app = AppInMemory(
      const App(
        id: 'org.example.reader',
        url: 'https://github.com/example/reader',
        author: 'Example',
        name: 'Reader',
        installedVersion: '1.0',
        latestVersion: '2.0',
        apkUrls: [MapEntry('reader.apk', 'https://example.com/reader.apk')],
        preferredApkIndex: 0,
        additionalSettings: {},
      ),
      null,
      null,
      null,
    );
    final appsProvider = _FakeAppsProvider(app, settings);
    addTearDown(appsProvider.dispose);

    await tester.pumpWidget(
      MultiProvider(
        providers: [
          ChangeNotifierProvider<SettingsProvider>.value(value: settings),
          Provider<NotificationsProvider>(
            create: (_) => NotificationsProvider(),
          ),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: AppListRowCard(
              child: AppListTile(
                appInMemory: app,
                settingsProvider: settings,
                appsProvider: appsProvider,
                multiSelected: false,
                detailSelected: false,
                autofocus: false,
                onTap: () {},
                onToggleSelected: () {},
              ),
            ),
          ),
        ),
      ),
    );
    await tester.pump();

    final authorY = tester.getTopLeft(find.text('By Example')).dy;
    final versionY = tester.getTopLeft(find.text('1.0 → 2.0')).dy;
    expect(versionY, greaterThan(authorY));
    expect(tester.takeException(), isNull);
  });
}

import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/nexus/community/community_links.dart';
import 'package:obtainium/nexus/sources/custom_source_definition.dart';
import 'package:obtainium/nexus/sources/custom_source_registry.dart';
import 'package:obtainium/nexus/sources/custom_source_store.dart';
import 'package:obtainium/providers/app_json_migration.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

Map<String, dynamic> _sampleDefinitionJson() => {
  'schemaVersion': 1,
  'id': 'example-github',
  'name': 'Example App',
  'author': 'Example Author',
  'version': 1,
  'urlPatterns': [r'^https://github\.com/example/app/?$'],
  'hosts': ['github.com', 'api.github.com'],
  'requestSteps': [
    {
      'method': 'GET',
      'urlTemplate': 'https://api.github.com/repos/example/app/releases/latest',
      'extractors': [
        {'name': 'version', 'type': 'jsonPath', 'expression': r'$.tag_name'},
        {
          'name': 'assets',
          'type': 'jsonPath',
          'expression': r'$.assets[*]',
          'multiple': true,
        },
      ],
    },
  ],
  'versionRule': {'from': 'variable', 'variable': 'version'},
  'assetExtraction': {
    'variables': ['assets'],
    'urlField': 'browser_download_url',
    'nameField': 'name',
  },
  'assetFilters': [
    {'format': 'apk'},
  ],
};

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory tempDir;

  setUp(() async {
    SharedPreferences.setMockInitialValues(<String, Object>{});
    tempDir = await Directory.systemTemp.createTemp('nexus_export_import_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => tempDir.path,
        );
    CustomSourceRegistry.instance.clear();
    CustomSourceRegistry.instance.setIncludeInExports(false);
  });

  tearDown(() async {
    CustomSourceRegistry.instance.clear();
    CustomSourceRegistry.instance.setIncludeInExports(false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  Future<(SettingsProvider, AppsProvider)> newProvider() async {
    final settingsProvider = SettingsProvider();
    settingsProvider.prefs = await SharedPreferences.getInstance();
    final appsProvider = AppsProvider(settingsProvider: settingsProvider);
    await appsProvider.ready;
    return (settingsProvider, appsProvider);
  }

  App sampleApp({
    String id = 'com.example.nexus',
    String installedVersion = '1.0.0',
    Map<String, dynamic> settings = const {},
  }) => App(
    id: id,
    url: 'https://github.com/example/app',
    author: 'Example Author',
    name: 'Example App',
    installedVersion: installedVersion,
    latestVersion: '2.0.0',
    apkUrls: const [
      MapEntry('Example.App.2.0.0.apk', 'https://example.com/app.apk'),
    ],
    preferredApkIndex: 0,
    additionalSettings: {
      'versionDetection': true,
      'github-creds': 'token-secret',
      ...settings,
    },
    pinned: true,
    categories: const ['tools'],
    skippedVersion: '1.5.0',
    overrideSource: null,
    lastUpdateCheck: DateTime.fromMicrosecondsSinceEpoch(1700000000000000),
    releaseDate: DateTime.fromMicrosecondsSinceEpoch(1690000000000000),
    changeLog: 'Notes',
    releaseUrl: 'https://example.com/release',
  );

  test('Nexus export keeps the upstream schema and strips secrets', () async {
    final (settingsProvider, appsProvider) = await newProvider();
    final app = sampleApp();
    await appsProvider.saveApps(
      [app],
      onlyIfExists: false,
      attemptToCorrectInstallStatus: false,
    );
    await settingsProvider.prefs!.setString('github-creds', 'global-secret');
    await settingsProvider.prefs!.setBool('checkOnStart', true);

    final level0 = appsProvider.generateExportJSON(overrideExportSettings: 0);
    expect(level0['schemaVersion'], currentExportSchemaVersion);
    expect(level0['exportedAt'], isA<String>());
    expect(level0['appVersion'], isA<String>());
    expect(level0['settings'], isNull);
    final appJson = (level0['apps'] as List).single as Map<String, dynamic>;
    for (final key in [
      'id',
      'url',
      'author',
      'name',
      'installedVersion',
      'latestVersion',
      'packageFormat',
      'apkUrls',
      'otherAssetUrls',
      'preferredApkIndex',
      'additionalSettings',
      'lastUpdateCheck',
      'pinned',
      'disabled',
      'categories',
      'releaseDate',
      'changeLog',
      'releaseUrl',
      'overrideSource',
      'allowIdChange',
      'pendingRepoRenameUrl',
      'apkSizeBytes',
      'latestVersionChangedAt',
      'consecutiveFailedChecks',
      'isArchived',
      'newerReleasesFilteredOut',
      'updateHealthEnabled',
      'updateHealthDismissedVersion',
      'skippedVersion',
    ]) {
      expect(appJson.containsKey(key), isTrue, reason: 'missing $key');
    }
    expect(appJson['apkUrls'], isA<String>());
    expect(appJson['additionalSettings'], isA<String>());
    final appSettings =
        jsonDecode(appJson['additionalSettings'] as String)
            as Map<String, dynamic>;
    expect(appSettings.containsKey('github-creds'), isFalse);
    expect(appSettings['versionDetection'], isTrue);
    expect(appJson['pinned'], isTrue);
    expect(appJson['categories'], ['tools']);
    expect(appJson['skippedVersion'], '1.5.0');

    final level1 = appsProvider.generateExportJSON(overrideExportSettings: 1);
    final level1Settings = level1['settings'] as Map<String, dynamic>;
    expect(level1Settings['checkOnStart'], isTrue);
    expect(level1Settings.containsKey('github-creds'), isFalse);

    final level2 = appsProvider.generateExportJSON(overrideExportSettings: 2);
    final level2Settings = level2['settings'] as Map<String, dynamic>;
    expect(level2Settings['github-creds'], 'global-secret');
    final level2App = (level2['apps'] as List).single as Map<String, dynamic>;
    final level2AppSettings =
        jsonDecode(level2App['additionalSettings'] as String)
            as Map<String, dynamic>;
    expect(level2AppSettings['github-creds'], 'token-secret');
  });

  test('upstream export imports into Nexus with apps and settings', () async {
    final (settingsProvider, appsProvider) = await newProvider();
    final upstreamApp = sampleApp(
      id: 'com.example.upstream',
      settings: const {'trackOnly': true},
    ).toJson();
    upstreamApp.remove('packageFormat');
    final upstreamExport = {
      'schemaVersion': 2,
      'exportedAt': '2026-12-26T00:00:00.000Z',
      'appVersion': '1.7.6',
      'apps': [upstreamApp],
      'settings': {
        'checkOnStart': false,
        'exportSettings': 1,
        'github-creds': 'imported-secret',
      },
    };

    final result = await appsProvider.import(jsonEncode(upstreamExport));
    expect(result.key.single.id, 'com.example.upstream');
    expect(result.key.single.packageFormat, PackageFormat.apk);
    expect(result.value, isTrue);
    final imported = appsProvider.apps['com.example.upstream']!.app;
    expect(imported.name, 'Example App');
    expect(imported.pinned, isTrue);
    expect(imported.categories, ['tools']);
    expect(imported.skippedVersion, '1.5.0');
    expect(imported.additionalSettings['trackOnly'], isTrue);
    expect(settingsProvider.checkOnStart, isFalse);
    expect(
      settingsProvider.prefs!.getString('github-creds'),
      'imported-secret',
    );

    final reExport = appsProvider.generateExportJSON(overrideExportSettings: 1);
    final reExportedApp =
        (reExport['apps'] as List).single as Map<String, dynamic>;
    final decoded = appFromStoredJson(reExportedApp);
    expect(decoded.id, 'com.example.upstream');
    expect(decoded.url, 'https://github.com/example/app');
    expect(decoded.pinned, isTrue);
    expect(decoded.categories, ['tools']);
    expect(decoded.skippedVersion, '1.5.0');
    final reExportedSettings =
        jsonDecode(reExportedApp['additionalSettings'] as String)
            as Map<String, dynamic>;
    expect(reExportedSettings.containsKey('github-creds'), isFalse);
  });

  test('Nexus export round-trips into a fresh provider', () async {
    final (_, sourceProvider) = await newProvider();
    final app = sampleApp(id: 'com.example.roundtrip');
    await sourceProvider.saveApps(
      [app],
      onlyIfExists: false,
      attemptToCorrectInstallStatus: false,
    );
    final exportJson = sourceProvider.generateExportJSON(
      overrideExportSettings: 0,
    );

    final (_, targetProvider) = await newProvider();
    final result = await targetProvider.import(jsonEncode(exportJson));
    expect(result.key.single.id, 'com.example.roundtrip');
    final restored = targetProvider.apps['com.example.roundtrip']!.app;
    expect(restored.url, app.url);
    expect(restored.author, app.author);
    expect(restored.name, app.name);
    expect(restored.latestVersion, app.latestVersion);
    expect(restored.preferredApkIndex, app.preferredApkIndex);
    expect(restored.pinned, app.pinned);
    expect(restored.categories, app.categories);
    expect(restored.skippedVersion, app.skippedVersion);
    expect(restored.changeLog, app.changeLog);
    expect(restored.releaseUrl, app.releaseUrl);
    expect(restored.additionalSettings['versionDetection'], isTrue);
    expect(restored.additionalSettings.containsKey('github-creds'), isFalse);
  });

  test(
    'custom sources export field is optional and ignored by old data',
    () async {
      final (_, appsProvider) = await newProvider();
      await appsProvider.saveApps(
        [sampleApp(id: 'com.example.one')],
        onlyIfExists: false,
        attemptToCorrectInstallStatus: false,
      );
      final definition = CustomSourceDefinition.fromJson(
        _sampleDefinitionJson(),
      );
      CustomSourceRegistry.instance.registerDefinition(definition);
      CustomSourceRegistry.instance.setIncludeInExports(false);
      final withoutField = appsProvider.generateExportJSON();
      expect(withoutField.containsKey('customSources'), isFalse);

      CustomSourceRegistry.instance.setIncludeInExports(true);
      final withField = appsProvider.generateExportJSON();
      final customSources = withField['customSources'] as List;
      expect(customSources, hasLength(1));
      expect((customSources.single as Map)['id'], 'example-github');

      final store = CustomSourceStore(directory: tempDir);
      await store.setSyncCustomSources(true);
      CustomSourceRegistry.instance.setIncludeInExports(true);
      final (_, secondProvider) = await newProvider();
      final result = await secondProvider.import(jsonEncode(withField));
      expect(result.key.single.id, 'com.example.one');
      final stored = await CustomSourceStore(directory: tempDir).list();
      expect(stored.map((source) => source.definition.id), ['example-github']);
      expect(CustomSourceRegistry.instance.byId('example-github'), isNotNull);
    },
  );

  test('crowdsourced config links keep the upstream redirect shape', () {
    final app = sampleApp();
    final link = buildCrowdsourcedConfigShareLink(app);
    expect(
      link.startsWith(
        'https://apps.obtainium.imranr.dev/redirect?r=obtainium://app/',
      ),
      isTrue,
    );
    final encoded = link.split('obtainium://app/').last;
    final payload = jsonDecode(Uri.decodeComponent(encoded)) as Map;
    expect(payload['id'], app.id);
    expect(payload['url'], app.url);
    expect(payload['author'], app.author);
    expect(payload['name'], app.name);
    expect(payload['preferredApkIndex'], app.preferredApkIndex);
    expect(payload['overrideSource'], app.overrideSource);
    final settings = jsonDecode(payload['additionalSettings'] as String) as Map;
    expect(settings['versionDetection'], isTrue);
  });
}

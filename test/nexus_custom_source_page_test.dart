import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/nexus/sources/custom_source_definition.dart';
import 'package:obtainium/nexus/sources/custom_source_registry.dart';
import 'package:obtainium/nexus/sources/custom_source_store.dart';
import 'package:obtainium/nexus/sources/custom_source_tester.dart';
import 'package:obtainium/nexus/sources/custom_sources_page.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const Map<String, String> _uiStrings = {
  'customSources': 'Custom sources',
  'customSourceAdd': 'Add custom source',
  'customSourceEdit': 'Edit custom source',
  'customSourceSaved': 'Saved custom source "{}".',
  'customSourceDeleted': 'Deleted custom source "{}".',
  'customSourceWarning':
      'Custom sources can request data from the hosts you allow. Review every definition before you enable it. A clean test is not proof of safety.',
  'customSourceSafetyNote':
      'Custom sources cannot run scripts or shell commands. They only contact hosts on their allow-list, block local and private network addresses by default, and apply time and size limits.',
  'customSourceImportFile': 'Import from file',
  'customSourceImportUrl': 'Import from URL',
  'customSourceImportLink': 'Import from link',
  'customSourceExportAll': 'Export all',
  'customSourceImportFileTitle': 'Choose a custom source file',
  'customSourceImportUrlTitle': 'Import custom source from URL',
  'customSourceImportLinkTitle': 'Import custom source from link',
  'customSourceUrlLabel': 'Definition URL',
  'customSourceUrlHelp':
      'The URL must return a custom source definition or export as JSON over http or https.',
  'customSourceLinkLabel': 'Custom source link',
  'customSourceLinkHelp': 'Paste an obtainiumnexus://custom-source link.',
  'customSourceFieldRequired': 'This field is required.',
  'customSourceImported': 'Imported custom sources: {}',
  'customSourceSync': 'Include custom sources in sync',
  'customSourceSyncHelp':
      'When on, enabled custom source definitions are included in encrypted sync. This is off by default.',
  'customSourceSyncFailed': 'The sync setting could not be saved.',
  'customSourcesInstalled': 'Installed custom sources ({})',
  'customSourcesEmpty':
      'No custom sources yet. Add a definition or import one.',
  'customSourceLoadFailed': 'Could not load custom sources: {}',
  'customSourceReload': 'Reload',
  'customSourceHostsLabel': 'Allowed hosts',
  'customSourcePatternsLabel': 'URL patterns',
  'customSourceTest': 'Test',
  'customSourceEditAction': 'Edit',
  'customSourceClone': 'Clone',
  'customSourceCopyLink': 'Copy link',
  'customSourceCopyJson': 'Copy JSON',
  'customSourceShareJson': 'Share JSON',
  'customSourceDeleteTitle': 'Delete custom source?',
  'customSourceDeleteConfirm':
      'Delete "{}"? Apps that use it will stop updating until you add the source again.',
  'customSourceCloned': 'Cloned "{}". The copy is disabled by default.',
  'customSourcePrivateHostWarning':
      'This source allows private or local network hosts. Enable it only if you trust where it points.',
  'customSourcePrivateHostHint':
      'Local and private network hosts are blocked unless the definition explicitly allows them. Asset links on hosts outside the allow-list are skipped.',
  'customSourceEditorHelp':
      'Edit the definition as JSON. The source ID, URL patterns, hosts, request steps and version rule are required.',
  'customSourceEditorTemplateNote':
      'A sample definition is filled in. Replace the values with your own before saving.',
  'customSourceIdChangeNotAllowed':
      'The source ID cannot be changed while editing. Clone the source to copy it under a new ID.',
  'customSourceDefinitionJson': 'Definition JSON',
  'customSourceValidate': 'Validate',
  'customSourceValid': 'The definition is valid.',
  'customSourceTestTitle': 'Test custom source',
  'customSourceTestIntro':
      'Sample check for "{}". This only runs a check and does not install anything.',
  'customSourceTestWarning':
      'The test runs a check only and does not install anything. A passed test does not prove the source is safe.',
  'customSourceSampleUrl': 'Sample URL',
  'customSourceSampleUrlHint': 'https://example.com/app',
  'customSourceSampleUrlRequired': 'Enter a sample URL to test.',
  'customSourceRunTest': 'Run test',
  'customSourceTestSuccess': 'Test passed',
  'customSourceTestFailed': 'Test failed',
  'customSourceResultVersion': 'Version',
  'customSourceResultName': 'App name',
  'customSourceResultAuthor': 'Author',
  'customSourceResultReleaseDate': 'Release date',
  'customSourceResultReleaseUrl': 'Release page',
  'customSourceResultAssets': 'Assets found: {}',
  'customSourceResultNoAssets': 'No matching assets',
  'customSourceResultMoreAssets': '+{} more',
  'customSourceResultErrorCode': 'Error code',
};

Map<String, dynamic> _definitionJson({
  String id = 'page-test',
  String name = 'Page Test',
  bool allowPrivateHosts = false,
}) => {
  'schemaVersion': 1,
  'id': id,
  'name': name,
  'author': 'Tester',
  'version': 1,
  'urlPatterns': [r'^https://example\.com/.+'],
  'hosts': ['example.com'],
  if (allowPrivateHosts) 'allowPrivateHosts': true,
  'notes': 'Test source',
  'requestSteps': [
    {
      'method': 'GET',
      'urlTemplate': '{url}',
      'extractors': [
        {
          'name': 'version',
          'type': 'regex',
          'expression': r'Version ([0-9.]+)',
          'group': 1,
        },
        {
          'name': 'apk',
          'type': 'regex',
          'expression': r'https://example\.com/[^"]+\.apk',
        },
      ],
    },
  ],
  'versionRule': {'from': 'variable', 'variable': 'version'},
  'assetExtraction': {
    'variables': ['apk'],
  },
};

Future<void> _tap(WidgetTester tester, Finder finder) async {
  await tester.tap(finder);
}

Future<T?> _real<T>(WidgetTester tester, Future<T> Function() action) async {
  return tester.runAsync(action);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 15)),
    );
    await tester.pump(const Duration(milliseconds: 200));
  }
}

Future<SettingsProvider> _pumpPage(
  WidgetTester tester,
  CustomSourceStore store, {
  CustomSourceTester? pageTester,
}) async {
  tester.view.physicalSize = const Size(1200, 3000);
  tester.view.devicePixelRatio = 1.0;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
  SharedPreferences.setMockInitialValues({'tactileFeedbackEnabled': false});
  final settings = SettingsProvider()
    ..prefs = await SharedPreferences.getInstance();
  addTearDown(settings.dispose);
  addTearDown(CustomSourceRegistry.instance.clear);
  await tester.pumpWidget(
    ChangeNotifierProvider<SettingsProvider>.value(
      value: settings,
      child: MaterialApp(
        home: CustomSourcesPage(store: store, tester: pageTester),
      ),
    ),
  );
  await _settle(tester);
  return settings;
}

void main() {
  final translations =
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;
  translations.addAll(_uiStrings);

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(translations),
    );
  });

  late Directory tempDir;
  late CustomSourceStore store;

  setUp(() async {
    CustomSourceRegistry.instance.clear();
    tempDir = await Directory.systemTemp.createTemp('nexus_custom_sources_');
    store = CustomSourceStore.memory();
  });

  tearDown(() async {
    CustomSourceRegistry.instance.clear();
    if (await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  });

  test('template JSON is a valid definition', () {
    final definition = CustomSourceDefinition.decode(customSourceTemplateJson);
    expect(definition.id, 'my-custom-source');
    expect(definition.hosts, ['example.com']);
    expect(definition.requestSteps, isNotEmpty);
    expect(definition.versionRule.variable, 'version');
  });

  testWidgets('shows the empty state and adds a source from the editor', (
    tester,
  ) async {
    await _pumpPage(tester, store);
    expect(find.text('Custom sources'), findsOneWidget);
    expect(
      find.text('No custom sources yet. Add a definition or import one.'),
      findsOneWidget,
    );

    await _tap(tester, find.text('Add custom source'));
    await _settle(tester);
    expect(find.text('Definition JSON'), findsOneWidget);

    await tester.enterText(
      find.byType(TextField),
      const JsonEncoder.withIndent('  ').convert(_definitionJson()),
    );
    await _tap(tester, find.text('Validate'));
    await _settle(tester);
    expect(find.text('The definition is valid.'), findsOneWidget);

    await _tap(tester, find.text('Save'));
    await _settle(tester);

    expect(find.text('Page Test'), findsOneWidget);
    final sources = await store.list();
    expect(sources, hasLength(1));
    expect(sources.single.definition.id, 'page-test');
    expect(sources.single.enabled, isTrue);
    expect(CustomSourceRegistry.instance.byId('page-test'), isNotNull);
  });

  testWidgets('invalid JSON shows an error and is not saved', (tester) async {
    await _pumpPage(tester, store);
    await _tap(tester, find.text('Add custom source'));
    await _settle(tester);

    await tester.enterText(find.byType(TextField), '{ not valid json');
    await _tap(tester, find.text('Save'));
    await _settle(tester);

    expect(find.text('Definition JSON'), findsOneWidget);
    expect(find.textContaining('Invalid JSON'), findsOneWidget);
    expect(await _real(tester, store.list), isEmpty);
  });

  testWidgets('editing rejects a changed source ID', (tester) async {
    final existing = (await _real(
      tester,
      () => store.add(CustomSourceDefinition.fromJson(_definitionJson())),
    ))!;
    await _pumpPage(tester, store);
    expect(find.text('Page Test'), findsOneWidget);

    await _tap(
      tester,
      find.descendant(
        of: find.byKey(const ValueKey('custom-source-page-test')),
        matching: find.text('Edit'),
      ),
    );
    await _settle(tester);
    final renamed = _definitionJson(id: 'renamed-source', name: 'Renamed');
    await tester.enterText(
      find.byType(TextField),
      const JsonEncoder.withIndent('  ').convert(renamed),
    );
    await _tap(tester, find.text('Save'));
    await _settle(tester);

    expect(find.textContaining('source ID cannot be changed'), findsOneWidget);
    final stored = await _real(tester, () => store.get(existing.definition.id));
    expect(stored, isNotNull);
    expect(stored!.definition.name, 'Page Test');
    expect(await _real(tester, () => store.get('renamed-source')), isNull);
  });

  testWidgets('toggles enabled state and deletes with confirmation', (
    tester,
  ) async {
    await _real(
      tester,
      () => store.add(
        CustomSourceDefinition.fromJson(
          _definitionJson(id: 'seed-source', name: 'Seed Source'),
        ),
      ),
    );
    await _pumpPage(tester, store);
    expect(CustomSourceRegistry.instance.byId('seed-source'), isNotNull);

    final card = find.byKey(const ValueKey('custom-source-seed-source'));
    await _tap(
      tester,
      find.descendant(of: card, matching: find.byType(Switch)),
    );
    await _settle(tester);
    expect((await _real(tester, store.list))!.single.enabled, isFalse);
    expect(CustomSourceRegistry.instance.byId('seed-source'), isNull);

    await _tap(
      tester,
      find.descendant(of: card, matching: find.text('Delete')),
    );
    await _settle(tester);
    expect(find.text('Delete custom source?'), findsOneWidget);

    await _tap(
      tester,
      find.descendant(
        of: find.byType(AlertDialog),
        matching: find.text('Delete'),
      ),
    );
    await _settle(tester);

    expect(await _real(tester, store.list), isEmpty);
    expect(
      find.text('No custom sources yet. Add a definition or import one.'),
      findsOneWidget,
    );
  });

  testWidgets('test dialog runs the injected tester and shows results', (
    tester,
  ) async {
    await _real(
      tester,
      () => store.add(
        CustomSourceDefinition.fromJson(
          _definitionJson(allowPrivateHosts: true),
        ),
      ),
    );
    Future<CustomSourceTestResult> fakeTester(
      CustomSourceDefinition definition,
      String sampleUrl,
    ) async {
      if (sampleUrl.contains('bad')) {
        return const CustomSourceTestResult(
          ok: false,
          errorCode: 'httpError',
          errorMessage: 'Server returned 500',
        );
      }
      return CustomSourceTestResult(
        ok: true,
        version: '1.2.3',
        appName: 'Example App',
        author: 'Example Author',
        assets: const [
          CustomAssetCandidate(
            url: 'https://example.com/app.apk',
            name: 'app.apk',
          ),
        ],
        releaseDate: DateTime.utc(2025, 5, 1),
        releaseUrl: 'https://example.com/release',
      );
    }

    await _pumpPage(tester, store, pageTester: fakeTester);
    final card = find.byKey(const ValueKey('custom-source-page-test'));
    await _tap(tester, find.descendant(of: card, matching: find.text('Test')));
    await _settle(tester);
    expect(find.text('Test custom source'), findsOneWidget);

    final dialog = find.byType(AlertDialog);
    expect(
      find.descendant(
        of: dialog,
        matching: find.text(
          'This source allows private or local network hosts. Enable it only if you trust where it points.',
        ),
      ),
      findsOneWidget,
    );

    final urlField = find.descendant(
      of: dialog,
      matching: find.byType(TextField),
    );
    await _tap(tester, find.text('Run test'));
    await _settle(tester);
    expect(
      find.descendant(
        of: dialog,
        matching: find.text('Enter a sample URL to test.'),
      ),
      findsOneWidget,
    );

    await tester.enterText(urlField, 'https://example.com/app');
    await _tap(tester, find.text('Run test'));
    await _settle(tester);
    expect(
      find.descendant(of: dialog, matching: find.text('Test passed')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('1.2.3')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('Example App')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('app.apk')),
      findsOneWidget,
    );

    await tester.enterText(urlField, 'https://example.com/bad');
    await _tap(tester, find.text('Run test'));
    await _settle(tester);
    expect(
      find.descendant(of: dialog, matching: find.text('Test failed')),
      findsOneWidget,
    );
    expect(
      find.descendant(
        of: dialog,
        matching: find.textContaining('Server returned 500'),
      ),
      findsOneWidget,
    );
    expect(
      find.descendant(of: dialog, matching: find.textContaining('httpError')),
      findsOneWidget,
    );
  });

  testWidgets('sync toggle persists through the store', (tester) async {
    await _pumpPage(tester, store);
    expect(store.syncCustomSources, isFalse);

    await _tap(tester, find.byType(Switch));
    await _settle(tester);

    expect(store.syncCustomSources, isTrue);
  });
}

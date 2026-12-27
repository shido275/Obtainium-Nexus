import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obtainium/nexus/sources/custom_source_definition.dart';
import 'package:obtainium/nexus/sources/custom_source_errors.dart';
import 'package:obtainium/nexus/sources/custom_source_safety.dart';
import 'package:obtainium/nexus/sources/custom_source_store.dart';

Map<String, dynamic> _definitionJson(String id, {String? name}) => {
  'schemaVersion': 1,
  'id': id,
  'name': name ?? 'Source $id',
  'author': 'Author',
  'version': 1,
  'urlPatterns': ['^https://example\\.com/$id'],
  'hosts': ['example.com'],
  'requestSteps': [
    {'method': 'GET', 'urlTemplate': '{url}'},
  ],
  'versionRule': {'from': 'url', 'regex': r'app-([0-9.]+)\.apk$', 'group': 1},
  'assetExtraction': {
    'variables': ['url'],
  },
  'assetFilters': [
    {'format': 'apk'},
  ],
};

CustomSourceDefinition _definition(String id, {String? name}) =>
    CustomSourceDefinition.fromJson(_definitionJson(id, name: name));

Matcher _storeError([String? message]) => throwsA(
  isA<CustomSourceStoreException>().having(
    (e) => e.message,
    'message',
    message == null ? anything : contains(message),
  ),
);

void main() {
  final translations =
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(translations),
    );
  });

  late Directory dir;
  var tick = 0;
  DateTime clock() => DateTime.utc(2026, 1, 1).add(Duration(minutes: tick++));

  setUp(() async {
    tick = 0;
    dir = await Directory.systemTemp.createTemp('nexus_cs_store_');
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  CustomSourceStore newStore() =>
      CustomSourceStore(directory: dir, clock: clock);

  group('CustomSourceStore CRUD and persistence', () {
    test('stores, lists, persists and reloads definitions', () async {
      final store = newStore();
      expect(await store.list(), isEmpty);
      expect(await store.get('missing'), isNull);
      final added = await store.add(_definition('alpha'));
      expect(added.enabled, isTrue);
      expect(added.definition.id, 'alpha');
      expect(added.createdAt, DateTime.utc(2026, 1, 1));
      expect(added.updatedAt, DateTime.utc(2026, 1, 1));
      await store.add(_definition('beta'));
      expect((await store.list()).map((e) => e.definition.id), [
        'alpha',
        'beta',
      ]);
      expect(await File(store.filePath).exists(), isTrue);
      final raw =
          jsonDecode(await File(store.filePath).readAsString())
              as Map<String, dynamic>;
      expect(raw['schemaVersion'], 1);
      expect(raw['syncCustomSources'], isFalse);
      expect(raw['sources'], hasLength(2));

      final reloaded = newStore();
      final list = await reloaded.list();
      expect(list.map((e) => e.definition.id), ['alpha', 'beta']);
      expect(list.first.definition.toJson(), added.definition.toJson());
      expect(list.first.enabled, isTrue);
      expect(list.first.createdAt, DateTime.utc(2026, 1, 1));
      expect(reloaded.syncCustomSources, isFalse);

      await expectLater(
        store.add(_definition('alpha')),
        _storeError('already exists'),
      );
    });

    test('updates, toggles and deletes definitions', () async {
      final store = newStore();
      await store.add(_definition('alpha', name: 'Alpha'));
      tick = 10;
      final updated = await store.update(
        _definition('alpha', name: 'Alpha Renamed').copyWith(version: 2),
      );
      expect(updated.definition.name, 'Alpha Renamed');
      expect(updated.definition.version, 2);
      expect(updated.createdAt, DateTime.utc(2026, 1, 1));
      expect(updated.updatedAt, DateTime.utc(2026, 1, 1, 0, 10));
      expect(updated.enabled, isTrue);

      final disabled = await store.setEnabled('alpha', false);
      expect(disabled.enabled, isFalse);
      expect(disabled.createdAt, updated.createdAt);
      final reloaded = newStore();
      expect((await reloaded.get('alpha'))!.enabled, isFalse);
      expect((await reloaded.get('alpha'))!.definition.name, 'Alpha Renamed');

      await store.delete('alpha');
      expect(await store.list(), isEmpty);
      expect(await newStore().list(), isEmpty);

      await expectLater(
        store.update(_definition('missing')),
        _storeError('No custom source with id "missing"'),
      );
      await expectLater(
        store.setEnabled('missing', true),
        _storeError('No custom source with id "missing"'),
      );
      await expectLater(
        store.delete('missing'),
        _storeError('No custom source with id "missing"'),
      );
    });

    test('clones with unique IDs, copy names and disabled state', () async {
      final store = newStore();
      await store.add(_definition('alpha', name: 'Alpha'));
      final first = await store.clone('alpha');
      expect(first.definition.id, 'alpha-copy');
      expect(first.definition.name, 'Alpha copy');
      expect(first.enabled, isFalse);
      expect(first.definition.hosts, ['example.com']);
      final second = await store.clone('alpha');
      expect(second.definition.id, 'alpha-copy-2');
      final custom = await store.clone(
        'alpha',
        newId: 'custom-clone',
        newName: 'Custom Clone',
      );
      expect(custom.definition.id, 'custom-clone');
      expect(custom.definition.name, 'Custom Clone');
      await expectLater(
        store.clone('alpha', newId: 'alpha-copy'),
        _storeError('already exists'),
      );
      await expectLater(
        store.clone('missing'),
        _storeError('No custom source with id "missing"'),
      );
      await expectLater(
        store.clone('alpha', newId: 'Bad Id'),
        throwsA(isA<CustomSourceDefinitionException>()),
      );
      final longId = 'a' * 64;
      await store.add(_definition(longId, name: 'Long'));
      final longClone = await store.clone(longId);
      expect(longClone.definition.id.length, lessThanOrEqualTo(64));
      expect(longClone.definition.id, endsWith('-copy'));
    });

    test('serializes concurrent operations without losing writes', () async {
      final store = newStore();
      await Future.wait([
        for (var i = 0; i < 10; i++) store.add(_definition('source-$i')),
      ]);
      expect(await store.list(), hasLength(10));
      final reloaded = await newStore().list();
      expect(reloaded, hasLength(10));
      expect(reloaded.map((e) => e.definition.id).toSet(), {
        for (var i = 0; i < 10; i++) 'source-$i',
      });
    });
  });

  group('CustomSourceStore import and export', () {
    test('imports a single definition, list and export bundle', () async {
      final store = newStore();
      final single = await store.importJson(
        jsonEncode(_definitionJson('single')),
      );
      expect(single.single.definition.id, 'single');

      final list = await store.importJson(
        jsonEncode([_definitionJson('list-a'), _definitionJson('list-b')]),
      );
      expect(list.map((e) => e.definition.id), ['list-a', 'list-b']);

      final bundleJson = await store.exportJson();
      final bundle = jsonDecode(bundleJson) as Map<String, dynamic>;
      expect(bundle['kind'], CustomSourceStore.exportKind);
      expect(bundle['schemaVersion'], 1);
      expect(bundle['sources'], hasLength(3));

      final other = CustomSourceStore(
        directory: Directory('${dir.path}${Platform.pathSeparator}other'),
        clock: clock,
      );
      final imported = await other.importJson(bundleJson);
      expect(imported, hasLength(3));
      expect((await other.list()).map((e) => e.definition.id), [
        'single',
        'list-a',
        'list-b',
      ]);
    });

    test(
      'rejects duplicates atomically and overwrites when requested',
      () async {
        final store = newStore();
        await store.add(_definition('alpha', name: 'Alpha'));
        await store.setEnabled('alpha', false);

        final bundle = jsonEncode({
          'kind': CustomSourceStore.exportKind,
          'schemaVersion': 1,
          'sources': [
            _definitionJson('alpha', name: 'Alpha New'),
            _definitionJson('gamma'),
          ],
        });
        await expectLater(
          store.importJson(bundle),
          _storeError('already exists'),
        );
        expect((await store.list()).map((e) => e.definition.id), ['alpha']);
        expect((await store.get('alpha'))!.definition.name, 'Alpha');

        final overwritten = await store.importJson(
          bundle,
          overwriteExisting: true,
        );
        expect(overwritten.map((e) => e.definition.id), ['alpha', 'gamma']);
        final alpha = await store.get('alpha');
        expect(alpha!.definition.name, 'Alpha New');
        expect(alpha.enabled, isFalse);
        expect((await store.list()).map((e) => e.definition.id), [
          'alpha',
          'gamma',
        ]);
      },
    );

    test('rejects malformed, unsupported and duplicate imports', () async {
      final store = newStore();
      await expectLater(
        store.importJson('{bad'),
        _storeError('Invalid custom source JSON'),
      );
      await expectLater(
        store.importJson('{"foo": 1}'),
        throwsA(isA<CustomSourceStoreException>()),
      );
      await expectLater(store.importJson('[]'), _storeError('no definitions'));
      await expectLater(
        store.importJson(
          jsonEncode([_definitionJson('dup'), _definitionJson('dup')]),
        ),
        _storeError('Duplicate custom source id "dup"'),
      );
      await expectLater(
        store.importJson(
          jsonEncode({
            'kind': 'something-else',
            'sources': [_definitionJson('x')],
          }),
        ),
        _storeError('Not an Obtainium Nexus custom source export'),
      );
      await expectLater(
        store.importJson(
          jsonEncode({
            'kind': CustomSourceStore.exportKind,
            'schemaVersion': 2,
            'sources': [_definitionJson('x')],
          }),
        ),
        _storeError('Unsupported custom source export schemaVersion'),
      );
      await expectLater(
        store.importJson(
          jsonEncode({
            'kind': CustomSourceStore.exportKind,
            'schemaVersion': 1,
            'sources': [],
          }),
        ),
        _storeError('no definitions'),
      );
      await expectLater(
        store.importJson(
          jsonEncode([
            {'id': 'bad', 'name': 'Bad'},
          ]),
        ),
        _storeError('Invalid custom source definition'),
      );
      await expectLater(
        store.importJson(jsonEncode('just a string')),
        _storeError('Expected a custom source definition'),
      );
      expect(await store.list(), isEmpty);
    });

    test('imports from files and exports to files', () async {
      final store = newStore();
      final file = File('${dir.path}${Platform.pathSeparator}source.json');
      await file.writeAsString(jsonEncode(_definitionJson('file-source')));
      final imported = await store.importFile(file.path);
      expect(imported.single.definition.id, 'file-source');
      await expectLater(
        store.importFile('${dir.path}${Platform.pathSeparator}missing.json'),
        _storeError('Could not read custom source file'),
      );
      final out = '${dir.path}${Platform.pathSeparator}export.json';
      await store.exportToFile(out);
      final bundle =
          jsonDecode(await File(out).readAsString()) as Map<String, dynamic>;
      final exported = CustomSourceDefinition.fromJson(
        Map<String, dynamic>.from((bundle['sources'] as List).first as Map),
      );
      expect(exported.id, 'file-source');
      final singleOut = '${dir.path}${Platform.pathSeparator}single.json';
      await store.exportToFile(singleOut, id: 'file-source');
      expect(
        CustomSourceDefinition.decode(await File(singleOut).readAsString()).id,
        'file-source',
      );
      await expectLater(
        store.exportJson(id: 'missing'),
        _storeError('No custom source with id "missing"'),
      );
    });
  });

  group('CustomSourceStore URL and deep link import', () {
    test('imports from a public URL and blocks private URL hosts', () async {
      final store = newStore();
      var downloaderUri = '';
      final viaDownloader = await store.importFromUrl(
        'https://sources.example.com/alpha.json',
        downloader: (uri) async {
          downloaderUri = uri.toString();
          return jsonEncode(_definitionJson('alpha'));
        },
      );
      expect(downloaderUri, 'https://sources.example.com/alpha.json');
      expect(viaDownloader.single.definition.id, 'alpha');

      final client = MockClient((request) async {
        if (request.url.path == '/ok.json') {
          return http.Response(jsonEncode(_definitionJson('beta')), 200);
        }
        return http.Response('missing', 404);
      });
      final viaHttp = await store.importFromUrl(
        'https://sources.example.com/ok.json',
        client: client,
      );
      expect(viaHttp.single.definition.id, 'beta');

      await expectLater(
        store.importFromUrl(
          'https://sources.example.com/missing.json',
          client: client,
        ),
        throwsA(
          isA<CustomSourceException>().having(
            (e) => e.errorCode,
            'errorCode',
            CustomSourceErrorCodes.httpError,
          ),
        ),
      );
      await expectLater(
        store.importFromUrl('http://127.0.0.1/source.json', client: client),
        throwsA(
          isA<CustomSourceException>().having(
            (e) => e.errorCode,
            'errorCode',
            CustomSourceErrorCodes.privateHostBlocked,
          ),
        ),
      );
      await expectLater(
        store.importFromUrl('ftp://sources.example.com/source.json'),
        _storeError('Invalid custom source URL'),
      );
      await expectLater(
        store.importFromUrl(
          'https://sources.example.com/ok.json',
          client: client,
          policy: const CustomSourceSafetyPolicy(maxResponseBytes: 5),
        ),
        throwsA(
          isA<CustomSourceException>().having(
            (e) => e.errorCode,
            'errorCode',
            CustomSourceErrorCodes.responseTooLarge,
          ),
        ),
      );
    });

    test(
      'normalizes web file pages to raw links and rejects HTML pages',
      () async {
        final store = newStore();
        final requested = <String>[];
        Future<String> downloader(Uri uri) async {
          requested.add(uri.toString());
          return jsonEncode(_definitionJson('raw-${requested.length}'));
        }

        await store.importFromUrl(
          'https://github.com/acme/repo/blob/main/sources/demo.json',
          downloader: downloader,
        );
        await store.importFromUrl(
          'https://gitlab.com/group/project/-/blob/main/demo.json',
          downloader: downloader,
        );
        await store.importFromUrl(
          'https://gist.github.com/user/abcd1234',
          downloader: downloader,
        );
        await store.importFromUrl(
          'https://bitbucket.org/owner/repo/src/main/demo.json',
          downloader: downloader,
        );
        expect(requested, [
          'https://raw.githubusercontent.com/acme/repo/main/sources/demo.json',
          'https://gitlab.com/group/project/-/raw/main/demo.json',
          'https://gist.github.com/user/abcd1234/raw',
          'https://bitbucket.org/owner/repo/raw/main/demo.json',
        ]);

        final htmlClient = MockClient(
          (request) async => http.Response(
            '<!DOCTYPE html><html><body>Not JSON</body></html>',
            200,
            headers: {'content-type': 'text/html'},
          ),
        );
        await expectLater(
          store.importFromUrl(
            'https://sources.example.com/page.html',
            client: htmlClient,
          ),
          _storeError('web page'),
        );
      },
    );

    test('accepts source links and UTF-8 BOM in import URL', () async {
      final store = newStore();
      final link = CustomSourceImportLink.linkForDefinition(
        _definition('url-link-direct'),
      );
      final imported = await store.importFromUrl(link);
      expect(imported.single.definition.id, 'url-link-direct');

      final bom = await store.importJson(
        '\uFEFF${jsonEncode(_definitionJson('bom-source'))}',
      );
      expect(bom.single.definition.id, 'bom-source');

      await expectLater(
        store.importJson('{\n  "id": }'),
        _storeError('line 2'),
      );
    });

    test('round-trips data deep links and accepts the legacy scheme', () async {
      final store = newStore();
      final definition = _definition('linked', name: 'Linked Source');
      final link = CustomSourceImportLink.linkForDefinition(definition);
      expect(link.startsWith('obtainiumnexus://custom-source?data='), isTrue);
      final parsed = CustomSourceImportLink.parse(link);
      expect(parsed.url, isNull);
      expect(
        CustomSourceDefinition.decode(parsed.decodeDataString()!).toJson(),
        definition.toJson(),
      );
      final imported = await store.importFromDeepLink(link);
      expect(imported.single.definition.id, 'linked');

      final legacyLink = link.replaceFirst('obtainiumnexus://', 'obtainium://');
      final other = CustomSourceStore(
        directory: Directory('${dir.path}${Platform.pathSeparator}legacy'),
        clock: clock,
      );
      final legacyImported = await other.importFromDeepLink(legacyLink);
      expect(legacyImported.single.definition.id, 'linked');
    });

    test('imports URL deep links and validates link formats', () async {
      final store = newStore();
      final link = CustomSourceImportLink.linkForUrl(
        'https://sources.example.com/source.json',
      );
      expect(
        link,
        contains('url=https%3A%2F%2Fsources.example.com%2Fsource.json'),
      );
      final imported = await store.importFromDeepLink(
        link,
        downloader: (uri) async => jsonEncode(_definitionJson('url-link')),
      );
      expect(imported.single.definition.id, 'url-link');

      final privateLink = CustomSourceImportLink.linkForUrl(
        'http://localhost:8080/source.json',
      );
      await expectLater(
        store.importFromDeepLink(
          privateLink,
          client: MockClient((request) async => http.Response('{}', 200)),
        ),
        throwsA(
          isA<CustomSourceException>().having(
            (e) => e.errorCode,
            'errorCode',
            CustomSourceErrorCodes.privateHostBlocked,
          ),
        ),
      );
      await expectLater(
        store.importFromDeepLink('https://custom-source?data=abc'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        store.importFromDeepLink('obtainiumnexus://other?data=abc'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        store.importFromDeepLink('obtainiumnexus://custom-source'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        store.importFromDeepLink('obtainiumnexus://custom-source?data=!!!'),
        throwsA(isA<FormatException>()),
      );
      await expectLater(
        store.importFromDeepLink(
          'obtainiumnexus:///custom-source?data=${Uri.encodeQueryComponent(base64Url.encode(utf8.encode('{"id":"bad"}')))}',
        ),
        _storeError('Invalid custom source definition'),
      );
    });
  });

  group('CustomSourceStore sync option and export field', () {
    test(
      'sync option controls which definitions are offered for sync',
      () async {
        final store = newStore();
        await store.add(_definition('alpha'));
        await store.add(_definition('beta'));
        await store.setEnabled('beta', false);
        expect(store.syncCustomSources, isFalse);
        expect(await store.definitionsForSync(), isEmpty);

        expect(await store.setSyncCustomSources(true), isTrue);
        expect(store.syncCustomSources, isTrue);
        final syncDefinitions = await store.definitionsForSync();
        expect(syncDefinitions, hasLength(1));
        expect(syncDefinitions.single['id'], 'alpha');

        final reloaded = newStore();
        await reloaded.list();
        expect(reloaded.syncCustomSources, isTrue);
        expect((await reloaded.definitionsForSync()).single['id'], 'alpha');

        expect(await store.setSyncCustomSources(false), isFalse);
        expect(await store.definitionsForSync(), isEmpty);
      },
    );

    test('exports and imports the optional customSources field', () async {
      final store = newStore();
      await store.add(_definition('alpha'));
      await store.add(_definition('beta'));
      await store.setEnabled('beta', false);
      final all = await store.exportField();
      expect(all.map((e) => e['id']), ['alpha', 'beta']);
      final enabledOnly = await store.exportField(includeDisabled: false);
      expect(enabledOnly.map((e) => e['id']), ['alpha']);

      final other = CustomSourceStore(
        directory: Directory('${dir.path}${Platform.pathSeparator}field'),
        clock: clock,
      );
      await other.importExportField(null);
      await other.importExportField(const []);
      expect(await other.list(), isEmpty);
      await other.importExportField(all);
      expect((await other.list()).map((e) => e.definition.id), [
        'alpha',
        'beta',
      ]);
      await expectLater(
        other.importExportField(all),
        _storeError('already exists'),
      );
      await expectLater(
        other.importExportField('not a list'),
        _storeError('must be a list'),
      );
      await expectLater(
        other.importExportField([
          {'id': 'bad'},
        ]),
        _storeError('Invalid custom source definition'),
      );
      final overwritten = CustomSourceStore(
        directory: Directory('${dir.path}${Platform.pathSeparator}field2'),
        clock: clock,
      );
      await overwritten.importExportField([
        _definitionJson('alpha', name: 'Old'),
      ]);
      await overwritten.importExportField([
        _definitionJson('alpha', name: 'New'),
      ], overwriteExisting: true);
      expect((await overwritten.get('alpha'))!.definition.name, 'New');
    });
  });

  group('CustomSourceStore corrupt files', () {
    test('reports invalid store files clearly', () async {
      final store = newStore();
      final file = File(store.filePath);
      await file.writeAsString('{not json');
      await expectLater(store.list(), _storeError('invalid JSON'));

      final store2 = CustomSourceStore(
        directory: Directory('${dir.path}${Platform.pathSeparator}b'),
        clock: clock,
      );
      await File(store2.filePath).create(recursive: true);
      await File(
        store2.filePath,
      ).writeAsString(jsonEncode({'schemaVersion': 2, 'sources': []}));
      await expectLater(
        store2.list(),
        _storeError('Unsupported custom source store schemaVersion 2'),
      );

      final store3 = CustomSourceStore(
        directory: Directory('${dir.path}${Platform.pathSeparator}c'),
        clock: clock,
      );
      await File(store3.filePath).create(recursive: true);
      await File(store3.filePath).writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'sources': [
            {'definition': _definitionJson('dup')},
            {'definition': _definitionJson('dup')},
          ],
        }),
      );
      await expectLater(
        store3.list(),
        _storeError('Duplicate custom source id'),
      );

      final store4 = CustomSourceStore(
        directory: Directory('${dir.path}${Platform.pathSeparator}d'),
        clock: clock,
      );
      await File(store4.filePath).create(recursive: true);
      await File(store4.filePath).writeAsString(
        jsonEncode({
          'schemaVersion': 1,
          'sources': [
            {
              'definition': {'id': 'bad'},
            },
          ],
        }),
      );
      await expectLater(
        store4.list(),
        _storeError('Invalid custom source store'),
      );
    });
  });
}

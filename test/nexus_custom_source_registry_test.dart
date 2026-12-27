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
import 'package:obtainium/nexus/sources/custom_source.dart';
import 'package:obtainium/nexus/sources/custom_source_definition.dart';
import 'package:obtainium/nexus/sources/custom_source_errors.dart';
import 'package:obtainium/nexus/sources/custom_source_registry.dart';
import 'package:obtainium/nexus/sources/custom_source_safety.dart';
import 'package:obtainium/nexus/sources/custom_source_tester.dart';

Map<String, dynamic> _githubDefinitionJson({
  String id = 'example-github',
  String? host,
}) => <String, dynamic>{
  'schemaVersion': 1,
  'id': id,
  'name': 'Example App',
  'author': 'Example Author',
  'version': 1,
  'urlPatterns': [r'^https://github\.com/example/app/?$'],
  'hosts': host == null
      ? ['api.github.com', 'objects.githubusercontent.com']
      : [host],
  'requestSteps': [
    {
      'method': 'GET',
      'urlTemplate': 'https://api.github.com/repos/example/app/releases/latest',
      'extractors': [
        {'name': 'version', 'type': 'jsonPath', 'expression': r'$.tag_name'},
        {'name': 'changeLog', 'type': 'jsonPath', 'expression': r'$.body'},
        {
          'name': 'releaseDate',
          'type': 'jsonPath',
          'expression': r'$.published_at',
        },
        {
          'name': 'assets',
          'type': 'jsonPath',
          'expression': r'$.assets[*]',
          'multiple': true,
        },
      ],
    },
  ],
  'versionRule': {
    'from': 'variable',
    'variable': 'version',
    'regex': r'^v?(.+)$',
    'group': 1,
  },
  'assetExtraction': {
    'variables': ['assets'],
    'urlField': 'browser_download_url',
    'nameField': 'name',
  },
  'assetFilters': [
    {'format': 'apk'},
  ],
};

String _releaseBody() => jsonEncode({
  'tag_name': 'v2.3.4',
  'body': 'Notes',
  'published_at': '2025-06-01T00:00:00Z',
  'assets': [
    {
      'name': 'app.apk',
      'browser_download_url': 'https://objects.githubusercontent.com/app.apk',
    },
  ],
});

CustomSourceDefinition _definition(String id, {String? host}) =>
    CustomSourceDefinition.fromJson(_githubDefinitionJson(id: id, host: host));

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

  final registry = CustomSourceRegistry.instance;

  setUp(() {
    registry
      ..clear()
      ..configure();
  });

  tearDown(() {
    registry
      ..clear()
      ..configure();
  });

  group('CustomSourceRegistry', () {
    test('registers, replaces, looks up and removes sources', () {
      final alpha = _definition('alpha');
      final beta = _definition('beta');
      expect(CustomSourceRegistry.identifierPrefix, 'CustomSource:');
      expect(CustomSourceRegistry.identifierFor('alpha'), 'CustomSource:alpha');
      expect(
        CustomSourceRegistry.isCustomSourceIdentifier('CustomSource:a'),
        isTrue,
      );
      expect(CustomSourceRegistry.isCustomSourceIdentifier('GitHub'), isFalse);
      expect(CustomSourceRegistry.isCustomSourceIdentifier(null), isFalse);

      registry.registerDefinition(alpha);
      registry.registerDefinition(beta);
      expect(registry.sources.map((s) => s.definition.id), ['alpha', 'beta']);
      expect(registry.byId('alpha')!.definition.name, 'Example App');
      expect(registry.byIdentifier('CustomSource:beta')!.definition.id, 'beta');
      expect(registry.byIdentifier('CustomSource:missing'), isNull);
      expect(registry.byIdentifier('GitHub'), isNull);

      registry.registerDefinition(
        _definition('alpha').copyWith(name: 'Alpha Renamed'),
      );
      expect(registry.sources.map((s) => s.definition.id), ['beta', 'alpha']);
      expect(registry.byId('alpha')!.name, 'Alpha Renamed');

      registry.register(
        CustomSource(
          _definition('custom-client'),
          client: MockClient((request) async => http.Response('', 200)),
        ),
      );
      expect(registry.byId('custom-client'), isNotNull);

      expect(registry.unregister('alpha'), isTrue);
      expect(registry.unregister('alpha'), isFalse);
      expect(registry.byId('alpha'), isNull);

      registry.replaceAll([alpha, beta]);
      expect(registry.sources.map((s) => s.definition.id), ['alpha', 'beta']);
      registry.clear();
      expect(registry.sources, isEmpty);
    });

    test('findForUrl matches hosts first and URL patterns second', () {
      final hostSource = _definition('host-match');
      final patternJson = _githubDefinitionJson(id: 'pattern-match');
      patternJson['urlPatterns'] = [r'^https://cdn\.example\.com/apps/'];
      patternJson['hosts'] = [
        'api.github.com',
        'objects.githubusercontent.com',
      ];
      final patternSource = CustomSourceDefinition.fromJson(patternJson);
      registry.replaceAll([hostSource, patternSource]);

      expect(
        registry.findForUrl('https://github.com/example/app')!.definition.id,
        'host-match',
      );
      expect(
        registry.findForUrl('https://cdn.example.com/apps/demo')!.definition.id,
        'pattern-match',
      );
      expect(registry.findForUrl('https://example.org/other'), isNull);
      expect(registry.findForUrl('not a url'), isNull);
      expect(registry.findForUrl(''), isNull);
    });

    test('configure rebuilds sources with client factory and policy', () async {
      final localJson = _githubDefinitionJson(id: 'local', host: 'localhost');
      localJson['urlPatterns'] = [r'^http://localhost:8080/app'];
      final definition = CustomSourceDefinition.fromJson(localJson);
      final client = MockClient((request) async {
        expect(request.url.toString(), 'http://localhost:8080/release');
        return http.Response(
          jsonEncode({
            'tag_name': 'v1.0.0',
            'assets': [
              {
                'name': 'app.apk',
                'browser_download_url': 'http://localhost:8080/app.apk',
              },
            ],
          }),
          200,
        );
      });
      registry.configure(
        clientFactory: () => client,
        allowPrivateHostsOverride: true,
      );
      registry.registerDefinition(definition);
      expect(registry.allowPrivateHostsOverride, isTrue);
      final localDefinition = CustomSourceDefinition(
        id: 'local-2',
        name: 'Local App',
        urlPatterns: [r'^http://localhost:8080/app'],
        hosts: ['localhost'],
        requestSteps: [
          CustomRequestStep(
            method: 'GET',
            urlTemplate: 'http://localhost:8080/release',
            extractors: definition.requestSteps.single.extractors,
          ),
        ],
        versionRule: definition.versionRule,
        assetExtraction: definition.assetExtraction,
        assetFilters: definition.assetFilters,
      );
      registry.registerDefinition(localDefinition);
      final source = registry.byId('local-2')!;
      final details = await source.getLatestAPKDetails(
        'http://localhost:8080/app',
        const {},
      );
      expect(details.version, '1.0.0');
      expect(details.apkUrls.single.value, 'http://localhost:8080/app.apk');

      registry.configure(allowPrivateHostsOverride: false);
      final blocked = registry.byId('local-2')!;
      await expectLater(
        blocked.getLatestAPKDetails('http://localhost:8080/app', const {}),
        throwsA(
          isA<CustomSourceException>().having(
            (e) => e.errorCode,
            'errorCode',
            CustomSourceErrorCodes.privateHostBlocked,
          ),
        ),
      );
    });
  });

  group('testCustomSourceDefinition', () {
    test('returns a detailed success result without installing', () async {
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://api.github.com/repos/example/app/releases/latest',
        );
        return http.Response(_releaseBody(), 200);
      });
      final result = await testCustomSourceDefinition(
        _definition('tester'),
        'https://github.com/example/app',
        client: client,
      );
      expect(result.ok, isTrue);
      expect(result.errorCode, isNull);
      expect(result.errorMessage, isNull);
      expect(result.version, '2.3.4');
      expect(result.appName, 'Example App');
      expect(result.author, 'Example Author');
      expect(result.changeLog, 'Notes');
      expect(result.releaseDate, DateTime.utc(2025, 6, 1));
      expect(result.releaseUrl, contains('api.github.com'));
      expect(result.assets, hasLength(1));
      expect(result.assets.single.name, 'app.apk');
      expect(
        result.assets.single.url,
        'https://objects.githubusercontent.com/app.apk',
      );
    });

    test('reports URL pattern failures safely without localization', () async {
      final result = await testCustomSourceDefinition(
        _definition('tester'),
        'https://github.com/example/other',
        client: MockClient((request) async => http.Response('', 200)),
      );
      expect(result.ok, isFalse);
      expect(result.errorCode, 'INVALID_URL');
      expect(result.errorMessage, contains('does not match'));
      expect(result.assets, isEmpty);
    });

    test('reports missing assets, version and URL failures', () async {
      final noAssets = await testCustomSourceDefinition(
        _definition('tester'),
        'https://github.com/example/app',
        client: MockClient(
          (request) async => http.Response(
            jsonEncode({'tag_name': 'v1.0.0', 'assets': []}),
            200,
          ),
        ),
      );
      expect(noAssets.ok, isFalse);
      expect(noAssets.errorCode, 'NO_APK');
      expect(noAssets.errorMessage, 'No asset matched the asset filters');

      final noVersion = await testCustomSourceDefinition(
        _definition('tester'),
        'https://github.com/example/app',
        client: MockClient(
          (request) async =>
              http.Response(jsonEncode({'tag_name': '', 'assets': []}), 200),
        ),
      );
      expect(noVersion.ok, isFalse);
      expect(noVersion.errorCode, CustomSourceErrorCodes.versionFailed);
      expect(noVersion.errorMessage, contains('produced no value'));

      final notFound = await testCustomSourceDefinition(
        _definition('tester'),
        'https://github.com/example/app',
        client: MockClient((request) async => http.Response('missing', 404)),
      );
      expect(notFound.ok, isFalse);
      expect(notFound.errorCode, CustomSourceErrorCodes.httpError);
      expect(notFound.errorMessage, contains('HTTP 404'));

      final disallowed = await testCustomSourceDefinition(
        _definition('tester', host: 'example.com'),
        'https://github.com/example/app',
        client: MockClient((request) async => http.Response('', 200)),
      );
      expect(disallowed.ok, isFalse);
      expect(disallowed.errorCode, CustomSourceErrorCodes.hostNotAllowed);
      expect(disallowed.errorMessage, contains('allow-list'));
    });

    test('reports private host blocks and honors the override', () async {
      final json = _githubDefinitionJson(host: '127.0.0.1');
      json['urlPatterns'] = [r'^http://127\.0\.0\.1:8080/app'];
      json['requestSteps'] = [
        {
          'method': 'GET',
          'urlTemplate': 'http://127.0.0.1:8080/release',
          'extractors': (json['requestSteps'] as List).first['extractors'],
        },
      ];
      final definition = CustomSourceDefinition.fromJson(json);
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'tag_name': 'v5.0.0',
            'body': 'Private release',
            'assets': [
              {
                'name': 'app.apk',
                'browser_download_url': 'http://127.0.0.1:8080/app.apk',
              },
            ],
          }),
          200,
        );
      });
      final blocked = await testCustomSourceDefinition(
        definition,
        'http://127.0.0.1:8080/app',
        client: client,
      );
      expect(blocked.ok, isFalse);
      expect(blocked.errorCode, CustomSourceErrorCodes.privateHostBlocked);
      expect(blocked.errorMessage, contains('private'));

      final allowed = await testCustomSourceDefinition(
        definition,
        'http://127.0.0.1:8080/app',
        client: client,
        allowPrivateHostsOverride: true,
      );
      expect(allowed.ok, isTrue);
      expect(allowed.version, '5.0.0');
      expect(allowed.assets.single.url, 'http://127.0.0.1:8080/app.apk');
    });

    test('applies a custom safety policy', () async {
      final result = await testCustomSourceDefinition(
        _definition('tester'),
        'https://github.com/example/app',
        client: MockClient(
          (request) async => http.Response(_releaseBody(), 200),
        ),
        policy: const CustomSourceSafetyPolicy(
          requestTimeout: Duration(milliseconds: 20),
          maxResponseBytes: 5,
        ),
      );
      expect(result.ok, isFalse);
      expect(result.errorCode, CustomSourceErrorCodes.responseTooLarge);
    });
  });
}

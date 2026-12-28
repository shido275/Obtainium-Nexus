import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/sources/custom_source_definition.dart';
import 'package:obtainium/nexus/sources/custom_source_errors.dart';
import 'package:obtainium/nexus/sources/custom_source_extractors.dart';

Map<String, dynamic> _baseDefinition() => <String, dynamic>{
  'schemaVersion': 1,
  'id': 'example-github',
  'name': 'Example App',
  'author': 'Example Author',
  'version': 1,
  'urlPatterns': [r'^https://github\.com/example/app/?$'],
  'hosts': ['GitHub.com', 'api.github.com', 'objects.githubusercontent.com'],
  'allowPrivateHosts': false,
  'icon': 'https://example.com/icon.png',
  'notes': 'GitHub releases',
  'requestSteps': [
    {
      'method': 'get',
      'urlTemplate': 'https://api.github.com/repos/example/app/releases/latest',
      'headers': {'Accept': 'application/vnd.github+json'},
      'extractors': [
        {'name': 'appName', 'type': 'jsonPath', 'expression': r'$.name'},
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
    {
      'nameRegEx': r'\.apk$',
      'arch': ['arm64-v8a'],
      'format': 'apk',
    },
  ],
};

Map<String, dynamic> _clone(Map<String, dynamic> value) =>
    jsonDecode(jsonEncode(value)) as Map<String, dynamic>;

Matcher _invalid(String path, [String? message]) => throwsA(
  isA<CustomSourceDefinitionException>()
      .having((e) => e.path, 'path', path)
      .having(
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

  group('CustomSourceDefinition parsing', () {
    test('parses a full definition and round-trips canonical JSON', () {
      final definition = CustomSourceDefinition.fromJson(_baseDefinition());
      expect(definition.schemaVersion, 1);
      expect(definition.id, 'example-github');
      expect(definition.name, 'Example App');
      expect(definition.author, 'Example Author');
      expect(definition.version, 1);
      expect(definition.hosts, [
        'github.com',
        'api.github.com',
        'objects.githubusercontent.com',
      ]);
      expect(definition.allowPrivateHosts, isFalse);
      expect(definition.notes, 'GitHub releases');
      expect(definition.requestSteps, hasLength(1));
      expect(definition.requestSteps.single.method, 'GET');
      expect(definition.requestSteps.single.headers, {
        'Accept': 'application/vnd.github+json',
      });
      expect(definition.requestSteps.single.extractors, hasLength(3));
      expect(definition.requestSteps.single.extractors[2].multiple, isTrue);
      expect(definition.versionRule.from, CustomVersionRuleSource.variable);
      expect(definition.versionRule.variable, 'version');
      expect(definition.versionRule.group, 1);
      expect(definition.assetExtraction!.variables, ['assets']);
      expect(definition.assetExtraction!.urlField, 'browser_download_url');
      expect(definition.assetFilters.single.arch, ['arm64-v8a']);
      expect(definition.assetFilters.single.format, 'apk');

      final encoded = definition.encode();
      final reparsed = CustomSourceDefinition.decode(encoded);
      expect(reparsed.toJson(), definition.toJson());
      expect(jsonEncode(reparsed.toJson()), encoded);
    });

    test('accepts a definition with optional fields omitted', () {
      final json = _baseDefinition()
        ..remove('schemaVersion')
        ..remove('author')
        ..remove('icon')
        ..remove('notes')
        ..remove('allowPrivateHosts')
        ..remove('assetExtraction')
        ..remove('assetFilters');
      final definition = CustomSourceDefinition.fromJson(json);
      expect(definition.schemaVersion, 1);
      expect(definition.author, isEmpty);
      expect(definition.icon, isNull);
      expect(definition.notes, isNull);
      expect(definition.assetExtraction, isNull);
      expect(definition.assetFilters, isEmpty);
      expect(definition.toJson().containsKey('author'), isFalse);
      expect(
        CustomSourceDefinition.decode(definition.encode()).toJson(),
        definition.toJson(),
      );
    });

    test('programmatic constructor and copyWith normalize and validate', () {
      final definition = CustomSourceDefinition(
        id: 'html-demo',
        name: 'HTML Demo',
        urlPatterns: [r'^https://example\.com/apps/'],
        hosts: ['Example.COM'],
        requestSteps: [
          CustomRequestStep(
            method: 'post',
            urlTemplate: 'https://example.com/api?url={url|urlEncode}',
            headers: {'X-Test': '1'},
            body: '{"url":"{url}"}',
            extractors: [
              CustomExtractor(
                name: 'version',
                type: CustomExtractorType.regex,
                expression: r'v([0-9.]+)',
                group: 1,
              ),
            ],
          ),
        ],
        versionRule: CustomVersionRule(variable: 'version'),
        assetExtraction: CustomAssetExtraction(variables: ['url']),
        assetFilters: [CustomAssetFilter(format: 'any', nameRegEx: r'\.ipa$')],
      );
      expect(definition.hosts, ['example.com']);
      expect(definition.requestSteps.single.method, 'POST');
      final copy = definition.copyWith(
        id: 'html-demo-2',
        name: 'HTML Demo 2',
        notes: 'Copied',
      );
      expect(copy.id, 'html-demo-2');
      expect(copy.name, 'HTML Demo 2');
      expect(copy.notes, 'Copied');
      expect(copy.requestSteps, hasLength(1));
      final cleared = copy.copyWith(notes: null);
      expect(cleared.notes, isNull);
      expect(cleared.toJson().containsKey('notes'), isFalse);
    });

    test('rejects unsupported schema versions', () {
      final json = _baseDefinition()..['schemaVersion'] = 2;
      expect(
        () => CustomSourceDefinition.fromJson(json),
        _invalid('schemaVersion', 'Unsupported schemaVersion 2'),
      );
      json['schemaVersion'] = '1';
      expect(
        () => CustomSourceDefinition.fromJson(json),
        _invalid('schemaVersion', 'Expected an integer'),
      );
    });

    test('rejects unknown fields with their path', () {
      final json = _baseDefinition()..['unexpected'] = true;
      expect(
        () => CustomSourceDefinition.fromJson(json),
        _invalid('', 'Unknown field "unexpected"'),
      );
      final step = _clone(_baseDefinition());
      (step['requestSteps'] as List).first['extra'] = 1;
      expect(
        () => CustomSourceDefinition.fromJson(step),
        _invalid('requestSteps[0]', 'Unknown field "extra"'),
      );
    });

    test('rejects invalid top-level fields', () {
      for (final invalidId in ['Bad', '../escape', 'a b', '', 'x' * 65]) {
        final json = _baseDefinition()..['id'] = invalidId;
        expect(
          () => CustomSourceDefinition.fromJson(json),
          _invalid('id'),
          reason: invalidId,
        );
      }
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())..['name'] = '  ',
        ),
        _invalid('name', 'Must not be empty'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())..['version'] = 0,
        ),
        _invalid('version', 'at least 1'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())..remove('urlPatterns'),
        ),
        _invalid('urlPatterns', 'Missing required field'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())..['urlPatterns'] = <String>[],
        ),
        _invalid('urlPatterns', 'at least one URL pattern'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())..['urlPatterns'] = ['['],
        ),
        _invalid('urlPatterns[0]', 'Invalid regular expression'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())..['urlPatterns'] = List.filled(33, 'x'),
        ),
        _invalid('urlPatterns', 'at most 32'),
      );
    });

    test('validates host allow-lists strictly', () {
      for (final badHost in [
        '',
        'https://example.com',
        'example.com/path',
        'example.com:443',
        '*',
        'a.*.example.com',
        'exa mple.com',
      ]) {
        final json = _baseDefinition()..['hosts'] = [badHost];
        expect(
          () => CustomSourceDefinition.fromJson(json),
          throwsA(isA<CustomSourceDefinitionException>()),
          reason: badHost,
        );
      }
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())..['hosts'] = <String>[],
        ),
        _invalid('hosts', 'at least one host'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())..['hosts'] = ['Example.com', 'example.COM'],
        ),
        _invalid('hosts[1]', 'Duplicate host "example.com"'),
      );
      final wildcard = _clone(_baseDefinition())..['hosts'] = ['*.Example.com'];
      expect(CustomSourceDefinition.fromJson(wildcard).hosts, [
        '*.example.com',
      ]);
    });

    test('rejects invalid request steps and headers', () {
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())..['requestSteps'] = <Object>[],
        ),
        _invalid('requestSteps', 'at least one request step'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())
            ..['requestSteps'] = List.filled(
              9,
              (_baseDefinition()['requestSteps'] as List).first,
            ),
        ),
        _invalid('requestSteps', 'at most 8'),
      );
      final badMethod = _clone(_baseDefinition());
      (badMethod['requestSteps'] as List).first['method'] = 'DELETE';
      expect(
        () => CustomSourceDefinition.fromJson(badMethod),
        _invalid('requestSteps[0].method', 'Unsupported HTTP method'),
      );
      final badTemplate = _clone(_baseDefinition());
      (badTemplate['requestSteps'] as List).first['urlTemplate'] =
          'https://example.com/{unclosed';
      expect(
        () => CustomSourceDefinition.fromJson(badTemplate),
        _invalid('requestSteps[0].urlTemplate', 'Unclosed "{"'),
      );
      final unknownVariable = _clone(_baseDefinition());
      (unknownVariable['requestSteps'] as List).first['urlTemplate'] =
          'https://api.github.com/{missing}';
      expect(
        () => CustomSourceDefinition.fromJson(unknownVariable),
        _invalid('requestSteps[0].urlTemplate', 'unknown variable "{missing}"'),
      );
      final bodyOnGet = _clone(_baseDefinition());
      (bodyOnGet['requestSteps'] as List).first['body'] = 'test';
      expect(
        () => CustomSourceDefinition.fromJson(bodyOnGet),
        _invalid('requestSteps[0].body', 'only allowed for POST'),
      );
      final badHeaderName = _clone(_baseDefinition());
      (badHeaderName['requestSteps'] as List).first['headers'] = {
        'Bad Header': 'x',
      };
      expect(
        () => CustomSourceDefinition.fromJson(badHeaderName),
        _invalid('requestSteps[0].headers.Bad Header', 'Invalid header name'),
      );
      final headerInjection = _clone(_baseDefinition());
      (headerInjection['requestSteps'] as List).first['headers'] = {
        'X-Test': 'a\r\nX-Evil: b',
      };
      expect(
        () => CustomSourceDefinition.fromJson(headerInjection),
        _invalid('requestSteps[0].headers.X-Test', 'line breaks'),
      );
      final forbiddenHeader = _clone(_baseDefinition());
      (forbiddenHeader['requestSteps'] as List).first['headers'] = {
        'Host': 'evil.example',
      };
      expect(
        () => CustomSourceDefinition.fromJson(forbiddenHeader),
        _invalid('requestSteps[0].headers.Host', 'cannot be set'),
      );
      final duplicateHeader = _clone(_baseDefinition());
      (duplicateHeader['requestSteps'] as List).first['headers'] = {
        'X-Test': 'a',
        'x-test': 'b',
      };
      expect(
        () => CustomSourceDefinition.fromJson(duplicateHeader),
        _invalid('requestSteps[0].headers.x-test', 'Duplicate header'),
      );
      final postWithBody = _clone(_baseDefinition());
      final postStep = (postWithBody['requestSteps'] as List).first;
      postStep['method'] = 'POST';
      postStep['body'] = '{"a":1}';
      postStep['headers'] = {'Content-Type': 'application/json'};
      expect(
        CustomSourceDefinition.fromJson(postWithBody).requestSteps.single.body,
        '{"a":1}',
      );
    });

    test('rejects duplicate, reserved and forward extractor variables', () {
      final duplicate = _clone(_baseDefinition());
      (duplicate['requestSteps'] as List).first['extractors'].add({
        'name': 'version',
        'type': 'regex',
        'expression': 'v(.+)',
      });
      expect(
        () => CustomSourceDefinition.fromJson(duplicate),
        _invalid('requestSteps[0].extractors[3].name', 'Duplicate extractor'),
      );
      for (final reserved in ['url', 'value', 'assetName']) {
        final json = _clone(_baseDefinition());
        (json['requestSteps'] as List).first['extractors'] = [
          {'name': reserved, 'type': 'regex', 'expression': 'x'},
        ];
        expect(
          () => CustomSourceDefinition.fromJson(json),
          _invalid('requestSteps[0].extractors[0].name', 'reserved'),
        );
      }
      final forwardReference = _clone(_baseDefinition());
      (forwardReference['requestSteps'] as List).first['urlTemplate'] =
          'https://api.github.com/{version}';
      (forwardReference['requestSteps'] as List).first['extractors'] = [
        {'name': 'version', 'type': 'regex', 'expression': 'v(.+)'},
      ];
      expect(
        () => CustomSourceDefinition.fromJson(forwardReference),
        _invalid('requestSteps[0].urlTemplate', 'unknown variable "{version}"'),
      );
      final duplicateAcrossSteps = _clone(_baseDefinition());
      (duplicateAcrossSteps['requestSteps'] as List).add({
        'method': 'GET',
        'urlTemplate': 'https://example.com/{version}',
        'extractors': [
          {'name': 'version', 'type': 'regex', 'expression': 'x'},
        ],
      });
      expect(
        () => CustomSourceDefinition.fromJson(duplicateAcrossSteps),
        _invalid(
          'requestSteps[1].extractors[0].name',
          'already used in an earlier step',
        ),
      );
    });

    test('validates extractors and version rules', () {
      final invalidExtractor = _clone(_baseDefinition());
      (invalidExtractor['requestSteps'] as List).first['extractors'] = [
        {'name': 'version', 'type': 'xpath', 'expression': '//div'},
      ];
      expect(
        () => CustomSourceDefinition.fromJson(invalidExtractor),
        _invalid('requestSteps[0].extractors[0].type', 'Unsupported extractor'),
      );
      final badRegex = _clone(_baseDefinition());
      (badRegex['requestSteps'] as List).first['extractors'] = [
        {'name': 'version', 'type': 'regex', 'expression': '(['},
      ];
      expect(
        () => CustomSourceDefinition.fromJson(badRegex),
        _invalid(
          'requestSteps[0].extractors[0].expression',
          'Invalid regular expression',
        ),
      );
      final badJsonPath = _clone(_baseDefinition());
      (badJsonPath['requestSteps'] as List).first['extractors'] = [
        {'name': 'version', 'type': 'jsonPath', 'expression': r'$[abc'},
      ];
      expect(
        () => CustomSourceDefinition.fromJson(badJsonPath),
        _invalid('requestSteps[0].extractors[0].expression', 'JSON path'),
      );
      final groupOnJson = _clone(_baseDefinition());
      (groupOnJson['requestSteps'] as List).first['extractors'] = [
        {
          'name': 'version',
          'type': 'jsonPath',
          'expression': r'$.a',
          'group': 1,
        },
      ];
      expect(
        () => CustomSourceDefinition.fromJson(groupOnJson),
        _invalid('requestSteps[0].extractors[0].group', 'only valid for regex'),
      );
      final attributeOnRegex = _clone(_baseDefinition());
      (attributeOnRegex['requestSteps'] as List).first['extractors'] = [
        {
          'name': 'version',
          'type': 'regex',
          'expression': 'x',
          'attribute': 'href',
        },
      ];
      expect(
        () => CustomSourceDefinition.fromJson(attributeOnRegex),
        _invalid(
          'requestSteps[0].extractors[0].attribute',
          'only valid for cssSelector',
        ),
      );

      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())..remove('versionRule'),
        ),
        _invalid('versionRule', 'Missing required field'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())..['versionRule'] = {'from': 'magic'},
        ),
        _invalid('versionRule.from', 'Unsupported version rule source'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())..['versionRule'] = {'from': 'variable'},
        ),
        _invalid('versionRule.variable', 'Missing required field'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())
            ..['versionRule'] = {'from': 'variable', 'variable': 'missing'},
        ),
        _invalid('versionRule.variable', 'Unknown extractor variable'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())
            ..['versionRule'] = {'from': 'url', 'variable': 'version'},
        ),
        _invalid('versionRule.variable', 'only valid when from is "variable"'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())..['versionRule'] = {'from': 'url'},
        ),
        _invalid('versionRule.regex', 'required when from is "url"'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())
            ..['versionRule'] = {
              'from': 'variable',
              'variable': 'version',
              'group': 1,
            },
        ),
        _invalid('versionRule.group', 'requires "regex"'),
      );
      expect(
        () => CustomSourceDefinition.fromJson(
          _clone(_baseDefinition())
            ..['versionRule'] = {
              'from': 'variable',
              'variable': 'version',
              'regex': '(',
            },
        ),
        _invalid('versionRule.regex', 'Invalid regular expression'),
      );
    });

    test('validates asset extraction and filters', () {
      final unknownVariable = _clone(_baseDefinition());
      unknownVariable['assetExtraction'] = {
        'variables': ['missing'],
      };
      expect(
        () => CustomSourceDefinition.fromJson(unknownVariable),
        _invalid('assetExtraction.variables[0]', 'Unknown extractor variable'),
      );
      final allowedUrlVariable = _clone(_baseDefinition());
      allowedUrlVariable['assetExtraction'] = {
        'variables': ['url'],
      };
      expect(
        CustomSourceDefinition.fromJson(
          allowedUrlVariable,
        ).assetExtraction!.variables,
        ['url'],
      );
      final badAssetTemplate = _clone(_baseDefinition());
      badAssetTemplate['assetExtraction'] = {
        'variables': ['assets'],
        'urlTemplate': 'https://example.com/{nope}',
      };
      expect(
        () => CustomSourceDefinition.fromJson(badAssetTemplate),
        _invalid('assetExtraction.urlTemplate', 'unknown variable "{nope}"'),
      );
      final badFormat = _clone(_baseDefinition());
      badFormat['assetFilters'] = [
        {'format': 'xyz'},
      ];
      expect(
        () => CustomSourceDefinition.fromJson(badFormat),
        _invalid('assetFilters[0].format', 'Unsupported format "xyz"'),
      );
      final badArch = _clone(_baseDefinition());
      badArch['assetFilters'] = [
        {
          'arch': ['mips'],
        },
      ];
      expect(
        () => CustomSourceDefinition.fromJson(badArch),
        _invalid('assetFilters[0].arch[0]', 'Unsupported architecture "mips"'),
      );
      final badNameRegex = _clone(_baseDefinition());
      badNameRegex['assetFilters'] = [
        {'nameRegEx': '('},
      ];
      expect(
        () => CustomSourceDefinition.fromJson(badNameRegex),
        _invalid('assetFilters[0].nameRegEx', 'Invalid regular expression'),
      );
      final invertWithoutRegex = _clone(_baseDefinition());
      invertWithoutRegex['assetFilters'] = [
        {'invertNameRegEx': true},
      ];
      expect(
        () => CustomSourceDefinition.fromJson(invertWithoutRegex),
        _invalid('assetFilters[0].invertNameRegEx', 'requires "nameRegEx"'),
      );
    });

    test('asset filters match format, name and architecture', () {
      final apkArm64 = CustomAssetFilter(
        format: 'apk',
        arch: ['arm64-v8a'],
        nameRegEx: r'\.apk$',
      );
      expect(
        apkArm64.matches(
          const CustomAssetCandidate(
            url: 'https://example.com/app-arm64-v8a.apk',
            name: 'app-arm64-v8a.apk',
          ),
        ),
        isTrue,
      );
      expect(
        apkArm64.matches(
          const CustomAssetCandidate(
            url: 'https://example.com/app-x86_64.apk',
            name: 'app-x86_64.apk',
          ),
        ),
        isFalse,
      );
      expect(
        apkArm64.matches(
          const CustomAssetCandidate(
            url: 'https://example.com/app-universal.apk',
            name: 'app-universal.apk',
          ),
        ),
        isTrue,
      );
      expect(
        apkArm64.matches(
          const CustomAssetCandidate(
            url: 'https://example.com/app-arm64-v8a.ipa',
            name: 'app-arm64-v8a.ipa',
          ),
        ),
        isFalse,
      );
      final inverted = CustomAssetFilter(
        format: 'apk',
        nameRegEx: r'debug',
        invertNameRegEx: true,
      );
      expect(
        inverted.matches(
          const CustomAssetCandidate(
            url: 'https://example.com/app-release.apk',
            name: 'app-release.apk',
          ),
        ),
        isTrue,
      );
      expect(
        inverted.matches(
          const CustomAssetCandidate(
            url: 'https://example.com/app-debug.apk',
            name: 'app-debug.apk',
          ),
        ),
        isFalse,
      );
      final x86 = CustomAssetFilter(format: 'apk', arch: ['x86']);
      expect(
        x86.matches(
          const CustomAssetCandidate(
            url: 'https://example.com/app-x86.apk',
            name: 'app-x86.apk',
          ),
        ),
        isTrue,
      );
      expect(
        x86.matches(
          const CustomAssetCandidate(
            url: 'https://example.com/app-x86_64.apk',
            name: 'app-x86_64.apk',
          ),
        ),
        isFalse,
      );
      final ipa = CustomAssetFilter(format: 'ipa');
      expect(
        ipa.matches(
          const CustomAssetCandidate(
            url: 'https://example.com/App.ipa?download=1',
            name: 'App.ipa',
          ),
        ),
        isTrue,
      );
      final any = CustomAssetFilter(format: 'any');
      expect(
        any.matches(
          const CustomAssetCandidate(
            url: 'https://example.com/readme.txt',
            name: 'readme.txt',
          ),
        ),
        isTrue,
      );
      for (final entry in {
        'exe': 'https://example.com/app.exe',
        'msi': 'https://example.com/app.msi',
        'msix': 'https://example.com/app.msixbundle',
        'dmg': 'https://example.com/app.dmg',
        'pkg': 'https://example.com/app.pkg',
        'deb': 'https://example.com/app.deb',
        'rpm': 'https://example.com/app.rpm',
        'appimage': 'https://example.com/app.AppImage',
        'flatpak': 'https://example.com/app.flatpakref',
      }.entries) {
        expect(
          CustomAssetFilter(format: entry.key).matches(
            CustomAssetCandidate(
              url: entry.value,
              name: entry.value.split('/').last,
            ),
          ),
          isTrue,
          reason: entry.key,
        );
      }
      expect(
        CustomAssetFilter(format: 'dmg').matches(
          const CustomAssetCandidate(
            url: 'https://example.com/app.exe',
            name: 'app.exe',
          ),
        ),
        isFalse,
      );
    });
  });
}

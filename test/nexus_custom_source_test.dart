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
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/nexus/sources/custom_source.dart';
import 'package:obtainium/nexus/sources/custom_source_definition.dart';
import 'package:obtainium/nexus/sources/custom_source_errors.dart';
import 'package:obtainium/nexus/sources/custom_source_safety.dart';

Map<String, dynamic> _githubDefinitionJson({
  List<Map<String, dynamic>>? assetFilters,
  List<Map<String, dynamic>>? extraExtractors,
  bool includeDefaultAssets = true,
  Map<String, dynamic>? assetExtraction,
  String urlTemplate =
      'https://api.github.com/repos/example/app/releases/latest',
  List<String>? hosts,
}) => <String, dynamic>{
  'schemaVersion': 1,
  'id': 'example-github',
  'name': 'Example App',
  'author': 'Example Author',
  'version': 1,
  'urlPatterns': [r'^https://github\.com/example/app/?$'],
  'hosts':
      hosts ??
      ['github.com', 'api.github.com', 'objects.githubusercontent.com'],
  'notes': 'Releases from the GitHub API',
  'requestSteps': [
    {
      'method': 'GET',
      'urlTemplate': urlTemplate,
      'headers': {'Accept': 'application/vnd.github+json'},
      'extractors': [
        {'name': 'appName', 'type': 'jsonPath', 'expression': r'$.name'},
        {'name': 'version', 'type': 'jsonPath', 'expression': r'$.tag_name'},
        {
          'name': 'releaseDate',
          'type': 'jsonPath',
          'expression': r'$.published_at',
        },
        {'name': 'changeLog', 'type': 'jsonPath', 'expression': r'$.body'},
        {'name': 'releaseUrl', 'type': 'jsonPath', 'expression': r'$.html_url'},
        if (includeDefaultAssets)
          {
            'name': 'assets',
            'type': 'jsonPath',
            'expression': r'$.assets[*]',
            'multiple': true,
          },
        ...?extraExtractors,
      ],
    },
  ],
  'versionRule': {
    'from': 'variable',
    'variable': 'version',
    'regex': r'^v?(.+)$',
    'group': 1,
  },
  'assetExtraction':
      assetExtraction ??
      {
        'variables': ['assets'],
        'urlField': 'browser_download_url',
        'nameField': 'name',
      },
  'assetFilters':
      assetFilters ??
      [
        {
          'format': 'apk',
          'arch': ['arm64-v8a'],
        },
      ],
};

String _githubReleaseBody() => jsonEncode({
  'name': 'Example App',
  'tag_name': 'v1.2.3',
  'published_at': '2025-05-01T10:00:00Z',
  'body': 'Changes in this release',
  'html_url': 'https://github.com/example/app/releases/tag/v1.2.3',
  'assets': [
    {
      'name': 'app-arm64-v8a.apk',
      'browser_download_url':
          'https://objects.githubusercontent.com/app-arm64-v8a.apk',
    },
    {
      'name': 'app-x86_64.apk',
      'browser_download_url':
          'https://objects.githubusercontent.com/app-x86_64.apk',
    },
    {
      'name': 'app-universal.apk',
      'browser_download_url':
          'https://objects.githubusercontent.com/app-universal.apk',
    },
    {
      'name': 'app-armeabi-v7a.apk',
      'browser_download_url':
          'https://objects.githubusercontent.com/app-armeabi-v7a.apk',
    },
  ],
});

CustomSource _githubSource(
  http.Client client, {
  Map<String, dynamic>? json,
  CustomSourceSafetyPolicy policy = const CustomSourceSafetyPolicy(),
  bool allowPrivateHostsOverride = false,
}) => CustomSource(
  CustomSourceDefinition.fromJson(json ?? _githubDefinitionJson()),
  client: client,
  policy: policy,
  allowPrivateHostsOverride: allowPrivateHostsOverride,
);

List<String> _assets(List<MapEntry<String, String>> entries) =>
    entries.map((e) => '${e.key} => ${e.value}').toList();

Matcher _sourceError(String code, [String? message]) => throwsA(
  isA<CustomSourceException>()
      .having((e) => e.errorCode, 'errorCode', code)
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

  group('CustomSource metadata and URL standardization', () {
    test('exposes definition metadata and source identifier', () {
      final source = _githubSource(
        MockClient((request) async => http.Response('', 200)),
      );
      expect(source.name, 'Example App');
      expect(source.sourceIdentifier, 'CustomSource:example-github');
      expect(source.hosts, [
        'github.com',
        'api.github.com',
        'objects.githubusercontent.com',
      ]);
      expect(source.allowSubDomains, isFalse);
      expect(source.matchesHost('github.com'), isTrue);
      expect(source.matchesHost('api.github.com'), isTrue);
      expect(source.matchesHost('evilgithub.com'), isFalse);
    });

    test('matches wildcard hosts with subdomains enabled', () {
      final json = _githubDefinitionJson()..['hosts'] = ['*.example.com'];
      final source = _githubSource(
        MockClient((request) async => http.Response('', 200)),
        json: json,
      );
      expect(source.hosts, ['example.com']);
      expect(source.allowSubDomains, isTrue);
      expect(source.matchesHost('example.com'), isTrue);
      expect(source.matchesHost('dl.example.com'), isTrue);
      expect(source.matchesHost('a.b.example.com'), isTrue);
    });

    test('standardizes only URLs that match the URL patterns', () {
      final source = _githubSource(
        MockClient((request) async => http.Response('', 200)),
      );
      expect(
        source.standardizeUrl('https://github.com/example/app'),
        'https://github.com/example/app',
      );
      expect(
        source.standardizeUrl('https://github.com/example/app/'),
        'https://github.com/example/app/',
      );
      expect(
        () => source.standardizeUrl('https://github.com/example/other'),
        throwsA(isA<InvalidURLError>()),
      );
      expect(
        () => source.standardizeUrl('https://gitlab.com/example/app'),
        throwsA(isA<InvalidURLError>()),
      );
      expect(
        () => source.standardizeUrl('ftp://github.com/example/app'),
        throwsA(isA<ObtainiumError>()),
      );
    });

    test('returns notes as the source note', () async {
      final source = _githubSource(
        MockClient((request) async => http.Response('', 200)),
      );
      expect(await source.getSourceNote(), 'Releases from the GitHub API');
      final withoutNotes = _githubDefinitionJson()..remove('notes');
      final other = _githubSource(
        MockClient((request) async => http.Response('', 200)),
        json: withoutNotes,
      );
      expect(await other.getSourceNote(), isNull);
    });
  });

  group('CustomSource request steps and extractors', () {
    test('fetches GitHub API JSON and filters arm64 APKs', () async {
      http.Request? captured;
      final client = MockClient((request) async {
        captured = request;
        return http.Response(
          _githubReleaseBody(),
          200,
          headers: {'content-type': 'application/json'},
        );
      });
      final source = _githubSource(client);
      final details = await source.getLatestAPKDetails(
        'https://github.com/example/app',
        const {},
      );
      expect(details.version, '1.2.3');
      expect(details.names.author, 'Example Author');
      expect(details.names.name, 'Example App');
      expect(details.releaseDate, DateTime.utc(2025, 5, 1, 10));
      expect(details.changeLog, 'Changes in this release');
      expect(
        details.releaseUrl,
        'https://github.com/example/app/releases/tag/v1.2.3',
      );
      expect(_assets(details.apkUrls), [
        'app-arm64-v8a.apk => https://objects.githubusercontent.com/app-arm64-v8a.apk',
        'app-universal.apk => https://objects.githubusercontent.com/app-universal.apk',
      ]);
      expect(_assets(details.allAssetUrls), _assets(details.apkUrls));
      expect(captured!.method, 'GET');
      expect(
        captured!.url.toString(),
        'https://api.github.com/repos/example/app/releases/latest',
      );
      expect(captured!.headers['Accept'], 'application/vnd.github+json');
    });

    test('parses HTML pages with regex and CSS selectors', () async {
      final definition = CustomSourceDefinition.fromJson({
        'schemaVersion': 1,
        'id': 'html-demo',
        'name': 'HTML Demo',
        'author': 'HTML Author',
        'version': 1,
        'urlPatterns': [r'^https://downloads\.example\.com/apps/'],
        'hosts': ['downloads.example.com'],
        'requestSteps': [
          {
            'method': 'GET',
            'urlTemplate': '{url}',
            'extractors': [
              {
                'name': 'version',
                'type': 'regex',
                'expression': r'Download ([0-9.]+)',
                'group': 1,
              },
              {
                'name': 'links',
                'type': 'cssSelector',
                'expression': 'a.release',
                'attribute': 'href',
                'multiple': true,
              },
            ],
          },
        ],
        'versionRule': {'variable': 'version'},
        'assetExtraction': {
          'variables': ['links'],
        },
        'assetFilters': [
          {'format': 'apk', 'nameRegEx': r'\.apk$'},
        ],
      });
      final client = MockClient((request) async {
        expect(
          request.url.toString(),
          'https://downloads.example.com/apps/demo/',
        );
        return http.Response(
          '<html><body><h1>Download 2.0.1</h1>'
          '<a class="release" href="/files/app-2.0.1.apk">APK</a>'
          '<a class="release" href="/files/app-2.0.1.apk.sha256">SHA</a>'
          '</body></html>',
          200,
          headers: {'content-type': 'text/html; charset=utf-8'},
        );
      });
      final source = CustomSource(definition, client: client);
      final details = await source.getLatestAPKDetails(
        'https://downloads.example.com/apps/demo/',
        const {},
      );
      expect(details.version, '2.0.1');
      expect(details.names.name, 'HTML Demo');
      expect(details.names.author, 'HTML Author');
      expect(_assets(details.apkUrls), [
        'app-2.0.1.apk => https://downloads.example.com/files/app-2.0.1.apk',
      ]);
      expect(details.releaseUrl, 'https://downloads.example.com/apps/demo/');
    });

    test(
      'supports direct link definitions with the implicit url variable',
      () async {
        final definition = CustomSourceDefinition.fromJson({
          'schemaVersion': 1,
          'id': 'direct-demo',
          'name': 'Direct Demo',
          'author': '',
          'version': 1,
          'urlPatterns': [r'\.ipa$'],
          'hosts': ['dl.example.com'],
          'requestSteps': [
            {'method': 'GET', 'urlTemplate': '{url}'},
          ],
          'versionRule': {
            'from': 'url',
            'regex': r'App-([0-9.]+)\.ipa$',
            'group': 1,
          },
          'assetExtraction': {
            'variables': ['url'],
          },
          'assetFilters': [
            {'format': 'ipa'},
          ],
        });
        final requested = <String>[];
        final client = MockClient((request) async {
          requested.add(request.url.toString());
          return http.Response('ipa-bytes', 200);
        });
        final source = CustomSource(definition, client: client);
        final standardUrl = source.standardizeUrl(
          'https://dl.example.com/App-3.4.5.ipa',
        );
        final details = await source.getLatestAPKDetails(standardUrl, const {});
        expect(details.version, '3.4.5');
        expect(details.names.name, 'Direct Demo');
        expect(details.names.author, 'Direct Demo');
        expect(_assets(details.apkUrls), [
          'App-3.4.5.ipa => https://dl.example.com/App-3.4.5.ipa',
        ]);
        expect(requested, ['https://dl.example.com/App-3.4.5.ipa']);
      },
    );

    test(
      'auto-scans HTML and JSON responses when no asset extraction is set',
      () async {
        Map<String, dynamic> definitionFor(String pattern) => <String, dynamic>{
          'id': 'autoscan',
          'name': 'Auto Scan',
          'author': 'Auto Author',
          'version': 1,
          'urlPatterns': [pattern],
          'hosts': ['example.com', 'cdn.example.com'],
          'requestSteps': [
            {
              'method': 'GET',
              'urlTemplate': '{url}',
              'extractors': [
                {
                  'name': 'version',
                  'type': 'regex',
                  'expression': r'(v[0-9.]+)',
                },
              ],
            },
          ],
          'versionRule': {'variable': 'version'},
        };

        final htmlClient = MockClient((request) async {
          return http.Response(
            '<html><body>v1.0.0 '
            '<a href="https://cdn.example.com/apps/app-1.0.0.apk">APK</a>'
            '<a href="/files/readme.txt">TXT</a>'
            '<script>var u = "https://cdn.example.com/apps/app-1.0.0.apk";</script>'
            '</body></html>',
            200,
            headers: {'content-type': 'text/html'},
          );
        });
        final htmlSource = CustomSource(
          CustomSourceDefinition.fromJson(
            definitionFor(r'^https://example\.com/releases'),
          ),
          client: htmlClient,
        );
        final htmlDetails = await htmlSource.getLatestAPKDetails(
          'https://example.com/releases',
          const {},
        );
        expect(htmlDetails.version, 'v1.0.0');
        expect(_assets(htmlDetails.apkUrls), [
          'app-1.0.0.apk => https://cdn.example.com/apps/app-1.0.0.apk',
        ]);

        final jsonClient = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'release': 'v2.0.0',
              'files': [
                {'path': '/dl/app-2.0.0.apk'},
                {'path': 'https://cdn.example.com/dl/other.zip'},
              ],
            }),
            200,
          );
        });
        final jsonSource = CustomSource(
          CustomSourceDefinition.fromJson(
            definitionFor(r'^https://example\.com/api'),
          ),
          client: jsonClient,
        );
        final jsonDetails = await jsonSource.getLatestAPKDetails(
          'https://example.com/api',
          const {},
        );
        expect(jsonDetails.version, 'v2.0.0');
        expect(_assets(jsonDetails.apkUrls), [
          'app-2.0.0.apk => https://example.com/dl/app-2.0.0.apk',
        ]);
      },
    );

    test('runs multi-step requests with templates and urlEncode', () async {
      final json = _githubDefinitionJson(
        urlTemplate: 'https://api.github.com/start?target={url|urlEncode}',
        hosts: ['github.com', 'api.github.com', 'cdn.example.com'],
      );
      final steps = (json['requestSteps'] as List);
      final firstStep = steps.first as Map<String, dynamic>;
      firstStep['extractors'] = [
        {'name': 'next', 'type': 'jsonPath', 'expression': r'$.next'},
      ];
      steps.add({
        'method': 'GET',
        'urlTemplate': 'https://api.github.com{next}',
        'headers': {'X-Step': '2'},
        'extractors': [
          {'name': 'version', 'type': 'jsonPath', 'expression': r'$.tag'},
          {
            'name': 'names',
            'type': 'jsonPath',
            'expression': r'$.names[*]',
            'multiple': true,
          },
        ],
      });
      json['versionRule'] = {
        'from': 'variable',
        'variable': 'version',
        'regex': r'^v(.+)$',
        'group': 1,
      };
      json['assetExtraction'] = {
        'variables': ['names'],
        'urlTemplate': 'https://cdn.example.com/{value|urlEncode}',
      };
      json['assetFilters'] = [
        {'format': 'apk'},
      ];
      final requested = <String>[];
      final client = MockClient((request) async {
        requested.add(request.url.toString());
        if (request.url.path == '/start') {
          expect(
            request.url.queryParameters['target'],
            'https://github.com/example/app',
          );
          return http.Response(
            jsonEncode({'next': '/release?name=app%201'}),
            200,
          );
        }
        if (request.url.path == '/release') {
          expect(request.headers['X-Step'], '2');
          return http.Response(
            jsonEncode({
              'tag': 'v9.9.9',
              'names': ['app 1.apk', 'other.zip'],
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });
      final multiSource = CustomSource(
        CustomSourceDefinition.fromJson(json),
        client: client,
      );
      final details = await multiSource.getLatestAPKDetails(
        'https://github.com/example/app',
        const {},
      );
      expect(details.version, '9.9.9');
      expect(_assets(details.apkUrls), [
        'app 1.apk => https://cdn.example.com/app%201.apk',
      ]);
      expect(requested, [
        'https://api.github.com/start?target=https%3A%2F%2Fgithub.com%2Fexample%2Fapp',
        'https://api.github.com/release?name=app%201',
      ]);
    });

    test(
      'extracts custom object fields and skips objects without a URL',
      () async {
        final json = _githubDefinitionJson(
          includeDefaultAssets: false,
          assetFilters: [
            {'format': 'apk'},
          ],
          assetExtraction: {
            'variables': ['assets'],
            'urlField': 'file',
            'nameField': 'label',
          },
          extraExtractors: [
            {
              'name': 'assets',
              'type': 'jsonPath',
              'expression': r'$.files[*]',
              'multiple': true,
            },
          ],
        );
        final definition = CustomSourceDefinition.fromJson(json);
        final client = MockClient((request) async {
          return http.Response(
            jsonEncode({
              'name': 'Object App',
              'tag_name': 'v4.0.0',
              'files': [
                {
                  'file': 'https://objects.githubusercontent.com/custom.apk',
                  'label': 'My App.apk',
                },
                {'label': 'missing-url.apk'},
              ],
            }),
            200,
          );
        });
        final source = CustomSource(definition, client: client);
        final details = await source.getLatestAPKDetails(
          'https://github.com/example/app',
          const {},
        );
        expect(details.version, '4.0.0');
        expect(_assets(details.apkUrls), [
          'My App.apk => https://objects.githubusercontent.com/custom.apk',
        ]);
      },
    );

    test(
      'falls back to definition names when metadata extractors are absent',
      () async {
        final json = _githubDefinitionJson();
        final extractors =
            (json['requestSteps'] as List).first['extractors'] as List;
        extractors.removeWhere((e) {
          final name = (e as Map)['name'];
          return name == 'appName' ||
              name == 'releaseDate' ||
              name == 'changeLog' ||
              name == 'releaseUrl';
        });
        final definition = CustomSourceDefinition.fromJson(json);
        final client = MockClient(
          (request) async => http.Response(_githubReleaseBody(), 200),
        );
        final details = await CustomSource(
          definition,
          client: client,
        ).getLatestAPKDetails('https://github.com/example/app', const {});
        expect(details.version, '1.2.3');
        expect(details.names.name, 'Example App');
        expect(details.names.author, 'Example Author');
        expect(_assets(details.apkUrls), [
          'app-arm64-v8a.apk => https://objects.githubusercontent.com/app-arm64-v8a.apk',
          'app-universal.apk => https://objects.githubusercontent.com/app-universal.apk',
        ]);
      },
    );
  });

  group('CustomSource asset filters and track-only mode', () {
    test('applies format, name and architecture filters', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'name': 'Filters',
            'tag_name': 'v1.0.0',
            'assets': [
              {
                'name': 'app-arm64-v8a.apk',
                'browser_download_url':
                    'https://objects.githubusercontent.com/app-arm64-v8a.apk',
              },
              {
                'name': 'app-x86.apk',
                'browser_download_url':
                    'https://objects.githubusercontent.com/app-x86.apk',
              },
              {
                'name': 'app-x86_64.apk',
                'browser_download_url':
                    'https://objects.githubusercontent.com/app-x86_64.apk',
              },
              {
                'name': 'app-1.0.0.ipa',
                'browser_download_url':
                    'https://objects.githubusercontent.com/app-1.0.0.ipa',
              },
              {
                'name': 'app-debug.apk',
                'browser_download_url':
                    'https://objects.githubusercontent.com/app-debug.apk',
              },
            ],
          }),
          200,
        );
      });
      final x86 = _githubSource(
        client,
        json: _githubDefinitionJson(
          assetFilters: [
            {
              'format': 'apk',
              'arch': ['x86'],
            },
          ],
        ),
      );
      final x86Details = await x86.getLatestAPKDetails(
        'https://github.com/example/app',
        const {},
      );
      expect(x86Details.apkUrls.map((e) => e.key), ['app-x86.apk']);
      final combined = _githubSource(
        client,
        json: _githubDefinitionJson(
          assetFilters: [
            {'format': 'ipa'},
            {'format': 'apk', 'nameRegEx': r'arm64|x86_64'},
            {
              'format': 'apk',
              'nameRegEx': r'debug',
              'invertNameRegEx': true,
              'arch': ['arm64-v8a'],
            },
          ],
        ),
      );
      final combinedDetails = await combined.getLatestAPKDetails(
        'https://github.com/example/app',
        const {},
      );
      expect(combinedDetails.apkUrls.map((e) => e.key).toList(), [
        'app-arm64-v8a.apk',
        'app-x86_64.apk',
        'app-1.0.0.ipa',
      ]);
      final none = _githubSource(
        client,
        json: _githubDefinitionJson(
          assetFilters: [
            {
              'format': 'ipa',
              'arch': ['x86'],
            },
          ],
        ),
      );
      await expectLater(
        none.getLatestAPKDetails('https://github.com/example/app', const {}),
        throwsA(isA<NoAPKError>()),
      );
      final trackOnly = await none.getLatestAPKDetails(
        'https://github.com/example/app',
        const {'trackOnly': true},
      );
      expect(trackOnly.version, '1.0.0');
      expect(trackOnly.apkUrls, isEmpty);
    });

    test('ignores asset URLs on hosts outside the allow-list', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'name': 'Hosts',
            'tag_name': 'v1.0.0',
            'assets': [
              {
                'name': 'evil.apk',
                'browser_download_url': 'https://evil.example/evil.apk',
              },
              {
                'name': 'good.apk',
                'browser_download_url':
                    'https://objects.githubusercontent.com/good.apk',
              },
            ],
          }),
          200,
        );
      });
      final source = _githubSource(
        client,
        json: _githubDefinitionJson(
          assetFilters: [
            {'format': 'apk'},
          ],
        ),
      );
      final details = await source.getLatestAPKDetails(
        'https://github.com/example/app',
        const {},
      );
      expect(_assets(details.apkUrls), [
        'good.apk => https://objects.githubusercontent.com/good.apk',
      ]);
      final onlyEvil = _githubSource(
        client,
        json: _githubDefinitionJson(
          assetFilters: [
            {'format': 'apk', 'nameRegEx': r'^evil'},
          ],
        ),
      );
      await expectLater(
        onlyEvil.getLatestAPKDetails(
          'https://github.com/example/app',
          const {},
        ),
        throwsA(isA<NoAPKError>()),
      );
    });
  });

  group('CustomSource safety and errors', () {
    test('blocks hosts outside the allow-list before any request', () async {
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(_githubReleaseBody(), 200);
      });
      final source = _githubSource(
        client,
        json: _githubDefinitionJson(
          urlTemplate: 'https://api.evil.example/releases',
        ),
      );
      await expectLater(
        source.getLatestAPKDetails('https://github.com/example/app', const {}),
        _sourceError(
          CustomSourceErrorCodes.hostNotAllowed,
          'not in the custom source host allow-list',
        ),
      );
      expect(calls, 0);
    });

    test('blocks redirects to hosts outside the allow-list', () async {
      final requested = <String>[];
      final client = MockClient((request) async {
        requested.add(request.url.toString());
        return http.Response(
          '',
          302,
          headers: {'Location': 'https://evil.example/release'},
        );
      });
      final source = _githubSource(client);
      await expectLater(
        source.getLatestAPKDetails('https://github.com/example/app', const {}),
        _sourceError(CustomSourceErrorCodes.hostNotAllowed),
      );
      expect(requested, [
        'https://api.github.com/repos/example/app/releases/latest',
      ]);
    });

    test('blocks private hosts unless explicitly allowed', () async {
      Map<String, dynamic> localJson({bool allowPrivateHosts = false}) {
        final json = _githubDefinitionJson(
          urlTemplate: 'http://localhost:8080/release.json',
          hosts: ['localhost'],
        );
        json['urlPatterns'] = [r'^http://localhost:8080/app'];
        if (allowPrivateHosts) json['allowPrivateHosts'] = true;
        return json;
      }

      final localBody = jsonEncode({
        'name': 'Local App',
        'tag_name': 'v1.2.3',
        'assets': [
          {
            'name': 'app-arm64-v8a.apk',
            'browser_download_url': 'http://localhost:8080/app-arm64-v8a.apk',
          },
        ],
      });
      var calls = 0;
      final client = MockClient((request) async {
        calls++;
        return http.Response(localBody, 200);
      });
      final blocked = _githubSource(client, json: localJson());
      await expectLater(
        blocked.getLatestAPKDetails('http://localhost:8080/app', const {}),
        _sourceError(CustomSourceErrorCodes.privateHostBlocked, 'localhost'),
      );
      expect(calls, 0);

      final override = _githubSource(
        client,
        json: localJson(),
        allowPrivateHostsOverride: true,
      );
      final overrideDetails = await override.getLatestAPKDetails(
        'http://localhost:8080/app',
        const {},
      );
      expect(overrideDetails.version, '1.2.3');

      final definitionAllowed = _githubSource(
        client,
        json: localJson(allowPrivateHosts: true),
      );
      final definitionDetails = await definitionAllowed.getLatestAPKDetails(
        'http://localhost:8080/app',
        const {},
      );
      expect(definitionDetails.version, '1.2.3');
      expect(calls, 2);
    });

    test('enforces timeout, size limit and max step policies', () async {
      final slow = _githubSource(
        MockClient((request) async {
          await Future<void>.delayed(const Duration(milliseconds: 150));
          return http.Response(_githubReleaseBody(), 200);
        }),
        policy: const CustomSourceSafetyPolicy(
          requestTimeout: Duration(milliseconds: 20),
        ),
      );
      await expectLater(
        slow.getLatestAPKDetails('https://github.com/example/app', const {}),
        _sourceError(CustomSourceErrorCodes.timeout),
      );

      final big = _githubSource(
        MockClient((request) async => http.Response(_githubReleaseBody(), 200)),
        policy: const CustomSourceSafetyPolicy(maxResponseBytes: 10),
      );
      await expectLater(
        big.getLatestAPKDetails('https://github.com/example/app', const {}),
        _sourceError(CustomSourceErrorCodes.responseTooLarge),
      );

      final twoStepJson = _githubDefinitionJson();
      (twoStepJson['requestSteps'] as List).add({
        'method': 'GET',
        'urlTemplate': 'https://api.github.com/step2',
      });
      final tooManySteps = _githubSource(
        MockClient((request) async => http.Response(_githubReleaseBody(), 200)),
        json: twoStepJson,
        policy: const CustomSourceSafetyPolicy(maxRequestSteps: 1),
      );
      await expectLater(
        tooManySteps.getLatestAPKDetails(
          'https://github.com/example/app',
          const {},
        ),
        _sourceError(CustomSourceErrorCodes.httpError, 'limit is 1'),
      );
    });

    test(
      'reports HTTP, extraction and version rule failures clearly',
      () async {
        final notFound = _githubSource(
          MockClient((request) async => http.Response('missing', 404)),
        );
        await expectLater(
          notFound.getLatestAPKDetails(
            'https://github.com/example/app',
            const {},
          ),
          _sourceError(CustomSourceErrorCodes.httpError, 'HTTP 404'),
        );

        final badJson = _githubSource(
          MockClient((request) async => http.Response('not json', 200)),
        );
        await expectLater(
          badJson.getLatestAPKDetails(
            'https://github.com/example/app',
            const {},
          ),
          _sourceError(CustomSourceErrorCodes.extractionFailed, 'as JSON'),
        );

        final noVersionMatch = _githubSource(
          MockClient(
            (request) async => http.Response(
              jsonEncode({'tag_name': 'release', 'assets': []}),
              200,
            ),
          ),
          json:
              _githubDefinitionJson(
                  assetFilters: [
                    {'format': 'any'},
                  ],
                )
                ..['versionRule'] = {
                  'from': 'variable',
                  'variable': 'version',
                  'regex': r'^v(.+)$',
                  'group': 1,
                },
        );
        await expectLater(
          noVersionMatch.getLatestAPKDetails(
            'https://github.com/example/app',
            const {},
          ),
          _sourceError(CustomSourceErrorCodes.versionFailed, 'did not match'),
        );

        final missingVariable = _githubSource(
          MockClient(
            (request) async => http.Response(jsonEncode({'assets': []}), 200),
          ),
          json: _githubDefinitionJson(
            assetFilters: [
              {'format': 'any'},
            ],
          ),
        );
        await expectLater(
          missingVariable.getLatestAPKDetails(
            'https://github.com/example/app',
            const {},
          ),
          _sourceError(
            CustomSourceErrorCodes.versionFailed,
            'produced no value',
          ),
        );

        final badGroup = _githubSource(
          MockClient(
            (request) async => http.Response(
              jsonEncode({'tag_name': 'v1.2.3', 'assets': []}),
              200,
            ),
          ),
          json:
              _githubDefinitionJson(
                  assetFilters: [
                    {'format': 'any'},
                  ],
                )
                ..['versionRule'] = {
                  'from': 'variable',
                  'variable': 'version',
                  'regex': r'^v(.+)$',
                  'group': 3,
                },
        );
        await expectLater(
          badGroup.getLatestAPKDetails(
            'https://github.com/example/app',
            const {},
          ),
          _sourceError(
            CustomSourceErrorCodes.versionFailed,
            'group 3 is out of range',
          ),
        );

        final emptyVersion = _githubSource(
          MockClient(
            (request) async =>
                http.Response(jsonEncode({'tag_name': 'v', 'assets': []}), 200),
          ),
          json:
              _githubDefinitionJson(
                  assetFilters: [
                    {'format': 'any'},
                  ],
                )
                ..['versionRule'] = {
                  'from': 'variable',
                  'variable': 'version',
                  'regex': r'^v(.*)$',
                  'group': 1,
                },
        );
        await expectLater(
          emptyVersion.getLatestAPKDetails(
            'https://github.com/example/app',
            const {},
          ),
          _sourceError(CustomSourceErrorCodes.versionFailed, 'empty version'),
        );
      },
    );

    test('wraps unexpected template failures from asset urlTemplate', () async {
      final json = _githubDefinitionJson(
        assetExtraction: {
          'variables': ['assets'],
          'urlField': 'browser_download_url',
          'urlTemplate': 'https://objects.githubusercontent.com/{missing}',
        },
      );
      // urlTemplate validation rejects unknown variables at definition time.
      expect(
        () => CustomSourceDefinition.fromJson(json),
        throwsA(isA<CustomSourceDefinitionException>()),
      );
    });
  });
}

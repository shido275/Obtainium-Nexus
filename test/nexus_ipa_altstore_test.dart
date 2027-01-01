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
import 'package:obtainium/models/app.dart';
import 'package:obtainium/nexus/ipa/altstore_source.dart';

const _repoUrl = 'https://source.example.com/apps.json';

Map<String, dynamic> _exampleApp() => {
  'name': 'Example App',
  'bundleIdentifier': 'com.example.app',
  'developerName': 'Example Dev',
  'localizedDescription': 'An example app',
  'iconURL': 'https://source.example.com/icon.png',
  'versions': [
    {
      'version': '1.0.0',
      'date': '2026-01-01T00:00:00Z',
      'localizedDescription': 'First release',
      'downloadURL': 'https://dl.example.com/Example-1.0.0.ipa',
      'size': 1000,
      'minOSVersion': '14.0',
    },
    {
      'version': '2.0.0',
      'date': '2026-06-01T00:00:00Z',
      'localizedDescription': 'Second release',
      'downloadURL': 'https://dl.example.com/Example-2.0.0.ipa',
      'size': 2000,
      'minOSVersion': '16.0',
    },
  ],
  'betaVersions': [
    {
      'version': '3.1.0-beta',
      'date': '2026-08-01T00:00:00Z',
      'downloadURL': 'https://dl.example.com/Example-3.1.0-beta.ipa',
      'size': 3000,
      'minOSVersion': '17.0',
    },
  ],
};

Map<String, dynamic> _secondApp() => {
  'name': 'Second App',
  'bundleIdentifier': 'com.example.second',
  'developerName': 'Second Dev',
  'versions': [
    {
      'version': '0.5',
      'date': '2025-12-01T00:00:00Z',
      'downloadURL': 'relative/Second-0.5.ipa',
      'minOSVersion': '15.0',
    },
    {
      'version': '0.4',
      'date': '2025-11-01T00:00:00Z',
      'downloadURL': 'https://dl.example.com/Second-0.4.ipa',
      'minOSVersion': '14.0',
    },
  ],
};

String _repoJson({List<Map<String, dynamic>>? apps}) => jsonEncode({
  'name': 'Example Source',
  'identifier': 'com.example.source',
  'subtitle': 'Example apps',
  'iconURL': 'icon.png',
  'apps': apps ?? [_exampleApp(), _secondApp()],
});

AltStoreSource _sourceWithBody(
  String body, {
  int statusCode = 200,
  int maxResponseBytes = 5 * 1024 * 1024,
  void Function(Uri uri)? onRequest,
}) {
  final client = MockClient((request) async {
    onRequest?.call(request.url);
    return http.Response(
      body,
      statusCode,
      headers: {'content-type': 'application/json; charset=utf-8'},
    );
  });
  return AltStoreSource(
    repoUrl: _repoUrl,
    client: client,
    maxResponseBytes: maxResponseBytes,
  );
}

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

  group('normalizeAltStoreRepoUrl', () {
    test('accepts http(s) URLs and app schemes', () {
      expect(normalizeAltStoreRepoUrl('  $_repoUrl#frag  '), _repoUrl);
      expect(
        normalizeAltStoreRepoUrl(
          'altstore://source/${Uri.encodeComponent(_repoUrl)}',
        ),
        _repoUrl,
      );
      expect(normalizeAltStoreRepoUrl('feather://source/$_repoUrl'), _repoUrl);
      expect(
        normalizeAltStoreRepoUrl(
          'sidestore://source/${Uri.encodeComponent(_repoUrl)}',
        ),
        _repoUrl,
      );
    });

    test('rejects empty and non-http URLs', () {
      expect(
        () => normalizeAltStoreRepoUrl(''),
        throwsA(isA<AltStoreFormatException>()),
      );
      expect(
        () => normalizeAltStoreRepoUrl('file:///tmp/apps.json'),
        throwsA(isA<AltStoreFormatException>()),
      );
      expect(
        () => normalizeAltStoreRepoUrl('not a url'),
        throwsA(isA<AltStoreFormatException>()),
      );
    });
  });

  group('AltStoreRepoParser', () {
    test('parses a source index with relative URLs resolved', () {
      final repo = AltStoreRepoParser.parse(
        _repoJson(),
        baseUri: Uri.parse(_repoUrl),
      );
      expect(repo.name, 'Example Source');
      expect(repo.identifier, 'com.example.source');
      expect(repo.subtitle, 'Example apps');
      expect(repo.iconUrl, 'https://source.example.com/icon.png');
      expect(repo.apps, hasLength(2));
      final app = repo.apps.first;
      expect(app.name, 'Example App');
      expect(app.bundleIdentifier, 'com.example.app');
      expect(app.developerName, 'Example Dev');
      expect(app.versions, hasLength(2));
      expect(app.versions.first.version, '1.0.0');
      expect(app.versions.first.minOsVersion, '14.0');
      expect(app.versions.first.size, 1000);
      expect(app.versions.first.isBeta, isFalse);
      expect(app.betaVersions.single.version, '3.1.0-beta');
      expect(app.betaVersions.single.isBeta, isTrue);
      final second = repo.apps[1];
      expect(
        second.versions.first.downloadUrl,
        'https://source.example.com/relative/Second-0.5.ipa',
      );
    });

    test('rejects malformed source documents with clear messages', () {
      expect(
        () => AltStoreRepoParser.parse('not json'),
        throwsA(
          isA<AltStoreFormatException>().having(
            (e) => e.message,
            'message',
            contains('not valid JSON'),
          ),
        ),
      );
      expect(
        () => AltStoreRepoParser.parse('[]'),
        throwsA(
          isA<AltStoreFormatException>().having(
            (e) => e.message,
            'message',
            contains('root must be a JSON object'),
          ),
        ),
      );
      expect(
        () => AltStoreRepoParser.parse('{"identifier":"x","apps":[]}'),
        throwsA(
          isA<AltStoreFormatException>().having(
            (e) => e.message,
            'message',
            contains('name'),
          ),
        ),
      );
      expect(
        () => AltStoreRepoParser.parse('{"name":"x","identifier":"y"}'),
        throwsA(
          isA<AltStoreFormatException>().having(
            (e) => e.message,
            'message',
            contains('apps must be a list'),
          ),
        ),
      );
      final badApp = jsonEncode({
        'name': 'Broken',
        'identifier': 'broken',
        'apps': [
          {
            'name': 'Broken App',
            'bundleIdentifier': 'com.example.broken',
            'versions': [],
          },
        ],
      });
      expect(
        () => AltStoreRepoParser.parse(badApp),
        throwsA(
          isA<AltStoreFormatException>().having(
            (e) => e.message,
            'message',
            contains('apps[0].versions'),
          ),
        ),
      );
      expect(
        () => AltStoreRepoParser.parse(
          jsonEncode({
            'name': 'Broken',
            'identifier': 'broken',
            'apps': [
              {
                'name': 'Broken App',
                'bundleIdentifier': 'not a bundle id',
                'versions': [
                  {'version': '1.0', 'downloadURL': 'https://x.test/a.ipa'},
                ],
              },
            ],
          }),
        ),
        throwsA(
          isA<AltStoreFormatException>().having(
            (e) => e.message,
            'message',
            contains('bundleIdentifier'),
          ),
        ),
      );
      expect(
        () => AltStoreRepoParser.parse(
          jsonEncode({
            'name': 'Broken',
            'identifier': 'broken',
            'apps': [
              {
                'name': 'Broken App',
                'bundleIdentifier': 'com.example.broken',
                'versions': [
                  {'version': '1.0', 'downloadURL': 'ftp://x.test/a.ipa'},
                ],
              },
            ],
          }),
        ),
        throwsA(
          isA<AltStoreFormatException>().having(
            (e) => e.message,
            'message',
            contains('http'),
          ),
        ),
      );
      expect(
        () => AltStoreRepoParser.parse(
          jsonEncode({
            'name': 'Broken',
            'identifier': 'broken',
            'apps': [
              {
                'name': 'Broken App',
                'bundleIdentifier': 'com.example.broken',
                'versions': [
                  {
                    'version': '1.0',
                    'date': 'not a date',
                    'downloadURL': 'https://x.test/a.ipa',
                  },
                ],
              },
            ],
          }),
        ),
        throwsA(
          isA<AltStoreFormatException>().having(
            (e) => e.message,
            'message',
            contains('date'),
          ),
        ),
      );
      expect(
        () => AltStoreRepoParser.parse(
          jsonEncode({
            'name': 'Broken',
            'identifier': 'broken',
            'apps': [
              {
                'name': 'Broken App',
                'bundleIdentifier': 'com.example.broken',
                'versions': [
                  {
                    'version': '1.0',
                    'size': -1,
                    'downloadURL': 'https://x.test/a.ipa',
                  },
                ],
              },
            ],
          }),
        ),
        throwsA(isA<AltStoreFormatException>()),
      );
    });
  });

  group('AltStoreSource', () {
    test('exposes the repo host and a stable source identifier', () {
      final source = _sourceWithBody(_repoJson());
      expect(source.hosts, ['source.example.com']);
      expect(source.sourceIdentifier, 'AltStoreSource:$_repoUrl');
      expect(source.neverAutoSelect, isTrue);
      expect(source.name, 'AltStore');
    });

    test('fetches the repo and returns the latest IPA release', () async {
      Uri? requested;
      final source = _sourceWithBody(
        _repoJson(),
        onRequest: (uri) => requested = uri,
      );
      final details = await source.getLatestAPKDetails(_repoUrl, const {
        'appIdOrName': 'com.example.app',
      });
      expect(requested, Uri.parse(_repoUrl));
      expect(details.version, '2.0.0');
      expect(details.appId, 'com.example.app');
      expect(details.names.author, 'Example Dev');
      expect(details.names.name, 'Example App');
      expect(details.apkSizeBytes, 2000);
      expect(details.releaseDate, DateTime.parse('2026-06-01T00:00:00Z'));
      expect(details.changeLog, 'Second release');
      expect(details.apkUrls, hasLength(1));
      expect(details.apkUrls.single.key, 'Example-2.0.0.ipa');
      expect(
        details.apkUrls.single.value,
        'https://dl.example.com/Example-2.0.0.ipa',
      );
    });

    test(
      'auto-selects the only app and resolves relative download URLs',
      () async {
        final single = AltStoreSource(
          repoUrl: _repoUrl,
          client: MockClient(
            (request) async =>
                http.Response(_repoJson(apps: [_secondApp()]), 200),
          ),
        );
        final details = await single.getLatestAPKDetails(_repoUrl, const {});
        expect(details.version, '0.5');
        expect(details.appId, 'com.example.second');
        expect(details.names.author, 'Second Dev');
        expect(
          details.apkUrls.single.value,
          'https://source.example.com/relative/Second-0.5.ipa',
        );
        expect(details.apkSizeBytes, isNull);
      },
    );

    test(
      'requires an app selector when the repo lists multiple apps',
      () async {
        final source = _sourceWithBody(_repoJson());
        await expectLater(
          source.getLatestAPKDetails(_repoUrl, const {}),
          throwsA(
            isA<ObtainiumError>().having(
              (e) => e.message,
              'message',
              contains('lists 2 apps'),
            ),
          ),
        );
      },
    );

    test('selects apps by bundle ID, name or unique substring', () async {
      final source = _sourceWithBody(_repoJson());
      final byName = await source.getLatestAPKDetails(_repoUrl, const {
        'appIdOrName': 'example app',
      });
      expect(byName.appId, 'com.example.app');
      final byBundle = await source.getLatestAPKDetails(_repoUrl, const {
        'appIdOrName': 'COM.EXAMPLE.SECOND',
      });
      expect(byBundle.appId, 'com.example.second');
      final bySubstring = await source.getLatestAPKDetails(_repoUrl, const {
        'appIdOrName': 'second',
      });
      expect(bySubstring.appId, 'com.example.second');
      await expectLater(
        source.getLatestAPKDetails(_repoUrl, const {'appIdOrName': 'missing'}),
        throwsA(
          isA<ObtainiumError>().having(
            (e) => e.message,
            'message',
            contains('not found'),
          ),
        ),
      );
    });

    test('filters versions by maximum iOS version', () async {
      final source = _sourceWithBody(_repoJson());
      final oldIos = await source.getLatestAPKDetails(_repoUrl, const {
        'appIdOrName': 'com.example.app',
        'maxIosVersion': '15.0',
      });
      expect(oldIos.version, '1.0.0');
      expect(
        oldIos.apkUrls.single.value,
        'https://dl.example.com/Example-1.0.0.ipa',
      );
      await expectLater(
        source.getLatestAPKDetails(_repoUrl, const {
          'appIdOrName': 'com.example.app',
          'maxIosVersion': '13.0',
        }),
        throwsA(
          isA<ObtainiumError>().having(
            (e) => e.message,
            'message',
            contains('No versions'),
          ),
        ),
      );
    });

    test('includes beta versions only when enabled', () async {
      final source = _sourceWithBody(_repoJson());
      final stable = await source.getLatestAPKDetails(_repoUrl, const {
        'appIdOrName': 'com.example.app',
      });
      expect(stable.version, '2.0.0');
      final withBetas = await source.getLatestAPKDetails(_repoUrl, const {
        'appIdOrName': 'com.example.app',
        'includeAltStoreBetas': true,
      });
      expect(withBetas.version, '3.1.0-beta');
      expect(
        withBetas.apkUrls.single.value,
        'https://dl.example.com/Example-3.1.0-beta.ipa',
      );
    });

    test('uses a preloaded repo without network access', () async {
      final repo = AltStoreRepoParser.parse(
        _repoJson(),
        baseUri: Uri.parse(_repoUrl),
      );
      var requested = false;
      final source = AltStoreSource(
        repoUrl: _repoUrl,
        repo: repo,
        client: MockClient((request) async {
          requested = true;
          throw StateError('network should not be used');
        }),
      );
      final details = await source.getLatestAPKDetails(_repoUrl, const {
        'appIdOrName': 'com.example.app',
      });
      expect(requested, isFalse);
      expect(details.version, '2.0.0');
      expect(source.name, 'Example Source');
    });

    test('maps HTTP, size and format failures to ObtainiumError', () async {
      final failing = _sourceWithBody('server error', statusCode: 500);
      await expectLater(
        failing.getLatestAPKDetails(_repoUrl, const {
          'appIdOrName': 'com.example.app',
        }),
        throwsA(
          isA<HTTPStatusError>().having((e) => e.statusCode, 'status', 500),
        ),
      );
      final oversized = _sourceWithBody(_repoJson(), maxResponseBytes: 20);
      await expectLater(
        oversized.getLatestAPKDetails(_repoUrl, const {
          'appIdOrName': 'com.example.app',
        }),
        throwsA(
          isA<ObtainiumError>().having(
            (e) => e.message,
            'message',
            contains('too large'),
          ),
        ),
      );
      final malformed = _sourceWithBody('{"name":"x"}');
      await expectLater(
        malformed.getLatestAPKDetails(_repoUrl, const {}),
        throwsA(
          isA<ObtainiumError>().having(
            (e) => e.message,
            'message',
            contains('Invalid AltStore source'),
          ),
        ),
      );
    });

    test('validates URLs for selection and update checks', () {
      final source = _sourceWithBody(_repoJson());
      expect(source.sourceSpecificStandardizeURL('$_repoUrl#frag'), _repoUrl);
      expect(
        source.sourceSpecificStandardizeURL(
          'https://source.example.com/other.json',
        ),
        'https://source.example.com/other.json',
      );
      expect(
        () => source.sourceSpecificStandardizeURL(
          'https://other.example.com/apps.json',
          forSelection: true,
        ),
        throwsA(isA<InvalidURLError>()),
      );
      expect(
        () => source.sourceSpecificStandardizeURL(
          'https://source.example.com/other.json',
          forSelection: true,
        ),
        throwsA(isA<InvalidURLError>()),
      );
      expect(
        () => source.sourceSpecificStandardizeURL(
          'https://source.example.com/apps.json',
          forSelection: true,
        ),
        returnsNormally,
      );
    });

    test('postProcessApp marks the app as an IPA', () {
      final source = _sourceWithBody(_repoJson());
      const app = App(
        id: 'com.example.app',
        url: _repoUrl,
        author: 'Example Dev',
        name: 'Example App',
        latestVersion: '2.0.0',
        preferredApkIndex: 0,
        additionalSettings: {'appIdOrName': 'com.example.app'},
      );
      final processed = source.postProcessApp(app);
      expect(processed.packageFormat, PackageFormat.ipa);
      expect(processed.id, 'com.example.app');
    });
  });
}

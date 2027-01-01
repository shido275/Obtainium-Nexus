import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/nexus/ipa/ipa_models.dart';

App _app({PackageFormat packageFormat = PackageFormat.apk}) => App(
  id: 'com.example.app',
  url: 'https://example.com/app',
  author: 'Example',
  name: 'Example App',
  latestVersion: '1.0.0',
  preferredApkIndex: 0,
  packageFormat: packageFormat,
  additionalSettings: const {'trackOnly': false},
  pinned: true,
  categories: const ['tools'],
);

void main() {
  group('IpaAssetSelector.isIpaName', () {
    test('matches .ipa names case-insensitively', () {
      expect(IpaAssetSelector.isIpaName('Example.ipa'), isTrue);
      expect(IpaAssetSelector.isIpaName('Example.IPA'), isTrue);
      expect(
        IpaAssetSelector.isIpaName('https://example.com/Example.ipa'),
        isTrue,
      );
      expect(
        IpaAssetSelector.isIpaName('https://example.com/Example.ipa?x=1'),
        isTrue,
      );
    });

    test('rejects non-IPA names', () {
      expect(IpaAssetSelector.isIpaName('Example.apk'), isFalse);
      expect(IpaAssetSelector.isIpaName('Example.ipa.zip'), isFalse);
      expect(IpaAssetSelector.isIpaName(''), isFalse);
    });
  });

  group('IpaAssetSelector.isIpaUrl', () {
    test('accepts http and https IPA URLs', () {
      expect(IpaAssetSelector.isIpaUrl('https://example.com/App.ipa'), isTrue);
      expect(IpaAssetSelector.isIpaUrl('http://example.com/App.ipa'), isTrue);
    });

    test('rejects other schemes, hosts and extensions', () {
      expect(IpaAssetSelector.isIpaUrl('ftp://example.com/App.ipa'), isFalse);
      expect(IpaAssetSelector.isIpaUrl('file:///tmp/App.ipa'), isFalse);
      expect(IpaAssetSelector.isIpaUrl('https:///App.ipa'), isFalse);
      expect(IpaAssetSelector.isIpaUrl('https://example.com/App.apk'), isFalse);
      expect(IpaAssetSelector.isIpaUrl('not a url'), isFalse);
    });
  });

  group('IpaAssetSelector.select', () {
    final assets = <MapEntry<String, String>>[
      const MapEntry('Example-1.2.ipa', 'https://example.com/Example-1.2.ipa'),
      const MapEntry('Example-1.2.apk', 'https://example.com/Example-1.2.apk'),
      const MapEntry(
        'Example-1.2-arm64.ipa',
        'https://example.com/Example-1.2-arm64.ipa',
      ),
      const MapEntry(
        'Example-1.2-aarch64.ipa',
        'https://example.com/Example-1.2-aarch64.ipa',
      ),
      const MapEntry(
        'Example-1.2-x64.ipa',
        'https://example.com/Example-1.2-x64.ipa',
      ),
      const MapEntry('', 'https://cdn.example.com/Files/Example-2.0.ipa'),
      const MapEntry(
        'Example-1.2-extra.ipa',
        'https://example.com/Example-1.2-extra.ipa',
      ),
      const MapEntry(
        'Example-1.2-extra.ipa',
        'https://example.com/Example-1.2-extra.ipa',
      ),
    ];

    test('selects only IPA assets with names derived from URLs', () {
      final result = IpaAssetSelector.select([
        const MapEntry(
          'Example-1.2.ipa',
          'https://example.com/Example-1.2.ipa',
        ),
        const MapEntry(
          'Example-1.2.apk',
          'https://example.com/Example-1.2.apk',
        ),
        const MapEntry('', 'https://cdn.example.com/Files/Example-2.0.ipa'),
      ]);
      expect(result.map((e) => e.name), ['Example-1.2.ipa', 'Example-2.0.ipa']);
      expect(result.last.url, 'https://cdn.example.com/Files/Example-2.0.ipa');
    });

    test('applies name filters and inversion', () {
      final filtered = IpaAssetSelector.select(
        assets,
        nameFilter: r'Example-1\.2\.ipa$',
      );
      expect(filtered.map((e) => e.name), ['Example-1.2.ipa']);
      final inverted = IpaAssetSelector.select(
        assets,
        nameFilter: 'arm64',
        invertNameFilter: true,
      );
      expect(
        inverted.map((e) => e.name).contains('Example-1.2-arm64.ipa'),
        isFalse,
      );
      expect(inverted.map((e) => e.name).contains('Example-1.2.ipa'), isTrue);
    });

    test('filters by architecture aliases', () {
      final arm64 = IpaAssetSelector.select(
        assets,
        nameFilter: 'Example-1.2',
        arch: 'arm64',
      );
      expect(arm64.map((e) => e.name), [
        'Example-1.2-arm64.ipa',
        'Example-1.2-aarch64.ipa',
      ]);
      final x64 = IpaAssetSelector.select(
        assets,
        nameFilter: 'Example-1.2',
        arch: 'x86_64',
      );
      expect(x64.map((e) => e.name), ['Example-1.2-x64.ipa']);
    });

    test('returns nothing for non-IPA formats and deduplicates URLs', () {
      expect(IpaAssetSelector.select(assets, format: 'apk'), isEmpty);
      final result = IpaAssetSelector.select(assets);
      expect(
        result
            .where((e) => e.url == 'https://example.com/Example-1.2-extra.ipa')
            .length,
        1,
      );
    });

    test('throws on an invalid name filter regex', () {
      expect(
        () => IpaAssetSelector.select(assets, nameFilter: '['),
        throwsA(isA<IpaAssetException>()),
      );
    });

    test('selectSingle picks the last match or throws', () {
      final selected = IpaAssetSelector.selectSingle([
        const MapEntry('One.ipa', 'https://example.com/One.ipa'),
        const MapEntry('Two.ipa', 'https://example.com/Two.ipa'),
      ]);
      expect(selected.name, 'Two.ipa');
      expect(
        () => IpaAssetSelector.selectSingle(const []),
        throwsA(isA<IpaAssetException>()),
      );
    });
  });

  group('IPA app helpers', () {
    test('markAsIpa sets the package format and keeps other fields', () {
      final app = _app();
      final marked = markAsIpa(app);
      expect(marked.packageFormat, PackageFormat.ipa);
      expect(isIpaApp(marked), isTrue);
      expect(marked.pinned, isTrue);
      expect(marked.categories, ['tools']);
      expect(marked.additionalSettings, {'trackOnly': false});
      expect(isIpaApp(app), isFalse);
    });
  });
}

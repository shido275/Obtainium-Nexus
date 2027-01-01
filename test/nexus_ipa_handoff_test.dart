import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/nexus/ipa/ipa_handoff.dart';

App _ipaApp() => const App(
  id: 'com.example.app',
  url: 'https://source.example.com/apps.json',
  author: 'Example Dev',
  name: 'Example App',
  latestVersion: '2.0.0',
  packageFormat: PackageFormat.ipa,
  preferredApkIndex: 0,
  additionalSettings: {},
);

void main() {
  group('IpaHandoffPlanner URL builders', () {
    const hosted = 'https://dl.example.com/Example-2.0.0.ipa';

    test('builds SideStore and AltStore install URLs', () {
      for (final entry in {
        'sidestore': IpaHandoffPlanner.sideStoreInstallUrl(hosted),
        'altstore': IpaHandoffPlanner.altStoreInstallUrl(hosted),
        'altstore-classic': IpaHandoffPlanner.altStoreClassicInstallUrl(hosted),
        'apple-magnifier': IpaHandoffPlanner.trollStoreInstallUrl(hosted),
      }.entries) {
        final uri = Uri.parse(entry.value);
        expect(uri.scheme, entry.key);
        expect(uri.host, 'install');
        expect(uri.queryParameters['url'], hosted);
      }
    });

    test('builds Feather install and source URLs', () {
      expect(
        IpaHandoffPlanner.featherInstallUrl(hosted),
        'feather://install/$hosted',
      );
      expect(
        IpaHandoffPlanner.featherSourceUrl(
          'https://source.example.com/apps.json',
        ),
        'feather://source/https://source.example.com/apps.json',
      );
    });

    test('rejects non-https hosted URLs', () {
      for (final url in [
        'http://dl.example.com/Example.ipa',
        'file:///tmp/Example.ipa',
        'javascript:alert(1)',
        '',
        'not a url',
      ]) {
        expect(
          () => IpaHandoffPlanner.sideStoreInstallUrl(url),
          throwsA(isA<IpaHandoffException>()),
          reason: url,
        );
        expect(
          () => IpaHandoffPlanner.featherInstallUrl(url),
          throwsA(isA<IpaHandoffException>()),
          reason: url,
        );
      }
      expect(IpaHandoffPlanner.validateHostedIpaUrl(null), isNull);
      expect(
        IpaHandoffPlanner.validateHostedIpaUrl('http://x.test/a.ipa'),
        isNull,
      );
    });
  });

  group('IpaHandoffPlanner.buildOptions', () {
    const hosted = 'https://dl.example.com/Example-2.0.0.ipa';

    test(
      'local file only offers save, share, copy path and mark installed',
      () {
        final kinds = IpaHandoffPlanner.buildOptions(
          localPath: '/tmp/Example.ipa',
          sideStoreInstalled: true,
          altStoreInstalled: true,
          featherInstalled: true,
          trollStorePresent: true,
        ).map((o) => o.kind).toList();
        expect(kinds, [
          IpaHandoffKind.saveFile,
          IpaHandoffKind.shareSheet,
          IpaHandoffKind.copyPath,
          IpaHandoffKind.markInstalled,
        ]);
      },
    );

    test('remote URL offers hand-offs only for installed apps', () {
      final options = IpaHandoffPlanner.buildOptions(
        remoteUrl: hosted,
        sideStoreInstalled: true,
        altStoreInstalled: false,
        featherInstalled: true,
      );
      final kinds = options.map((o) => o.kind).toList();
      expect(kinds, [
        IpaHandoffKind.sideStore,
        IpaHandoffKind.feather,
        IpaHandoffKind.copyUrl,
        IpaHandoffKind.markInstalled,
      ]);
      expect(options.every((o) => o.labelKey.isNotEmpty), isTrue);
      final sideStore = options.first;
      expect(sideStore.uri, IpaHandoffPlanner.sideStoreInstallUrl(hosted));
      expect(sideStore.value, hosted);
      expect(sideStore.requiresRemoteUrl, isTrue);
    });

    test('AltStore adds both classic and standard schemes', () {
      final kinds = IpaHandoffPlanner.buildOptions(
        remoteUrl: hosted,
        altStoreInstalled: true,
      ).map((o) => o.kind).toList();
      expect(kinds, [
        IpaHandoffKind.altStore,
        IpaHandoffKind.altStoreClassic,
        IpaHandoffKind.copyUrl,
        IpaHandoffKind.markInstalled,
      ]);
    });

    test('TrollStore is offered only when present', () {
      final without = IpaHandoffPlanner.buildOptions(
        remoteUrl: hosted,
      ).map((o) => o.kind).toList();
      expect(without, contains(IpaHandoffKind.copyUrl));
      expect(without, isNot(contains(IpaHandoffKind.trollStore)));
      final withTroll = IpaHandoffPlanner.buildOptions(
        remoteUrl: hosted,
        trollStorePresent: true,
      ).map((o) => o.kind).toList();
      expect(withTroll, contains(IpaHandoffKind.trollStore));
    });

    test('combines local and remote hand-offs', () {
      final kinds = IpaHandoffPlanner.buildOptions(
        localPath: '/tmp/Example.ipa',
        remoteUrl: hosted,
        sideStoreInstalled: true,
      ).map((o) => o.kind).toList();
      expect(kinds, [
        IpaHandoffKind.saveFile,
        IpaHandoffKind.shareSheet,
        IpaHandoffKind.copyPath,
        IpaHandoffKind.sideStore,
        IpaHandoffKind.copyUrl,
        IpaHandoffKind.markInstalled,
      ]);
    });

    test('ignores a non-https remote URL and empty local path', () {
      final kinds = IpaHandoffPlanner.buildOptions(
        localPath: '  ',
        remoteUrl: 'http://dl.example.com/Example.ipa',
        sideStoreInstalled: true,
      ).map((o) => o.kind).toList();
      expect(kinds, [IpaHandoffKind.markInstalled]);
    });
  });

  group('IpaHandoffPlanner.markInstalledVersion', () {
    test('sets the installed version without touching other fields', () {
      final app = _ipaApp();
      final updated = IpaHandoffPlanner.markInstalledVersion(
        app,
        version: ' 2.0.0 ',
      );
      expect(updated.installedVersion, '2.0.0');
      expect(updated.latestVersion, '2.0.0');
      expect(updated.packageFormat, PackageFormat.ipa);
      expect(app.installedVersion, isNull);
    });

    test('rejects an empty version', () {
      expect(
        () => IpaHandoffPlanner.markInstalledVersion(_ipaApp(), version: '   '),
        throwsA(isA<IpaHandoffException>()),
      );
    });
  });

  group('SchemeTrollStoreDetector', () {
    test('reports availability from the URL scheme check', () async {
      String? checked;
      final available = SchemeTrollStoreDetector((url) async {
        checked = url;
        return true;
      });
      expect(await available.isTrollStoreAvailable(), isTrue);
      expect(checked, SchemeTrollStoreDetector.detectionUrl);
      expect(
        await SchemeTrollStoreDetector(
          (url) async => false,
        ).isTrollStoreAvailable(),
        isFalse,
      );
    });

    test('returns false when the scheme check throws', () async {
      final detector = SchemeTrollStoreDetector(
        (url) async => throw StateError('platform failure'),
      );
      expect(await detector.isTrollStoreAvailable(), isFalse);
    });
  });
}

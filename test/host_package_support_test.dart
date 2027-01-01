import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:obtainium/app_sources/direct_apk_link.dart';
import 'package:obtainium/app_sources/github.dart';
import 'package:obtainium/app_sources/html.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/nexus/packages/download_file_cleanup.dart';
import 'package:obtainium/nexus/packages/host_package_support.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/providers/source_provider.dart';
import 'package:obtainium/services/apk_version_service.dart';
import 'package:shared_preferences/shared_preferences.dart';

class _PageHtml extends HTML {
  _PageHtml(this.page, {super.apkVersionService});

  final String page;

  @override
  Future<http.Response> sourceRequest(
    String url,
    Map<String, dynamic> additionalSettings, {
    bool followRedirects = true,
    Object? postBody,
    Map<String, String>? headers,
  }) async =>
      http.Response(page, 200, request: http.Request('GET', Uri.parse(url)));
}

class _FailingApkVersionService extends ApkVersionService {
  @override
  Future<String> readVersion(
    String url, {
    required Map<String, dynamic> additionalSettings,
    Map<String, String>? headers,
    required bool allowVersionCode,
  }) => throw StateError('APK version reader must not run for native packages');
}

class _HostSource extends AppSource {
  _HostSource(this.assets);

  final List<MapEntry<String, String>> assets;

  @override
  String sourceSpecificStandardizeURL(
    String url, {
    bool forSelection = false,
  }) => url;

  @override
  Future<APKDetails> getLatestAPKDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async => APKDetails(
    '1.0',
    assets,
    const AppNames('Example', 'App'),
    appId: 'com.example.app',
  );
}

Map<String, dynamic> _githubRelease(List<Map<String, String>> assets) => {
  'tag_name': 'v1.0.0',
  'name': 'v1.0.0',
  'body': '',
  'prerelease': false,
  'draft': false,
  'published_at': '2026-01-01T00:00:00Z',
  'assets': <Map<String, dynamic>>[
    for (final asset in assets)
      <String, dynamic>{
        'name': asset['name'],
        'url': asset['api'],
        'browser_download_url': asset['browser'],
        'updated_at': '2026-01-01T00:00:00Z',
      },
  ],
  'tarball_url': null,
  'zipball_url': null,
  'html_url': 'https://github.com/owner/repo/releases/tag/v1.0.0',
};

Future<APKDetails> _fetchGitHub(List<Map<String, String>> assets) =>
    GitHub().fetchReleaseDetailsWithTagFallback(
      'https://github.com/owner/repo',
      {
        'sortMethodChoice': 'date',
        'updateHealthArchived': 'off',
        'minimumUpdateAgeDays': '0',
      },
      (useTagUrl) async =>
          'https://api.github.com/repos/owner/repo/'
          '${useTagUrl ? 'tags' : 'releases'}?per_page=100',
      null,
      releaseListLoader: (url) async => [_githubRelease(assets)],
    );

Future<App> _getHostApp(
  List<MapEntry<String, String>> assets, {
  Map<String, dynamic> extra = const {},
  App? currentApp,
}) => SourceProvider().getApp(_HostSource(assets), 'https://example.com/app', {
  'minimumUpdateAgeDays': '0',
  'autoApkFilterByArch': false,
  ...extra,
}, currentApp: currentApp);

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  const pathChannel = MethodChannel('plugins.flutter.io/path_provider');
  const deviceChannel = MethodChannel('dev.fluttercommunity.plus/device_info');

  setUp(() {
    NexusPlatform.debugOsOverride = null;
    SharedPreferences.setMockInitialValues({});
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      pathChannel,
      (_) async => Directory.systemTemp.path,
    );
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      deviceChannel,
      (_) async => {
        'version': {
          'codename': 'REL',
          'incremental': '',
          'release': '17',
          'sdkInt': 37,
        },
        for (final key in [
          'board',
          'bootloader',
          'brand',
          'device',
          'display',
          'fingerprint',
          'hardware',
          'host',
          'id',
          'manufacturer',
          'model',
          'product',
          'tags',
          'type',
        ])
          key: '',
        for (final key in [
          'time',
          'freeDiskSize',
          'totalDiskSize',
          'physicalRamSize',
          'availableRamSize',
        ])
          key: 0,
        'isPhysicalDevice': false,
        'isLowRamDevice': false,
      },
    );
  });

  tearDown(() {
    NexusPlatform.debugOsOverride = null;
    binding.defaultBinaryMessenger.setMockMethodCallHandler(pathChannel, null);
    binding.defaultBinaryMessenger.setMockMethodCallHandler(
      deviceChannel,
      null,
    );
  });

  group('host package formats', () {
    test('detects package formats from names and URLs', () {
      expect(packageFormatForAssetName('app.apk'), PackageFormat.apk);
      expect(packageFormatForAssetName('app.xapk'), PackageFormat.apk);
      expect(packageFormatForAssetName('app.ipa'), PackageFormat.ipa);
      expect(packageFormatForAssetName('app.exe'), PackageFormat.exe);
      expect(packageFormatForAssetName('app.msi'), PackageFormat.msi);
      expect(packageFormatForAssetName('app.msix'), PackageFormat.msix);
      expect(packageFormatForAssetName('app.msixbundle'), PackageFormat.msix);
      expect(packageFormatForAssetName('app.appx'), PackageFormat.msix);
      expect(packageFormatForAssetName('app.appxbundle'), PackageFormat.msix);
      expect(packageFormatForAssetName('app.dmg'), PackageFormat.dmg);
      expect(packageFormatForAssetName('app.pkg'), PackageFormat.pkg);
      expect(packageFormatForAssetName('app.deb'), PackageFormat.deb);
      expect(packageFormatForAssetName('app.rpm'), PackageFormat.rpm);
      expect(packageFormatForAssetName('app.AppImage'), PackageFormat.appImage);
      expect(packageFormatForAssetName('app.flatpak'), PackageFormat.flatpak);
      expect(
        packageFormatForAssetName('app.flatpakref'),
        PackageFormat.flatpak,
      );
      expect(
        packageFormatForAssetName(
          'https://example.com/download/app.exe?token=abc',
        ),
        PackageFormat.exe,
      );
      expect(packageFormatForAssetName('app.pkg.tar.zst'), isNull);
      expect(packageFormatForAssetName('readme.txt'), isNull);
      expect(
        packageFormatForAsset(
          const MapEntry(
            'Windows installer',
            'https://example.com/download/app.exe',
          ),
        ),
        PackageFormat.exe,
      );
    });

    test('standalone extensions preserve the package suffix', () {
      expect(standalonePackageExtension('app.exe'), '.exe');
      expect(standalonePackageExtension('app.msixbundle'), '.msixbundle');
      expect(standalonePackageExtension('app.AppImage'), '.appimage');
      expect(standalonePackageExtension('app.ipa'), '.ipa');
      expect(standalonePackageExtension('app.apk'), isNull);
      expect(standalonePackageExtension('app.zip'), isNull);
      expect(isStandalonePackageName('app.deb'), isTrue);
      expect(isStandalonePackageName('app.apk'), isFalse);
    });

    test('AppSource.isPackageFile follows the host OS', () {
      expect(AppSource.isPackageFile('app.exe', os: NexusOs.windows), isTrue);
      expect(AppSource.isPackageFile('app.msi', os: NexusOs.windows), isTrue);
      expect(
        AppSource.isPackageFile('app.msixbundle', os: NexusOs.windows),
        isTrue,
      );
      expect(AppSource.isPackageFile('app.exe', os: NexusOs.linux), isFalse);
      expect(AppSource.isPackageFile('app.deb', os: NexusOs.linux), isTrue);
      expect(AppSource.isPackageFile('app.rpm', os: NexusOs.linux), isTrue);
      expect(
        AppSource.isPackageFile('app.AppImage', os: NexusOs.linux),
        isTrue,
      );
      expect(AppSource.isPackageFile('app.dmg', os: NexusOs.macos), isTrue);
      expect(AppSource.isPackageFile('app.pkg', os: NexusOs.macos), isTrue);
      expect(AppSource.isPackageFile('app.dmg', os: NexusOs.windows), isFalse);
      expect(AppSource.isPackageFile('app.ipa', os: NexusOs.ios), isTrue);
      expect(AppSource.isPackageFile('app.ipa', os: NexusOs.windows), isFalse);
      expect(AppSource.isPackageFile('app.apk', os: NexusOs.ios), isTrue);
      expect(AppSource.isPackageFile('app.exe', os: NexusOs.android), isFalse);
      expect(AppSource.isPackageFile('app.apk', os: NexusOs.android), isTrue);
      expect(
        AppSource.isPackageFile(
          'app.zip',
          includeArchives: true,
          os: NexusOs.windows,
        ),
        isTrue,
      );
    });
  });

  group('host package selection', () {
    test('selects native assets per OS and keeps APK fallback', () {
      const apk = MapEntry('app.apk', 'https://example.com/app.apk');
      const exe = MapEntry('app.exe', 'https://example.com/app.exe');
      const msi = MapEntry('app.msi', 'https://example.com/app.msi');
      const dmg = MapEntry('app.dmg', 'https://example.com/app.dmg');
      const pkg = MapEntry('app.pkg', 'https://example.com/app.pkg');
      const ipa = MapEntry('app.ipa', 'https://example.com/app.ipa');
      const deb = MapEntry('app.deb', 'https://example.com/app.deb');
      const appImage = MapEntry(
        'app.AppImage',
        'https://example.com/app.AppImage',
      );
      expect(
        selectHostPackageAssets([apk, exe, msi, dmg], os: NexusOs.windows),
        [exe, msi],
      );
      expect(selectHostPackageAssets([apk, exe, dmg], os: NexusOs.windows), [
        exe,
      ]);
      expect(selectHostPackageAssets([apk, exe], os: NexusOs.linux), [
        apk,
        exe,
      ]);
      expect(selectHostPackageAssets([apk, pkg, dmg], os: NexusOs.macos), [
        pkg,
        dmg,
      ]);
      expect(selectHostPackageAssets([apk, appImage, deb], os: NexusOs.linux), [
        appImage,
        deb,
      ]);
      expect(selectHostPackageAssets([apk, ipa], os: NexusOs.ios), [ipa]);
      expect(selectHostPackageAssets([apk, ipa], os: NexusOs.android), [
        apk,
        ipa,
      ]);
    });

    test('parses Linux distribution IDs from os-release', () {
      expect(
        parseLinuxDistroIds(
          'NAME="Ubuntu"\nID=ubuntu\nID_LIKE="debian"\nVERSION_ID="24.04"\n',
        ),
        ['ubuntu', 'debian'],
      );
      expect(
        parseLinuxDistroIds("ID='rocky'\nID_LIKE='rhel centos fedora'\n"),
        ['rocky', 'rhel', 'centos', 'fedora'],
      );
      expect(parseLinuxDistroIds('PRETTY_NAME="Arch Linux"\n'), isEmpty);
    });

    test('prefers package formats for the host OS and distro', () {
      const assets = [
        MapEntry('app-1.exe', 'https://example.com/app-1.exe'),
        MapEntry('app-2.exe', 'https://example.com/app-2.exe'),
        MapEntry('app.msi', 'https://example.com/app.msi'),
        MapEntry('app.msix', 'https://example.com/app.msix'),
        MapEntry('app.dmg', 'https://example.com/app.dmg'),
        MapEntry('app.pkg', 'https://example.com/app.pkg'),
        MapEntry('app.rpm', 'https://example.com/app.rpm'),
        MapEntry('app.deb', 'https://example.com/app.deb'),
        MapEntry('app.AppImage', 'https://example.com/app.AppImage'),
      ];
      expect(defaultPreferredPackageIndex(assets, os: NexusOs.windows), 2);
      expect(
        defaultPreferredPackageIndex([
          const MapEntry('app.exe', 'https://example.com/app.exe'),
          const MapEntry('app.msix', 'https://example.com/app.msix'),
        ], os: NexusOs.windows),
        0,
      );
      expect(
        defaultPreferredPackageIndex([
          const MapEntry('app.pkg', 'https://example.com/app.pkg'),
          const MapEntry('app.dmg', 'https://example.com/app.dmg'),
        ], os: NexusOs.macos),
        1,
      );
      expect(
        defaultPreferredPackageIndex(
          assets,
          os: NexusOs.linux,
          linuxDistroIds: const ['ubuntu'],
        ),
        7,
      );
      expect(
        defaultPreferredPackageIndex(
          assets,
          os: NexusOs.linux,
          linuxDistroIds: const ['fedora', 'rhel'],
        ),
        6,
      );
      expect(
        defaultPreferredPackageIndex(
          assets,
          os: NexusOs.linux,
          linuxDistroIds: const ['arch'],
        ),
        8,
      );
      expect(
        defaultPreferredPackageIndex([
          const MapEntry('app.apk', 'https://example.com/app.apk'),
          const MapEntry('app.exe', 'https://example.com/app.exe'),
        ], os: NexusOs.windows),
        1,
      );
      expect(
        defaultPreferredPackageIndex([
          const MapEntry('app.ipa', 'https://example.com/app.ipa'),
        ], os: NexusOs.ios),
        0,
      );
      expect(
        defaultPreferredPackageIndex([
          const MapEntry('a.apk', 'https://example.com/a.apk'),
          const MapEntry('b.apk', 'https://example.com/b.apk'),
        ], os: NexusOs.android),
        1,
      );
      expect(defaultPreferredPackageIndex(const [], os: NexusOs.windows), 0);
    });

    test('ApkFilterService keeps native package file names as keys', () {
      final urls = ApkFilterService().getApkUrlsFromUrls([
        'https://sourceforge.net/projects/app/files/v1/app.exe/download',
        'https://example.com/files/app.deb',
      ]);
      expect(urls.map((e) => e.key), ['app.exe', 'app.deb']);
    });
  });

  group('download file cleanup', () {
    test('keeps the current Windows download with mixed separators', () {
      expect(
        isOldAppDownloadFile(
          candidatePath: r'C:\cache\apks\shido275.xtagger-123.exe',
          currentPath: r'C:\cache/apks/shido275.xtagger-123.exe',
          appId: 'shido275.xtagger',
        ),
        isFalse,
      );
      expect(
        isOldAppDownloadFile(
          candidatePath: r'C:\cache\apks\shido275.xtagger-456.exe',
          currentPath: r'C:\cache/apks/shido275.xtagger-123.exe',
          appId: 'shido275.xtagger',
        ),
        isTrue,
      );
      expect(
        isOldAppDownloadFile(
          candidatePath: r'C:\cache\apks\other.app-456.exe',
          currentPath: r'C:\cache/apks/shido275.xtagger-123.exe',
          appId: 'shido275.xtagger',
        ),
        isFalse,
      );
    });
  });

  group('GitHub native package release filtering', () {
    const assets = [
      {
        'name': 'app.apk',
        'api': 'https://api.github.com/repos/owner/repo/releases/assets/1',
        'browser':
            'https://github.com/owner/repo/releases/download/v1.0.0/app.apk',
      },
      {
        'name': 'app.exe',
        'api': 'https://api.github.com/repos/owner/repo/releases/assets/2',
        'browser':
            'https://github.com/owner/repo/releases/download/v1.0.0/app.exe',
      },
      {
        'name': 'app.dmg',
        'api': 'https://api.github.com/repos/owner/repo/releases/assets/3',
        'browser':
            'https://github.com/owner/repo/releases/download/v1.0.0/app.dmg',
      },
      {
        'name': 'app.ipa',
        'api': 'https://api.github.com/repos/owner/repo/releases/assets/4',
        'browser':
            'https://github.com/owner/repo/releases/download/v1.0.0/app.ipa',
      },
    ];

    test('Windows keeps APKs and EXEs with the right download URLs', () async {
      NexusPlatform.debugOsOverride = NexusOs.windows;
      final details = await _fetchGitHub(assets);
      expect(details.apkUrls.map((e) => e.key), ['app.apk', 'app.exe']);
      expect(
        details.apkUrls[0].value,
        'https://api.github.com/repos/owner/repo/releases/assets/1',
      );
      expect(
        details.apkUrls[1].value,
        'https://github.com/owner/repo/releases/download/v1.0.0/app.exe',
      );
    });

    test('macOS keeps APK fallback and DMG assets with browser URLs', () async {
      NexusPlatform.debugOsOverride = NexusOs.macos;
      final details = await _fetchGitHub(assets);
      expect(details.apkUrls.map((e) => e.key), ['app.apk', 'app.dmg']);
      expect(
        details.apkUrls.last.value,
        'https://github.com/owner/repo/releases/download/v1.0.0/app.dmg',
      );
    });

    test('iOS keeps IPA assets with browser URLs', () async {
      NexusPlatform.debugOsOverride = NexusOs.ios;
      final details = await _fetchGitHub(assets);
      expect(details.apkUrls.map((e) => e.key), ['app.apk', 'app.ipa']);
      expect(
        details.apkUrls.last.value,
        'https://github.com/owner/repo/releases/download/v1.0.0/app.ipa',
      );
    });

    test('Android keeps only APK assets with API URLs', () async {
      NexusPlatform.debugOsOverride = NexusOs.android;
      final details = await _fetchGitHub(assets);
      expect(details.apkUrls.map((e) => e.key), ['app.apk']);
      expect(
        details.apkUrls.single.value,
        'https://api.github.com/repos/owner/repo/releases/assets/1',
      );
    });
  });

  group('SourceProvider host package selection', () {
    const apk = MapEntry('app-release.apk', 'https://example.com/app.apk');
    const exe = MapEntry('app.exe', 'https://example.com/app.exe');
    const msi = MapEntry('app-x64.msi', 'https://example.com/app.msi');
    const dmg = MapEntry('app.dmg', 'https://example.com/app.dmg');
    const pkg = MapEntry('app.pkg', 'https://example.com/app.pkg');
    const ipa = MapEntry('app.ipa', 'https://example.com/app.ipa');
    const appImage = MapEntry(
      'app.AppImage',
      'https://example.com/app.AppImage',
    );

    test('Windows narrows to native packages and prefers MSI', () async {
      NexusPlatform.debugOsOverride = NexusOs.windows;
      final app = await _getHostApp([apk, exe, msi, dmg]);
      expect(app.apkUrls.map((e) => e.key), ['app.exe', 'app-x64.msi']);
      expect(app.preferredApkIndex, 1);
      expect(app.packageFormat, PackageFormat.msi);
    });

    test(
      'Windows keeps an APK fallback when no native package exists',
      () async {
        NexusPlatform.debugOsOverride = NexusOs.windows;
        final app = await _getHostApp([apk]);
        expect(app.apkUrls.map((e) => e.key), ['app-release.apk']);
        expect(app.preferredApkIndex, 0);
        expect(app.packageFormat, PackageFormat.apk);
      },
    );

    test('Windows honors an APK-only filter on mixed releases', () async {
      NexusPlatform.debugOsOverride = NexusOs.windows;
      final app = await _getHostApp(
        [apk, exe],
        extra: {'apkFilterRegEx': r'\.apk$'},
      );
      expect(app.apkUrls.map((e) => e.key), ['app-release.apk']);
      expect(app.packageFormat, PackageFormat.apk);
    });

    test('macOS narrows to disk images and packages', () async {
      NexusPlatform.debugOsOverride = NexusOs.macos;
      final app = await _getHostApp([apk, pkg, dmg]);
      expect(app.apkUrls.map((e) => e.key), ['app.pkg', 'app.dmg']);
      expect(app.preferredApkIndex, 1);
      expect(app.packageFormat, PackageFormat.dmg);
    });

    test('Linux narrows to native packages', () async {
      NexusPlatform.debugOsOverride = NexusOs.linux;
      final app = await _getHostApp([apk, appImage]);
      expect(app.apkUrls.map((e) => e.key), ['app.AppImage']);
      expect(app.preferredApkIndex, 0);
      expect(app.packageFormat, PackageFormat.appImage);
    });

    test('iOS prefers IPA over APK', () async {
      NexusPlatform.debugOsOverride = NexusOs.ios;
      final app = await _getHostApp([apk, ipa]);
      expect(app.apkUrls.map((e) => e.key), ['app.ipa']);
      expect(app.preferredApkIndex, 0);
      expect(app.packageFormat, PackageFormat.ipa);
    });

    test('Android keeps existing APK selection unchanged', () async {
      NexusPlatform.debugOsOverride = NexusOs.android;
      final app = await _getHostApp([
        const MapEntry('app-release.apk', 'https://example.com/a.apk'),
        const MapEntry('app-beta.apk', 'https://example.com/b.apk'),
      ]);
      expect(app.apkUrls.map((e) => e.key), [
        'app-release.apk',
        'app-beta.apk',
      ]);
      expect(app.preferredApkIndex, 1);
      expect(app.packageFormat, PackageFormat.apk);
    });

    test('preserves an existing preferred index and its format', () async {
      NexusPlatform.debugOsOverride = NexusOs.windows;
      final first = await _getHostApp([apk, exe, msi]);
      final selectedExe = first.copyWith(preferredApkIndex: 0);
      final updated = await _getHostApp([
        apk,
        exe,
        msi,
      ], currentApp: selectedExe);
      expect(updated.preferredApkIndex, 0);
      expect(updated.packageFormat, PackageFormat.exe);
    });
  });

  group('HTML and direct native package links', () {
    test('DirectAPKLink accepts host packages and rejects other OSes', () {
      final source = DirectAPKLink();
      NexusPlatform.debugOsOverride = NexusOs.windows;
      expect(
        source.sourceSpecificStandardizeURL(
          'https://example.com/app.exe',
          forSelection: true,
        ),
        'https://example.com/app.exe',
      );
      expect(
        () => source.sourceSpecificStandardizeURL(
          'https://example.com/app.dmg',
          forSelection: true,
        ),
        throwsA(isA<InvalidURLError>()),
      );
      NexusPlatform.debugOsOverride = NexusOs.macos;
      expect(
        source.sourceSpecificStandardizeURL(
          'https://example.com/app.dmg',
          forSelection: true,
        ),
        'https://example.com/app.dmg',
      );
      expect(
        () => source.sourceSpecificStandardizeURL(
          'https://example.com/app.exe',
          forSelection: true,
        ),
        throwsA(isA<InvalidURLError>()),
      );
      NexusPlatform.debugOsOverride = NexusOs.linux;
      expect(
        source.sourceSpecificStandardizeURL(
          'https://example.com/app.AppImage',
          forSelection: true,
        ),
        'https://example.com/app.AppImage',
      );
      expect(
        source.sourceSpecificStandardizeURL(
          'https://example.com/app.flatpakref',
          forSelection: true,
        ),
        'https://example.com/app.flatpakref',
      );
      expect(
        () => source.sourceSpecificStandardizeURL(
          'https://example.com/app.pkg',
          forSelection: true,
        ),
        throwsA(isA<InvalidURLError>()),
      );
      NexusPlatform.debugOsOverride = NexusOs.android;
      expect(
        source.sourceSpecificStandardizeURL(
          'https://example.com/app.apk',
          forSelection: true,
        ),
        'https://example.com/app.apk',
      );
      expect(
        () => source.sourceSpecificStandardizeURL(
          'https://example.com/app.exe',
          forSelection: true,
        ),
        throwsA(isA<InvalidURLError>()),
      );
    });

    test(
      'HTML uses a native link without reading APK version metadata',
      () async {
        NexusPlatform.debugOsOverride = NexusOs.windows;
        final settings = <String, dynamic>{
          versionSourceSetting: 'apk',
          'defaultPseudoVersioningMethod': 'APKLinkHash',
        };
        final details = await _PageHtml(
          '<a href="https://example.com/files/app.exe">Download</a>',
          apkVersionService: _FailingApkVersionService(),
        ).getLatestAPKDetails('https://example.com/releases', settings);
        expect(details.version, isNotEmpty);
        expect(details.apkUrls.single.key, endsWith('app.exe'));
        expect(
          details.apkUrls.single.value,
          'https://example.com/files/app.exe',
        );
        expect(settings[extractVersionFromApkSetting], isNot(true));
      },
    );

    test(
      'HTML default filter skips packages for other operating systems',
      () async {
        NexusPlatform.debugOsOverride = NexusOs.windows;
        final settings = <String, dynamic>{
          versionSourceSetting: 'apk',
          'defaultPseudoVersioningMethod': 'APKLinkHash',
        };
        await expectLater(
          _PageHtml(
            '<a href="https://example.com/files/app.dmg">Download</a>',
            apkVersionService: _FailingApkVersionService(),
          ).getLatestAPKDetails('https://example.com/releases', settings),
          throwsA(isA<NoReleasesError>()),
        );
      },
    );
  });
}

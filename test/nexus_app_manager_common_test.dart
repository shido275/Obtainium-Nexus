import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/app_manager/app_manager_common.dart';
import 'package:obtainium/nexus/app_manager/system_app.dart';

SystemApp makeApp({
  String id = 'app:1',
  String name = 'Example App',
  String? version,
  String? publisher,
  int? sizeBytes,
  DateTime? installDate,
  SystemAppSource source = SystemAppSource.windowsRegistry,
  Map<String, String> metadata = const {},
}) {
  return SystemApp(
    id: id,
    name: name,
    version: version,
    publisher: publisher,
    sizeBytes: sizeBytes,
    installDate: installDate,
    source: source,
    metadata: metadata,
  );
}

void main() {
  group('safe command helpers', () {
    test('quotes PowerShell and POSIX arguments', () {
      expect(
        psQuote(r"C:\Program Files\O'Brien"),
        r"'C:\Program Files\O''Brien'",
      );
      expect(psQuote('simple'), "'simple'");
      expect(posixQuote("it's"), r"'it'\''s'");
      expect(posixQuote(r'a\b'), r"'a\b'");
    });

    test('rejects control characters in text and paths', () {
      expect(
        () => validateNoControlCharacters('a\nb', 'value'),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
      expect(
        () => validateNoControlCharacters('a\u0000b', 'value'),
        throwsA(isA<AppManagerException>()),
      );
      expect(
        () => validateNoControlCharacters('plain value', 'value'),
        returnsNormally,
      );
      expect(
        () => validateNonEmptyText('  ', 'name'),
        throwsA(isA<AppManagerException>()),
      );
      expect(validateNonEmptyText('Name', 'name'), 'Name');
      expect(
        () => validateAbsolutePath('relative/path', 'path'),
        throwsA(isA<AppManagerException>()),
      );
      expect(
        () => validateAbsolutePath('/Applications/../etc', 'path'),
        throwsA(isA<AppManagerException>()),
      );
      expect(
        () => validateAbsolutePath(' /Applications', 'path'),
        throwsA(isA<AppManagerException>()),
      );
      expect(
        validateAbsolutePath('/Applications/App.app', 'path'),
        '/Applications/App.app',
      );
      expect(
        validateAbsolutePath(r'C:\Program Files\App\app.exe', 'path'),
        r'C:\Program Files\App\app.exe',
      );
    });

    test('validates package and bundle identifiers', () {
      expect(validateWingetId('7zip.7zip'), '7zip.7zip');
      expect(
        validateWingetId('Microsoft.VisualStudioCode'),
        'Microsoft.VisualStudioCode',
      );
      expect(isValidWingetId('Some_Pkg-1+x'), isTrue);
      for (final invalid in [
        '',
        '-bad',
        'has space',
        'id; calc',
        'a/b',
        'truncated…',
      ]) {
        expect(
          () => validateWingetId(invalid),
          throwsA(isA<AppManagerException>()),
          reason: invalid,
        );
      }
      expect(validateBrewToken('python@3.12'), 'python@3.12');
      expect(validateBrewToken('visual-studio-code'), 'visual-studio-code');
      for (final invalid in ['', '-cask', 'a/b', 'a b', 'a;b']) {
        expect(
          () => validateBrewToken(invalid),
          throwsA(isA<AppManagerException>()),
          reason: invalid,
        );
      }
      expect(validateBundleId('com.example.app'), 'com.example.app');
      expect(
        () => validateBundleId('com/example'),
        throwsA(isA<AppManagerException>()),
      );
      expect(validateMasId('497799835'), '497799835');
      expect(() => validateMasId('abc'), throwsA(isA<AppManagerException>()));
      expect(() => validateMasId('-1'), throwsA(isA<AppManagerException>()));
    });

    test('requires explicit consent', () {
      expect(
        () => ensureConsent(false, 'uninstalling an app'),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.consentRequired,
          ),
        ),
      );
      expect(() => ensureConsent(true, 'uninstalling an app'), returnsNormally);
    });
  });

  group('update planning', () {
    const updates = [
      DesktopUpdateItem(
        id: 'A.App',
        name: 'App A',
        installedVersion: '1.0',
        availableVersion: '1.1',
        source: DesktopUpdateSource.winget,
      ),
      DesktopUpdateItem(
        id: 'cask',
        name: 'Cask App',
        installedVersion: '2.0',
        availableVersion: '2.1',
        source: DesktopUpdateSource.brewCask,
      ),
    ];

    test('keeps every update manual without auto-install consent', () {
      final plan = planDesktopUpdates(updates);
      expect(plan.automatic, isEmpty);
      expect(plan.manual, hasLength(2));
      expect(plan.hasUpdates, isTrue);
      expect(plan.totalCount, 2);
    });

    test('moves updates to automatic only with consent', () {
      final plan = planDesktopUpdates(updates, autoInstallConsented: true);
      expect(plan.manual, isEmpty);
      expect(plan.automatic.map((e) => e.id), ['A.App', 'cask']);
      expect(plan.hasUpdates, isTrue);
      expect(planDesktopUpdates(const []).isEmpty, isTrue);
    });

    test('excludes skipped update IDs in both modes', () {
      final manual = planDesktopUpdates(updates, excludedIds: {'A.App'});
      expect(manual.manual.map((e) => e.id), ['cask']);
      final automatic = planDesktopUpdates(
        updates,
        autoInstallConsented: true,
        excludedIds: {'cask'},
      );
      expect(automatic.automatic.map((e) => e.id), ['A.App']);
    });

    test('scheduled update settings default to off and consent-gated', () {
      const defaults = ScheduledUpdateSettings();
      expect(defaults.enabled, isFalse);
      expect(defaults.autoInstallConsented, isFalse);
      expect(defaults.canAutoInstall, isFalse);
      expect(defaults.copyWith(enabled: true).canAutoInstall, isFalse);
      expect(
        defaults.copyWith(autoInstallConsented: true).canAutoInstall,
        isFalse,
      );
      final enabled = defaults.copyWith(
        enabled: true,
        autoInstallConsented: true,
        interval: const Duration(hours: 12),
      );
      expect(enabled.canAutoInstall, isTrue);
      final decoded = ScheduledUpdateSettings.fromJson(
        jsonDecode(jsonEncode(enabled.toJson())) as Map<String, Object?>,
      );
      expect(decoded.enabled, isTrue);
      expect(decoded.autoInstallConsented, isTrue);
      expect(decoded.interval, const Duration(hours: 12));
      expect(decoded.notificationsEnabled, isTrue);
      final fallback = ScheduledUpdateSettings.fromJson(const {});
      expect(fallback.enabled, isFalse);
      expect(fallback.interval, const Duration(hours: 6));
      expect(fallback.autoInstallConsented, isFalse);
      expect(
        ScheduledUpdateSettings.fromJson(const {'intervalSeconds': 0}).interval,
        const Duration(hours: 6),
      );
    });
  });

  group('system app search and sort', () {
    final apps = [
      makeApp(
        id: 'b',
        name: 'Bravo',
        version: '1.10',
        publisher: 'Zeta Corp',
        sizeBytes: 20,
        installDate: DateTime(2024, 2, 1),
        source: SystemAppSource.windowsRegistry,
      ),
      makeApp(
        id: 'a',
        name: 'alpha',
        version: '1.9',
        publisher: 'Acme',
        sizeBytes: 100,
        installDate: DateTime(2024, 1, 1),
        source: SystemAppSource.windowsMsix,
      ),
      makeApp(
        id: 'c',
        name: 'Charlie',
        version: '2.0',
        sizeBytes: 50,
        installDate: DateTime(2024, 3, 1),
        source: SystemAppSource.winget,
      ),
    ];

    test('filters by multiple terms across fields', () {
      expect(SystemAppSearch.filter(apps, ''), hasLength(3));
      expect(SystemAppSearch.filter(apps, '  '), hasLength(3));
      expect(SystemAppSearch.filter(apps, 'alpha').single.id, 'a');
      expect(SystemAppSearch.filter(apps, 'ACME 1.9').single.id, 'a');
      expect(SystemAppSearch.filter(apps, 'store').single.id, 'a');
      expect(SystemAppSearch.filter(apps, 'Microsoft Store').single.id, 'a');
      expect(SystemAppSearch.filter(apps, 'no-match'), isEmpty);
      expect(SystemAppSearch.filter(apps, 'BRAVO').single.id, 'b');
    });

    test('sorts by every supported field and direction', () {
      expect(sortSystemApps(apps).map((e) => e.id), ['a', 'b', 'c']);
      expect(sortSystemApps(apps, descending: true).map((e) => e.id), [
        'c',
        'b',
        'a',
      ]);
      expect(
        sortSystemApps(
          apps,
          field: SystemAppSortField.version,
        ).map((e) => e.id),
        ['a', 'b', 'c'],
      );
      expect(
        sortSystemApps(
          apps,
          field: SystemAppSortField.size,
          descending: true,
        ).map((e) => e.id),
        ['a', 'c', 'b'],
      );
      expect(
        sortSystemApps(
          apps,
          field: SystemAppSortField.installDate,
        ).map((e) => e.id),
        ['a', 'b', 'c'],
      );
      expect(
        sortSystemApps(
          apps,
          field: SystemAppSortField.publisher,
        ).map((e) => e.id),
        ['c', 'a', 'b'],
      );
      expect(
        sortSystemApps(apps, field: SystemAppSortField.source).map((e) => e.id),
        ['a', 'b', 'c'],
      );
    });

    test('deduplicates by id and keeps the first entry', () {
      final duplicate = makeApp(
        id: 'b',
        name: 'Bravo Duplicate',
        version: '0.1',
      );
      final result = deduplicateSystemApps([...apps, duplicate]);
      expect(result, hasLength(3));
      expect(result.singleWhere((e) => e.id == 'b').name, 'Bravo');
    });
  });

  group('version comparison', () {
    test('compares numeric and text version parts', () {
      expect(compareVersionStrings('1.0.0', '1.0.0'), 0);
      expect(compareVersionStrings('1.2', '1.10'), -1);
      expect(compareVersionStrings('2.0', '1.9.9'), 1);
      expect(compareVersionStrings('1.0', '1.0.0'), 0);
      expect(compareVersionStrings('v1.2.3', '1.2.3'), 0);
      expect(compareVersionStrings('1.0.0', '1.0.0-beta'), 1);
      expect(compareVersionStrings('1.0.0-beta', '1.0.0-alpha'), 1);
      expect(compareVersionStrings(null, '1.0'), -1);
      expect(compareVersionStrings('1.0', null), 1);
      expect(compareVersionStrings(null, null), 0);
      expect(isNewerVersion('1.10', '1.9'), isTrue);
      expect(isNewerVersion('1.9', '1.10'), isFalse);
      expect(isNewerVersion('1.0', null), isTrue);
    });
  });

  group('tracked app links', () {
    test('links and unlinks tracked apps with system apps', () {
      final service = TrackedAppLinkService();
      expect(service.linkForTracked('com.example.tracked'), isNull);
      final entry = service.link(
        'com.example.tracked',
        'windowsRegistry:abc',
        platform: 'windows',
      );
      expect(entry.platform, 'windows');
      expect(
        service.linkForTracked('com.example.tracked')?.systemAppId,
        'windowsRegistry:abc',
      );
      expect(service.links, hasLength(1));
      expect(service.unlink('com.example.tracked'), isTrue);
      expect(service.unlink('com.example.tracked'), isFalse);
      expect(service.links, isEmpty);
    });

    test('validates link inputs', () {
      final service = TrackedAppLinkService();
      expect(
        () => service.link('', 'system'),
        throwsA(isA<AppManagerException>()),
      );
      expect(
        () => service.link('tracked', '   '),
        throwsA(isA<AppManagerException>()),
      );
      expect(
        () => service.link('tracked', 'system', platform: 'bad\nplatform'),
        throwsA(isA<AppManagerException>()),
      );
      final entry = service.link('tracked', 'system', platform: '  ');
      expect(entry.platform, isNull);
    });

    test('compares linked versions and reports states', () {
      final apps = [
        makeApp(id: 'sys:equal', name: 'Equal', version: '1.2.0'),
        makeApp(id: 'sys:newer', name: 'Newer', version: '1.3.0'),
        makeApp(id: 'sys:older', name: 'Older', version: '1.0.0'),
        makeApp(id: 'sys:unknown', name: 'Unknown'),
      ];
      final service = TrackedAppLinkService()
        ..link('eq', 'sys:equal')
        ..link('newer', 'sys:newer')
        ..link('older', 'sys:older')
        ..link('unknown', 'sys:unknown')
        ..link('missing', 'sys:missing');
      expect(
        service.compareOne('eq', '1.2.0', apps).state,
        LinkedVersionState.equal,
      );
      final newer = service.compareOne('newer', '1.2.0', apps);
      expect(newer.state, LinkedVersionState.systemNewer);
      expect(newer.systemHasNewerVersion, isTrue);
      expect(newer.hasSystemCopy, isTrue);
      expect(
        service.compareOne('older', '2.0.0', apps).state,
        LinkedVersionState.trackedNewer,
      );
      expect(
        service.compareOne('unknown', '1.0.0', apps).state,
        LinkedVersionState.unknown,
      );
      expect(
        service.compareOne('unknown', null, apps).state,
        LinkedVersionState.unknown,
      );
      expect(
        service.compareOne('missing', '1.0.0', apps).state,
        LinkedVersionState.noSystemApp,
      );
      expect(
        service.compareOne('unlinked', '1.0.0', apps).state,
        LinkedVersionState.noSystemApp,
      );
      expect(
        service.compareOne('unlinked', '1.0.0', apps).hasSystemCopy,
        isFalse,
      );
      final all = service.compareAll({
        'eq': '1.2.0',
        'newer': '1.2.0',
        'older': '2.0.0',
      }, apps);
      expect(all.map((e) => e.trackedAppId), ['eq', 'newer', 'older']);
    });

    test('serializes links and persists to a file', () async {
      final dir = await Directory.systemTemp.createTemp('nexus_link_test_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final file = File('${dir.path}/links.json');
      final service = TrackedAppLinkService()
        ..link('tracked:1', 'sys:1', platform: 'windows');
      final encoded =
          jsonDecode(jsonEncode(service.toJson())) as Map<String, Object?>;
      final decoded = TrackedAppLinkService.fromJson(encoded);
      expect(decoded.links.single.trackedAppId, 'tracked:1');
      expect(decoded.links.single.platform, 'windows');
      await service.saveToFile(file);
      final loaded = TrackedAppLinkService();
      await loaded.loadFromFile(file);
      expect(loaded.links.single.systemAppId, 'sys:1');
      await loaded.loadFromFile(File('${dir.path}/missing.json'));
      expect(loaded.links, hasLength(1));
      expect(
        () => TrackedAppLinkService.fromJson(const {'links': 'bad'}),
        throwsA(isA<AppManagerException>()),
      );
      expect(
        () => TrackedAppLinkService.fromJson(const {
          'links': [
            {'trackedAppId': '', 'systemAppId': 'x'},
          ],
        }),
        throwsA(isA<AppManagerException>()),
      );
    });
  });
}

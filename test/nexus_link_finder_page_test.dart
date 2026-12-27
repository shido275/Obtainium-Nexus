import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/nexus/safety/blocklist.dart';
import 'package:obtainium/nexus/safety/installer_finder.dart';
import 'package:obtainium/nexus/safety/link_finder_page.dart';
import 'package:obtainium/nexus/safety/link_finder_ui_controller.dart';
import 'package:obtainium/nexus/safety/quarantine.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/safety_scan_service.dart';
import 'package:obtainium/nexus/safety/site_scanner.dart';
import 'package:obtainium/nexus/safety/verdict.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

const String _sha =
    'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa';

SafetyScanResult _result({
  required String quarantinePath,
  SafetyVerdict verdict = SafetyVerdict.pass,
  List<SafetyReason> warnings = const [],
  bool overridable = false,
  bool canRelease = true,
}) {
  final candidate = InstallerCandidate(
    url: Uri.parse('https://example.com/downloads/app-1.0.apk'),
    fileName: 'app-1.0.apk',
    kind: InstallerKind.apk,
    targetOs: TargetOs.android,
    arch: InstallerArch.arm64,
    version: '1.0',
  );
  return SafetyScanResult(
    siteReport: const SiteTrustReport(
      requestedUrl: 'https://example.com/app',
      finalUrl: 'https://example.com/app',
      robotsAllowed: true,
      security: ConnectionSecurity(
        https: true,
        certificateValid: true,
        issuer: 'Example CA',
      ),
      redirects: [],
      signs: PageSigns.empty,
      level: SiteTrustLevel.high,
      score: 100,
      hardReasons: [],
      warningReasons: [],
      missingReasons: [],
    ),
    search: InstallerSearchResult(
      startUrl: Uri.parse('https://example.com/app'),
      targetOs: TargetOs.android,
      candidates: [candidate],
      otherOsCandidates: const [],
      pagesScanned: const [],
      issues: const [],
      errors: const [],
      scriptOnly: false,
      botChallenge: false,
      truncated: false,
      timedOut: false,
      robotsBlocked: false,
    ),
    candidate: candidate,
    quarantinedFile: QuarantinedFile(
      path: quarantinePath,
      fileName: 'app-1.0.apk',
      sha256: _sha,
      sizeBytes: 2048,
      sourceUrl: 'https://example.com/downloads/app-1.0.apk',
      downloadedAt: DateTime.utc(2026, 1, 1, 12),
    ),
    decision: SafetyDecision(
      verdict: verdict,
      blockers: const [],
      missingChecks: const [],
      warnings: warnings,
      overridable: overridable,
      overrideApplied: false,
      canRelease: canRelease,
    ),
  );
}

LinkFinderController _controller(
  Directory temp, {
  required SafetyScanResult Function(String quarantinePath) resultBuilder,
  List<LinkFinderScanRequest>? requests,
}) {
  final quarantineDirectory = Directory(
    '${temp.path}${Platform.pathSeparator}nexus_safety'
    '${Platform.pathSeparator}quarantine',
  )..createSync(recursive: true);
  return LinkFinderController(
    blocklist: BlocklistStore(
      Directory(
        '${temp.path}${Platform.pathSeparator}nexus_safety'
        '${Platform.pathSeparator}blocklist',
      ),
    ),
    quarantine: QuarantineService(directory: quarantineDirectory),
    releaseDirectory: Directory(
      '${temp.path}${Platform.pathSeparator}releases',
    ),
    scanExecutor: (request) async {
      requests?.add(request);
      final path =
          '${quarantineDirectory.path}${Platform.pathSeparator}app-1.0.apk';
      return resultBuilder(path);
    },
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

  Future<void> pumpPage(
    WidgetTester tester,
    LinkFinderController controller,
  ) async {
    tester.view.physicalSize = const Size(1000, 3200);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    SharedPreferences.setMockInitialValues({});
    final settings = SettingsProvider()
      ..prefs = await SharedPreferences.getInstance();
    await tester.pumpWidget(
      ChangeNotifierProvider<SettingsProvider>.value(
        value: settings,
        child: MaterialApp(
          home: LinkFinderPage(
            dependencies: LinkFinderDependencies(controller: controller),
          ),
        ),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));
  }

  testWidgets('shows pass verdict, report and release action', (tester) async {
    final temp = Directory.systemTemp.createTempSync('nexus_link_finder_ui');
    addTearDown(() => temp.deleteSync(recursive: true));
    final requests = <LinkFinderScanRequest>[];
    final controller = _controller(
      temp,
      requests: requests,
      resultBuilder: (path) => _result(quarantinePath: path),
    );

    await pumpPage(tester, controller);
    await tester.enterText(
      find.byKey(const ValueKey('linkFinderUrlField')),
      'https://example.com/app',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('linkFinderScanButton')),
    );
    await tester.tap(find.byKey(const ValueKey('linkFinderScanButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(requests, hasLength(1));
    expect(requests.single.url, 'https://example.com/app');
    expect(requests.single.options.releaseOnPass, isFalse);
    expect(find.byKey(const ValueKey('linkFinderVerdictCard')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('linkFinderReleaseButton')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('linkFinderKeepButton')), findsOneWidget);
    expect(
      find.byKey(const ValueKey('linkFinderDeleteQuarantineButton')),
      findsOneWidget,
    );
    expect(find.byKey(const ValueKey('linkFinderSha256')), findsOneWidget);
    expect(find.text('app-1.0.apk'), findsWidgets);
    expect(find.textContaining('app-1.0.apk'), findsWidgets);
    expect(controller.result?.quarantinedFile?.sha256, _sha);
  });

  testWidgets('warn result requires override confirmation before release', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('nexus_link_finder_ui');
    addTearDown(() => temp.deleteSync(recursive: true));
    final controller = _controller(
      temp,
      resultBuilder: (path) => _result(
        quarantinePath: path,
        verdict: SafetyVerdict.warn,
        warnings: const [SafetyReason.vtFileUnknown],
        overridable: true,
        canRelease: false,
      ),
    );

    await pumpPage(tester, controller);
    await tester.enterText(
      find.byKey(const ValueKey('linkFinderUrlField')),
      'https://example.com/app',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('linkFinderScanButton')),
    );
    await tester.tap(find.byKey(const ValueKey('linkFinderScanButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(
      find.byKey(const ValueKey('linkFinderReleaseButton')),
      findsOneWidget,
    );
    expect(controller.overrideAvailableForRelease, isTrue);

    await tester.tap(find.byKey(const ValueKey('linkFinderReleaseButton')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('linkFinderOverrideConfirm')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('linkFinderOverrideCancel')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('linkFinderOverrideCancel')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('linkFinderOverrideConfirm')),
      findsNothing,
    );
    expect(controller.releasedPath, isNull);
  });

  testWidgets('invalid link is rejected before any scan starts', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('nexus_link_finder_ui');
    addTearDown(() => temp.deleteSync(recursive: true));
    final requests = <LinkFinderScanRequest>[];
    final controller = _controller(
      temp,
      requests: requests,
      resultBuilder: (path) => _result(quarantinePath: path),
    );

    await pumpPage(tester, controller);
    await tester.enterText(
      find.byKey(const ValueKey('linkFinderUrlField')),
      'not a link',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('linkFinderScanButton')),
    );
    await tester.tap(find.byKey(const ValueKey('linkFinderScanButton')));
    await tester.pump();

    expect(requests, isEmpty);
    expect(controller.result, isNull);
  });

  testWidgets('passes the Safe Browsing key into the scan request', (
    tester,
  ) async {
    final temp = Directory.systemTemp.createTempSync('nexus_link_finder_ui');
    addTearDown(() => temp.deleteSync(recursive: true));
    final requests = <LinkFinderScanRequest>[];
    final controller = _controller(
      temp,
      requests: requests,
      resultBuilder: (path) => _result(quarantinePath: path),
    );

    await pumpPage(tester, controller);
    await tester.enterText(
      find.byKey(const ValueKey('linkFinderUrlField')),
      'https://example.com/app',
    );
    await tester.enterText(
      find.byKey(const ValueKey('linkFinderSafeBrowsingKeyField')),
      'sb-key',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('linkFinderScanButton')),
    );
    await tester.tap(find.byKey(const ValueKey('linkFinderScanButton')));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));

    expect(requests, hasLength(1));
    expect(requests.single.safeBrowsingApiKey, 'sb-key');
  });

  testWidgets('updates the blocklist from a remote URL', (tester) async {
    final temp = Directory.systemTemp.createTempSync('nexus_link_finder_ui');
    addTearDown(() => temp.deleteSync(recursive: true));
    final blocklist = BlocklistStore(
      Directory('${temp.path}${Platform.pathSeparator}blocklist'),
    );
    final controller = LinkFinderController(
      blocklist: blocklist,
      quarantine: QuarantineService(
        directory: Directory('${temp.path}${Platform.pathSeparator}q'),
      ),
      releaseDirectory: Directory('${temp.path}${Platform.pathSeparator}r'),
      scanExecutor: (request) async => _result(
        quarantinePath: '${temp.path}${Platform.pathSeparator}app-1.0.apk',
      ),
      remoteBlocklistFetcher: (url) async => const [
        RemoteBlocklistEntry(url: 'https://blocked.example/x', reason: 'bad'),
      ],
    );

    await pumpPage(tester, controller);
    await tester.enterText(
      find.byKey(const ValueKey('linkFinderRemoteBlocklistField')),
      'https://lists.example.test/blocklist.json',
    );
    await tester.ensureVisible(
      find.byKey(const ValueKey('linkFinderRemoteBlocklistUpdate')),
    );
    await tester.tap(
      find.byKey(const ValueKey('linkFinderRemoteBlocklistUpdate')),
    );
    await tester.pump();
    for (var i = 0; i < 20 && controller.blockedSites.isEmpty; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
    }
    await tester.pump(const Duration(milliseconds: 300));

    expect(controller.blockedSites, hasLength(1));
    expect(controller.blockedSites.single.host, 'blocked.example');
    expect(
      controller.blocklist.remoteUrl,
      'https://lists.example.test/blocklist.json',
    );
  });

  test(
    'controller releases a passed file and deletes a quarantined file',
    () async {
      final temp = Directory.systemTemp.createTempSync(
        'nexus_link_finder_ctrl',
      );
      addTearDown(() => temp.deleteSync(recursive: true));
      final quarantineDirectory = Directory(
        '${temp.path}${Platform.pathSeparator}nexus_safety'
        '${Platform.pathSeparator}quarantine',
      )..createSync(recursive: true);
      final quarantined = File(
        '${quarantineDirectory.path}${Platform.pathSeparator}app-1.0.apk',
      )..writeAsBytesSync([1, 2, 3, 4]);
      final controller = LinkFinderController(
        blocklist: BlocklistStore(
          Directory('${temp.path}${Platform.pathSeparator}blocklist'),
        ),
        quarantine: QuarantineService(directory: quarantineDirectory),
        releaseDirectory: Directory(
          '${temp.path}${Platform.pathSeparator}releases',
        ),
        scanExecutor: (request) async =>
            _result(quarantinePath: quarantined.path),
      );
      await controller.runScan(
        const LinkFinderScanRequest(
          url: 'https://example.com/app',
          options: SafetyScanOptions(releaseOnPass: false),
        ),
      );
      expect(controller.canReleaseCurrent, isTrue);
      expect(await controller.releaseCurrent(), isTrue);
      expect(controller.releasedPath, isNotNull);
      expect(File(controller.releasedPath!).existsSync(), isTrue);
      expect(quarantined.existsSync(), isFalse);
      expect(controller.hasQuarantinedFile, isFalse);
    },
  );

  test('controller requires an override for warning results', () async {
    final temp = Directory.systemTemp.createTempSync('nexus_link_finder_ctrl');
    addTearDown(() => temp.deleteSync(recursive: true));
    final quarantineDirectory = Directory(
      '${temp.path}${Platform.pathSeparator}nexus_safety'
      '${Platform.pathSeparator}quarantine',
    )..createSync(recursive: true);
    final quarantined = File(
      '${quarantineDirectory.path}${Platform.pathSeparator}app-1.0.apk',
    )..writeAsBytesSync([5, 6]);
    final controller = LinkFinderController(
      blocklist: BlocklistStore(
        Directory('${temp.path}${Platform.pathSeparator}blocklist'),
      ),
      quarantine: QuarantineService(directory: quarantineDirectory),
      releaseDirectory: Directory(
        '${temp.path}${Platform.pathSeparator}releases',
      ),
      scanExecutor: (request) async => _result(
        quarantinePath: quarantined.path,
        verdict: SafetyVerdict.warn,
        warnings: const [SafetyReason.vtFileUnknown],
        overridable: true,
        canRelease: false,
      ),
    );
    await controller.runScan(
      const LinkFinderScanRequest(
        url: 'https://example.com/app',
        options: SafetyScanOptions(releaseOnPass: false),
      ),
    );
    expect(controller.canReleaseCurrent, isFalse);
    expect(controller.overrideAvailableForRelease, isTrue);
    expect(await controller.releaseCurrent(), isFalse);
    expect(await controller.releaseCurrent(override: true), isTrue);
    expect(controller.overrideApplied, isTrue);
    expect(controller.releasedPath, isNotNull);
  });
}

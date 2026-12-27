import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/safety/connection_security.dart';
import 'package:obtainium/nexus/safety/installer_classifier.dart';
import 'package:obtainium/nexus/safety/installer_finder.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/site_scanner.dart';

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

  group('installer classification', () {
    test('recognizes installer kinds, target OS, arch and version', () {
      final exe = classifyInstallerUrl(
        'https://example.com/dl/App-Setup-2.3.1-x64.exe#top',
      )!;
      expect(exe.kind, InstallerKind.exe);
      expect(exe.targetOs, TargetOs.windows);
      expect(exe.fileName, 'App-Setup-2.3.1-x64.exe');
      expect(exe.arch, InstallerArch.x64);
      expect(exe.version, '2.3.1');
      expect(
        exe.url.toString(),
        'https://example.com/dl/App-Setup-2.3.1-x64.exe',
      );
      expect(exe.crossSite, isFalse);
      expect(exe.fromScript, isFalse);

      final msi = classifyInstallerUrl('https://example.com/App-1.0.MSI')!;
      expect(msi.kind, InstallerKind.msi);
      expect(msi.targetOs, TargetOs.windows);

      final dmg = classifyInstallerUrl(
        'https://example.com/App-1.0-universal.dmg',
      )!;
      expect(dmg.kind, InstallerKind.dmg);
      expect(dmg.targetOs, TargetOs.macos);
      expect(dmg.arch, InstallerArch.universal);
      expect(dmg.version, '1.0');

      final pkg = classifyInstallerUrl('https://example.com/App-arm64.pkg')!;
      expect(pkg.kind, InstallerKind.pkg);
      expect(pkg.targetOs, TargetOs.macos);
      expect(pkg.arch, InstallerArch.arm64);

      final appImage = classifyInstallerUrl(
        'https://example.com/Tool-1.2.3-x86_64.AppImage',
      )!;
      expect(appImage.kind, InstallerKind.appImage);
      expect(appImage.targetOs, TargetOs.linux);
      expect(appImage.arch, InstallerArch.x64);

      final deb = classifyInstallerUrl(
        'https://example.com/tool_1.2.3_armhf.deb',
      )!;
      expect(deb.kind, InstallerKind.deb);
      expect(deb.targetOs, TargetOs.linux);
      expect(deb.arch, InstallerArch.arm);

      final rpm = classifyInstallerUrl('https://example.com/tool-1.2.3.rpm')!;
      expect(rpm.kind, InstallerKind.rpm);
      expect(rpm.targetOs, TargetOs.linux);

      final flatpak = classifyInstallerUrl(
        'https://example.com/org.example.App.flatpakref',
      )!;
      expect(flatpak.kind, InstallerKind.flatpak);
      expect(flatpak.targetOs, TargetOs.linux);

      final apk = classifyInstallerUrl('https://example.com/app-1.2.3.apk')!;
      expect(apk.kind, InstallerKind.apk);
      expect(apk.targetOs, TargetOs.android);

      final ipa = classifyInstallerUrl('https://example.com/app-1.2.3.ipa')!;
      expect(ipa.kind, InstallerKind.ipa);
      expect(ipa.targetOs, TargetOs.ios);
    });

    test('extracts longer versions and detects cross-site sources', () {
      final candidate = classifyInstallerUrl(
        'https://cdn.example.net/NTE_Global_common_setup_1.0.6.0423_20260424.exe',
        sourcePageUrl: Uri.parse('https://www.example.com/downloads'),
      )!;
      expect(candidate.version, '1.0.6.0423');
      expect(candidate.crossSite, isTrue);
      final sameSite = classifyInstallerUrl(
        'https://www.example.com/dl/App-1.0-i386.exe',
        sourcePageUrl: Uri.parse('https://example.com/'),
      )!;
      expect(sameSite.crossSite, isFalse);
      expect(sameSite.arch, InstallerArch.x86);
    });

    test('ignores non-installer and non-HTTP links', () {
      expect(classifyInstallerUrl('https://example.com/page'), isNull);
      expect(classifyInstallerUrl('https://example.com/archive.zip'), isNull);
      expect(classifyInstallerUrl('https://example.com/app.tar.gz'), isNull);
      expect(classifyInstallerUrl('ftp://example.com/app.exe'), isNull);
      expect(classifyInstallerUrl('/downloads/app.exe'), isNull);
      expect(classifyInstallerUrl('javascript:alert(1)'), isNull);
      expect(classifyInstallerUrl('https://example.com/__proto__'), isNull);
    });

    test('detects architectures and sanitizes file names', () {
      expect(detectInstallerArch('app-win64.exe'), InstallerArch.x64);
      expect(detectInstallerArch('app-amd64.deb'), InstallerArch.x64);
      expect(detectInstallerArch('app-win32.exe'), InstallerArch.x86);
      expect(detectInstallerArch('app-aarch64.apk'), InstallerArch.arm64);
      expect(detectInstallerArch('app-armv7.apk'), InstallerArch.arm);
      expect(detectInstallerArch('app-fat.dmg'), InstallerArch.universal);
      expect(detectInstallerArch('setup.exe'), isNull);
      expect(detectInstallerVersion('app-2.3.1-x64.exe'), '2.3.1');
      expect(detectInstallerVersion('setup.exe'), isNull);
      expect(sanitizeDisplayFileName('../../evil.exe'), 'evil.exe');
      expect(sanitizeDisplayFileName('..\\..\\evil.exe'), 'evil.exe');
      expect(sanitizeDisplayFileName('a:b*c?.exe'), 'a_b_c_.exe');
      expect(sanitizeDisplayFileName(''), 'download.bin');
    });
  });

  group('InstallerFinder crawler', () {
    late HttpServer server;
    late String base;
    late SiteScanner scanner;
    late List<String> requestedPaths;

    const startHtml = '''
<!doctype html>
<html><head><title>Demo App Downloads</title></head>
<body>
<h1>Download Demo App</h1>
<p>Choose your platform below.</p>
<a href="/downloads/Demo-App-1.2.3-x64.exe">Windows x64</a>
<a href="/downloads/Demo-App-1.2.3-arm64.exe">Windows ARM64</a>
<a href="/downloads/Demo-App-1.2.3.dmg">macOS</a>
<a href="/more/other.html">More downloads</a>
<a href="/private/secret-9.9.9.exe">Private</a>
<a href="https://cdn.example.net/Demo-App-2.0.0-x86.exe">CDN mirror</a>
<a href="/downloads/notes.zip">Release notes</a>
<script src="/assets/downloads.js"></script>
<script src="https://analytics.example.net/script.js"></script>
</body></html>
''';

    setUp(() async {
      requestedPaths = [];
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((request) async {
        requestedPaths.add(request.uri.path);
        final response = request.response;
        void html(String body) {
          response.headers.contentType = ContentType.html;
          response.write(body);
        }

        switch (request.uri.path) {
          case '/robots.txt':
            response.headers.contentType = ContentType.text;
            response.write('User-agent: *\nDisallow: /private\n');
          case '/start':
            html(startHtml);
          case '/more/other.html':
            html('''
<!doctype html><html><head><title>More</title></head><body>
<h1>Other downloads</h1>
<a href="/downloads/Demo-Setup-4.0.0.msi">Windows MSI</a>
<a href="/downloads/Extra-1.0.0.dmg">Extra macOS</a>
<a href="/deep/page.html">Deep page</a>
<a href="/start">Back</a>
</body></html>
''');
          case '/deep/page.html':
            html('''
<!doctype html><html><head><title>Deep</title></head><body>
<h1>Deep downloads</h1>
<a href="/downloads/Deep-5.0.0-x64.exe">Deep Windows</a>
<a href="/deeper/page.html">Deeper</a>
</body></html>
''');
          case '/deeper/page.html':
            html('''
<!doctype html><html><head><title>Deeper</title></head><body>
<h1>Deeper</h1>
<a href="/downloads/Deeper-6.0.0-x64.exe">Deeper Windows</a>
</body></html>
''');
          case '/assets/downloads.js':
            response.headers.contentType = ContentType('text', 'javascript');
            response.write(
              'var latest = "https://cdn.example.net/Latest-Tool-3.4.5-arm64.exe";',
            );
          case '/script-only':
            response.headers.contentType = ContentType.html;
            response.write('''
<!doctype html><html><head><title>Loading</title></head><body>
<div id="root"></div>
<noscript>Please enable JavaScript to continue.</noscript>
<script>window.__APP__ = {};</script>
</body></html>
''');
          case '/only-mac':
            html('''
<!doctype html><html><head><title>Mac only</title></head><body>
<h1>Mac only downloads</h1>
<a href="/downloads/Only-1.0.0.dmg">macOS</a>
</body></html>
''');
          case '/private/page.html':
            html(
              '<html><body><a href="/downloads/Secret-1.0.0.exe">x</a></body></html>',
            );
          default:
            response.statusCode = 404;
            response.write('missing');
        }
        await response.close();
      });
      scanner = SiteScanner(
        securityProbe: StaticConnectionSecurityProbe(
          const ConnectionSecurity(https: true, certificateValid: true),
        ),
        timeout: const Duration(seconds: 5),
      );
    });

    tearDown(() async {
      scanner.close();
      await server.close(force: true);
    });

    test(
      'crawls same-site pages and scripts, skips robots-disallowed links',
      () async {
        final finder = InstallerFinder(
          scanner: scanner,
          limits: const InstallerSearchLimits(
            maxDepth: 2,
            maxPages: 20,
            timeBudget: Duration(seconds: 20),
          ),
        );
        final result = await finder.findInstallers(
          '$base/start',
          targetOs: TargetOs.windows,
        );
        final names = result.candidates.map((c) => c.fileName).toList();
        expect(
          names,
          containsAll([
            'Demo-App-1.2.3-x64.exe',
            'Demo-App-1.2.3-arm64.exe',
            'Demo-App-2.0.0-x86.exe',
            'Latest-Tool-3.4.5-arm64.exe',
            'Demo-Setup-4.0.0.msi',
            'Deep-5.0.0-x64.exe',
          ]),
        );
        expect(names, isNot(contains('Demo-App-1.2.3.dmg')));
        expect(names, isNot(contains('secret-9.9.9.exe')));
        expect(names, isNot(contains('Deeper-6.0.0-x64.exe')));
        expect(names, isNot(contains('notes.zip')));
        expect(
          result.otherOsCandidates.map((c) => c.fileName),
          containsAll(['Demo-App-1.2.3.dmg', 'Extra-1.0.0.dmg']),
        );
        expect(
          result.pagesScanned.map((u) => u.path),
          containsAll([
            '/start',
            '/more/other.html',
            '/deep/page.html',
            '/assets/downloads.js',
          ]),
        );
        expect(requestedPaths, isNot(contains('/private/secret-9.9.9.exe')));
        expect(requestedPaths, isNot(contains('/deeper/page.html')));
        expect(result.issues, contains(SafetyReason.siteRobotsDisallowed));
        expect(result.scriptOnly, isFalse);
        expect(result.botChallenge, isFalse);
        expect(result.timedOut, isFalse);
        expect(result.truncated, isFalse);

        final cdn = result.candidates.firstWhere(
          (c) => c.fileName == 'Demo-App-2.0.0-x86.exe',
        );
        expect(cdn.crossSite, isTrue);
        expect(cdn.fromScript, isFalse);
        final scriptCandidate = result.candidates.firstWhere(
          (c) => c.fileName == 'Latest-Tool-3.4.5-arm64.exe',
        );
        expect(scriptCandidate.fromScript, isTrue);
        expect(scriptCandidate.crossSite, isTrue);
        expect(scriptCandidate.arch, InstallerArch.arm64);
        expect(scriptCandidate.version, '3.4.5');
        expect(result.candidates.first.crossSite, isFalse);
        expect(result.candidates.first.fromScript, isFalse);
        final sameSiteIndex = result.candidates.lastIndexWhere(
          (c) => !c.crossSite,
        );
        final crossSiteIndex = result.candidates.indexWhere((c) => c.crossSite);
        expect(sameSiteIndex, lessThan(crossSiteIndex));
      },
    );

    test('filters candidates by chosen target OS', () async {
      final result = await InstallerFinder(
        scanner: scanner,
      ).findInstallers('$base/start', targetOs: TargetOs.macos);
      expect(result.candidates.map((c) => c.fileName), [
        'Demo-App-1.2.3.dmg',
        'Extra-1.0.0.dmg',
      ]);
      expect(
        result.otherOsCandidates.map((c) => c.kind),
        everyElement(isNot(InstallerKind.dmg)),
      );
    });

    test('enforces page count, depth, candidate and byte limits', () async {
      final limitedPages = await InstallerFinder(
        scanner: scanner,
        limits: const InstallerSearchLimits(maxPages: 1),
      ).findInstallers('$base/start', targetOs: TargetOs.windows);
      expect(limitedPages.truncated, isTrue);
      expect(limitedPages.pagesScanned.length, 1);
      expect(
        limitedPages.candidates.map((c) => c.fileName),
        isNot(contains('Demo-Setup-4.0.0.msi')),
      );
      expect(
        limitedPages.candidates.map((c) => c.fileName),
        contains('Demo-App-1.2.3-x64.exe'),
      );

      final shallow = await InstallerFinder(
        scanner: scanner,
        limits: const InstallerSearchLimits(maxDepth: 0),
      ).findInstallers('$base/start', targetOs: TargetOs.windows);
      expect(shallow.pagesScanned.length, 1);
      expect(
        shallow.candidates.map((c) => c.fileName),
        isNot(contains('Demo-Setup-4.0.0.msi')),
      );
      expect(
        shallow.candidates.map((c) => c.fileName),
        contains('Demo-App-1.2.3-x64.exe'),
      );

      final oneCandidate = await InstallerFinder(
        scanner: scanner,
        limits: const InstallerSearchLimits(maxCandidates: 1),
      ).findInstallers('$base/start', targetOs: TargetOs.windows);
      expect(oneCandidate.candidates.length, 1);
      expect(oneCandidate.truncated, isTrue);
      expect(oneCandidate.candidates.single.fileName, 'Demo-App-1.2.3-x64.exe');

      final smallBytes = await InstallerFinder(
        scanner: scanner,
        limits: const InstallerSearchLimits(maxTotalBytes: 50),
      ).findInstallers('$base/start', targetOs: TargetOs.windows);
      expect(smallBytes.truncated, isTrue);
      expect(smallBytes.candidates, isEmpty);

      final noTime = await InstallerFinder(
        scanner: scanner,
        limits: const InstallerSearchLimits(
          timeBudget: Duration(microseconds: -1),
        ),
      ).findInstallers('$base/start', targetOs: TargetOs.windows);
      expect(noTime.timedOut, isTrue);
      expect(noTime.candidates, isEmpty);
    });

    test('flags script-only pages, empty results and robots blocks', () async {
      final scriptOnly = await InstallerFinder(
        scanner: scanner,
      ).findInstallers('$base/script-only', targetOs: TargetOs.windows);
      expect(scriptOnly.scriptOnly, isTrue);
      expect(scriptOnly.issues, contains(SafetyReason.siteScriptOnly));
      expect(scriptOnly.candidates, isEmpty);

      final macOnly = await InstallerFinder(
        scanner: scanner,
      ).findInstallers('$base/only-mac', targetOs: TargetOs.windows);
      expect(macOnly.candidates, isEmpty);
      expect(macOnly.otherOsCandidates.single.fileName, 'Only-1.0.0.dmg');

      requestedPaths.clear();
      final blocked = await InstallerFinder(
        scanner: scanner,
      ).findInstallers('$base/private/page.html', targetOs: TargetOs.windows);
      expect(blocked.robotsBlocked, isTrue);
      expect(blocked.issues, contains(SafetyReason.siteRobotsDisallowed));
      expect(blocked.candidates, isEmpty);
      expect(requestedPaths, isNot(contains('/private/page.html')));

      final notFound = await InstallerFinder(
        scanner: scanner,
      ).findInstallers('$base/notfound', targetOs: TargetOs.windows);
      expect(notFound.candidates, isEmpty);
      expect(notFound.errors, isNotEmpty);

      final invalid = await InstallerFinder(
        scanner: scanner,
      ).findInstallers('not a url', targetOs: TargetOs.windows);
      expect(invalid.candidates, isEmpty);
      expect(invalid.errors, ['Invalid URL']);
    });
  });
}

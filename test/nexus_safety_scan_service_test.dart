import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/safety/blocklist.dart';
import 'package:obtainium/nexus/safety/connection_security.dart';
import 'package:obtainium/nexus/safety/installer_finder.dart';
import 'package:obtainium/nexus/safety/quarantine.dart';
import 'package:obtainium/nexus/safety/rdap_client.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/safety_scan_service.dart';
import 'package:obtainium/nexus/safety/site_scanner.dart';
import 'package:obtainium/nexus/safety/verdict.dart';
import 'package:obtainium/nexus/safety/virus_total_client.dart';

class _VtRequest {
  final String method;
  final String path;

  _VtRequest(this.method, this.path);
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

  final goodBytes = utf8.encode('installer-content-123');
  final evilBytes = utf8.encode('evil-content-456');
  final unknownBytes = utf8.encode('unknown-content-789');
  final goodHash = sha256.convert(goodBytes).toString();
  final evilHash = sha256.convert(evilBytes).toString();
  final unknownHash = sha256.convert(unknownBytes).toString();

  late HttpServer webServer;
  late HttpServer vtServer;
  late String webBase;
  late String vtBase;
  late List<String> webPaths;
  late List<_VtRequest> vtRequests;
  late Directory quarantineDir;
  late Directory releaseDir;
  late Directory blockDir;
  late SiteScanner scanner;
  late InstallerFinder finder;
  late QuarantineService quarantine;

  Future<void> writeBytes(HttpResponse response, List<int> bytes) async {
    response.headers.contentType = ContentType.binary;
    response.add(bytes);
    await response.close();
  }

  setUp(() async {
    webPaths = [];
    vtRequests = [];
    quarantineDir = await Directory.systemTemp.createTemp('nexus_q_');
    releaseDir = await Directory.systemTemp.createTemp('nexus_release_');
    blockDir = await Directory.systemTemp.createTemp('nexus_block_');
    webServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    webBase = 'http://127.0.0.1:${webServer.port}';
    webServer.listen((request) async {
      final path = request.uri.path;
      webPaths.add(path);
      final response = request.response;
      try {
        if (path.startsWith('/rdap/')) {
          response.headers.contentType = ContentType.json;
          response.write(
            jsonEncode({
              'events': [
                {
                  'eventAction': 'registration',
                  'eventDate': '2020-01-01T00:00:00Z',
                },
              ],
            }),
          );
          await response.close();
          return;
        }
        switch (path) {
          case '/robots.txt':
            response.statusCode = 404;
            await response.close();
          case '/good':
            response.headers.contentType = ContentType.html;
            response.write('''
<!doctype html><html><head><title>Good App</title></head><body>
<h1>Download Good App</h1>
<p>Download the Windows installer below.</p>
<a href="/downloads/App-Setup-1.2.3-x64.exe">Download for Windows</a>
</body></html>
''');
            await response.close();
          case '/downloads/App-Setup-1.2.3-x64.exe':
            await writeBytes(response, goodBytes);
          case '/malware':
            response.headers.contentType = ContentType.html;
            response.write('''
<!doctype html><html><head><title>Bad App</title></head><body>
<h1>Download Bad App</h1>
<p>Download the Windows installer below.</p>
<a href="/downloads/Evil-6.6.6-x64.exe">Download for Windows</a>
</body></html>
''');
            await response.close();
          case '/downloads/Evil-6.6.6-x64.exe':
            await writeBytes(response, evilBytes);
          case '/unknown':
            response.headers.contentType = ContentType.html;
            response.write('''
<!doctype html><html><head><title>Unknown App</title></head><body>
<h1>Download Unknown App</h1>
<p>Download the Windows installer below.</p>
<a href="/downloads/Unknown-1.0.0-x64.exe">Download for Windows</a>
</body></html>
''');
            await response.close();
          case '/downloads/Unknown-1.0.0-x64.exe':
            await writeBytes(response, unknownBytes);
          case '/redirect-ad':
            response.headers.contentType = ContentType.html;
            response.write('''
<!doctype html><html><head><title>Free stuff</title>
<meta http-equiv="refresh" content="0;url=https://ads.example.net/offer">
</head><body><h1>Free stuff</h1><p>Your download starts soon.</p>
<a href="/downloads/App-Setup-1.2.3-x64.exe">Direct</a></body></html>
''');
            await response.close();
          case '/script-only':
            response.headers.contentType = ContentType.html;
            response.write('''
<!doctype html><html><head><title>Loading</title></head><body>
<div id="root"></div>
<noscript>Please enable JavaScript to continue.</noscript>
<script>window.__APP__ = {};</script>
</body></html>
''');
            await response.close();
          case '/broken':
            response.headers.contentType = ContentType.html;
            response.write('''
<!doctype html><html><head><title>Broken App</title></head><body>
<h1>Broken App</h1>
<p>Download the Windows installer below.</p>
<a href="/downloads/Broken-1.0.0-x64.exe">Download for Windows</a>
</body></html>
''');
            await response.close();
          default:
            response.statusCode = 404;
            await response.close();
        }
      } catch (_) {}
    });

    vtServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    vtBase = 'http://127.0.0.1:${vtServer.port}/api/v3';
    vtServer.listen((request) async {
      final path = request.uri.path;
      await for (final _ in request) {}
      vtRequests.add(_VtRequest(request.method, path));
      final response = request.response;
      try {
        if (request.headers.value('x-apikey') != 'vt-key') {
          response.statusCode = 401;
          await response.close();
          return;
        }
        response.headers.contentType = ContentType.json;
        if (request.method == 'GET' && path == '/api/v3/files/$goodHash') {
          response.write(
            jsonEncode({
              'data': {
                'attributes': {
                  'last_analysis_stats': {
                    'malicious': 0,
                    'suspicious': 0,
                    'undetected': 60,
                    'harmless': 4,
                  },
                },
              },
            }),
          );
          await response.close();
          return;
        }
        if (request.method == 'GET' && path == '/api/v3/files/$evilHash') {
          response.write(
            jsonEncode({
              'data': {
                'attributes': {
                  'last_analysis_stats': {
                    'malicious': 5,
                    'suspicious': 0,
                    'undetected': 60,
                  },
                },
              },
            }),
          );
          await response.close();
          return;
        }
        if (request.method == 'POST' && path == '/api/v3/files') {
          response.write(
            jsonEncode({
              'data': {'type': 'analysis', 'id': 'queued-analysis'},
            }),
          );
          await response.close();
          return;
        }
        response.statusCode = 404;
        await response.close();
      } catch (_) {}
    });

    scanner = SiteScanner(
      securityProbe: StaticConnectionSecurityProbe(
        const ConnectionSecurity(https: true, certificateValid: true),
      ),
      rdap: RdapClient(baseUrl: '$webBase/rdap/'),
      timeout: const Duration(seconds: 5),
    );
    finder = InstallerFinder(scanner: scanner);
    quarantine = QuarantineService(
      directory: quarantineDir,
      timeout: const Duration(seconds: 5),
    );
  });

  tearDown(() async {
    scanner.close();
    quarantine.close();
    await webServer.close(force: true);
    await vtServer.close(force: true);
    for (final dir in [quarantineDir, releaseDir, blockDir]) {
      if (await dir.exists()) await dir.delete(recursive: true);
    }
  });

  VirusTotalClient vtClient() =>
      VirusTotalClient(apiKey: 'vt-key', baseUrl: vtBase);

  SafetyScanService service({
    VirusTotalClient? vt,
    BlocklistStore? blocklist,
    Directory? releaseDirectory,
  }) => SafetyScanService(
    scanner: scanner,
    finder: finder,
    quarantine: quarantine,
    virusTotal: vt,
    blocklist: blocklist,
    releaseDirectory: releaseDirectory ?? releaseDir,
  );

  const cleanIsolated = IsolatedCheckResult(outcome: IsolatedOutcome.clean);

  test(
    'passes a clean scan and moves the file to the release folder',
    () async {
      final vt = vtClient();
      final result = await service(vt: vt).scanLink(
        '$webBase/good',
        options: const SafetyScanOptions(
          targetOs: TargetOs.windows,
          isolatedCheckAvailable: true,
          isolatedCheckResult: cleanIsolated,
        ),
      );
      expect(result.decision.verdict, SafetyVerdict.pass);
      expect(result.decision.canRelease, isTrue);
      expect(result.decision.reasons, isEmpty);
      expect(result.siteReport?.level, SiteTrustLevel.high);
      expect(result.candidate?.fileName, 'App-Setup-1.2.3-x64.exe');
      expect(result.virusTotalFile?.clean, isTrue);
      expect(result.virusTotalFile?.sha256, goodHash);
      expect(result.quarantinedFile?.sha256, goodHash);
      expect(result.releasedPath, isNotNull);
      final released = File(result.releasedPath!);
      expect(released.existsSync(), isTrue);
      expect(released.readAsBytesSync(), goodBytes);
      expect(await quarantine.listFiles(), isEmpty);
      expect(result.isolatedCheckPlan, isNotNull);
      expect(vtRequests.map((r) => '${r.method} ${r.path}').toList(), [
        'GET /api/v3/files/$goodHash',
      ]);
      expect(vtRequests.where((r) => r.method == 'POST'), isEmpty);
    },
  );

  test('keeps the file in quarantine when pass release is disabled', () async {
    final result = await service(vt: vtClient()).scanLink(
      '$webBase/good',
      options: const SafetyScanOptions(
        targetOs: TargetOs.windows,
        isolatedCheckAvailable: true,
        isolatedCheckResult: cleanIsolated,
        releaseOnPass: false,
      ),
    );
    expect(result.decision.verdict, SafetyVerdict.pass);
    expect(result.decision.canRelease, isTrue);
    expect(result.releasedPath, isNull);
    expect(File(result.quarantinedFile!.path).existsSync(), isTrue);
    expect(await releaseDir.list().toList(), isEmpty);
  });

  test(
    'fails closed without a local sandbox and needs an acknowledged override',
    () async {
      final blocked = await service(vt: vtClient()).scanLink(
        '$webBase/good',
        options: const SafetyScanOptions(targetOs: TargetOs.windows),
      );
      expect(blocked.decision.verdict, SafetyVerdict.block);
      expect(
        blocked.decision.missingChecks,
        contains(SafetyReason.isolatedNotAvailable),
      );
      expect(blocked.decision.overridable, isTrue);
      expect(blocked.decision.canRelease, isFalse);
      expect(blocked.releasedPath, isNull);
      expect(File(blocked.quarantinedFile!.path).existsSync(), isTrue);
      expect(await releaseDir.list().toList(), isEmpty);

      await File(blocked.quarantinedFile!.path).delete();
      final overridden = await service(vt: vtClient()).scanLink(
        '$webBase/good',
        options: const SafetyScanOptions(
          targetOs: TargetOs.windows,
          override: SafetyOverride(warningAcknowledged: true),
        ),
      );
      expect(overridden.decision.verdict, SafetyVerdict.block);
      expect(overridden.decision.overrideApplied, isTrue);
      expect(overridden.decision.canRelease, isTrue);
      expect(overridden.releasedPath, isNotNull);
      expect(File(overridden.releasedPath!).readAsBytesSync(), goodBytes);
    },
  );

  test('hard-blocks malicious files even with an override', () async {
    final result = await service(vt: vtClient()).scanLink(
      '$webBase/malware',
      options: const SafetyScanOptions(
        targetOs: TargetOs.windows,
        isolatedCheckAvailable: true,
        isolatedCheckResult: cleanIsolated,
        override: SafetyOverride(warningAcknowledged: true),
      ),
    );
    expect(result.decision.verdict, SafetyVerdict.block);
    expect(result.decision.blockers, contains(SafetyReason.vtFileMalicious));
    expect(result.decision.overridable, isFalse);
    expect(result.decision.canRelease, isFalse);
    expect(result.decision.overrideApplied, isFalse);
    expect(result.releasedPath, isNull);
    expect(File(result.quarantinedFile!.path).existsSync(), isTrue);
    expect(await releaseDir.list().toList(), isEmpty);
  });

  test(
    'asks before uploading an unknown file and never uploads without consent',
    () async {
      var consentCalls = 0;
      final declined = await service(vt: vtClient()).scanLink(
        '$webBase/unknown',
        options: SafetyScanOptions(
          targetOs: TargetOs.windows,
          isolatedCheckAvailable: true,
          isolatedCheckResult: cleanIsolated,
          onUploadConsent: (file, report) async {
            consentCalls++;
            expect(report?.known, isFalse);
            expect(file.sha256, unknownHash);
            return false;
          },
        ),
      );
      expect(consentCalls, 1);
      expect(declined.virusTotalFile?.known, isFalse);
      expect(declined.virusTotalUpload, isNull);
      expect(declined.decision.verdict, SafetyVerdict.warn);
      expect(
        declined.decision.warnings,
        contains(SafetyReason.vtUploadDeclined),
      );
      expect(declined.releasedPath, isNull);
      expect(vtRequests.map((r) => r.method).toList(), ['GET']);
      expect(vtRequests.single.path, '/api/v3/files/$unknownHash');

      vtRequests.clear();
      final noCallback = await service(vt: vtClient()).scanLink(
        '$webBase/unknown',
        options: const SafetyScanOptions(
          targetOs: TargetOs.windows,
          isolatedCheckAvailable: true,
          isolatedCheckResult: cleanIsolated,
        ),
      );
      expect(
        noCallback.decision.warnings,
        contains(SafetyReason.vtUploadDeclined),
      );
      expect(vtRequests.map((r) => r.method).toList(), ['GET']);

      vtRequests.clear();
      final uploaded = await service(vt: vtClient()).scanLink(
        '$webBase/unknown',
        options: SafetyScanOptions(
          targetOs: TargetOs.windows,
          isolatedCheckAvailable: true,
          isolatedCheckResult: cleanIsolated,
          onUploadConsent: (file, report) async => true,
        ),
      );
      expect(uploaded.virusTotalFile?.known, isFalse);
      expect(uploaded.virusTotalUpload?.analysisId, 'queued-analysis');
      expect(uploaded.decision.verdict, SafetyVerdict.warn);
      expect(uploaded.decision.warnings, contains(SafetyReason.vtUploadQueued));
      expect(uploaded.releasedPath, isNull);
      expect(vtRequests.map((r) => '${r.method} ${r.path}').toList(), [
        'GET /api/v3/files/$unknownHash',
        'POST /api/v3/files',
      ]);
    },
  );

  test(
    'fails closed without a VirusTotal key and allows an explicit override',
    () async {
      final blocked = await service().scanLink(
        '$webBase/good',
        options: const SafetyScanOptions(
          targetOs: TargetOs.windows,
          isolatedCheckAvailable: true,
          isolatedCheckResult: cleanIsolated,
        ),
      );
      expect(blocked.decision.verdict, SafetyVerdict.block);
      expect(blocked.decision.missingChecks, contains(SafetyReason.vtNoApiKey));
      expect(blocked.decision.overridable, isTrue);
      expect(blocked.decision.canRelease, isFalse);
      expect(blocked.releasedPath, isNull);
      expect(vtRequests, isEmpty);

      await File(blocked.quarantinedFile!.path).delete();
      final overridden = await service().scanLink(
        '$webBase/good',
        options: const SafetyScanOptions(
          targetOs: TargetOs.windows,
          isolatedCheckAvailable: true,
          isolatedCheckResult: cleanIsolated,
          override: SafetyOverride(warningAcknowledged: true),
        ),
      );
      expect(overridden.decision.canRelease, isTrue);
      expect(overridden.decision.overrideApplied, isTrue);
      expect(overridden.releasedPath, isNotNull);
    },
  );

  test('blocks blocklisted sites without fetching them', () async {
    final blocklist = BlocklistStore(blockDir);
    await blocklist.add('$webBase/bad.exe');
    final callsBefore = webPaths.length;
    final result = await service(vt: vtClient(), blocklist: blocklist).scanLink(
      '$webBase/good',
      options: const SafetyScanOptions(
        targetOs: TargetOs.windows,
        isolatedCheckAvailable: true,
        isolatedCheckResult: cleanIsolated,
        override: SafetyOverride(warningAcknowledged: true),
      ),
    );
    expect(result.decision.verdict, SafetyVerdict.block);
    expect(result.decision.blockers, contains(SafetyReason.blocklisted));
    expect(result.decision.overridable, isFalse);
    expect(result.decision.canRelease, isFalse);
    expect(result.siteReport, isNull);
    expect(result.releasedPath, isNull);
    expect(webPaths.length, callsBefore);
    expect(vtRequests, isEmpty);
  });

  test('does not crawl or download from a hard-blocked page', () async {
    final result = await service(vt: vtClient()).scanLink(
      '$webBase/redirect-ad',
      options: const SafetyScanOptions(
        targetOs: TargetOs.windows,
        isolatedCheckAvailable: true,
        isolatedCheckResult: cleanIsolated,
        override: SafetyOverride(warningAcknowledged: true),
      ),
    );
    expect(result.decision.verdict, SafetyVerdict.block);
    expect(result.decision.blockers, contains(SafetyReason.siteRedirectAd));
    expect(result.decision.overridable, isFalse);
    expect(result.candidate, isNull);
    expect(result.quarantinedFile, isNull);
    expect(result.releasedPath, isNull);
    expect(webPaths, isNot(contains('/downloads/App-Setup-1.2.3-x64.exe')));
    expect(await quarantine.listFiles(), isEmpty);
    expect(vtRequests, isEmpty);
  });

  test('blocks script-only pages with no installers', () async {
    final result = await service(vt: vtClient()).scanLink(
      '$webBase/script-only',
      options: const SafetyScanOptions(targetOs: TargetOs.windows),
    );
    expect(result.decision.verdict, SafetyVerdict.block);
    expect(
      result.decision.blockers,
      contains(SafetyReason.noInstallerCandidate),
    );
    expect(result.decision.missingChecks, contains(SafetyReason.siteLowTrust));
    expect(result.search?.scriptOnly, isTrue);
    expect(result.candidate, isNull);
    expect(result.quarantinedFile, isNull);
    expect(result.releasedPath, isNull);
    expect(await quarantine.listFiles(), isEmpty);
    expect(vtRequests, isEmpty);
  });

  test('reports failed downloads and keeps quarantine clean', () async {
    final result = await service(vt: vtClient()).scanLink(
      '$webBase/broken',
      options: const SafetyScanOptions(targetOs: TargetOs.windows),
    );
    expect(result.decision.verdict, SafetyVerdict.block);
    expect(
      result.decision.missingChecks,
      contains(SafetyReason.downloadFailed),
    );
    expect(result.decision.overridable, isTrue);
    expect(result.quarantinedFile, isNull);
    expect(result.releasedPath, isNull);
    expect(result.error, contains('404'));
    expect(await quarantine.listFiles(), isEmpty);
    expect(vtRequests, isEmpty);
  });
}

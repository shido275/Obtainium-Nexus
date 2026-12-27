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
import 'package:obtainium/nexus/safety/connection_security.dart';
import 'package:obtainium/nexus/safety/rdap_client.dart';
import 'package:obtainium/nexus/safety/robots.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/site_scanner.dart';
import 'package:obtainium/nexus/safety/virus_total_client.dart';

class _AlwaysUnsafeFeed implements SafeBrowsingFeed {
  @override
  Future<bool> isUnsafe(Uri url) async => true;
}

class _ThrowingFeed implements SafeBrowsingFeed {
  @override
  Future<bool> isUnsafe(Uri url) async => throw StateError('offline');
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

  group('RobotsRules', () {
    test('allows everything when there is no matching group', () {
      final rules = RobotsRules.parse(
        'User-agent: OtherBot\nDisallow: /secret\ntest',
      );
      expect(rules.isAllowed('/anything'), isTrue);
      expect(RobotsRules.parse('').isAllowed('/anything'), isTrue);
    });

    test('uses longest matching rule with allow winning ties', () {
      final rules = RobotsRules.parse('''
User-agent: *
Disallow: /private
Allow: /private/public
Disallow: /downloads/*.exe\$
Disallow:
''');
      expect(rules.isAllowed('/'), isTrue);
      expect(rules.isAllowed('/private/page'), isFalse);
      expect(rules.isAllowed('/private/public/page'), isTrue);
      expect(rules.isAllowed('/downloads/tool.exe'), isFalse);
      expect(rules.isAllowed('/downloads/tool.exe?x=1'), isTrue);
      expect(rules.isAllowed('/downloads/tool.zip'), isTrue);
    });

    test('prefers a specific user-agent group over the wildcard group', () {
      final rules = RobotsRules.parse('''
User-agent: *
Disallow: /

User-agent: ObtainiumNexus
Disallow: /tmp
''');
      expect(rules.isAllowed('/apps'), isTrue);
      expect(rules.isAllowed('/tmp/file'), isFalse);
    });

    test('supports wildcard patterns and path and query matching', () {
      final rules = RobotsRules.parse('User-agent: *\nDisallow: /*?session=');
      expect(rules.isAllowed('/page?session=abc'), isFalse);
      expect(rules.isAllowed('/page?other=1'), isTrue);
    });
  });

  group('RDAP client', () {
    test(
      'parses registration events and reports unavailable results',
      () async {
        final now = DateTime.utc(2026, 12, 26);
        final client = MockClient((request) async {
          if (request.url.path.endsWith('/old.example')) {
            return http.Response(
              jsonEncode({
                'events': [
                  {
                    'eventAction': 'last changed',
                    'eventDate': '2025-01-01T00:00:00Z',
                  },
                  {
                    'eventAction': 'registration',
                    'eventDate': '2024-12-26T00:00:00Z',
                  },
                ],
              }),
              200,
            );
          }
          if (request.url.path.endsWith('/missing.example')) {
            return http.Response('', 404);
          }
          return http.Response('not json', 200);
        });
        final rdap = RdapClient(
          client: client,
          baseUrl: 'https://rdap.test/domain/',
          now: () => now,
        );
        final old = await rdap.lookup('Old.Example');
        expect(old.available, isTrue);
        expect(old.domain, 'old.example');
        expect(old.ageDays, 730);
        expect(old.registeredAt, DateTime.utc(2024, 12, 26));
        final missing = await rdap.lookup('missing.example');
        expect(missing.available, isFalse);
        expect(missing.error, 'notFound');
        final broken = await rdap.lookup('broken.example');
        expect(broken.available, isFalse);
        expect(broken.error, 'badPayload');
      },
    );
  });

  group('evaluateSiteTrust', () {
    const secure = ConnectionSecurity(https: true, certificateValid: true);
    final oldDomain = DomainAgeResult(
      domain: 'example.com',
      registeredAt: DateTime.utc(2020, 1, 1),
      ageDays: 2500,
      available: true,
    );
    const cleanVt = VtUrlReport(
      url: 'https://example.com/',
      stats: VtAnalysisStats(harmless: 5),
      known: true,
    );

    test('scores a clean, old, secure site as high trust', () {
      final report = evaluateSiteTrust(
        requestedUrl: Uri.parse('https://example.com/'),
        finalUrl: Uri.parse('https://example.com/'),
        robotsAllowed: true,
        security: secure,
        redirects: const [],
        domainAge: oldDomain,
        vtUrl: cleanVt,
        signs: PageSigns.empty,
      );
      expect(report.level, SiteTrustLevel.high);
      expect(report.hardReasons, isEmpty);
      expect(report.warningReasons, isEmpty);
      expect(report.missingReasons, isEmpty);
      expect(report.isPassable, isTrue);
      expect(report.score, 6);
    });

    test(
      'hard-blocks insecure connections, invalid certificates, unsafe feeds and ad signs',
      () {
        final insecure = evaluateSiteTrust(
          requestedUrl: Uri.parse('http://example.com/'),
          finalUrl: Uri.parse('http://example.com/'),
          robotsAllowed: true,
          security: ConnectionSecurity.insecure,
          redirects: const [],
          domainAge: oldDomain,
          signs: PageSigns.empty,
        );
        expect(insecure.hardReasons, contains(SafetyReason.siteInsecure));
        expect(insecure.level, SiteTrustLevel.low);

        final badCert = evaluateSiteTrust(
          requestedUrl: Uri.parse('https://example.com/'),
          finalUrl: Uri.parse('https://example.com/'),
          robotsAllowed: true,
          security: const ConnectionSecurity(
            https: true,
            certificateValid: false,
            error: 'bad cert',
          ),
          redirects: const [],
          domainAge: oldDomain,
          signs: PageSigns.empty,
        );
        expect(
          badCert.hardReasons,
          contains(SafetyReason.siteCertificateInvalid),
        );

        final feed = evaluateSiteTrust(
          requestedUrl: Uri.parse('https://example.com/'),
          finalUrl: Uri.parse('https://example.com/'),
          robotsAllowed: true,
          security: secure,
          redirects: const [],
          domainAge: oldDomain,
          signs: PageSigns.empty,
          safeBrowsingHit: true,
        );
        expect(feed.hardReasons, contains(SafetyReason.siteSafeBrowsingHit));

        final adSigns = evaluateSiteTrust(
          requestedUrl: Uri.parse('https://example.com/'),
          finalUrl: Uri.parse('https://example.com/'),
          robotsAllowed: true,
          security: secure,
          redirects: const [],
          domainAge: oldDomain,
          signs: const PageSigns(
            redirectAd: true,
            autoDownload: true,
            fakeWarnings: ['your computer is infected'],
          ),
        );
        expect(
          adSigns.hardReasons,
          containsAll([
            SafetyReason.siteRedirectAd,
            SafetyReason.siteAutoDownload,
            SafetyReason.siteFakeWarning,
          ]),
        );
      },
    );

    test(
      'warns and caps trust for popups, hidden frames and cross-domain links',
      () {
        final report = evaluateSiteTrust(
          requestedUrl: Uri.parse('https://example.com/'),
          finalUrl: Uri.parse('https://example.com/'),
          robotsAllowed: true,
          security: secure,
          redirects: const [],
          domainAge: oldDomain,
          vtUrl: cleanVt,
          signs: PageSigns(
            popupCount: 1,
            hiddenFrameCount: 1,
            crossDomainDownloadLinks: [
              Uri.parse('https://cdn.example.net/a.exe'),
            ],
          ),
        );
        expect(report.level, SiteTrustLevel.medium);
        expect(report.hardReasons, isEmpty);
        expect(
          report.warningReasons,
          containsAll([
            SafetyReason.sitePopupSign,
            SafetyReason.siteHiddenFrameSign,
            SafetyReason.siteCrossDomainLinks,
            SafetyReason.siteMediumTrust,
          ]),
        );
        expect(report.missingReasons, isEmpty);
      },
    );

    test('blocks young domains, unknown domain age and script-only pages', () {
      final young = evaluateSiteTrust(
        requestedUrl: Uri.parse('https://new.example/'),
        finalUrl: Uri.parse('https://new.example/'),
        robotsAllowed: true,
        security: secure,
        redirects: const [],
        domainAge: DomainAgeResult(
          domain: 'new.example',
          registeredAt: DateTime.utc(2026, 12, 1),
          ageDays: 25,
          available: true,
        ),
        vtUrl: cleanVt,
        signs: PageSigns.empty,
      );
      expect(young.level, SiteTrustLevel.low);
      expect(young.warningsContain(SafetyReason.siteYoungDomain), isTrue);
      expect(young.missingReasons, contains(SafetyReason.siteLowTrust));

      final unknownAge = evaluateSiteTrust(
        requestedUrl: Uri.parse('https://example.com/'),
        finalUrl: Uri.parse('https://example.com/'),
        robotsAllowed: true,
        security: secure,
        redirects: const [],
        domainAge: DomainAgeResult.unavailable('example.com'),
        vtUrl: cleanVt,
        signs: PageSigns.empty,
      );
      expect(unknownAge.level, SiteTrustLevel.medium);
      expect(
        unknownAge.warningReasons,
        contains(SafetyReason.siteDomainAgeUnavailable),
      );

      final scriptOnly = evaluateSiteTrust(
        requestedUrl: Uri.parse('https://example.com/'),
        finalUrl: Uri.parse('https://example.com/'),
        robotsAllowed: true,
        security: secure,
        redirects: const [],
        domainAge: oldDomain,
        vtUrl: cleanVt,
        signs: const PageSigns(scriptOnly: true),
      );
      expect(scriptOnly.level, SiteTrustLevel.low);
      expect(scriptOnly.warningReasons, contains(SafetyReason.siteScriptOnly));
      expect(scriptOnly.missingReasons, contains(SafetyReason.siteLowTrust));
    });

    test('handles redirects and malware URL lookups', () {
      final sameSite = evaluateSiteTrust(
        requestedUrl: Uri.parse('https://example.com/'),
        finalUrl: Uri.parse('https://example.com/good'),
        robotsAllowed: true,
        security: secure,
        redirects: [
          RedirectHop(
            from: Uri.parse('https://example.com/'),
            to: Uri.parse('https://example.com/good'),
            statusCode: 302,
          ),
        ],
        domainAge: oldDomain,
        vtUrl: cleanVt,
        signs: PageSigns.empty,
      );
      expect(sameSite.score, 7);
      expect(sameSite.level, SiteTrustLevel.high);

      final crossSite = evaluateSiteTrust(
        requestedUrl: Uri.parse('https://example.com/'),
        finalUrl: Uri.parse('https://www.example.com/good'),
        robotsAllowed: true,
        security: secure,
        redirects: [
          RedirectHop(
            from: Uri.parse('https://example.com/'),
            to: Uri.parse('https://www.example.com/good'),
            statusCode: 302,
          ),
        ],
        domainAge: oldDomain,
        vtUrl: cleanVt,
        signs: PageSigns.empty,
      );
      expect(crossSite.level, SiteTrustLevel.high);

      final adRedirect = evaluateSiteTrust(
        requestedUrl: Uri.parse('https://example.com/'),
        finalUrl: Uri.parse('https://ads.example.net/offer'),
        robotsAllowed: true,
        security: secure,
        redirects: [
          RedirectHop(
            from: Uri.parse('https://example.com/'),
            to: Uri.parse('https://ads.example.net/offer'),
            statusCode: 302,
          ),
        ],
        domainAge: oldDomain,
        vtUrl: cleanVt,
        signs: PageSigns.empty,
      );
      expect(adRedirect.level, SiteTrustLevel.medium);
      expect(
        adRedirect.warningReasons,
        contains(SafetyReason.siteCrossDomainRedirect),
      );

      final badUrl = evaluateSiteTrust(
        requestedUrl: Uri.parse('https://example.com/'),
        finalUrl: Uri.parse('https://example.com/'),
        robotsAllowed: true,
        security: secure,
        redirects: const [],
        domainAge: oldDomain,
        vtUrl: const VtUrlReport(
          url: 'https://example.com/',
          stats: VtAnalysisStats(malicious: 2),
          known: true,
        ),
        signs: PageSigns.empty,
      );
      expect(badUrl.hardReasons, contains(SafetyReason.siteVtUrlMalicious));
    });
  });

  group('SiteScanner', () {
    late HttpServer server;
    late String base;
    late List<String> paths;
    var robotsStatus = 200;

    const goodHtml = '''
<!doctype html>
<html><head><title>Example App</title></head>
<body>
<h1>Download Example App</h1>
<p>Download the Windows or macOS release below.</p>
<a href="/downloads/App-Setup-2.3.1-x64.exe">Windows x64</a>
<a href="/downloads/App-2.3.1.dmg">macOS</a>
</body></html>
''';

    setUp(() async {
      paths = [];
      robotsStatus = 200;
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      base = 'http://127.0.0.1:${server.port}';
      server.listen((request) async {
        paths.add(request.uri.path);
        final response = request.response;
        response.headers.contentType = ContentType.html;
        switch (request.uri.path) {
          case '/robots.txt':
            response.statusCode = robotsStatus;
            response.headers.contentType = ContentType.text;
            if (robotsStatus == 200) {
              response.write('User-agent: *\nDisallow: /private\n');
            } else {
              response.write('error');
            }
          case '/good':
            response.write(goodHtml);
          case '/popup':
            response.write('''
<!doctype html><html><head><title>Popup</title></head><body>
<h1>App downloads</h1>
<p>Download the app here.</p>
<script>window.open('/promo'); window.open('/promo2');</script>
<a href="/downloads/App-Setup-2.3.1-x64.exe">Download</a>
</body></html>
''');
          case '/redirect-ad':
            response.write('''
<!doctype html><html><head>
<title>Free download</title>
<meta http-equiv="refresh" content="0;url=https://ads.example.net/offer">
</head><body>
<h1>Free download</h1>
<p>Your download will start soon.</p>
<a href="/downloads/App-1.0.0-x64.exe">Direct</a>
</body></html>
''');
          case '/script-only':
            response.write('''
<!doctype html><html><head><title>Loading</title></head><body>
<div id="root"></div>
<noscript>Please enable JavaScript to continue.</noscript>
<script>window.__APP__ = {};</script>
</body></html>
''');
          case '/challenge':
            response.write('''
<!doctype html><html><head><title>Just a moment...</title></head><body>
<h1>Checking your browser before accessing the site</h1>
<p>Verify you are human to continue.</p>
</body></html>
''');
          case '/private':
            response.write('<html><body>secret</body></html>');
          case '/redirect-same':
            response.statusCode = 302;
            response.headers.set('location', '/good');
          case '/loop-a':
            response.statusCode = 302;
            response.headers.set('location', '/loop-b');
          case '/loop-b':
            response.statusCode = 302;
            response.headers.set('location', '/loop-a');
          case '/redirect-ftp':
            response.statusCode = 302;
            response.headers.set('location', 'ftp://files.example.net/app.exe');
          default:
            response.statusCode = 404;
            response.write('missing');
        }
        await response.close();
      });
    });

    tearDown(() async {
      await server.close(force: true);
    });

    SiteScanner build({
      bool secure = true,
      bool withRdap = true,
      bool withVt = false,
      bool consent = true,
      SafeBrowsingFeed? feed,
    }) {
      final now = DateTime.utc(2026, 12, 26);
      final rdap = withRdap
          ? RdapClient(
              client: MockClient((request) async {
                return http.Response(
                  jsonEncode({
                    'events': [
                      {
                        'eventAction': 'registration',
                        'eventDate': '2020-01-01T00:00:00Z',
                      },
                    ],
                  }),
                  200,
                );
              }),
              baseUrl: 'https://rdap.test/domain/',
              now: () => now,
            )
          : null;
      final vt = withVt
          ? VirusTotalClient(
              apiKey: 'test-key',
              client: MockClient((request) async {
                return http.Response(
                  jsonEncode({
                    'data': {
                      'attributes': {
                        'last_analysis_stats': {
                          'malicious': 0,
                          'suspicious': 0,
                          'undetected': 2,
                          'harmless': 60,
                        },
                      },
                    },
                  }),
                  200,
                );
              }),
              baseUrl: 'https://vt.test/api/v3',
            )
          : null;
      return SiteScanner(
        securityProbe: StaticConnectionSecurityProbe(
          secure
              ? const ConnectionSecurity(https: true, certificateValid: true)
              : ConnectionSecurity.insecure,
        ),
        rdap: rdap,
        virusTotal: vt,
        consentToVtUrlLookup: consent,
        safeBrowsing: feed,
        timeout: const Duration(seconds: 5),
      );
    }

    test('scans a clean static site as high trust', () async {
      final scanner = build(withVt: true);
      addTearDown(scanner.close);
      final report = await scanner.scan('$base/good');
      expect(report.level, SiteTrustLevel.high);
      expect(report.hardReasons, isEmpty);
      expect(report.warningReasons, isEmpty);
      expect(report.missingReasons, isEmpty);
      expect(report.isPassable, isTrue);
      expect(report.security.secure, isTrue);
      expect(report.domainAge?.ageDays, greaterThan(365));
      expect(report.virusTotalUrl?.known, isTrue);
      expect(report.signs.anchorCount, 2);
      expect(report.signs.popupCount, 0);
      expect(report.inspection, isNotNull);
      expect(report.inspection!.page.body, contains('App-Setup-2.3.1-x64.exe'));
      expect(report.error, isNull);
      expect(paths, contains('/robots.txt'));
      expect(paths, contains('/good'));
    });

    test('skips VirusTotal URL lookup without consent', () async {
      var calls = 0;
      final now = DateTime.utc(2026, 12, 26);
      final rdap = RdapClient(
        client: MockClient((request) async {
          return http.Response(
            jsonEncode({
              'events': [
                {
                  'eventAction': 'registration',
                  'eventDate': '2020-01-01T00:00:00Z',
                },
              ],
            }),
            200,
          );
        }),
        baseUrl: 'https://rdap.test/domain/',
        now: () => now,
      );
      final vt = VirusTotalClient(
        apiKey: 'test-key',
        client: MockClient((request) async {
          calls++;
          return http.Response('{}', 200);
        }),
        baseUrl: 'https://vt.test/api/v3',
      );
      final scanner = SiteScanner(
        securityProbe: StaticConnectionSecurityProbe(
          const ConnectionSecurity(https: true, certificateValid: true),
        ),
        rdap: rdap,
        virusTotal: vt,
        consentToVtUrlLookup: false,
        timeout: const Duration(seconds: 5),
      );
      addTearDown(scanner.close);
      final report = await scanner.scan('$base/good');
      expect(calls, 0);
      expect(report.virusTotalUrl, isNull);
      expect(report.level, SiteTrustLevel.high);
    });

    test(
      'flags popups, redirect ads, script-only and bot challenge pages',
      () async {
        final scanner = build(withVt: true);
        addTearDown(scanner.close);

        final popup = await scanner.scan('$base/popup');
        expect(popup.level, SiteTrustLevel.medium);
        expect(popup.hardReasons, isEmpty);
        expect(popup.signs.popupCount, 2);
        expect(popup.warningReasons, contains(SafetyReason.sitePopupSign));
        expect(popup.warningReasons, contains(SafetyReason.siteMediumTrust));

        final ad = await scanner.scan('$base/redirect-ad');
        expect(ad.level, SiteTrustLevel.low);
        expect(ad.hardReasons, contains(SafetyReason.siteRedirectAd));
        expect(ad.signs.redirectAd, isTrue);
        expect(ad.signs.redirectAdTarget?.host, 'ads.example.net');
        expect(ad.isHardBlocked, isTrue);

        final scriptOnly = await scanner.scan('$base/script-only');
        expect(scriptOnly.level, SiteTrustLevel.low);
        expect(scriptOnly.hardReasons, isEmpty);
        expect(scriptOnly.signs.scriptOnly, isTrue);
        expect(
          scriptOnly.warningReasons,
          contains(SafetyReason.siteScriptOnly),
        );
        expect(scriptOnly.missingReasons, contains(SafetyReason.siteLowTrust));

        final challenge = await scanner.scan('$base/challenge');
        expect(challenge.level, SiteTrustLevel.low);
        expect(challenge.signs.botChallenge, isTrue);
        expect(challenge.hardReasons, contains(SafetyReason.siteBotChallenge));
      },
    );

    test(
      'marks domain age as unavailable and warns when RDAP is missing',
      () async {
        final scanner = build(withRdap: false);
        addTearDown(scanner.close);
        final report = await scanner.scan('$base/good');
        expect(report.level, SiteTrustLevel.medium);
        expect(report.score, 2);
        expect(
          report.warningReasons,
          contains(SafetyReason.siteDomainAgeUnavailable),
        );
        expect(report.warningReasons, contains(SafetyReason.siteMediumTrust));
        expect(report.isPassable, isFalse);
      },
    );

    test('blocks robots-disallowed pages before fetching them', () async {
      final scanner = build();
      addTearDown(scanner.close);
      final report = await scanner.scan('$base/private');
      expect(report.robotsAllowed, isFalse);
      expect(report.hardReasons, contains(SafetyReason.siteRobotsDisallowed));
      expect(report.isHardBlocked, isTrue);
      expect(paths, isNot(contains('/private')));
    });

    test('fails closed when robots.txt cannot be loaded', () async {
      final scanner = SiteScanner(
        client: MockClient(
          (request) async => http.Response('server error', 500),
        ),
        securityProbe: StaticConnectionSecurityProbe(
          const ConnectionSecurity(https: true, certificateValid: true),
        ),
      );
      addTearDown(scanner.close);
      final report = await scanner.scan('https://example.com/page');
      expect(report.robotsAllowed, isFalse);
      expect(report.hardReasons, contains(SafetyReason.siteRobotsDisallowed));
    });

    test(
      'handles same-site redirects and fails closed on loops or bad targets',
      () async {
        final scanner = build(withVt: true);
        addTearDown(scanner.close);
        final same = await scanner.scan('$base/redirect-same');
        expect(same.redirects.length, 1);
        expect(same.redirects.single.statusCode, 302);
        expect(same.finalUrl, endsWith('/good'));
        expect(same.level, SiteTrustLevel.high);
        expect(same.score, 7);

        final loop = await scanner.scan('$base/loop-a');
        expect(loop.level, SiteTrustLevel.low);
        expect(loop.missingReasons, contains(SafetyReason.siteUnreachable));
        expect(loop.error, contains('loop'));

        final ftp = await scanner.scan('$base/redirect-ftp');
        expect(ftp.missingReasons, contains(SafetyReason.siteUnreachable));
        expect(ftp.error, contains('unsupported'));

        final missing = await scanner.scan('$base/nope');
        expect(missing.missingReasons, contains(SafetyReason.siteUnreachable));
        expect(missing.error, contains('404'));

        final invalid = await scanner.scan('not a url');
        expect(invalid.missingReasons, contains(SafetyReason.siteInvalidUrl));
        expect(invalid.level, SiteTrustLevel.low);
      },
    );

    test('reports insecure schemes, unsafe feeds and failing feeds', () async {
      final insecure = build(secure: false);
      addTearDown(insecure.close);
      final report = await insecure.scan('$base/good');
      expect(report.hardReasons, contains(SafetyReason.siteInsecure));
      expect(report.level, SiteTrustLevel.low);

      final unsafeScanner = build(withVt: true, feed: _AlwaysUnsafeFeed());
      addTearDown(unsafeScanner.close);
      final hit = await unsafeScanner.scan('$base/good');
      expect(hit.safeBrowsingHit, isTrue);
      expect(hit.hardReasons, contains(SafetyReason.siteSafeBrowsingHit));
      expect(hit.isHardBlocked, isTrue);

      final brokenFeedScanner = build(feed: _ThrowingFeed());
      addTearDown(brokenFeedScanner.close);
      final failedFeed = await brokenFeedScanner.scan('$base/good');
      expect(failedFeed.safeBrowsingHit, isTrue);
      expect(
        failedFeed.hardReasons,
        contains(SafetyReason.siteSafeBrowsingHit),
      );
    });
  });
}

extension on SiteTrustReport {
  bool warningsContain(SafetyReason reason) => warningReasons.contains(reason);
}

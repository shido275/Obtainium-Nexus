import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/safety/connection_security.dart';
import 'package:obtainium/nexus/safety/installer_classifier.dart'
    show sameSiteHosts;
import 'package:obtainium/nexus/safety/page_fetcher.dart';
import 'package:obtainium/nexus/safety/page_signs.dart';
import 'package:obtainium/nexus/safety/rdap_client.dart';
import 'package:obtainium/nexus/safety/robots.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/virus_total_client.dart';
import 'package:obtainium/nexus/safety/virus_total_exceptions.dart';

abstract class SafeBrowsingFeed {
  Future<bool> isUnsafe(Uri url);
}

class PageInspection {
  final Uri requestedUrl;
  final FetchedPage page;
  final bool robotsAllowed;
  final ConnectionSecurity security;
  final PageSigns signs;

  const PageInspection({
    required this.requestedUrl,
    required this.page,
    required this.robotsAllowed,
    required this.security,
    required this.signs,
  });
}

class SiteTrustReport {
  final String requestedUrl;
  final String finalUrl;
  final bool robotsAllowed;
  final ConnectionSecurity security;
  final List<RedirectHop> redirects;
  final DomainAgeResult? domainAge;
  final VtUrlReport? virusTotalUrl;
  final bool safeBrowsingHit;
  final PageSigns signs;
  final SiteTrustLevel level;
  final int score;
  final List<SafetyReason> hardReasons;
  final List<SafetyReason> warningReasons;
  final List<SafetyReason> missingReasons;
  final PageInspection? inspection;
  final String? error;

  const SiteTrustReport({
    required this.requestedUrl,
    required this.finalUrl,
    required this.robotsAllowed,
    required this.security,
    required this.redirects,
    this.domainAge,
    this.virusTotalUrl,
    this.safeBrowsingHit = false,
    required this.signs,
    required this.level,
    required this.score,
    required this.hardReasons,
    required this.warningReasons,
    required this.missingReasons,
    this.inspection,
    this.error,
  });

  bool get isHighTrust => level == SiteTrustLevel.high && hardReasons.isEmpty;

  bool get isHardBlocked => hardReasons.isNotEmpty;

  bool get isPassable =>
      level == SiteTrustLevel.high &&
      hardReasons.isEmpty &&
      warningReasons.isEmpty &&
      missingReasons.isEmpty;
}

List<SafetyReason> _dedupe(List<SafetyReason> reasons) {
  final seen = <SafetyReason>{};
  final result = <SafetyReason>[];
  for (final reason in reasons) {
    if (seen.add(reason)) result.add(reason);
  }
  return result;
}

SiteTrustReport evaluateSiteTrust({
  required Uri requestedUrl,
  required Uri finalUrl,
  required bool robotsAllowed,
  required ConnectionSecurity security,
  required List<RedirectHop> redirects,
  DomainAgeResult? domainAge,
  VtUrlReport? vtUrl,
  bool safeBrowsingHit = false,
  required PageSigns signs,
  String? fetchError,
  SafetyReason? fetchFailureReason,
  PageInspection? inspection,
}) {
  if (!robotsAllowed) {
    return SiteTrustReport(
      requestedUrl: requestedUrl.toString(),
      finalUrl: finalUrl.toString(),
      robotsAllowed: false,
      security: security,
      redirects: redirects,
      signs: signs,
      level: SiteTrustLevel.low,
      score: 0,
      hardReasons: const [SafetyReason.siteRobotsDisallowed],
      warningReasons: const [],
      missingReasons: const [],
      inspection: inspection,
      error: fetchError,
    );
  }
  if (fetchError != null) {
    return SiteTrustReport(
      requestedUrl: requestedUrl.toString(),
      finalUrl: finalUrl.toString(),
      robotsAllowed: robotsAllowed,
      security: security,
      redirects: redirects,
      signs: signs,
      level: SiteTrustLevel.low,
      score: 0,
      hardReasons: const [],
      warningReasons: const [],
      missingReasons: [fetchFailureReason ?? SafetyReason.siteUnreachable],
      inspection: inspection,
      error: fetchError,
    );
  }
  final hard = <SafetyReason>[];
  final warnings = <SafetyReason>[];
  final missing = <SafetyReason>[];
  var score = 0;
  var capMedium = false;
  var forceLow = false;

  if (!security.https) {
    hard.add(SafetyReason.siteInsecure);
  } else if (!security.certificateValid) {
    hard.add(SafetyReason.siteCertificateInvalid);
  } else {
    score += 2;
  }

  final crossSiteRedirects = redirects
      .where((hop) => !sameSiteHosts(hop.from.host, hop.to.host))
      .length;
  if (redirects.isNotEmpty) {
    if (crossSiteRedirects == 0) {
      score += 1;
    } else {
      warnings.add(SafetyReason.siteCrossDomainRedirect);
      capMedium = true;
    }
  }

  if (safeBrowsingHit) hard.add(SafetyReason.siteSafeBrowsingHit);

  if (domainAge != null && domainAge.available && domainAge.ageDays != null) {
    final age = domainAge.ageDays!;
    if (age < 30) {
      forceLow = true;
      warnings.add(SafetyReason.siteYoungDomain);
    } else if (age < 365) {
      score += 1;
    } else {
      score += 2;
    }
  } else {
    warnings.add(SafetyReason.siteDomainAgeUnavailable);
    capMedium = true;
  }

  if (vtUrl != null) {
    if (!vtUrl.known) {
      warnings.add(SafetyReason.siteVtUrlUnknown);
      capMedium = true;
    } else if (vtUrl.stats.malicious > 0) {
      hard.add(SafetyReason.siteVtUrlMalicious);
    } else if (vtUrl.stats.suspicious > 0) {
      warnings.add(SafetyReason.siteVtUrlSuspicious);
      capMedium = true;
    } else {
      score += 2;
    }
  }

  if (signs.botChallenge) hard.add(SafetyReason.siteBotChallenge);
  if (signs.redirectAd) hard.add(SafetyReason.siteRedirectAd);
  if (signs.fakeWarnings.isNotEmpty) hard.add(SafetyReason.siteFakeWarning);
  if (signs.autoDownload) hard.add(SafetyReason.siteAutoDownload);
  if (signs.popupCount > 0) {
    warnings.add(SafetyReason.sitePopupSign);
    capMedium = true;
  }
  if (signs.hiddenFrameCount > 0) {
    warnings.add(SafetyReason.siteHiddenFrameSign);
    capMedium = true;
  }
  if (signs.crossDomainDownloadLinks.isNotEmpty) {
    warnings.add(SafetyReason.siteCrossDomainLinks);
    capMedium = true;
  }
  if (signs.scriptOnly) {
    warnings.add(SafetyReason.siteScriptOnly);
    capMedium = true;
    forceLow = true;
  }

  final SiteTrustLevel level;
  if (hard.isNotEmpty || forceLow) {
    level = SiteTrustLevel.low;
  } else if (score >= 4 && !capMedium) {
    level = SiteTrustLevel.high;
  } else if (score >= 1) {
    level = SiteTrustLevel.medium;
  } else {
    level = SiteTrustLevel.low;
  }
  if (level == SiteTrustLevel.low && hard.isEmpty) {
    missing.add(SafetyReason.siteLowTrust);
  } else if (level == SiteTrustLevel.medium && hard.isEmpty) {
    warnings.add(SafetyReason.siteMediumTrust);
  }

  return SiteTrustReport(
    requestedUrl: requestedUrl.toString(),
    finalUrl: finalUrl.toString(),
    robotsAllowed: robotsAllowed,
    security: security,
    redirects: redirects,
    domainAge: domainAge,
    virusTotalUrl: vtUrl,
    safeBrowsingHit: safeBrowsingHit,
    signs: signs,
    level: level,
    score: score,
    hardReasons: _dedupe(hard),
    warningReasons: _dedupe(warnings),
    missingReasons: _dedupe(missing),
    inspection: inspection,
  );
}

class SiteScanner {
  SiteScanner({
    http.Client? client,
    PageFetcher? fetcher,
    ConnectionSecurityProbe? securityProbe,
    this.rdap,
    this.virusTotal,
    this.safeBrowsing,
    this.consentToVtUrlLookup = false,
    this.timeout = const Duration(seconds: 15),
    this.userAgent = safetyUserAgent,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       fetcher =
           fetcher ??
           PageFetcher(client: client, timeout: timeout, userAgent: userAgent),
       _securityProbe =
           securityProbe ?? DartConnectionSecurityProbe(timeout: timeout) {
    _robotsFetcher = RobotsFetcher(
      client: _client,
      timeout: timeout,
      userAgent: userAgent,
    );
  }

  final http.Client _client;
  final bool _ownsClient;
  final PageFetcher fetcher;
  final ConnectionSecurityProbe _securityProbe;
  final RdapClient? rdap;
  final VirusTotalClient? virusTotal;
  final SafeBrowsingFeed? safeBrowsing;
  final bool consentToVtUrlLookup;
  final Duration timeout;
  final String userAgent;
  late final RobotsFetcher _robotsFetcher;
  final Map<String, RobotsRules> _robotsCache = {};

  Future<RobotsRules> robotsFor(Uri url) async {
    final key =
        '${url.scheme}://${url.host.toLowerCase()}:${url.hasPort ? url.port : ''}';
    final cached = _robotsCache[key];
    if (cached != null) return cached;
    final rules = await _robotsFetcher.fetch(url);
    _robotsCache[key] = rules;
    return rules;
  }

  Future<FetchedPage> fetchPage(Uri url, {bool checkRobots = true}) async {
    if (checkRobots) {
      final rules = await robotsFor(url);
      if (!rules.isAllowed(pathAndQueryOf(url))) {
        throw PageFetchException(
          PageFetchErrorKind.disallowedByRobots,
          tr('safetyErrorRobotsDisallowed'),
          url: url,
        );
      }
    }
    return fetcher.fetch(url);
  }

  Future<SiteTrustReport> scan(String urlString) async {
    final uri = Uri.tryParse(urlString.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return evaluateSiteTrust(
        requestedUrl: uri ?? Uri(),
        finalUrl: uri ?? Uri(),
        robotsAllowed: true,
        security: ConnectionSecurity.insecure,
        redirects: const [],
        signs: PageSigns.empty,
        fetchError: tr('safetyErrorInvalidUrl'),
        fetchFailureReason: SafetyReason.siteInvalidUrl,
      );
    }
    final rules = await robotsFor(uri);
    if (!rules.isAllowed(pathAndQueryOf(uri))) {
      return SiteTrustReport(
        requestedUrl: uri.toString(),
        finalUrl: uri.toString(),
        robotsAllowed: false,
        security: ConnectionSecurity.insecure,
        redirects: const [],
        signs: PageSigns.empty,
        level: SiteTrustLevel.low,
        score: 0,
        hardReasons: const [SafetyReason.siteRobotsDisallowed],
        warningReasons: const [],
        missingReasons: const [],
      );
    }
    final FetchedPage page;
    try {
      page = await fetcher.fetch(uri);
    } on PageFetchException catch (e) {
      return evaluateSiteTrust(
        requestedUrl: uri,
        finalUrl: e.url ?? uri,
        robotsAllowed: true,
        security: ConnectionSecurity.insecure,
        redirects: const [],
        signs: PageSigns.empty,
        fetchError: e.message,
        fetchFailureReason: SafetyReason.siteUnreachable,
      );
    }
    if (!page.isSuccessful) {
      return evaluateSiteTrust(
        requestedUrl: uri,
        finalUrl: page.finalUrl,
        robotsAllowed: true,
        security: ConnectionSecurity.insecure,
        redirects: page.redirects,
        signs: PageSigns.empty,
        fetchError: tr('safetyErrorHttpStatus', args: ['${page.statusCode}']),
        fetchFailureReason: SafetyReason.siteUnreachable,
      );
    }
    final security = await _securityProbe.check(page.finalUrl);
    DomainAgeResult? domainAge;
    if (rdap != null) {
      domainAge = await rdap!.lookup(page.finalUrl.host);
    }
    VtUrlReport? vtUrlReport;
    if (virusTotal != null && consentToVtUrlLookup) {
      try {
        vtUrlReport = await virusTotal!.lookupUrl(page.finalUrl.toString());
      } on VirusTotalException {
        vtUrlReport = null;
      }
    }
    var safeBrowsingHit = false;
    if (safeBrowsing != null) {
      try {
        safeBrowsingHit = await safeBrowsing!.isUnsafe(page.finalUrl);
      } catch (_) {
        safeBrowsingHit = true;
      }
    }
    final signs = detectPageSigns(page);
    final inspection = PageInspection(
      requestedUrl: uri,
      page: page,
      robotsAllowed: true,
      security: security,
      signs: signs,
    );
    return evaluateSiteTrust(
      requestedUrl: uri,
      finalUrl: page.finalUrl,
      robotsAllowed: true,
      security: security,
      redirects: page.redirects,
      domainAge: domainAge,
      vtUrl: vtUrlReport,
      safeBrowsingHit: safeBrowsingHit,
      signs: signs,
      inspection: inspection,
    );
  }

  void close() {
    if (_ownsClient) _client.close();
    fetcher.close();
  }
}

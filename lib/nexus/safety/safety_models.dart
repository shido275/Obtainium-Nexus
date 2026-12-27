import 'package:obtainium/nexus/platform/nexus_platform.dart';

enum TargetOs {
  windows,
  macos,
  linux,
  android,
  ios;

  static TargetOs fromNexusOs(NexusOs os) => switch (os) {
    NexusOs.android => TargetOs.android,
    NexusOs.ios => TargetOs.ios,
    NexusOs.windows => TargetOs.windows,
    NexusOs.macos => TargetOs.macos,
    NexusOs.linux => TargetOs.linux,
  };

  static TargetOs current() => fromNexusOs(NexusPlatform.os);

  static TargetOs? tryParse(String? value) {
    if (value == null) return null;
    final normalized = value.trim().toLowerCase();
    for (final os in TargetOs.values) {
      if (os.name == normalized) return os;
    }
    return null;
  }
}

enum InstallerKind { exe, msi, dmg, pkg, appImage, deb, rpm, flatpak, apk, ipa }

extension InstallerKindInfo on InstallerKind {
  TargetOs get targetOs => switch (this) {
    InstallerKind.exe || InstallerKind.msi => TargetOs.windows,
    InstallerKind.dmg || InstallerKind.pkg => TargetOs.macos,
    InstallerKind.appImage ||
    InstallerKind.deb ||
    InstallerKind.rpm ||
    InstallerKind.flatpak => TargetOs.linux,
    InstallerKind.apk => TargetOs.android,
    InstallerKind.ipa => TargetOs.ios,
  };
}

enum InstallerArch { x64, x86, arm64, arm, universal }

class InstallerCandidate {
  final Uri url;
  final String fileName;
  final InstallerKind kind;
  final TargetOs targetOs;
  final InstallerArch? arch;
  final String? version;
  final Uri? sourcePageUrl;
  final bool crossSite;
  final bool fromScript;

  const InstallerCandidate({
    required this.url,
    required this.fileName,
    required this.kind,
    required this.targetOs,
    this.arch,
    this.version,
    this.sourcePageUrl,
    this.crossSite = false,
    this.fromScript = false,
  });

  @override
  String toString() =>
      'InstallerCandidate($fileName, ${kind.name}, ${targetOs.name})';
}

class RedirectHop {
  final Uri from;
  final Uri to;
  final int statusCode;

  const RedirectHop({
    required this.from,
    required this.to,
    required this.statusCode,
  });
}

class ConnectionSecurity {
  final bool https;
  final bool certificateValid;
  final String? issuer;
  final String? error;

  const ConnectionSecurity({
    required this.https,
    required this.certificateValid,
    this.issuer,
    this.error,
  });

  bool get secure => https && certificateValid;

  static const ConnectionSecurity insecure = ConnectionSecurity(
    https: false,
    certificateValid: false,
    error: 'notHttps',
  );
}

class DomainAgeResult {
  final String domain;
  final DateTime? registeredAt;
  final int? ageDays;
  final bool available;
  final String? error;

  const DomainAgeResult({
    required this.domain,
    this.registeredAt,
    this.ageDays,
    required this.available,
    this.error,
  });

  factory DomainAgeResult.unavailable(String domain, {String? error}) =>
      DomainAgeResult(domain: domain, available: false, error: error);
}

class PageSigns {
  final int popupCount;
  final int hiddenFrameCount;
  final int hiddenCrossDomainFrameCount;
  final List<Uri> crossDomainDownloadLinks;
  final List<String> fakeWarnings;
  final bool redirectAd;
  final Uri? redirectAdTarget;
  final bool autoDownload;
  final bool scriptOnly;
  final bool botChallenge;
  final int scriptCount;
  final int anchorCount;
  final int visibleTextLength;

  const PageSigns({
    this.popupCount = 0,
    this.hiddenFrameCount = 0,
    this.hiddenCrossDomainFrameCount = 0,
    this.crossDomainDownloadLinks = const [],
    this.fakeWarnings = const [],
    this.redirectAd = false,
    this.redirectAdTarget,
    this.autoDownload = false,
    this.scriptOnly = false,
    this.botChallenge = false,
    this.scriptCount = 0,
    this.anchorCount = 0,
    this.visibleTextLength = 0,
  });

  static const PageSigns empty = PageSigns();
}

enum SiteTrustLevel { high, medium, low }

enum SignatureKind {
  authenticode,
  pkgutil,
  spctl,
  apkSigner,
  ipaCodesign,
  linuxDeb,
  linuxRpm,
  generic,
}

enum SignatureStatus { valid, unsigned, invalid, unknown }

class SignatureSignal {
  final SignatureKind kind;
  final SignatureStatus status;
  final String? signer;
  final String? detail;

  const SignatureSignal({
    required this.kind,
    required this.status,
    this.signer,
    this.detail,
  });

  bool get isTrusted => status == SignatureStatus.valid;

  @override
  String toString() =>
      'SignatureSignal(${kind.name}, ${status.name}, ${signer ?? 'unknown'})';
}

class VtAnalysisStats {
  final int malicious;
  final int suspicious;
  final int undetected;
  final int harmless;
  final int timeout;
  final int failure;

  const VtAnalysisStats({
    this.malicious = 0,
    this.suspicious = 0,
    this.undetected = 0,
    this.harmless = 0,
    this.timeout = 0,
    this.failure = 0,
  });

  static const VtAnalysisStats empty = VtAnalysisStats();

  int get total =>
      malicious + suspicious + undetected + harmless + timeout + failure;

  factory VtAnalysisStats.fromJson(Object? raw) {
    final map = raw is Map ? raw : const <String, dynamic>{};
    int read(String key) {
      final value = map[key];
      return value is int ? value : 0;
    }

    return VtAnalysisStats(
      malicious: read('malicious'),
      suspicious: read('suspicious'),
      undetected: read('undetected'),
      harmless: read('harmless'),
      timeout: read('timeout'),
      failure: read('failure'),
    );
  }
}

class VtFileReport {
  final String sha256;
  final VtAnalysisStats stats;
  final bool known;
  final String? meaningfulName;
  final DateTime? lastAnalysisDate;
  final String? permalink;

  const VtFileReport({
    required this.sha256,
    required this.stats,
    required this.known,
    this.meaningfulName,
    this.lastAnalysisDate,
    this.permalink,
  });

  bool get clean => known && stats.malicious == 0 && stats.suspicious == 0;

  bool get maliciousDetected => known && stats.malicious > 0;
}

class VtUrlReport {
  final String url;
  final VtAnalysisStats stats;
  final bool known;
  final String? permalink;

  const VtUrlReport({
    required this.url,
    required this.stats,
    required this.known,
    this.permalink,
  });
}

class VtDomainReport {
  final String domain;
  final VtAnalysisStats stats;
  final bool known;

  const VtDomainReport({
    required this.domain,
    required this.stats,
    required this.known,
  });
}

class VtUploadResult {
  final String analysisId;
  final String sha256;
  final int sizeBytes;
  final bool usedLargeUpload;
  final DateTime uploadedAt;

  const VtUploadResult({
    required this.analysisId,
    required this.sha256,
    required this.sizeBytes,
    required this.usedLargeUpload,
    required this.uploadedAt,
  });
}

enum IsolatedOutcome { clean, suspicious, malicious, unknown, failed, pending }

class IsolatedCheckResult {
  final IsolatedOutcome outcome;
  final String? summary;

  const IsolatedCheckResult({required this.outcome, this.summary});
}

enum SafetyVerdict { pass, warn, block }

enum SafetyReason {
  blocklisted,
  downloadFailed,
  siteInvalidUrl,
  siteUnreachable,
  siteInsecure,
  siteCertificateInvalid,
  siteRobotsDisallowed,
  siteBotChallenge,
  siteRedirectAd,
  siteFakeWarning,
  siteAutoDownload,
  siteSafeBrowsingHit,
  siteVtUrlMalicious,
  siteVtUrlSuspicious,
  siteVtUrlUnknown,
  siteCrossDomainRedirect,
  siteDomainAgeUnavailable,
  sitePopupSign,
  siteHiddenFrameSign,
  siteCrossDomainLinks,
  siteScriptOnly,
  siteYoungDomain,
  siteMediumTrust,
  siteLowTrust,
  noInstallerCandidate,
  vtNotChecked,
  vtNoApiKey,
  vtAuthError,
  vtRateLimited,
  vtError,
  vtFileUnknown,
  vtUploadQueued,
  vtUploadDeclined,
  vtFileSuspicious,
  vtFileMalicious,
  isolatedNotAvailable,
  isolatedPending,
  isolatedSuspicious,
  isolatedUnknown,
  isolatedFailed,
  isolatedMalicious,
  signatureUnsigned,
  signatureInvalid,
  signatureUnknown,
  signatureValid,
}

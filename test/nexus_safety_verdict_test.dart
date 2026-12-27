import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/signature_inspector.dart';
import 'package:obtainium/nexus/safety/site_scanner.dart';
import 'package:obtainium/nexus/safety/verdict.dart';

const _unset = Object();

final InstallerCandidate _candidate = InstallerCandidate(
  url: Uri.parse('https://example.com/downloads/App-1.2.3-x64.exe'),
  fileName: 'App-1.2.3-x64.exe',
  kind: InstallerKind.exe,
  targetOs: TargetOs.windows,
  arch: InstallerArch.x64,
  version: '1.2.3',
  sourcePageUrl: Uri.parse('https://example.com/'),
);

const SiteTrustReport _highSite = SiteTrustReport(
  requestedUrl: 'https://example.com/',
  finalUrl: 'https://example.com/',
  robotsAllowed: true,
  security: ConnectionSecurity(https: true, certificateValid: true),
  redirects: [],
  signs: PageSigns.empty,
  level: SiteTrustLevel.high,
  score: 7,
  hardReasons: [],
  warningReasons: [],
  missingReasons: [],
);

SiteTrustReport _site({
  SiteTrustLevel level = SiteTrustLevel.high,
  List<SafetyReason> hard = const [],
  List<SafetyReason> warnings = const [],
  List<SafetyReason> missing = const [],
}) => SiteTrustReport(
  requestedUrl: 'https://example.com/',
  finalUrl: 'https://example.com/',
  robotsAllowed: true,
  security: const ConnectionSecurity(https: true, certificateValid: true),
  redirects: const [],
  signs: PageSigns.empty,
  level: level,
  score: 3,
  hardReasons: hard,
  warningReasons: warnings,
  missingReasons: missing,
);

final VtFileReport _cleanVt = VtFileReport(
  sha256: 'a' * 64,
  stats: const VtAnalysisStats(undetected: 60, harmless: 5),
  known: true,
);

const IsolatedCheckResult _cleanIsolated = IsolatedCheckResult(
  outcome: IsolatedOutcome.clean,
);

const SignatureSignal _validSignature = SignatureSignal(
  kind: SignatureKind.authenticode,
  status: SignatureStatus.valid,
  signer: 'CN=Example',
);

SafetyEvidence _evidence({
  Object? siteReport = _unset,
  Object? selectedCandidate = _unset,
  bool blocklisted = false,
  Object? virusTotalFile = _unset,
  Object? virusTotalUpload = _unset,
  Object? virusTotalFailure = _unset,
  bool virusTotalConfigured = true,
  Object? isolatedCheck = _unset,
  bool isolatedCheckAvailable = true,
  Object? signature = _unset,
  bool virusTotalRequired = true,
  bool isolatedCheckRequired = true,
  bool downloadFailed = false,
}) {
  return SafetyEvidence(
    siteReport: siteReport == _unset
        ? _highSite
        : siteReport as SiteTrustReport?,
    candidates: [_candidate],
    selectedCandidate: selectedCandidate == _unset
        ? _candidate
        : selectedCandidate as InstallerCandidate?,
    blocklisted: blocklisted,
    virusTotalFile: virusTotalFile == _unset
        ? _cleanVt
        : virusTotalFile as VtFileReport?,
    virusTotalUpload: virusTotalUpload == _unset
        ? null
        : virusTotalUpload as VtUploadResult?,
    virusTotalFailure: virusTotalFailure == _unset
        ? null
        : virusTotalFailure as SafetyReason?,
    virusTotalConfigured: virusTotalConfigured,
    isolatedCheck: isolatedCheck == _unset
        ? _cleanIsolated
        : isolatedCheck as IsolatedCheckResult?,
    isolatedCheckAvailable: isolatedCheckAvailable,
    signature: signature == _unset
        ? _validSignature
        : signature as SignatureSignal?,
    virusTotalRequired: virusTotalRequired,
    isolatedCheckRequired: isolatedCheckRequired,
    downloadFailed: downloadFailed,
  );
}

void main() {
  group('evaluateSafety', () {
    test('passes when every required check is clean', () {
      final decision = evaluateSafety(_evidence());
      expect(decision.verdict, SafetyVerdict.pass);
      expect(decision.canRelease, isTrue);
      expect(decision.overridable, isFalse);
      expect(decision.overrideApplied, isFalse);
      expect(decision.reasons, isEmpty);
    });

    test('fails closed without a VirusTotal key and needs an override', () {
      final evidence = _evidence(
        virusTotalFile: null,
        virusTotalConfigured: false,
      );
      final blocked = evaluateSafety(evidence);
      expect(blocked.verdict, SafetyVerdict.block);
      expect(blocked.missingChecks, contains(SafetyReason.vtNoApiKey));
      expect(blocked.overridable, isTrue);
      expect(blocked.canRelease, isFalse);
      expect(blocked.requiresOverrideWarning, isTrue);
      final notAcknowledged = evaluateSafety(
        evidence,
        override: const SafetyOverride(warningAcknowledged: false),
      );
      expect(notAcknowledged.canRelease, isFalse);
      final overridden = evaluateSafety(
        evidence,
        override: const SafetyOverride(warningAcknowledged: true),
      );
      expect(overridden.verdict, SafetyVerdict.block);
      expect(overridden.overrideApplied, isTrue);
      expect(overridden.canRelease, isTrue);
      expect(overridden.requiresOverrideWarning, isFalse);
    });

    test('hard blocks malicious files and cannot be overridden', () {
      final malicious = VtFileReport(
        sha256: 'b' * 64,
        stats: const VtAnalysisStats(malicious: 5, undetected: 60),
        known: true,
      );
      final decision = evaluateSafety(
        _evidence(virusTotalFile: malicious),
        override: const SafetyOverride(warningAcknowledged: true),
      );
      expect(decision.verdict, SafetyVerdict.block);
      expect(decision.blockers, contains(SafetyReason.vtFileMalicious));
      expect(decision.overridable, isFalse);
      expect(decision.canRelease, isFalse);
      expect(decision.overrideApplied, isFalse);
    });

    test('warns on suspicious results and unknown hashes', () {
      final suspicious = VtFileReport(
        sha256: 'c' * 64,
        stats: const VtAnalysisStats(suspicious: 1, undetected: 60),
        known: true,
      );
      final warned = evaluateSafety(_evidence(virusTotalFile: suspicious));
      expect(warned.verdict, SafetyVerdict.warn);
      expect(warned.warnings, contains(SafetyReason.vtFileSuspicious));
      expect(warned.canRelease, isFalse);
      expect(
        evaluateSafety(
          _evidence(virusTotalFile: suspicious),
          override: const SafetyOverride(warningAcknowledged: true),
        ).canRelease,
        isTrue,
      );
      final unknown = VtFileReport(
        sha256: 'd' * 64,
        stats: VtAnalysisStats.empty,
        known: false,
      );
      final unknownDecision = evaluateSafety(
        _evidence(virusTotalFile: unknown),
      );
      expect(unknownDecision.verdict, SafetyVerdict.warn);
      expect(unknownDecision.warnings, contains(SafetyReason.vtFileUnknown));
      final queued = evaluateSafety(
        _evidence(
          virusTotalFile: unknown,
          virusTotalUpload: VtUploadResult(
            analysisId: 'analysis-1',
            sha256: 'd' * 64,
            sizeBytes: 100,
            usedLargeUpload: false,
            uploadedAt: DateTime.utc(2026, 12, 26),
          ),
        ),
      );
      expect(queued.warnings, contains(SafetyReason.vtUploadQueued));
      final declined = evaluateSafety(
        _evidence(
          virusTotalFile: unknown,
          virusTotalFailure: SafetyReason.vtUploadDeclined,
        ),
      );
      expect(declined.warnings, contains(SafetyReason.vtUploadDeclined));
      expect(declined.warnings, isNot(contains(SafetyReason.vtFileUnknown)));
    });

    test('maps VirusTotal failures to missing checks', () {
      for (final reason in [
        SafetyReason.vtRateLimited,
        SafetyReason.vtAuthError,
        SafetyReason.vtError,
      ]) {
        final decision = evaluateSafety(
          _evidence(virusTotalFile: null, virusTotalFailure: reason),
        );
        expect(decision.verdict, SafetyVerdict.block);
        expect(decision.missingChecks, contains(reason));
        expect(decision.overridable, isTrue);
      }
      final configuredNoResult = evaluateSafety(
        _evidence(virusTotalFile: null, virusTotalConfigured: true),
      );
      expect(
        configuredNoResult.missingChecks,
        contains(SafetyReason.vtNotChecked),
      );
    });

    test('isolated checks fail closed and handle all outcomes', () {
      final unavailable = evaluateSafety(
        _evidence(isolatedCheck: null, isolatedCheckAvailable: false),
      );
      expect(unavailable.verdict, SafetyVerdict.block);
      expect(
        unavailable.missingChecks,
        contains(SafetyReason.isolatedNotAvailable),
      );
      expect(unavailable.overridable, isTrue);
      final pending = evaluateSafety(
        _evidence(
          isolatedCheck: const IsolatedCheckResult(
            outcome: IsolatedOutcome.pending,
          ),
        ),
      );
      expect(pending.missingChecks, contains(SafetyReason.isolatedPending));
      final malicious = evaluateSafety(
        _evidence(
          isolatedCheck: const IsolatedCheckResult(
            outcome: IsolatedOutcome.malicious,
          ),
        ),
      );
      expect(malicious.blockers, contains(SafetyReason.isolatedMalicious));
      expect(malicious.overridable, isFalse);
      final suspicious = evaluateSafety(
        _evidence(
          isolatedCheck: const IsolatedCheckResult(
            outcome: IsolatedOutcome.suspicious,
          ),
        ),
      );
      expect(suspicious.verdict, SafetyVerdict.warn);
      expect(suspicious.warnings, contains(SafetyReason.isolatedSuspicious));
      final unknown = evaluateSafety(
        _evidence(
          isolatedCheck: const IsolatedCheckResult(
            outcome: IsolatedOutcome.unknown,
          ),
        ),
      );
      expect(unknown.warnings, contains(SafetyReason.isolatedUnknown));
      final failed = evaluateSafety(
        _evidence(
          isolatedCheck: const IsolatedCheckResult(
            outcome: IsolatedOutcome.failed,
          ),
        ),
      );
      expect(failed.warnings, contains(SafetyReason.isolatedFailed));
    });

    test('signature signals warn or block as expected', () {
      final unsigned = evaluateSafety(
        _evidence(
          signature: const SignatureSignal(
            kind: SignatureKind.authenticode,
            status: SignatureStatus.unsigned,
          ),
        ),
      );
      expect(unsigned.verdict, SafetyVerdict.warn);
      expect(unsigned.warnings, contains(SafetyReason.signatureUnsigned));
      final unknown = evaluateSafety(
        _evidence(
          signature: const SignatureSignal(
            kind: SignatureKind.authenticode,
            status: SignatureStatus.unknown,
          ),
        ),
      );
      expect(unknown.warnings, contains(SafetyReason.signatureUnknown));
      final invalid = evaluateSafety(
        _evidence(
          signature: const SignatureSignal(
            kind: SignatureKind.authenticode,
            status: SignatureStatus.invalid,
          ),
        ),
      );
      expect(invalid.blockers, contains(SafetyReason.signatureInvalid));
      expect(invalid.overridable, isFalse);
      final noSignatureCheck = evaluateSafety(_evidence(signature: null));
      expect(noSignatureCheck.verdict, SafetyVerdict.pass);
    });

    test('site trust, blocklist, candidates and download failures', () {
      final hardSite = evaluateSafety(
        _evidence(
          siteReport: _site(
            level: SiteTrustLevel.low,
            hard: const [SafetyReason.siteRedirectAd],
          ),
        ),
        override: const SafetyOverride(warningAcknowledged: true),
      );
      expect(hardSite.verdict, SafetyVerdict.block);
      expect(hardSite.blockers, contains(SafetyReason.siteRedirectAd));
      expect(hardSite.overridable, isFalse);
      expect(hardSite.canRelease, isFalse);

      final lowTrust = evaluateSafety(
        _evidence(
          siteReport: _site(
            level: SiteTrustLevel.low,
            missing: const [SafetyReason.siteLowTrust],
          ),
        ),
      );
      expect(lowTrust.verdict, SafetyVerdict.block);
      expect(lowTrust.overridable, isTrue);

      final medium = evaluateSafety(
        _evidence(
          siteReport: _site(
            level: SiteTrustLevel.medium,
            warnings: const [SafetyReason.siteMediumTrust],
          ),
        ),
      );
      expect(medium.verdict, SafetyVerdict.warn);
      expect(medium.canRelease, isFalse);

      final blocklisted = evaluateSafety(
        _evidence(blocklisted: true, siteReport: null),
        override: const SafetyOverride(warningAcknowledged: true),
      );
      expect(blocklisted.blockers, contains(SafetyReason.blocklisted));
      expect(blocklisted.overridable, isFalse);
      expect(
        blocklisted.missingChecks,
        isNot(contains(SafetyReason.siteUnreachable)),
      );

      final noCandidate = evaluateSafety(
        _evidence(selectedCandidate: null),
        override: const SafetyOverride(warningAcknowledged: true),
      );
      expect(noCandidate.blockers, contains(SafetyReason.noInstallerCandidate));
      expect(noCandidate.canRelease, isFalse);

      final downloadFailed = evaluateSafety(_evidence(downloadFailed: true));
      expect(downloadFailed.verdict, SafetyVerdict.block);
      expect(
        downloadFailed.missingChecks,
        contains(SafetyReason.downloadFailed),
      );
      expect(downloadFailed.overridable, isTrue);
    });

    test('optional checks are ignored when not required', () {
      final decision = evaluateSafety(
        _evidence(
          virusTotalFile: null,
          virusTotalConfigured: false,
          virusTotalRequired: false,
          isolatedCheck: null,
          isolatedCheckAvailable: false,
          isolatedCheckRequired: false,
        ),
      );
      expect(decision.verdict, SafetyVerdict.pass);
      expect(decision.canRelease, isTrue);
    });
  });

  group('signature command builders', () {
    test('builds platform commands and escapes PowerShell paths', () {
      final windows = signatureCommandFor(
        os: TargetOs.windows,
        kind: InstallerKind.exe,
        filePath: r"C:\Users\O'Brien\App Setup.exe",
      );
      expect(windows, isNotNull);
      expect(windows!.executable, 'powershell.exe');
      expect(
        windows.arguments.last,
        contains(r"LiteralPath 'C:\Users\O''Brien\App Setup.exe'"),
      );
      final msi = signatureCommandFor(
        os: TargetOs.linux,
        kind: InstallerKind.msi,
        filePath: '/tmp/app.msi',
      );
      expect(msi, isNull);
      final pkg = signatureCommandFor(
        os: TargetOs.macos,
        kind: InstallerKind.pkg,
        filePath: '/tmp/App.pkg',
      );
      expect(pkg!.argv, ['pkgutil', '--check-signature', '/tmp/App.pkg']);
      final dmg = signatureCommandFor(
        os: TargetOs.macos,
        kind: InstallerKind.dmg,
        filePath: '/tmp/App.dmg',
      );
      expect(dmg!.argv, [
        'spctl',
        '-a',
        '-vv',
        '-t',
        'open',
        '--',
        '/tmp/App.dmg',
      ]);
      final deb = signatureCommandFor(
        os: TargetOs.linux,
        kind: InstallerKind.deb,
        filePath: '/tmp/app.deb',
      );
      expect(deb!.argv, ['dpkg-sig', '--verify', '/tmp/app.deb']);
      final rpm = signatureCommandFor(
        os: TargetOs.linux,
        kind: InstallerKind.rpm,
        filePath: '/tmp/app.rpm',
      );
      expect(rpm!.argv, ['rpm', '-K', '/tmp/app.rpm']);
      final apk = signatureCommandFor(
        os: TargetOs.android,
        kind: InstallerKind.apk,
        filePath: '/tmp/app.apk',
      );
      expect(apk!.argv, [
        'apksigner',
        'verify',
        '--verbose',
        '--print-certs',
        '/tmp/app.apk',
      ]);
      expect(
        signatureCommandFor(
          os: TargetOs.ios,
          kind: InstallerKind.ipa,
          filePath: '/tmp/app.ipa',
        ),
        isNull,
      );
      expect(
        signatureCommandFor(
          os: TargetOs.linux,
          kind: InstallerKind.appImage,
          filePath: '/tmp/app.AppImage',
        ),
        isNull,
      );
    });
  });

  group('signature parsers', () {
    test('parses Authenticode output', () {
      final valid = parseAuthenticodeOutput(
        '{"Status":"Valid","SignerCertificate":{"Subject":"CN=Example Corp"}}',
      );
      expect(valid.kind, SignatureKind.authenticode);
      expect(valid.status, SignatureStatus.valid);
      expect(valid.signer, 'CN=Example Corp');
      expect(valid.isTrusted, isTrue);
      expect(
        parseAuthenticodeOutput('{"Status":"NotSigned"}').status,
        SignatureStatus.unsigned,
      );
      expect(
        parseAuthenticodeOutput('{"Status":"HashMismatch"}').status,
        SignatureStatus.invalid,
      );
      expect(
        parseAuthenticodeOutput('{"Status":"UnknownError"}').status,
        SignatureStatus.unknown,
      );
      expect(parseAuthenticodeOutput('').status, SignatureStatus.unknown);
      expect(
        parseAuthenticodeOutput('not json').status,
        SignatureStatus.unknown,
      );
    });

    test('parses pkgutil output', () {
      final signed = parsePkgutilOutput(
        'Package "App.pkg":\n   Status: signed by a developer certificate issued by Apple for distribution\n   Certificate Chain:\n    1. Developer ID Installer: Example Corp (TEAM123)\n',
      );
      expect(signed.kind, SignatureKind.pkgutil);
      expect(signed.status, SignatureStatus.valid);
      expect(signed.signer, 'Example Corp (TEAM123)');
      expect(
        parsePkgutilOutput(
          'Package "App.pkg":\n   Status: no signature\n',
        ).status,
        SignatureStatus.unsigned,
      );
      expect(
        parsePkgutilOutput(
          'Package "App.pkg":\n   Status: not signed\n',
        ).status,
        SignatureStatus.unsigned,
      );
      expect(
        parsePkgutilOutput('weird', exitCode: 1).status,
        SignatureStatus.invalid,
      );
    });

    test('parses spctl output', () {
      final accepted = parseSpctlOutput(
        '/tmp/App.dmg: accepted\nsource=Notarized Developer ID\norigin=Developer ID Application: Example Corp (TEAM123)\n',
        '',
        exitCode: 0,
      );
      expect(accepted.kind, SignatureKind.spctl);
      expect(accepted.status, SignatureStatus.valid);
      expect(
        accepted.signer,
        'Developer ID Application: Example Corp (TEAM123)',
      );
      expect(accepted.detail, 'Notarized Developer ID');
      final rejected = parseSpctlOutput(
        '',
        '/tmp/App.dmg: rejected\nsource=no usable signature\n',
        exitCode: 3,
      );
      expect(rejected.status, SignatureStatus.invalid);
      expect(rejected.detail, 'rejected');
      expect(
        parseSpctlOutput('', '', exitCode: 1).status,
        SignatureStatus.unknown,
      );
    });

    test('parses apksigner output', () {
      final valid = parseApkSignerOutput(
        'Verifies\nVerified using v2 scheme: true\nSigner #1 certificate DN: CN=Example, O=Example\nSigner #1 certificate SHA-256 digest: aabbccdd\n',
        exitCode: 0,
      );
      expect(valid.kind, SignatureKind.apkSigner);
      expect(valid.status, SignatureStatus.valid);
      expect(valid.signer, 'CN=Example, O=Example');
      expect(valid.detail, 'sha256:aabbccdd');
      expect(
        parseApkSignerOutput('DOES NOT VERIFY\n', exitCode: 1).status,
        SignatureStatus.invalid,
      );
      expect(
        parseApkSignerOutput('', exitCode: 2).status,
        SignatureStatus.unknown,
      );
    });

    test('parses IPA codesign output', () {
      final valid = parseIpaCodesignOutput(
        'Identifier=com.example.app\nAuthority=Apple Distribution: Example Corp (TEAM123)\nTeamIdentifier=TEAM123\n',
        exitCode: 0,
      );
      expect(valid.kind, SignatureKind.ipaCodesign);
      expect(valid.status, SignatureStatus.valid);
      expect(valid.signer, 'Apple Distribution: Example Corp (TEAM123)');
      expect(valid.detail, 'team:TEAM123');
      expect(
        parseIpaCodesignOutput('code object is not signed', exitCode: 1).status,
        SignatureStatus.unsigned,
      );
      expect(
        parseIpaCodesignOutput('Authority=Example', exitCode: 1).status,
        SignatureStatus.invalid,
      );
      expect(
        parseIpaCodesignOutput('no authorities', exitCode: 0).status,
        SignatureStatus.unknown,
      );
    });

    test('parses Linux deb and rpm signature output', () {
      final deb = parseLinuxDebSignatureOutput(
        'GOOD signature from "Example Maintainer <dev@example.com>"',
      );
      expect(deb.kind, SignatureKind.linuxDeb);
      expect(deb.status, SignatureStatus.valid);
      expect(deb.signer, 'Example Maintainer <dev@example.com>');
      expect(
        parseLinuxDebSignatureOutput('BADSIG').status,
        SignatureStatus.invalid,
      );
      expect(
        parseLinuxDebSignatureOutput('NO SIGNATURE').status,
        SignatureStatus.unsigned,
      );
      final rpm = parseLinuxRpmSignatureOutput(
        'app.rpm: digests signatures OK (Key ID 1234abcd)',
      );
      expect(rpm.kind, SignatureKind.linuxRpm);
      expect(rpm.status, SignatureStatus.valid);
      expect(rpm.signer, 'key:1234abcd');
      expect(
        parseLinuxRpmSignatureOutput('app.rpm: NOT OK').status,
        SignatureStatus.invalid,
      );
      expect(
        parseLinuxRpmSignatureOutput(
          'app.rpm: digests signatures NOKEY',
        ).status,
        SignatureStatus.unknown,
      );
      expect(
        parseLinuxRpmSignatureOutput('app.rpm: digests OK').status,
        SignatureStatus.unsigned,
      );
    });

    test('dispatches signature output parsing by installer kind', () {
      final result = parseSignatureOutput(
        os: TargetOs.windows,
        kind: InstallerKind.exe,
        exitCode: 0,
        stdout: '{"Status":"Valid"}',
      );
      expect(result.status, SignatureStatus.valid);
      final unsupported = parseSignatureOutput(
        os: TargetOs.linux,
        kind: InstallerKind.appImage,
        exitCode: 0,
        stdout: '',
      );
      expect(unsupported.status, SignatureStatus.unknown);
      expect(unsupported.kind, SignatureKind.generic);
    });
  });
}

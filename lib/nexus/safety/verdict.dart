import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/site_scanner.dart';

class SafetyEvidence {
  final SiteTrustReport? siteReport;
  final List<InstallerCandidate> candidates;
  final InstallerCandidate? selectedCandidate;
  final bool blocklisted;
  final VtFileReport? virusTotalFile;
  final VtUploadResult? virusTotalUpload;
  final SafetyReason? virusTotalFailure;
  final bool virusTotalConfigured;
  final IsolatedCheckResult? isolatedCheck;
  final bool isolatedCheckAvailable;
  final SignatureSignal? signature;
  final bool virusTotalRequired;
  final bool isolatedCheckRequired;
  final bool downloadFailed;

  const SafetyEvidence({
    this.siteReport,
    this.candidates = const [],
    this.selectedCandidate,
    this.blocklisted = false,
    this.virusTotalFile,
    this.virusTotalUpload,
    this.virusTotalFailure,
    this.virusTotalConfigured = false,
    this.isolatedCheck,
    this.isolatedCheckAvailable = false,
    this.signature,
    this.virusTotalRequired = true,
    this.isolatedCheckRequired = true,
    this.downloadFailed = false,
  });
}

class SafetyOverride {
  final bool warningAcknowledged;
  final String? note;

  const SafetyOverride({this.warningAcknowledged = false, this.note});
}

class SafetyDecision {
  final SafetyVerdict verdict;
  final List<SafetyReason> blockers;
  final List<SafetyReason> missingChecks;
  final List<SafetyReason> warnings;
  final bool overridable;
  final bool overrideApplied;
  final bool canRelease;

  const SafetyDecision({
    required this.verdict,
    required this.blockers,
    required this.missingChecks,
    required this.warnings,
    required this.overridable,
    required this.overrideApplied,
    required this.canRelease,
  });

  List<SafetyReason> get reasons => [
    ...blockers,
    ...missingChecks,
    ...warnings,
  ];

  bool get requiresOverrideWarning => overridable && !canRelease;
}

List<SafetyReason> _dedupeReasons(Iterable<SafetyReason> reasons) {
  final seen = <SafetyReason>{};
  final result = <SafetyReason>[];
  for (final reason in reasons) {
    if (seen.add(reason)) result.add(reason);
  }
  return result;
}

SafetyDecision evaluateSafety(
  SafetyEvidence evidence, {
  SafetyOverride? override,
}) {
  final hard = <SafetyReason>[];
  final missing = <SafetyReason>[];
  final warnings = <SafetyReason>[];

  if (evidence.blocklisted) hard.add(SafetyReason.blocklisted);
  if (evidence.downloadFailed) missing.add(SafetyReason.downloadFailed);

  final site = evidence.siteReport;
  if (site == null) {
    if (!evidence.blocklisted) missing.add(SafetyReason.siteUnreachable);
  } else {
    hard.addAll(site.hardReasons);
    for (final reason in site.warningReasons) {
      if (!warnings.contains(reason)) warnings.add(reason);
    }
    for (final reason in site.missingReasons) {
      if (!missing.contains(reason)) missing.add(reason);
    }
  }

  if (evidence.selectedCandidate == null && !evidence.blocklisted) {
    hard.add(SafetyReason.noInstallerCandidate);
  }

  if (evidence.virusTotalRequired) {
    final report = evidence.virusTotalFile;
    if (report == null) {
      missing.add(
        evidence.virusTotalFailure ??
            (evidence.virusTotalConfigured
                ? SafetyReason.vtNotChecked
                : SafetyReason.vtNoApiKey),
      );
    } else if (!report.known) {
      if (evidence.virusTotalUpload != null) {
        warnings.add(SafetyReason.vtUploadQueued);
      } else if (evidence.virusTotalFailure == SafetyReason.vtUploadDeclined) {
        warnings.add(SafetyReason.vtUploadDeclined);
      } else if (evidence.virusTotalFailure != null) {
        missing.add(evidence.virusTotalFailure!);
      } else {
        warnings.add(SafetyReason.vtFileUnknown);
      }
    } else if (report.stats.malicious > 0) {
      hard.add(SafetyReason.vtFileMalicious);
    } else if (report.stats.suspicious > 0) {
      warnings.add(SafetyReason.vtFileSuspicious);
    }
  }

  if (evidence.isolatedCheckRequired) {
    final check = evidence.isolatedCheck;
    if (!evidence.isolatedCheckAvailable) {
      missing.add(SafetyReason.isolatedNotAvailable);
    } else if (check == null || check.outcome == IsolatedOutcome.pending) {
      missing.add(SafetyReason.isolatedPending);
    } else {
      switch (check.outcome) {
        case IsolatedOutcome.clean:
          break;
        case IsolatedOutcome.suspicious:
          warnings.add(SafetyReason.isolatedSuspicious);
        case IsolatedOutcome.malicious:
          hard.add(SafetyReason.isolatedMalicious);
        case IsolatedOutcome.unknown:
          warnings.add(SafetyReason.isolatedUnknown);
        case IsolatedOutcome.failed:
          warnings.add(SafetyReason.isolatedFailed);
        case IsolatedOutcome.pending:
          missing.add(SafetyReason.isolatedPending);
      }
    }
  }

  final signature = evidence.signature;
  if (signature != null) {
    switch (signature.status) {
      case SignatureStatus.valid:
        break;
      case SignatureStatus.unsigned:
        warnings.add(SafetyReason.signatureUnsigned);
      case SignatureStatus.invalid:
        hard.add(SafetyReason.signatureInvalid);
      case SignatureStatus.unknown:
        warnings.add(SafetyReason.signatureUnknown);
    }
  }

  final uniqueHard = _dedupeReasons(hard);
  final uniqueMissing = _dedupeReasons(
    missing,
  ).where((reason) => !uniqueHard.contains(reason)).toList();
  final uniqueWarnings = _dedupeReasons(warnings)
      .where(
        (reason) =>
            !uniqueHard.contains(reason) && !uniqueMissing.contains(reason),
      )
      .toList();

  final overrideAccepted = override?.warningAcknowledged == true;
  final SafetyVerdict verdict;
  final bool overridable;
  final bool canRelease;
  if (uniqueHard.isNotEmpty) {
    verdict = SafetyVerdict.block;
    overridable = false;
    canRelease = false;
  } else if (uniqueMissing.isNotEmpty) {
    verdict = SafetyVerdict.block;
    overridable = true;
    canRelease = overrideAccepted;
  } else if (uniqueWarnings.isNotEmpty) {
    verdict = SafetyVerdict.warn;
    overridable = true;
    canRelease = overrideAccepted;
  } else {
    verdict = SafetyVerdict.pass;
    overridable = false;
    canRelease = true;
  }
  final overrideApplied =
      overrideAccepted && overridable && verdict != SafetyVerdict.pass;
  return SafetyDecision(
    verdict: verdict,
    blockers: uniqueHard,
    missingChecks: uniqueMissing,
    warnings: uniqueWarnings,
    overridable: overridable,
    overrideApplied: overrideApplied,
    canRelease: canRelease,
  );
}

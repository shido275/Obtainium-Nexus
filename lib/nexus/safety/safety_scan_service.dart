import 'dart:async';
import 'dart:io';

import 'package:obtainium/nexus/safety/blocklist.dart';
import 'package:obtainium/nexus/safety/installer_finder.dart';
import 'package:obtainium/nexus/safety/isolated_check.dart';
import 'package:obtainium/nexus/safety/quarantine.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/site_scanner.dart';
import 'package:obtainium/nexus/safety/verdict.dart';
import 'package:obtainium/nexus/safety/virus_total_client.dart';
import 'package:obtainium/nexus/safety/virus_total_exceptions.dart';

typedef UploadConsentCallback =
    Future<bool> Function(QuarantinedFile file, VtFileReport? lookupReport);

class SafetyScanOptions {
  final TargetOs? targetOs;
  final UploadConsentCallback? onUploadConsent;
  final SafetyOverride? override;
  final SignatureSignal? signature;
  final IsolatedCheckResult? isolatedCheckResult;
  final bool? isolatedCheckAvailable;
  final bool virusTotalRequired;
  final bool isolatedCheckRequired;
  final bool releaseOnPass;
  final bool windowsSandboxAvailable;
  final bool linuxKvmAvailable;
  final String? linuxVmImagePath;
  final bool linuxContainerAvailable;
  final String? macosVmPath;
  final String? cloudSandboxProviderId;
  final bool cloudSandboxConsentGranted;

  const SafetyScanOptions({
    this.targetOs,
    this.onUploadConsent,
    this.override,
    this.signature,
    this.isolatedCheckResult,
    this.isolatedCheckAvailable,
    this.virusTotalRequired = true,
    this.isolatedCheckRequired = true,
    this.releaseOnPass = true,
    this.windowsSandboxAvailable = false,
    this.linuxKvmAvailable = false,
    this.linuxVmImagePath,
    this.linuxContainerAvailable = false,
    this.macosVmPath,
    this.cloudSandboxProviderId,
    this.cloudSandboxConsentGranted = false,
  });
}

class SafetyScanResult {
  final SiteTrustReport? siteReport;
  final InstallerSearchResult? search;
  final InstallerCandidate? candidate;
  final QuarantinedFile? quarantinedFile;
  final VtFileReport? virusTotalFile;
  final VtUploadResult? virusTotalUpload;
  final IsolatedCheckPlan? isolatedCheckPlan;
  final SafetyDecision decision;
  final String? releasedPath;
  final String? error;

  const SafetyScanResult({
    this.siteReport,
    this.search,
    this.candidate,
    this.quarantinedFile,
    this.virusTotalFile,
    this.virusTotalUpload,
    this.isolatedCheckPlan,
    required this.decision,
    this.releasedPath,
    this.error,
  });

  bool get released => releasedPath != null;
}

class SafetyScanService {
  SafetyScanService({
    required this.scanner,
    required this.finder,
    required this.quarantine,
    this.virusTotal,
    this.blocklist,
    this.releaseDirectory,
  });

  final SiteScanner scanner;
  final InstallerFinder finder;
  final QuarantineService quarantine;
  final VirusTotalClient? virusTotal;
  final BlocklistStore? blocklist;
  final Directory? releaseDirectory;

  Future<SafetyScanResult> scanLink(
    String url, {
    SafetyScanOptions options = const SafetyScanOptions(),
  }) async {
    final targetOs = options.targetOs ?? TargetOs.current();
    SafetyDecision decide(SafetyEvidence evidence) =>
        evaluateSafety(evidence, override: options.override);

    if (blocklist != null) {
      await blocklist!.ensureLoaded();
      if (blocklist!.isBlocked(url)) {
        final decision = decide(
          SafetyEvidence(
            blocklisted: true,
            virusTotalRequired: options.virusTotalRequired,
            isolatedCheckRequired: options.isolatedCheckRequired,
          ),
        );
        return SafetyScanResult(decision: decision);
      }
    }

    final siteReport = await scanner.scan(url);
    if (siteReport.hardReasons.isNotEmpty) {
      final decision = decide(
        SafetyEvidence(
          siteReport: siteReport,
          virusTotalRequired: options.virusTotalRequired,
          isolatedCheckRequired: options.isolatedCheckRequired,
        ),
      );
      return SafetyScanResult(
        siteReport: siteReport,
        decision: decision,
        error: siteReport.error,
      );
    }

    final search = await finder.findInstallers(
      url,
      targetOs: targetOs,
      report: siteReport,
    );
    final candidate = search.candidates.isNotEmpty
        ? search.candidates.first
        : null;
    if (candidate == null) {
      final decision = decide(
        SafetyEvidence(
          siteReport: siteReport,
          candidates: search.candidates,
          virusTotalRequired: options.virusTotalRequired,
          isolatedCheckRequired: options.isolatedCheckRequired,
        ),
      );
      return SafetyScanResult(
        siteReport: siteReport,
        search: search,
        decision: decision,
        error: siteReport.error,
      );
    }

    final QuarantinedFile quarantined;
    try {
      quarantined = await quarantine.download(candidate);
    } on QuarantineException catch (e) {
      final decision = decide(
        SafetyEvidence(
          siteReport: siteReport,
          candidates: search.candidates,
          selectedCandidate: candidate,
          downloadFailed: true,
          virusTotalRequired: options.virusTotalRequired,
          isolatedCheckRequired: options.isolatedCheckRequired,
        ),
      );
      return SafetyScanResult(
        siteReport: siteReport,
        search: search,
        candidate: candidate,
        decision: decision,
        error: e.message,
      );
    }

    VtFileReport? fileReport;
    VtUploadResult? upload;
    SafetyReason? vtFailure;
    final vt = virusTotal;
    if (vt == null) {
      vtFailure = SafetyReason.vtNoApiKey;
    } else {
      try {
        fileReport = await vt.lookupFileHash(quarantined.sha256);
        if (!fileReport.known) {
          var uploadApproved = false;
          final consent = options.onUploadConsent;
          if (consent != null) {
            try {
              uploadApproved = await consent(quarantined, fileReport);
            } catch (_) {
              uploadApproved = false;
            }
          }
          if (uploadApproved) {
            try {
              upload = await vt.uploadFile(File(quarantined.path));
            } on VirusTotalException {
              vtFailure = SafetyReason.vtError;
            }
          } else {
            vtFailure = SafetyReason.vtUploadDeclined;
          }
        }
      } on VtRateLimitException {
        vtFailure = SafetyReason.vtRateLimited;
      } on VtAuthException {
        vtFailure = SafetyReason.vtAuthError;
      } on VirusTotalException {
        vtFailure = SafetyReason.vtError;
      }
    }

    final plan = buildIsolatedCheckPlan(
      os: targetOs,
      filePath: quarantined.path,
      windowsSandboxAvailable: options.windowsSandboxAvailable,
      linuxKvmAvailable: options.linuxKvmAvailable,
      linuxVmImagePath: options.linuxVmImagePath,
      linuxContainerAvailable: options.linuxContainerAvailable,
      macosVmPath: options.macosVmPath,
      cloudSandboxProviderId: options.cloudSandboxProviderId,
      cloudSandboxConsentGranted: options.cloudSandboxConsentGranted,
    );
    final isolatedAvailable = options.isolatedCheckAvailable ?? plan.available;

    final evidence = SafetyEvidence(
      siteReport: siteReport,
      candidates: search.candidates,
      selectedCandidate: candidate,
      virusTotalFile: fileReport,
      virusTotalUpload: upload,
      virusTotalFailure: vtFailure,
      virusTotalConfigured: vt != null,
      isolatedCheck: options.isolatedCheckResult,
      isolatedCheckAvailable: isolatedAvailable,
      signature: options.signature,
      virusTotalRequired: options.virusTotalRequired,
      isolatedCheckRequired: options.isolatedCheckRequired,
    );
    final decision = decide(evidence);

    String? releasedPath;
    String? error;
    if (decision.canRelease &&
        options.releaseOnPass &&
        releaseDirectory != null) {
      try {
        final released = await quarantine.release(
          quarantined,
          releaseDirectory!,
        );
        releasedPath = released.path;
      } on QuarantineException catch (e) {
        error = e.message;
      }
    }
    return SafetyScanResult(
      siteReport: siteReport,
      search: search,
      candidate: candidate,
      quarantinedFile: quarantined,
      virusTotalFile: fileReport,
      virusTotalUpload: upload,
      isolatedCheckPlan: plan,
      decision: decision,
      releasedPath: releasedPath,
      error: error,
    );
  }
}

import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/nexus/safety/isolated_check.dart';
import 'package:obtainium/nexus/safety/link_finder_ui_controller.dart';
import 'package:obtainium/nexus/safety/quarantine.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/safety_scan_service.dart';
import 'package:obtainium/nexus/safety/safety_text_keys.dart';
import 'package:obtainium/nexus/safety/site_scanner.dart';
import 'package:obtainium/nexus/safety/verdict.dart';
import 'package:obtainium/theme.dart';
import 'package:url_launcher/url_launcher_string.dart';

class LinkFinderResultView extends StatelessWidget {
  const LinkFinderResultView({
    super.key,
    required this.controller,
    required this.onReleasePressed,
    required this.onKeepPressed,
    required this.onDeletePressed,
  });

  final LinkFinderController controller;
  final VoidCallback onReleasePressed;
  final VoidCallback onKeepPressed;
  final VoidCallback onDeletePressed;

  @override
  Widget build(BuildContext context) {
    final result = controller.result;
    if (result == null) return const SizedBox.shrink();
    return Column(
      key: const ValueKey('linkFinderResult'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.xl,
      children: [
        _verdictCard(context, result),
        if (result.error != null) _scanErrorCard(context, result.error!),
        if (result.decision.reasons.isNotEmpty)
          _reasonsCard(context, result.decision),
        if (controller.hasQuarantinedFile) _actionsCard(context, controller),
        if (result.siteReport != null)
          _siteReportSection(context, result.siteReport!),
        if (result.search != null) _candidatesSection(context, result),
        if (result.quarantinedFile != null)
          _quarantineSection(context, result.quarantinedFile!),
        if (result.virusTotalFile != null || result.virusTotalUpload != null)
          _vtFileSection(context, result),
        if (result.isolatedCheckPlan != null)
          _isolatedPlanSection(context, result.isolatedCheckPlan!),
      ],
    );
  }

  Color _verdictBackground(ColorScheme cs, SafetyVerdict verdict) =>
      switch (verdict) {
        SafetyVerdict.pass => cs.primaryContainer,
        SafetyVerdict.warn => cs.tertiaryContainer,
        SafetyVerdict.block => cs.errorContainer,
      };

  Color _verdictForeground(ColorScheme cs, SafetyVerdict verdict) =>
      switch (verdict) {
        SafetyVerdict.pass => cs.onPrimaryContainer,
        SafetyVerdict.warn => cs.onTertiaryContainer,
        SafetyVerdict.block => cs.onErrorContainer,
      };

  IconData _verdictIcon(SafetyVerdict verdict) => switch (verdict) {
    SafetyVerdict.pass => Icons.verified_outlined,
    SafetyVerdict.warn => Icons.warning_amber_rounded,
    SafetyVerdict.block => Icons.block,
  };

  Widget _verdictCard(BuildContext context, SafetyScanResult result) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final verdict = result.decision.verdict;
    final background = _verdictBackground(cs, verdict);
    final foreground = _verdictForeground(cs, verdict);
    final released = controller.releasedPath;
    return ConnectedCard(
      key: const ValueKey('linkFinderVerdictCard'),
      color: background,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Row(
            children: [
              Icon(_verdictIcon(verdict), color: foreground, size: 32),
              const SizedBox(width: AppSpacings.md),
              Expanded(
                child: Text(
                  tr(safetyVerdictTextKey(verdict)),
                  style: textTheme.titleLarge?.copyWith(color: foreground),
                ),
              ),
            ],
          ),
          Text(
            tr(safetyCleanIsNotProofKey),
            style: textTheme.bodySmall?.copyWith(color: foreground),
          ),
          if (controller.overrideApplied)
            Text(
              tr('safetyOverrideApplied'),
              style: textTheme.bodyMedium?.copyWith(
                color: foreground,
                fontWeight: FontWeight.w600,
              ),
            ),
          if (released != null) ...[
            Text(
              tr('safetyReleasedTo', args: [released]),
              style: textTheme.bodyMedium?.copyWith(color: foreground),
            ),
            SelectableText(
              released,
              style: textTheme.bodySmall?.copyWith(color: foreground),
            ),
          ],
        ],
      ),
    );
  }

  Widget _scanErrorCard(BuildContext context, String error) {
    final cs = Theme.of(context).colorScheme;
    return ConnectedCard(
      color: cs.errorContainer,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.xs,
        children: [
          Text(
            tr('safetyScanErrorDetails'),
            style: Theme.of(
              context,
            ).textTheme.titleSmall?.copyWith(color: cs.onErrorContainer),
          ),
          SelectableText(
            error,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: cs.onErrorContainer),
          ),
        ],
      ),
    );
  }

  Widget _reasonsCard(BuildContext context, SafetyDecision decision) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    Widget group(String title, List<SafetyReason> reasons, Color color) {
      if (reasons.isEmpty) return const SizedBox.shrink();
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.xs,
        children: [
          Text(
            title,
            style: textTheme.titleSmall?.copyWith(
              color: color,
              fontWeight: FontWeight.w600,
            ),
          ),
          for (final reason in reasons)
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.only(top: 6),
                  child: Icon(Icons.circle, size: 8, color: color),
                ),
                const SizedBox(width: AppSpacings.sm),
                Expanded(
                  child: Text(
                    tr(safetyReasonTextKey(reason)),
                    style: textTheme.bodyMedium,
                  ),
                ),
              ],
            ),
        ],
      );
    }

    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.md,
        children: [
          group(tr('safetyBlockers'), decision.blockers, cs.error),
          group(tr('safetyMissingChecks'), decision.missingChecks, cs.tertiary),
          group(tr('safetyWarnings'), decision.warnings, cs.secondary),
        ],
      ),
    );
  }

  Widget _actionsCard(BuildContext context, LinkFinderController controller) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final canRelease = controller.canReleaseCurrent;
    final canOverride = controller.overrideAvailableForRelease;
    if (!controller.hasQuarantinedFile) return const SizedBox.shrink();
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          if (canRelease || canOverride)
            FilledButton.icon(
              key: const ValueKey('linkFinderReleaseButton'),
              onPressed: onReleasePressed,
              icon: const Icon(Icons.download_done),
              label: Text(tr('safetyReleaseFile')),
            ),
          if (canOverride)
            Text(
              tr('safetyOverrideReleaseHint'),
              style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          if (!canRelease && !canOverride)
            Text(
              tr('safetyHardBlockNotice'),
              style: textTheme.bodySmall?.copyWith(color: cs.error),
            ),
          Wrap(
            spacing: AppSpacings.sm,
            runSpacing: AppSpacings.sm,
            children: [
              OutlinedButton(
                key: const ValueKey('linkFinderKeepButton'),
                onPressed: onKeepPressed,
                child: Text(tr(safetyKeepQuarantineKey)),
              ),
              OutlinedButton(
                key: const ValueKey('linkFinderDeleteQuarantineButton'),
                onPressed: onDeletePressed,
                child: Text(tr('safetyDeleteQuarantinedFile')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(BuildContext context, String text) => Padding(
    padding: const EdgeInsets.only(bottom: AppSpacings.sm),
    child: Text(text, style: Theme.of(context).textTheme.titleMedium),
  );

  Widget _infoLine(
    BuildContext context,
    String label,
    String value, {
    bool selectable = false,
    Key? valueKey,
  }) {
    final textTheme = Theme.of(context).textTheme;
    final cs = Theme.of(context).colorScheme;
    return Padding(
      padding: const EdgeInsets.only(bottom: AppSpacings.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: 2,
        children: [
          Text(
            label,
            style: textTheme.labelSmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          if (selectable)
            SelectableText(value, key: valueKey, style: textTheme.bodyMedium)
          else
            Text(value, key: valueKey, style: textTheme.bodyMedium),
        ],
      ),
    );
  }

  Widget _siteReportSection(BuildContext context, SiteTrustReport report) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final security = report.security;
    final connectionText = security.secure
        ? tr('safetyConnectionSecure')
        : tr('safetyConnectionInsecure');
    final signLines = <String>[];
    final signs = report.signs;
    if (signs.popupCount > 0) {
      signLines.add(
        tr('safetySignPopups', args: [signs.popupCount.toString()]),
      );
    }
    if (signs.hiddenFrameCount > 0 || signs.hiddenCrossDomainFrameCount > 0) {
      signLines.add(
        tr(
          'safetySignHiddenFrames',
          args: [
            '${signs.hiddenFrameCount + signs.hiddenCrossDomainFrameCount}',
          ],
        ),
      );
    }
    if (signs.crossDomainDownloadLinks.isNotEmpty) {
      signLines.add(
        tr(
          'safetySignCrossDomainLinks',
          args: [signs.crossDomainDownloadLinks.length.toString()],
        ),
      );
    }
    if (signs.fakeWarnings.isNotEmpty) {
      signLines.add(
        tr(
          'safetySignFakeWarnings',
          args: [signs.fakeWarnings.length.toString()],
        ),
      );
    }
    if (signs.redirectAd) signLines.add(tr('safetySignRedirectAd'));
    if (signs.autoDownload) signLines.add(tr('safetySignAutoDownload'));
    if (signs.scriptOnly) signLines.add(tr('safetySignScriptOnly'));
    if (report.safeBrowsingHit) {
      signLines.add(tr('safetyReasonSiteSafeBrowsingHit'));
    }
    final trustLabel = switch (report.level) {
      SiteTrustLevel.high => tr('safetyTrustLevelHigh'),
      SiteTrustLevel.medium => tr('safetyTrustLevelMedium'),
      SiteTrustLevel.low => tr('safetyTrustLevelLow'),
    };
    final domainAge = report.domainAge;
    final vtUrl = report.virusTotalUrl;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle(context, tr('safetySiteReport')),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _infoLine(
                context,
                tr('safetyScannedUrl'),
                report.requestedUrl,
                selectable: true,
              ),
              if (report.finalUrl.isNotEmpty &&
                  report.finalUrl != report.requestedUrl)
                _infoLine(
                  context,
                  tr('safetyFinalUrl'),
                  report.finalUrl,
                  selectable: true,
                ),
              _infoLine(
                context,
                tr('safetyTrustLevel'),
                '$trustLabel · ${tr('safetySiteScore', args: [report.score.toString()])}',
              ),
              _infoLine(
                context,
                tr('safetyConnection'),
                security.issuer == null || security.issuer!.isEmpty
                    ? connectionText
                    : '$connectionText · ${tr('safetyCertificateIssuer', args: [security.issuer!])}',
              ),
              if (report.redirects.isNotEmpty)
                _infoLine(
                  context,
                  tr('safetyRedirectChain'),
                  report.redirects
                      .map(
                        (hop) => '${hop.statusCode}  ${hop.from} → ${hop.to}',
                      )
                      .join('\n'),
                  selectable: true,
                ),
              if (domainAge != null)
                _infoLine(
                  context,
                  tr('safetyDomainAge'),
                  domainAge.available && domainAge.registeredAt != null
                      ? tr(
                          'safetyDomainRegistered',
                          args: [
                            _formatDateTime(domainAge.registeredAt!),
                            (domainAge.ageDays ?? 0).toString(),
                          ],
                        )
                      : tr('safetyDomainAgeUnavailable'),
                ),
              if (signLines.isNotEmpty)
                _infoLine(context, tr('safetyPageSigns'), signLines.join('\n')),
              if (vtUrl != null)
                _infoLine(
                  context,
                  tr('safetyVtUrlReport'),
                  '${vtUrl.known ? tr('safetyVtKnown') : tr('safetyVtUnknown')}\n${_vtStatsText(vtUrl.stats)}',
                ),
              if (vtUrl != null &&
                  vtUrl.permalink != null &&
                  vtUrl.permalink!.isNotEmpty)
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => _openUrl(vtUrl.permalink!),
                    icon: const Icon(Icons.open_in_new, size: 18),
                    label: Text(tr('safetyVtPermalink')),
                  ),
                ),
              if (report.error != null)
                _infoLine(context, tr('safetyScanErrorDetails'), report.error!),
              if (signLines.isEmpty &&
                  report.redirects.isEmpty &&
                  domainAge == null &&
                  vtUrl == null &&
                  report.error == null)
                Text(
                  tr('safetyNoAdditionalSiteFindings'),
                  style: textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  String _vtStatsText(VtAnalysisStats stats) => tr(
    'safetyVtStats',
    args: [
      stats.malicious.toString(),
      stats.suspicious.toString(),
      stats.undetected.toString(),
      stats.harmless.toString(),
    ],
  );

  IconData _kindIcon(InstallerKind kind) => switch (kind) {
    InstallerKind.exe || InstallerKind.msi => Icons.desktop_windows_outlined,
    InstallerKind.dmg || InstallerKind.pkg => Icons.laptop_mac_outlined,
    InstallerKind.appImage ||
    InstallerKind.deb ||
    InstallerKind.rpm ||
    InstallerKind.flatpak => Icons.computer_outlined,
    InstallerKind.apk => Icons.android_outlined,
    InstallerKind.ipa => Icons.phone_iphone_outlined,
  };

  Widget _candidateCard(
    BuildContext context,
    InstallerCandidate candidate, {
    required bool selected,
  }) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final lines = <String>[
      tr('safetyCandidateKind', args: [candidate.kind.name]),
      if (candidate.arch != null)
        tr('safetyCandidateArch', args: [candidate.arch!.name]),
      if (candidate.version != null && candidate.version!.isNotEmpty)
        tr('safetyCandidateVersion', args: [candidate.version!]),
    ];
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.xs,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Icon(_kindIcon(candidate.kind), color: cs.primary),
              const SizedBox(width: AppSpacings.sm),
              Expanded(
                child: Text(candidate.fileName, style: textTheme.titleSmall),
              ),
              if (selected)
                Icon(Icons.check_circle, color: cs.primary, size: 20),
            ],
          ),
          if (selected)
            Text(
              tr('safetyCandidateSelected'),
              style: textTheme.bodySmall?.copyWith(color: cs.primary),
            ),
          Text(lines.join(' · '), style: textTheme.bodySmall),
          if (candidate.crossSite)
            Text(
              tr('safetyCandidateCrossSite'),
              style: textTheme.bodySmall?.copyWith(color: cs.tertiary),
            ),
          if (candidate.fromScript)
            Text(
              tr('safetyCandidateFromScript'),
              style: textTheme.bodySmall?.copyWith(color: cs.tertiary),
            ),
          SelectableText(
            candidate.url.toString(),
            style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          if (candidate.sourcePageUrl != null)
            Text(
              tr(
                'safetyCandidateSource',
                args: [candidate.sourcePageUrl.toString()],
              ),
              style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
        ],
      ),
    );
  }

  Widget _candidatesSection(BuildContext context, SafetyScanResult result) {
    final cs = Theme.of(context).colorScheme;
    final search = result.search!;
    final textTheme = Theme.of(context).textTheme;
    final selected = result.candidate;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle(context, tr('safetyInstallerCandidates')),
        if (search.candidates.isEmpty)
          ConnectedCard(
            color: cs.surfaceContainerHighest,
            padding: AppPaddings.cardInner,
            child: Text(
              tr('safetyNoCandidatesFound'),
              style: textTheme.bodyMedium,
            ),
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              for (final candidate in search.candidates)
                _candidateCard(
                  context,
                  candidate,
                  selected:
                      selected != null &&
                      selected.url.toString() == candidate.url.toString(),
                ),
            ],
          ),
        if (search.otherOsCandidates.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacings.sm),
            child: Text(
              tr(
                'safetyOtherOsCandidates',
                args: [search.otherOsCandidates.length.toString()],
              ),
              style: textTheme.bodySmall,
            ),
          ),
        if (search.issues.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacings.sm),
            child: Text(
              search.issues.map((r) => tr(safetyReasonTextKey(r))).join('\n'),
              style: textTheme.bodySmall,
            ),
          ),
        if (search.errors.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacings.sm),
            child: _infoLine(
              context,
              tr('safetySearchErrors'),
              search.errors.join('\n'),
              selectable: true,
            ),
          ),
        if (search.truncated)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacings.sm),
            child: Text(
              tr('safetySearchTruncated'),
              style: textTheme.bodySmall?.copyWith(color: cs.tertiary),
            ),
          ),
        if (search.timedOut)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacings.sm),
            child: Text(
              tr('safetySearchTimedOut'),
              style: textTheme.bodySmall?.copyWith(color: cs.tertiary),
            ),
          ),
      ],
    );
  }

  Widget _quarantineSection(BuildContext context, QuarantinedFile quarantined) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle(context, tr('safetyQuarantineDetails')),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _infoLine(context, tr('safetyFileName'), quarantined.fileName),
              _infoLine(
                context,
                tr('safetyQuarantinePath'),
                quarantined.path,
                selectable: true,
                valueKey: const ValueKey('linkFinderQuarantinePath'),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => copyToClipboard(context, quarantined.path),
                  icon: const Icon(Icons.copy, size: 18),
                  label: Text(tr('safetyCopyPath')),
                ),
              ),
              _infoLine(
                context,
                tr('safetySha256'),
                quarantined.sha256,
                selectable: true,
                valueKey: const ValueKey('linkFinderSha256'),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton.icon(
                  onPressed: () => copyToClipboard(context, quarantined.sha256),
                  icon: const Icon(Icons.copy, size: 18),
                  label: Text(tr('safetyCopyHash')),
                ),
              ),
              _infoLine(
                context,
                tr('safetySize'),
                _formatBytes(quarantined.sizeBytes),
              ),
              _infoLine(
                context,
                tr('safetySourceUrl'),
                quarantined.sourceUrl,
                selectable: true,
              ),
              _infoLine(
                context,
                tr('safetyDownloadedAt'),
                _formatDateTime(quarantined.downloadedAt),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _vtFileSection(BuildContext context, SafetyScanResult result) {
    final cs = Theme.of(context).colorScheme;
    final report = result.virusTotalFile;
    final upload = result.virusTotalUpload;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle(context, tr('safetyVtFileReport')),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (report != null) ...[
                _infoLine(
                  context,
                  tr('safetyVtStatus'),
                  report.known ? tr('safetyVtKnown') : tr('safetyVtUnknown'),
                ),
                if (report.meaningfulName != null &&
                    report.meaningfulName!.isNotEmpty)
                  _infoLine(
                    context,
                    tr('safetyVtFileName'),
                    report.meaningfulName!,
                  ),
                if (report.known)
                  _infoLine(
                    context,
                    tr('safetyVtFileReport'),
                    _vtStatsText(report.stats),
                  ),
                if (report.lastAnalysisDate != null)
                  _infoLine(
                    context,
                    tr('safetyVtLastAnalysis'),
                    _formatDateTime(report.lastAnalysisDate!),
                  ),
                if (report.permalink != null && report.permalink!.isNotEmpty)
                  Align(
                    alignment: Alignment.centerLeft,
                    child: TextButton.icon(
                      onPressed: () => _openUrl(report.permalink!),
                      icon: const Icon(Icons.open_in_new, size: 18),
                      label: Text(tr('safetyVtPermalink')),
                    ),
                  ),
              ],
              if (upload != null) ...[
                _infoLine(
                  context,
                  tr('safetyVtUploadQueued'),
                  upload.analysisId,
                  selectable: true,
                ),
                if (upload.usedLargeUpload)
                  _infoLine(
                    context,
                    tr('safetyVtUploadMethod'),
                    tr('safetyVtLargeUpload'),
                  ),
                _infoLine(
                  context,
                  tr('safetyVtUploadTime'),
                  _formatDateTime(upload.uploadedAt),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }

  String _engineLabel(IsolatedCheckEngine engine) => switch (engine) {
    IsolatedCheckEngine.windowsSandbox => tr('safetyEngineWindowsSandbox'),
    IsolatedCheckEngine.linuxVm => tr('safetyEngineLinuxVm'),
    IsolatedCheckEngine.linuxContainer => tr('safetyEngineLinuxContainer'),
    IsolatedCheckEngine.macosVm => tr('safetyEngineMacosVm'),
    IsolatedCheckEngine.cloudSandbox => tr('safetyEngineCloud'),
    IsolatedCheckEngine.none => tr('safetyEngineNone'),
  };

  Widget _isolatedPlanSection(BuildContext context, IsolatedCheckPlan plan) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionTitle(context, tr('safetyIsolatedCheck')),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              _infoLine(
                context,
                tr('safetyIsolatedEngine'),
                _engineLabel(plan.engine),
              ),
              _infoLine(
                context,
                tr('safetyIsolatedAvailability'),
                plan.available
                    ? tr('safetyIsolatedAvailable')
                    : tr('safetyIsolatedUnavailable'),
              ),
              if (!plan.available && plan.reasonKey != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacings.sm),
                  child: Text(tr(plan.reasonKey!), style: textTheme.bodyMedium),
                ),
              if (plan.warningKey != null)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacings.sm),
                  child: Text(
                    tr(plan.warningKey!),
                    style: textTheme.bodySmall?.copyWith(color: cs.error),
                  ),
                ),
              for (final noteKey in plan.notesKeys)
                Padding(
                  padding: const EdgeInsets.only(bottom: AppSpacings.xs),
                  child: Text(
                    tr(noteKey),
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              if (plan.command.isNotEmpty) ...[
                const SizedBox(height: AppSpacings.sm),
                Text(tr('safetyIsolatedCommand'), style: textTheme.labelMedium),
                const SizedBox(height: AppSpacings.xs),
                SelectableText(
                  plan.command.join(' '),
                  style: textTheme.bodySmall,
                ),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () =>
                        copyToClipboard(context, plan.command.join(' ')),
                    icon: const Icon(Icons.copy, size: 18),
                    label: Text(tr('safetyCopyCommand')),
                  ),
                ),
              ],
              if (plan.wsbContent != null && plan.wsbContent!.isNotEmpty) ...[
                const SizedBox(height: AppSpacings.sm),
                Text(tr('safetyIsolatedWsb'), style: textTheme.labelMedium),
                const SizedBox(height: AppSpacings.xs),
                SelectableText(plan.wsbContent!, style: textTheme.bodySmall),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    onPressed: () => copyToClipboard(context, plan.wsbContent!),
                    icon: const Icon(Icons.copy, size: 18),
                    label: Text(tr('safetyCopyWsb')),
                  ),
                ),
              ],
              const SizedBox(height: AppSpacings.xs),
              Text(
                tr(safetyCleanIsNotProofKey),
                style: textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}

String _formatDateTime(DateTime value) {
  final local = value.toLocal();
  final text = local.toIso8601String();
  final dot = text.indexOf('.');
  return dot == -1 ? text : text.substring(0, dot);
}

String _formatBytes(int bytes) {
  if (bytes < 1024) return '$bytes B';
  const units = ['KB', 'MB', 'GB', 'TB'];
  var value = bytes / 1024;
  var index = 0;
  while (value >= 1024 && index < units.length - 1) {
    value /= 1024;
    index++;
  }
  return '${value.toStringAsFixed(value >= 100 ? 0 : 1)} ${units[index]}';
}

void _openUrl(String url) {
  unawaited(
    launchUrlString(
      url,
      mode: LaunchMode.externalApplication,
    ).catchError((Object _) => false),
  );
}

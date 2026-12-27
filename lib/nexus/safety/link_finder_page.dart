import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/nexus/safety/link_finder_ui_controller.dart';
import 'package:obtainium/nexus/safety/link_finder_ui_report.dart';
import 'package:obtainium/nexus/safety/quarantine.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/safety_scan_service.dart';
import 'package:obtainium/nexus/safety/safety_text_keys.dart';
import 'package:obtainium/theme.dart';

const List<String> _isolatedOutcomeValues = <String>[
  'none',
  'clean',
  'suspicious',
  'malicious',
  'unknown',
  'failed',
];

class LinkFinderPage extends StatefulWidget {
  const LinkFinderPage({super.key, this.dependencies});

  final LinkFinderDependencies? dependencies;

  @override
  State<LinkFinderPage> createState() => _LinkFinderPageState();
}

class _LinkFinderPageState extends State<LinkFinderPage> {
  late final Future<LinkFinderController> _controllerFuture;
  LinkFinderController? _controller;

  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _vtKeyController = TextEditingController();
  final TextEditingController _safeBrowsingKeyController =
      TextEditingController();
  final TextEditingController _blocklistUrlController = TextEditingController();
  final TextEditingController _remoteBlocklistController =
      TextEditingController();
  final TextEditingController _blocklistReasonController =
      TextEditingController();
  final TextEditingController _linuxVmImageController = TextEditingController();
  final TextEditingController _macosVmController = TextEditingController();

  TargetOs _targetOs = TargetOs.current();
  bool _virusTotalRequired = true;
  bool _isolatedCheckRequired = true;
  bool _vtUrlLookupConsent = false;
  String _isolatedOutcomeValue = 'none';
  bool _windowsSandboxAvailable = false;
  bool _linuxKvmAvailable = false;
  bool _linuxContainerAvailable = false;
  bool _updatingBlocklist = false;
  String? _urlErrorKey;
  String? _blocklistErrorKey;
  String? _remoteBlocklistErrorKey;

  @override
  void initState() {
    super.initState();
    _controllerFuture =
        createLinkFinderController(
          widget.dependencies ?? const LinkFinderDependencies(),
        ).then((controller) {
          _controller = controller;
          unawaited(
            controller.initialize().then((_) {
              if (!mounted) return;
              final remoteUrl = controller.blocklist.remoteUrl;
              if (remoteUrl != null &&
                  remoteUrl.isNotEmpty &&
                  _remoteBlocklistController.text.trim().isEmpty) {
                _remoteBlocklistController.text = remoteUrl;
              }
            }),
          );
          return controller;
        });
  }

  @override
  void dispose() {
    _urlController.dispose();
    _vtKeyController.dispose();
    _safeBrowsingKeyController.dispose();
    _blocklistUrlController.dispose();
    _remoteBlocklistController.dispose();
    _blocklistReasonController.dispose();
    _linuxVmImageController.dispose();
    _macosVmController.dispose();
    super.dispose();
  }

  bool _isValidHttpUrl(String value) {
    final uri = Uri.tryParse(value.trim());
    return uri != null &&
        (uri.scheme == 'http' || uri.scheme == 'https') &&
        uri.host.isNotEmpty;
  }

  String _isolatedOutcomeLabel(String value) => switch (value) {
    'clean' => tr('safetyIsolatedOutcomeClean'),
    'suspicious' => tr('safetyIsolatedOutcomeSuspicious'),
    'malicious' => tr('safetyIsolatedOutcomeMalicious'),
    'unknown' => tr('safetyIsolatedOutcomeUnknown'),
    'failed' => tr('safetyIsolatedOutcomeFailed'),
    _ => tr('safetyIsolatedNotRun'),
  };

  IsolatedOutcome? _selectedIsolatedOutcome() {
    for (final outcome in IsolatedOutcome.values) {
      if (outcome.name == _isolatedOutcomeValue) return outcome;
    }
    return null;
  }

  Future<void> _startScan(LinkFinderController controller) async {
    if (controller.scanning) return;
    FocusManager.instance.primaryFocus?.unfocus();
    final url = _urlController.text.trim();
    if (!_isValidHttpUrl(url)) {
      setState(() => _urlErrorKey = 'safetyInvalidUrl');
      return;
    }
    setState(() => _urlErrorKey = null);
    final isolatedOutcome = _selectedIsolatedOutcome();
    final linuxVmPath = _linuxVmImageController.text.trim();
    final macosVmPath = _macosVmController.text.trim();
    final apiKey = _vtKeyController.text.trim();
    final safeBrowsingKey = _safeBrowsingKeyController.text.trim();
    final options = SafetyScanOptions(
      targetOs: _targetOs,
      onUploadConsent: _confirmUpload,
      releaseOnPass: false,
      isolatedCheckResult: isolatedOutcome == null
          ? null
          : IsolatedCheckResult(outcome: isolatedOutcome),
      virusTotalRequired: _virusTotalRequired,
      isolatedCheckRequired: _isolatedCheckRequired,
      windowsSandboxAvailable: _windowsSandboxAvailable,
      linuxKvmAvailable: _linuxKvmAvailable && linuxVmPath.isNotEmpty,
      linuxVmImagePath: linuxVmPath.isEmpty ? null : linuxVmPath,
      linuxContainerAvailable: _linuxContainerAvailable,
      macosVmPath: macosVmPath.isEmpty ? null : macosVmPath,
    );
    await controller.runScan(
      LinkFinderScanRequest(
        url: url,
        options: options,
        virusTotalApiKey: apiKey.isEmpty ? null : apiKey,
        safeBrowsingApiKey: safeBrowsingKey.isEmpty ? null : safeBrowsingKey,
        virusTotalUrlLookupConsent: _vtUrlLookupConsent,
      ),
    );
  }

  Future<bool> _confirmUpload(
    QuarantinedFile file,
    VtFileReport? lookupReport,
  ) async {
    if (!mounted) return false;
    final agreed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(tr(safetyUploadConsentTitleKey)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacings.sm,
          children: [
            Text(tr(safetyUploadConsentBodyKey)),
            SelectableText(
              '${tr('safetyFileName')}: ${file.fileName}\n'
              '${tr('safetySize')}: ${_formatBytes(file.sizeBytes)}\n'
              '${tr('safetySha256')}: ${file.sha256}',
              style: Theme.of(dialogContext).textTheme.bodySmall,
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr(safetyUploadDeclineKey)),
          ),
          FilledButton(
            key: const ValueKey('linkFinderUploadAgree'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr(safetyUploadAgreeKey)),
          ),
        ],
      ),
    );
    return agreed ?? false;
  }

  Future<void> _handleRelease(LinkFinderController controller) async {
    final result = controller.result;
    if (result == null) return;
    if (controller.canReleaseCurrent) {
      await controller.releaseCurrent();
      return;
    }
    if (!controller.overrideAvailableForRelease) return;
    final reasonLines = result.decision.reasons
        .map((reason) => '• ${tr(safetyReasonTextKey(reason))}')
        .join('\n');
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(tr(safetyOverrideTitleKey)),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacings.sm,
          children: [
            Text(tr(safetyOverrideBodyKey)),
            if (reasonLines.isNotEmpty)
              Text(
                reasonLines,
                style: Theme.of(dialogContext).textTheme.bodySmall,
              ),
          ],
        ),
        actions: [
          TextButton(
            key: const ValueKey('linkFinderOverrideCancel'),
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr(safetyOverrideCancelKey)),
          ),
          FilledButton(
            key: const ValueKey('linkFinderOverrideConfirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr(safetyOverrideConfirmKey)),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await controller.releaseCurrent(override: true);
  }

  Future<void> _handleDelete(LinkFinderController controller) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(tr('safetyDeleteQuarantinedFile')),
        content: Text(tr('safetyDeleteQuarantineConfirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('cancel')),
          ),
          FilledButton(
            key: const ValueKey('linkFinderDeleteConfirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    await controller.deleteQuarantined();
  }

  Future<void> _handleAddBlocklist(LinkFinderController controller) async {
    final url = _blocklistUrlController.text.trim();
    if (!_isValidHttpUrl(url)) {
      setState(() => _blocklistErrorKey = 'safetyInvalidUrl');
      return;
    }
    setState(() => _blocklistErrorKey = null);
    final reason = _blocklistReasonController.text.trim();
    try {
      await controller.addBlockedSite(
        url,
        reason: reason.isEmpty ? null : reason,
      );
      _blocklistUrlController.clear();
      _blocklistReasonController.clear();
    } catch (error) {
      _showSnack(error.toString());
    }
  }

  Future<void> _handleRemoveBlocklist(
    LinkFinderController controller,
    String url,
  ) async {
    try {
      await controller.removeBlockedSite(url);
    } catch (error) {
      _showSnack(error.toString());
    }
  }

  Future<void> _handleUpdateRemoteBlocklist(
    LinkFinderController controller,
  ) async {
    if (_updatingBlocklist) return;
    final url = _remoteBlocklistController.text.trim();
    final uri = Uri.tryParse(url);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      setState(
        () => _remoteBlocklistErrorKey = 'safetyRemoteBlocklistHttpsOnly',
      );
      return;
    }
    setState(() {
      _remoteBlocklistErrorKey = null;
      _updatingBlocklist = true;
    });
    try {
      final added = await controller.updateBlocklistFromUrl(url);
      if (!mounted) return;
      setState(() => _updatingBlocklist = false);
      _showSnack(tr('safetyRemoteBlocklistUpdated', args: ['$added']));
    } catch (error) {
      if (!mounted) return;
      setState(() => _updatingBlocklist = false);
      _showSnack(tr('safetyRemoteBlocklistFailed', args: [error.toString()]));
    }
  }

  Future<void> _handleClearBlocklist(LinkFinderController controller) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(tr(safetyClearBlocklistKey)),
        content: Text(tr('safetyClearBlocklistConfirm')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('cancel')),
          ),
          FilledButton(
            key: const ValueKey('linkFinderClearBlocklistConfirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('delete')),
          ),
        ],
      ),
    );
    if (confirmed != true) return;
    try {
      await controller.clearBlocklist();
    } catch (error) {
      _showSnack(error.toString());
    }
  }

  void _showSnack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Widget _optionToggle(
    BuildContext context, {
    required String label,
    required bool value,
    required ValueChanged<bool>? onChanged,
  }) {
    final cs = Theme.of(context).colorScheme;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      child: ToggleTile(label: label, value: value, onChanged: onChanged),
    );
  }

  Widget _introSection(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Text(tr(safetyLinkFinderNoticeKey), style: textTheme.titleSmall),
          Text(tr(safetyConsentNoticeKey), style: textTheme.bodySmall),
          Text(tr(safetyNoBypassNoticeKey), style: textTheme.bodySmall),
        ],
      ),
    );
  }

  Widget _scanFormSection(
    BuildContext context,
    LinkFinderController controller,
  ) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final disabled = controller.scanning;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.sm,
      children: [
        Text(tr('safetyScanLink'), style: textTheme.titleMedium),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.md,
            children: [
              TextFormField(
                key: const ValueKey('linkFinderUrlField'),
                controller: _urlController,
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.go,
                enabled: !disabled,
                decoration: InputDecoration(
                  labelText: tr('safetyLinkUrl'),
                  hintText: tr(safetyScanHintKey),
                  errorText: _urlErrorKey == null ? null : tr(_urlErrorKey!),
                ),
                onFieldSubmitted: (_) => _startScan(controller),
              ),
              TvDropdownMenu<TargetOs>(
                expandedInsets: EdgeInsets.zero,
                enabled: !disabled,
                label: Text(tr(safetyTargetSystemKey)),
                initialSelection: _targetOs,
                dropdownMenuEntries: [
                  for (final os in TargetOs.values)
                    DropdownMenuEntry(
                      value: os,
                      label: tr(targetOsTextKey(os)),
                    ),
                ],
                onSelected: (value) {
                  if (value != null) setState(() => _targetOs = value);
                },
              ),
            ],
          ),
        ),
        _optionToggle(
          context,
          label: tr('safetyRequireVirusTotal'),
          value: _virusTotalRequired,
          onChanged: disabled
              ? null
              : (value) => setState(() => _virusTotalRequired = value),
        ),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              TextFormField(
                key: const ValueKey('linkFinderVtKeyField'),
                controller: _vtKeyController,
                obscureText: true,
                enabled: !disabled,
                decoration: InputDecoration(
                  labelText: tr(safetyVtApiKeyKey),
                  helperText: tr(safetyVtApiKeyHintKey),
                  helperMaxLines: 3,
                ),
                onChanged: (_) => setState(() {}),
              ),
              Text(
                tr(safetyVtCommercialNoticeKey),
                style: textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
              Text(
                tr(safetyVtPrivacyNoticeKey),
                style: textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: AppPaddings.cardInner,
          child: TextFormField(
            key: const ValueKey('linkFinderSafeBrowsingKeyField'),
            controller: _safeBrowsingKeyController,
            obscureText: true,
            enabled: !disabled,
            decoration: InputDecoration(
              labelText: tr('safetySafeBrowsingKey'),
              helperText: tr('safetySafeBrowsingKeyHelp'),
              helperMaxLines: 4,
            ),
            onChanged: (_) => setState(() {}),
          ),
        ),
        _optionToggle(
          context,
          label: tr('safetyVtUrlLookupConsent'),
          value: _vtUrlLookupConsent,
          onChanged: disabled
              ? null
              : (value) => setState(() => _vtUrlLookupConsent = value),
        ),
        _optionToggle(
          context,
          label: tr('safetyRequireIsolatedCheck'),
          value: _isolatedCheckRequired,
          onChanged: disabled
              ? null
              : (value) => setState(() => _isolatedCheckRequired = value),
        ),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              TvDropdownMenu<String>(
                expandedInsets: EdgeInsets.zero,
                enabled: !disabled,
                label: Text(tr('safetyIsolatedResult')),
                initialSelection: _isolatedOutcomeValue,
                dropdownMenuEntries: [
                  for (final value in _isolatedOutcomeValues)
                    DropdownMenuEntry(
                      value: value,
                      label: _isolatedOutcomeLabel(value),
                    ),
                ],
                onSelected: (value) {
                  if (value != null) {
                    setState(() => _isolatedOutcomeValue = value);
                  }
                },
              ),
              if (_targetOs == TargetOs.windows)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacings.sm),
                  child: ToggleTile(
                    label: tr('safetyWindowsSandboxAvailable'),
                    value: _windowsSandboxAvailable,
                    onChanged: disabled
                        ? null
                        : (value) =>
                              setState(() => _windowsSandboxAvailable = value),
                  ),
                ),
              if (_targetOs == TargetOs.linux) ...[
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacings.sm),
                  child: ToggleTile(
                    label: tr('safetyLinuxKvmAvailable'),
                    value: _linuxKvmAvailable,
                    onChanged: disabled
                        ? null
                        : (value) => setState(() => _linuxKvmAvailable = value),
                  ),
                ),
                TextFormField(
                  key: const ValueKey('linkFinderLinuxVmField'),
                  controller: _linuxVmImageController,
                  enabled: !disabled,
                  decoration: InputDecoration(
                    labelText: tr('safetyLinuxVmImagePath'),
                  ),
                ),
                ToggleTile(
                  label: tr('safetyLinuxContainerAvailable'),
                  value: _linuxContainerAvailable,
                  onChanged: disabled
                      ? null
                      : (value) =>
                            setState(() => _linuxContainerAvailable = value),
                ),
              ],
              if (_targetOs == TargetOs.macos)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacings.sm),
                  child: TextFormField(
                    key: const ValueKey('linkFinderMacosVmField'),
                    controller: _macosVmController,
                    enabled: !disabled,
                    decoration: InputDecoration(
                      labelText: tr('safetyMacosVmPath'),
                    ),
                  ),
                ),
              if (_targetOs == TargetOs.android || _targetOs == TargetOs.ios)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacings.sm),
                  child: Text(
                    tr(safetyPhoneNoSandboxKey),
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacings.xs),
        FilledButton.icon(
          key: const ValueKey('linkFinderScanButton'),
          onPressed: disabled ? null : () => _startScan(controller),
          icon: disabled
              ? const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.search),
          label: Text(tr(safetyScanLinkKey)),
        ),
      ],
    );
  }

  Widget _scanningCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Row(
        children: [
          const SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2),
          ),
          const SizedBox(width: AppSpacings.md),
          Expanded(child: Text(tr(safetyScanningKey))),
        ],
      ),
    );
  }

  Widget _errorCard(BuildContext context, String error) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return ConnectedCard(
      color: cs.errorContainer,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.xs,
        children: [
          Text(
            tr('safetyScanErrorDetails'),
            style: textTheme.titleSmall?.copyWith(color: cs.onErrorContainer),
          ),
          SelectableText(
            error,
            style: textTheme.bodySmall?.copyWith(color: cs.onErrorContainer),
          ),
        ],
      ),
    );
  }

  Widget _statusCard(BuildContext context, String statusKey) {
    final cs = Theme.of(context).colorScheme;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Text(tr(statusKey)),
    );
  }

  Widget _blocklistSection(
    BuildContext context,
    LinkFinderController controller,
  ) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final disabled = controller.scanning;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: AppSpacings.sm),
          child: Text(tr(safetyBlocklistKey), style: textTheme.titleMedium),
        ),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              TextFormField(
                key: const ValueKey('linkFinderBlocklistUrlField'),
                controller: _blocklistUrlController,
                keyboardType: TextInputType.url,
                enabled: !disabled,
                decoration: InputDecoration(
                  labelText: tr('safetyBlocklistUrl'),
                  errorText: _blocklistErrorKey == null
                      ? null
                      : tr(_blocklistErrorKey!),
                ),
              ),
              TextFormField(
                key: const ValueKey('linkFinderBlocklistReasonField'),
                controller: _blocklistReasonController,
                enabled: !disabled,
                decoration: InputDecoration(
                  labelText: tr('safetyBlocklistReason'),
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  key: const ValueKey('linkFinderBlocklistAddButton'),
                  onPressed: disabled
                      ? null
                      : () => _handleAddBlocklist(controller),
                  icon: const Icon(Icons.block),
                  label: Text(tr('safetyBlocklistAdd')),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacings.sm),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              Text(
                tr('safetyRemoteBlocklistTitle'),
                style: textTheme.titleSmall,
              ),
              Text(
                tr('safetyRemoteBlocklistHelp'),
                style: textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
              TextFormField(
                key: const ValueKey('linkFinderRemoteBlocklistField'),
                controller: _remoteBlocklistController,
                keyboardType: TextInputType.url,
                enabled: !disabled && !_updatingBlocklist,
                decoration: InputDecoration(
                  labelText: tr('safetyRemoteBlocklistUrl'),
                  errorText: _remoteBlocklistErrorKey == null
                      ? null
                      : tr(_remoteBlocklistErrorKey!),
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonalIcon(
                  key: const ValueKey('linkFinderRemoteBlocklistUpdate'),
                  onPressed: disabled || _updatingBlocklist
                      ? null
                      : () => _handleUpdateRemoteBlocklist(controller),
                  icon: _updatingBlocklist
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_download_outlined),
                  label: Text(tr('safetyRemoteBlocklistUpdate')),
                ),
              ),
            ],
          ),
        ),
        if (controller.blockedSites.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: AppSpacings.sm),
            child: Text(tr('safetyBlocklistEmpty'), style: textTheme.bodySmall),
          )
        else ...[
          for (final entry in controller.blockedSites)
            Padding(
              padding: const EdgeInsets.only(top: AppSpacings.sm),
              child: ConnectedCard(
                color: cs.surfaceContainerHighest,
                padding: AppPaddings.cardInner,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        spacing: 2,
                        children: [
                          Text(
                            entry.url,
                            key: ValueKey('linkFinderBlocked-${entry.url}'),
                            style: textTheme.bodyMedium,
                          ),
                          if (entry.reason != null && entry.reason!.isNotEmpty)
                            Text(entry.reason!, style: textTheme.bodySmall),
                          Text(
                            '${entry.host} · ${_formatDateTime(entry.blockedAt)}',
                            style: textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: tr('delete'),
                      icon: const Icon(Icons.delete_outline),
                      onPressed: disabled
                          ? null
                          : () => _handleRemoveBlocklist(controller, entry.url),
                    ),
                  ],
                ),
              ),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: Padding(
              padding: const EdgeInsets.only(top: AppSpacings.sm),
              child: OutlinedButton.icon(
                key: const ValueKey('linkFinderBlocklistClearButton'),
                onPressed: disabled
                    ? null
                    : () => _handleClearBlocklist(controller),
                icon: const Icon(Icons.delete_sweep_outlined),
                label: Text(tr(safetyClearBlocklistKey)),
              ),
            ),
          ),
        ],
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      body: FutureBuilder<LinkFinderController>(
        future: _controllerFuture,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return CustomScrollView(
              slivers: [
                CustomAppBar(title: tr(safetyTitleKey)),
                SliverPadding(
                  padding: AppPaddings.page,
                  sliver: SliverToBoxAdapter(
                    child: ConnectedCard(
                      color: cs.errorContainer,
                      padding: AppPaddings.cardInner,
                      child: SelectableText(
                        tr('safetyScanFailed', args: ['${snapshot.error}']),
                        style: TextStyle(color: cs.onErrorContainer),
                      ),
                    ),
                  ),
                ),
              ],
            );
          }
          final controller = snapshot.data ?? _controller;
          if (controller == null) {
            return CustomScrollView(
              slivers: [
                CustomAppBar(title: tr(safetyTitleKey)),
                const SliverFillRemaining(
                  hasScrollBody: false,
                  child: Center(child: CircularProgressIndicator()),
                ),
              ],
            );
          }
          return AnimatedBuilder(
            animation: controller,
            builder: (context, _) => CustomScrollView(
              slivers: [
                CustomAppBar(title: tr(safetyTitleKey)),
                SliverPadding(
                  padding: AppPaddings.page,
                  sliver: SliverToBoxAdapter(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      spacing: AppSpacings.sectionGap,
                      children: [
                        _introSection(context),
                        _scanFormSection(context, controller),
                        if (controller.scanning) _scanningCard(context),
                        if (controller.error != null)
                          _errorCard(context, controller.error!),
                        if (controller.statusKey != null)
                          _statusCard(context, controller.statusKey!),
                        LinkFinderResultView(
                          controller: controller,
                          onReleasePressed: () => _handleRelease(controller),
                          onKeepPressed: controller.keepInQuarantine,
                          onDeletePressed: () => _handleDelete(controller),
                        ),
                        _blocklistSection(context, controller),
                      ],
                    ),
                  ),
                ),
                SliverToBoxAdapter(
                  child: SizedBox(
                    height: MediaQuery.of(context).padding.bottom,
                  ),
                ),
              ],
            ),
          );
        },
      ),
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

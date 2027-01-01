import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/nexus/ipa/altstore_source.dart';
import 'package:obtainium/nexus/ipa/ipa_desktop_helper.dart';
import 'package:obtainium/nexus/ipa/ipa_handoff.dart';
import 'package:obtainium/nexus/ipa/ipa_models.dart';
import 'package:obtainium/nexus/ipa/ipa_refresh_service.dart';
import 'package:obtainium/nexus/ipa/ipa_version_service.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/nexus/platform/platform_services.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/theme.dart';
import 'package:provider/provider.dart';
import 'package:url_launcher/url_launcher_string.dart';

class IpaHandoffEnvironment {
  const IpaHandoffEnvironment({
    this.canLaunchUrl = _defaultCanLaunchUrl,
    this.launchUrl = _defaultLaunchUrl,
    this.shareFile = _defaultShareFile,
    this.copyText = _defaultCopyText,
  });

  final Future<bool> Function(String url) canLaunchUrl;
  final Future<bool> Function(String url) launchUrl;
  final Future<void> Function(String path) shareFile;
  final Future<void> Function(String text) copyText;
}

Future<bool> _defaultCanLaunchUrl(String url) async {
  try {
    return await canLaunchUrlString(url);
  } catch (_) {
    return false;
  }
}

Future<bool> _defaultLaunchUrl(String url) async {
  try {
    return await launchUrlString(url, mode: LaunchMode.externalApplication);
  } catch (_) {
    return false;
  }
}

Future<void> _defaultShareFile(String path) async {
  await PlatformServices.systemIntegration.shareFiles([
    path,
  ], subject: 'Obtainium Nexus');
}

Future<void> _defaultCopyText(String text) async {
  await Clipboard.setData(ClipboardData(text: text));
}

String? ipaRemoteUrlForApp(App app) {
  final assets = <MapEntry<String, String>>[
    ...app.apkUrls,
    ...app.otherAssetUrls,
  ];
  if (app.preferredApkIndex >= 0 &&
      app.preferredApkIndex < app.apkUrls.length) {
    final preferred = app.apkUrls[app.preferredApkIndex].value;
    if (IpaAssetSelector.isIpaUrl(preferred)) {
      final validated = IpaHandoffPlanner.validateHostedIpaUrl(preferred);
      if (validated != null) return validated;
    }
  }
  for (final asset in assets) {
    if (!IpaAssetSelector.isIpaUrl(asset.value)) continue;
    final validated = IpaHandoffPlanner.validateHostedIpaUrl(asset.value);
    if (validated != null) return validated;
  }
  for (final asset in assets) {
    final validated = IpaHandoffPlanner.validateHostedIpaUrl(asset.value);
    if (validated != null) return validated;
  }
  return null;
}

Future<void> showIpaHandoffSheet(
  BuildContext context,
  App app, {
  String? localIpaPath,
  IpaHandoffEnvironment environment = const IpaHandoffEnvironment(),
  Future<void> Function(App app, String version)? onMarkInstalled,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _IpaHandoffSheet(
      app: app,
      localIpaPath: localIpaPath,
      environment: environment,
      onMarkInstalled: onMarkInstalled,
    ),
  );
}

class _IpaHandoffSheet extends StatefulWidget {
  const _IpaHandoffSheet({
    required this.app,
    this.localIpaPath,
    required this.environment,
    this.onMarkInstalled,
  });

  final App app;
  final String? localIpaPath;
  final IpaHandoffEnvironment environment;
  final Future<void> Function(App app, String version)? onMarkInstalled;

  @override
  State<_IpaHandoffSheet> createState() => _IpaHandoffSheetState();
}

class _IpaHandoffSheetState extends State<_IpaHandoffSheet> {
  List<IpaHandoffOption>? _options;
  String? _remoteUrl;
  bool _schemeFallback = false;
  bool _busy = false;
  String? _errorText;

  @override
  void initState() {
    super.initState();
    unawaited(_loadOptions());
  }

  Future<void> _loadOptions() async {
    final remoteUrl = ipaRemoteUrlForApp(widget.app);
    final sideStore = await widget.environment.canLaunchUrl('sidestore://');
    final altStore = await widget.environment.canLaunchUrl('altstore://');
    final feather = await widget.environment.canLaunchUrl('feather://');
    final trollStore = await widget.environment.canLaunchUrl(
      SchemeTrollStoreDetector.detectionUrl,
    );
    final anyDetected = sideStore || altStore || feather;
    final fallback = remoteUrl != null && !anyDetected;
    final options = IpaHandoffPlanner.buildOptions(
      localPath: widget.localIpaPath,
      remoteUrl: remoteUrl,
      sideStoreInstalled: sideStore || fallback,
      altStoreInstalled: altStore || fallback,
      featherInstalled: feather || fallback,
      trollStorePresent: trollStore,
    );
    if (!mounted) return;
    setState(() {
      _options = options;
      _remoteUrl = remoteUrl;
      _schemeFallback = fallback;
    });
  }

  IconData _iconFor(IpaHandoffKind kind) {
    return switch (kind) {
      IpaHandoffKind.saveFile => Icons.save_alt,
      IpaHandoffKind.shareSheet => Icons.ios_share,
      IpaHandoffKind.copyUrl || IpaHandoffKind.copyPath => Icons.copy,
      IpaHandoffKind.markInstalled => Icons.check_circle_outline,
      _ => Icons.open_in_new,
    };
  }

  void _setError(String message) {
    if (!mounted) return;
    setState(() {
      _busy = false;
      _errorText = message;
    });
  }

  Future<void> _runOption(IpaHandoffOption option) async {
    if (_busy) return;
    final messenger = ScaffoldMessenger.of(context);
    switch (option.kind) {
      case IpaHandoffKind.copyUrl:
      case IpaHandoffKind.copyPath:
        try {
          await widget.environment.copyText(option.value ?? '');
          if (mounted) {
            messenger.showSnackBar(
              SnackBar(content: Text(tr('copiedToClipboard'))),
            );
          }
        } catch (e) {
          _setError(tr('ipaHandoffCopyFailed', args: [e.toString()]));
        }
        return;
      case IpaHandoffKind.saveFile:
      case IpaHandoffKind.shareSheet:
        setState(() {
          _busy = true;
          _errorText = null;
        });
        try {
          await widget.environment.shareFile(option.value ?? '');
        } catch (e) {
          if (mounted) {
            _setError(tr('ipaHandoffShareFailed', args: [e.toString()]));
            return;
          }
        }
        if (mounted) {
          setState(() {
            _busy = false;
          });
        }
        return;
      case IpaHandoffKind.markInstalled:
        setState(() {
          _busy = true;
          _errorText = null;
        });
        try {
          final version = widget.app.latestVersion.trim();
          final updated = IpaHandoffPlanner.markInstalledVersion(
            widget.app,
            version: version,
          );
          final callback = widget.onMarkInstalled;
          if (callback != null) {
            await callback(updated, version);
          } else {
            final appsProvider = context.read<AppsProvider>();
            context.read<SettingsProvider>().selectionClick();
            await appsProvider.saveApps([
              updated,
            ], attemptToCorrectInstallStatus: false);
          }
          if (!mounted) return;
          Navigator.of(context).pop();
          messenger.showSnackBar(
            SnackBar(content: Text(tr('ipaMarkedInstalled', args: [version]))),
          );
        } catch (e) {
          if (mounted) {
            _setError(tr('ipaMarkInstalledFailed', args: [e.toString()]));
          }
        }
        return;
      default:
        final uri = option.uri;
        if (uri == null) return;
        setState(() {
          _busy = true;
          _errorText = null;
        });
        bool launched;
        try {
          launched = await widget.environment.launchUrl(uri);
        } catch (_) {
          launched = false;
        }
        if (!mounted) return;
        if (!launched) {
          _setError(tr('ipaHandoffOpenFailed', args: [tr(option.labelKey)]));
          return;
        }
        setState(() {
          _busy = false;
        });
        Navigator.of(context).pop();
        return;
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final options = _options;
    final hasLocal = widget.localIpaPath?.trim().isNotEmpty ?? false;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.85,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacings.lg,
            0,
            AppSpacings.lg,
            AppSpacings.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(Icons.phone_iphone, color: cs.primary),
                  const SizedBox(width: AppSpacings.sm),
                  Expanded(
                    child: Text(
                      tr('ipaHandoffTitle'),
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacings.xs),
              Text(widget.app.finalName, style: theme.textTheme.titleMedium),
              const SizedBox(height: AppSpacings.xxs),
              Text(
                '${tr('installed')}: ${widget.app.installedVersion ?? tr('notInstalled')} · ${tr('latest')}: ${widget.app.latestVersion}',
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: AppSpacings.md),
              Container(
                padding: const EdgeInsets.all(AppSpacings.md),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(AppRadii.small),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: AppSpacings.sm,
                  children: [
                    Text(
                      tr('ipaHandoffLimitsNotice'),
                      style: theme.textTheme.bodySmall,
                    ),
                    Text(
                      tr('ipaHandoffToolsNote'),
                      style: theme.textTheme.bodySmall,
                    ),
                    Text(
                      tr('ipaHandoffRemoteNote'),
                      style: theme.textTheme.bodySmall,
                    ),
                  ],
                ),
              ),
              if (_errorText != null) ...[
                const SizedBox(height: AppSpacings.sm),
                Container(
                  padding: const EdgeInsets.all(AppSpacings.md),
                  decoration: BoxDecoration(
                    color: cs.errorContainer,
                    borderRadius: BorderRadius.circular(AppRadii.small),
                  ),
                  child: Text(
                    _errorText!,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      color: cs.onErrorContainer,
                    ),
                  ),
                ),
              ],
              if (options == null) ...[
                const SizedBox(height: AppSpacings.xl),
                const Center(child: CircularProgressIndicator()),
              ] else ...[
                if (_remoteUrl == null && !hasLocal) ...[
                  const SizedBox(height: AppSpacings.sm),
                  Text(
                    tr('ipaHandoffNoFile'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
                if (_schemeFallback) ...[
                  const SizedBox(height: AppSpacings.sm),
                  Text(
                    tr('ipaHandoffSchemeNote'),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
                if (_busy) ...[
                  const SizedBox(height: AppSpacings.sm),
                  const LinearProgressIndicator(),
                ],
                const SizedBox(height: AppSpacings.sm),
                ConnectedCard(
                  color: cs.surfaceContainerHighest,
                  child: Column(
                    children: [
                      for (var i = 0; i < options.length; i++) ...[
                        if (i > 0) const Divider(height: 1),
                        ListTile(
                          leading: Icon(
                            _iconFor(options[i].kind),
                            color: cs.primary,
                          ),
                          title: Text(tr(options[i].labelKey)),
                          enabled: !_busy,
                          onTap: _busy ? null : () => _runOption(options[i]),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

Future<String?> showAltStoreSourceDialog(
  BuildContext context, {
  String? initialUrl,
  Future<void> Function(String normalizedUrl)? onAdd,
}) {
  return showDialog<String>(
    context: context,
    builder: (_) => _AltStoreSourceDialog(initialUrl: initialUrl, onAdd: onAdd),
  );
}

class _AltStoreSourceDialog extends StatefulWidget {
  const _AltStoreSourceDialog({this.initialUrl, this.onAdd});

  final String? initialUrl;
  final Future<void> Function(String normalizedUrl)? onAdd;

  @override
  State<_AltStoreSourceDialog> createState() => _AltStoreSourceDialogState();
}

class _AltStoreSourceDialogState extends State<_AltStoreSourceDialog> {
  late final TextEditingController _controller;
  String? _errorText;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController(text: widget.initialUrl ?? '');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final String normalized;
    try {
      normalized = normalizeAltStoreRepoUrl(_controller.text);
    } on AltStoreFormatException {
      setState(() {
        _errorText = tr('ipaAltStoreInvalidUrl');
      });
      return;
    }
    setState(() {
      _busy = true;
      _errorText = null;
    });
    try {
      await widget.onAdd?.call(normalized);
      if (!mounted) return;
      Navigator.of(context).pop(normalized);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorText = tr('ipaAltStoreAddFailed', args: [e.toString()]);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return AlertDialog(
      scrollable: true,
      title: Row(
        children: [
          const Icon(Icons.storefront_outlined),
          const SizedBox(width: AppSpacings.sm),
          Expanded(child: Text(tr('ipaAltStoreDialogTitle'))),
        ],
      ),
      content: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(tr('ipaAltStoreDialogDescription')),
          const SizedBox(height: AppSpacings.md),
          TextField(
            controller: _controller,
            autofocus: true,
            enabled: !_busy,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => unawaited(_submit()),
            decoration: InputDecoration(
              labelText: tr('ipaAltStoreSourceUrl'),
              hintText: tr('ipaAltStoreSourceUrlHint'),
              errorText: _errorText,
              errorMaxLines: 3,
            ),
          ),
          const SizedBox(height: AppSpacings.sm),
          Text(tr('ipaAltStoreFormatNote'), style: theme.textTheme.bodySmall),
        ],
      ),
      actions: [
        TextButton(
          onPressed: _busy ? null : () => Navigator.of(context).pop(),
          child: Text(tr('cancel')),
        ),
        FilledButton(
          onPressed: _busy ? null : _submit,
          child: _busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : Text(tr('add')),
        ),
      ],
    );
  }
}

class AltStoreSourceInfoCard extends StatelessWidget {
  const AltStoreSourceInfoCard({super.key, this.onAdd, this.onAdded});

  final Future<void> Function(String normalizedUrl)? onAdd;
  final ValueChanged<String>? onAdded;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacings.md),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadii.medium),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(Icons.storefront_outlined, color: cs.primary),
              const SizedBox(width: AppSpacings.sm),
              Expanded(
                child: Text(
                  tr('ipaAltStoreInfoTitle'),
                  style: theme.textTheme.titleSmall,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacings.xs),
          Text(tr('ipaAltStoreInfoBody'), style: theme.textTheme.bodySmall),
          const SizedBox(height: AppSpacings.sm),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonalIcon(
              onPressed: () async {
                final added = await showAltStoreSourceDialog(
                  context,
                  onAdd: onAdd,
                );
                if (added == null) return;
                onAdded?.call(added);
                if (!context.mounted) return;
                ScaffoldMessenger.of(context).showSnackBar(
                  SnackBar(content: Text(tr('ipaAltStoreSourceAdded'))),
                );
              },
              icon: const Icon(Icons.add),
              label: Text(tr('ipaAltStoreAddSource')),
            ),
          ),
        ],
      ),
    );
  }
}

Future<void> showIpaDesktopHelperSheet(
  BuildContext context,
  App app, {
  String? localIpaPath,
  IpaDesktopHelper? helper,
  IpaRefreshService? refreshService,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (_) => _IpaDesktopHelperSheet(
      app: app,
      localIpaPath: localIpaPath,
      helper: helper ?? IpaDesktopHelper(),
      refreshService: refreshService,
    ),
  );
}

class _IpaDesktopHelperSheet extends StatefulWidget {
  const _IpaDesktopHelperSheet({
    required this.app,
    this.localIpaPath,
    required this.helper,
    this.refreshService,
  });

  final App app;
  final String? localIpaPath;
  final IpaDesktopHelper helper;
  final IpaRefreshService? refreshService;

  @override
  State<_IpaDesktopHelperSheet> createState() => _IpaDesktopHelperSheetState();
}

class _IpaDesktopHelperSheetState extends State<_IpaDesktopHelperSheet> {
  late final TextEditingController _ipaPathController;
  final TextEditingController _certificateController = TextEditingController();
  final TextEditingController _profileController = TextEditingController();
  final TextEditingController _passwordController = TextEditingController();
  List<IosDevice>? _devices;
  String? _selectedUdid;
  bool _loadingDevices = false;
  bool _consent = false;
  bool _installing = false;
  bool _refreshingDue = false;
  bool _refreshServiceTried = false;
  IpaRefreshService? _refreshService;
  List<IpaInstallRecord> _dueRecords = const [];
  String? _errorText;

  @override
  void initState() {
    super.initState();
    _ipaPathController = TextEditingController(text: widget.localIpaPath ?? '');
    _refreshService = widget.refreshService;
    _refreshServiceTried = widget.refreshService != null;
    if (NexusPlatform.isDesktop && widget.refreshService == null) {
      unawaited(_initRefreshService());
    }
    unawaited(_loadDevices());
  }

  Future<void> _initRefreshService() async {
    if (_refreshServiceTried) return;
    _refreshServiceTried = true;
    try {
      final directory = await getAppStorageDir();
      final service = IpaRefreshService(
        helper: widget.helper,
        store: IpaRefreshStore(directory),
      );
      if (!mounted) return;
      _refreshService = service;
      await _loadDueRecords();
    } catch (e) {
      AppLogger.warn('Could not open IPA refresh store: $e');
    }
  }

  Future<void> _loadDueRecords() async {
    final service = _refreshService;
    final udid = _selectedUdid;
    if (service == null || udid == null) {
      if (mounted && _dueRecords.isNotEmpty) {
        setState(() {
          _dueRecords = const [];
        });
      }
      return;
    }
    try {
      final due = await service.dueRecords(udid: udid);
      if (!mounted || _selectedUdid != udid) return;
      setState(() {
        _dueRecords = due;
      });
    } catch (e) {
      AppLogger.debug('Could not load due IPA refreshes: $e');
    }
  }

  @override
  void dispose() {
    _ipaPathController.dispose();
    _certificateController.dispose();
    _profileController.dispose();
    _passwordController.dispose();
    super.dispose();
  }

  Future<void> _loadDevices() async {
    setState(() {
      _loadingDevices = true;
      _errorText = null;
    });
    if (!NexusPlatform.isDesktop) {
      if (!mounted) return;
      setState(() {
        _loadingDevices = false;
        _devices = const [];
      });
      return;
    }
    try {
      final found = await widget.helper.listDevices();
      final withNames = <IosDevice>[];
      for (final device in found.take(8)) {
        String? name = device.name;
        if (name == null) {
          try {
            name = await widget.helper.getDeviceName(device.udid);
          } catch (_) {
            name = null;
          }
        }
        withNames.add(
          IosDevice(
            udid: device.udid,
            name: name,
            connection: device.connection,
          ),
        );
      }
      if (!mounted) return;
      setState(() {
        _loadingDevices = false;
        _devices = withNames;
        if (withNames.any((d) => d.udid == _selectedUdid)) {
          _selectedUdid = _selectedUdid;
        } else {
          _selectedUdid = withNames.isEmpty ? null : withNames.first.udid;
        }
      });
      unawaited(_loadDueRecords());
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingDevices = false;
        _devices = const [];
        _errorText = tr('ipaDesktopHelperUnavailable', args: [e.toString()]);
      });
    }
  }

  Future<void> _install() async {
    if (_installing || _refreshingDue || !_consent) return;
    final udid = _selectedUdid;
    final ipaPath = _ipaPathController.text.trim();
    if (udid == null) return;
    if (ipaPath.isEmpty) {
      setState(() {
        _errorText = tr('ipaDesktopHelperIpaPathRequired');
      });
      return;
    }
    final certificatePath = _certificateController.text.trim();
    final profilePath = _profileController.text.trim();
    final password = _passwordController.text;
    final anySigning =
        certificatePath.isNotEmpty ||
        profilePath.isNotEmpty ||
        password.isNotEmpty;
    if (anySigning &&
        (certificatePath.isEmpty || profilePath.isEmpty || password.isEmpty)) {
      setState(() {
        _errorText = tr('ipaDesktopHelperSigningIncomplete');
      });
      return;
    }
    final messenger = ScaffoldMessenger.of(context);
    final navigator = Navigator.of(context);
    setState(() {
      _installing = true;
      _errorText = null;
    });
    try {
      final signing = anySigning
          ? IpaSigningCredentials(
              certificatePath: certificatePath,
              provisioningProfilePath: profilePath,
              certificatePassword: password,
            )
          : null;
      await widget.helper.installIpa(
        udid: udid,
        ipaPath: ipaPath,
        userConfirmed: _consent,
        signing: signing,
      );
      final refreshService = _refreshService;
      if (refreshService != null) {
        try {
          final info = const IpaVersionService().readInfoFromFile(ipaPath);
          await refreshService.recordInstall(
            udid: udid,
            bundleIdentifier: info.bundleIdentifier,
            displayName: info.displayName ?? widget.app.finalName,
            ipaPath: ipaPath,
            usedSigning: anySigning,
            certificatePath: anySigning ? certificatePath : null,
            provisioningProfilePath: anySigning ? profilePath : null,
          );
          await _loadDueRecords();
        } catch (e) {
          AppLogger.debug('Could not record IPA install for refresh: $e');
        }
      }
      _passwordController.clear();
      if (!mounted) return;
      navigator.pop();
      messenger.showSnackBar(
        SnackBar(content: Text(tr('ipaDesktopHelperInstalled'))),
      );
    } catch (e) {
      _passwordController.clear();
      if (!mounted) return;
      setState(() {
        _installing = false;
        _errorText = tr('ipaDesktopHelperFailed', args: [e.toString()]);
      });
    }
  }

  Future<void> _refreshDue() async {
    if (_refreshingDue || _installing || !_consent) return;
    final udid = _selectedUdid;
    final service = _refreshService;
    if (udid == null || service == null) return;
    final certificatePath = _certificateController.text.trim();
    final profilePath = _profileController.text.trim();
    final password = _passwordController.text;
    final anySigning =
        certificatePath.isNotEmpty ||
        profilePath.isNotEmpty ||
        password.isNotEmpty;
    if (anySigning &&
        (certificatePath.isEmpty || profilePath.isEmpty || password.isEmpty)) {
      setState(() {
        _errorText = tr('ipaDesktopHelperSigningIncomplete');
      });
      return;
    }
    final signedDue = _dueRecords.where((record) => record.usedSigning);
    if (signedDue.isNotEmpty && !anySigning) {
      setState(() {
        _errorText = tr('ipaDesktopRefreshNeedsSigning');
      });
      return;
    }
    setState(() {
      _refreshingDue = true;
      _errorText = null;
    });
    try {
      final signing = anySigning
          ? IpaSigningCredentials(
              certificatePath: certificatePath,
              provisioningProfilePath: profilePath,
              certificatePassword: password,
            )
          : null;
      final result = await service.refreshDue(
        udid: udid,
        userConfirmed: _consent,
        signing: signing,
      );
      _passwordController.clear();
      if (!mounted) return;
      await _loadDueRecords();
      if (!mounted) return;
      setState(() {
        _refreshingDue = false;
        if (result.hasFailures) {
          _errorText = tr(
            'ipaDesktopRefreshFailed',
            args: ['${result.refreshedCount}', '${result.failures.length}'],
          );
        }
      });
      if (!result.hasFailures) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              tr('ipaDesktopRefreshDone', args: ['${result.refreshedCount}']),
            ),
          ),
        );
      }
    } catch (e) {
      _passwordController.clear();
      if (!mounted) return;
      setState(() {
        _refreshingDue = false;
        _errorText = tr('ipaDesktopRefreshError', args: [e.toString()]);
      });
    }
  }

  Widget _infoBox(BuildContext context, String text) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacings.md),
      decoration: BoxDecoration(
        color: cs.surfaceContainerHighest,
        borderRadius: BorderRadius.circular(AppRadii.small),
      ),
      child: Text(text, style: theme.textTheme.bodySmall),
    );
  }

  Widget _errorBox(BuildContext context, String text) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    return Container(
      margin: const EdgeInsets.only(top: AppSpacings.sm),
      padding: const EdgeInsets.all(AppSpacings.md),
      decoration: BoxDecoration(
        color: cs.errorContainer,
        borderRadius: BorderRadius.circular(AppRadii.small),
      ),
      child: Text(
        text,
        style: theme.textTheme.bodyMedium?.copyWith(color: cs.onErrorContainer),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final cs = theme.colorScheme;
    final devices = _devices;
    return SafeArea(
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxHeight: MediaQuery.of(context).size.height * 0.9,
        ),
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(
            AppSpacings.lg,
            0,
            AppSpacings.lg,
            AppSpacings.lg,
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            mainAxisSize: MainAxisSize.min,
            children: [
              Row(
                children: [
                  Icon(Icons.computer, color: cs.primary),
                  const SizedBox(width: AppSpacings.sm),
                  Expanded(
                    child: Text(
                      tr('ipaDesktopHelperTitle'),
                      style: theme.textTheme.titleLarge,
                    ),
                  ),
                ],
              ),
              const SizedBox(height: AppSpacings.xs),
              Text(widget.app.finalName, style: theme.textTheme.titleMedium),
              const SizedBox(height: AppSpacings.md),
              if (!NexusPlatform.isDesktop) ...[
                _infoBox(context, tr('ipaDesktopHelperDesktopOnly')),
              ] else ...[
                _infoBox(context, tr('ipaDesktopHelperDescription')),
                const SizedBox(height: AppSpacings.md),
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        tr('ipaDesktopHelperDevices'),
                        style: theme.textTheme.titleMedium,
                      ),
                    ),
                    IconButton(
                      tooltip: tr('ipaDesktopHelperRefreshDevices'),
                      onPressed:
                          _loadingDevices || _installing || _refreshingDue
                          ? null
                          : _loadDevices,
                      icon: const Icon(Icons.refresh),
                    ),
                  ],
                ),
                if (_loadingDevices)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: AppSpacings.md),
                    child: Center(child: CircularProgressIndicator()),
                  )
                else if (devices == null || devices.isEmpty)
                  Text(
                    tr('ipaDesktopHelperNoDevices'),
                    style: theme.textTheme.bodyMedium,
                  )
                else
                  ConnectedCard(
                    color: cs.surfaceContainerHighest,
                    child: Column(
                      children: [
                        for (var i = 0; i < devices.length; i++) ...[
                          if (i > 0) const Divider(height: 1),
                          ListTile(
                            leading: Icon(
                              devices[i].udid == _selectedUdid
                                  ? Icons.radio_button_checked
                                  : Icons.radio_button_unchecked,
                              color: cs.primary,
                            ),
                            title: Text(devices[i].name ?? devices[i].udid),
                            subtitle: Text(
                              '${devices[i].udid} · ${tr(devices[i].connection == IosConnectionType.wifi ? 'ipaDesktopHelperWifi' : 'ipaDesktopHelperUsb')}',
                            ),
                            onTap: _installing || _refreshingDue
                                ? null
                                : () {
                                    setState(() {
                                      _selectedUdid = devices[i].udid;
                                    });
                                    unawaited(_loadDueRecords());
                                  },
                          ),
                        ],
                      ],
                    ),
                  ),
                const SizedBox(height: AppSpacings.md),
                TextField(
                  controller: _ipaPathController,
                  enabled: !_installing,
                  decoration: InputDecoration(
                    labelText: tr('ipaDesktopHelperIpaPath'),
                  ),
                ),
                const SizedBox(height: AppSpacings.md),
                Text(
                  tr('ipaDesktopHelperSigning'),
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(height: AppSpacings.xs),
                _infoBox(context, tr('ipaDesktopHelperCredentialsNote')),
                const SizedBox(height: AppSpacings.sm),
                TextField(
                  controller: _certificateController,
                  enabled: !_installing,
                  decoration: InputDecoration(
                    labelText: tr('ipaDesktopHelperCertificatePath'),
                  ),
                ),
                const SizedBox(height: AppSpacings.sm),
                TextField(
                  controller: _profileController,
                  enabled: !_installing,
                  decoration: InputDecoration(
                    labelText: tr('ipaDesktopHelperProfilePath'),
                  ),
                ),
                const SizedBox(height: AppSpacings.sm),
                TextField(
                  controller: _passwordController,
                  enabled: !_installing,
                  obscureText: true,
                  decoration: InputDecoration(
                    labelText: tr('ipaDesktopHelperPassword'),
                  ),
                ),
                const SizedBox(height: AppSpacings.sm),
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _consent,
                  onChanged: _installing
                      ? null
                      : (value) {
                          setState(() {
                            _consent = value ?? false;
                          });
                        },
                  title: Text(tr('ipaDesktopHelperConsent')),
                ),
                if (_errorText != null) _errorBox(context, _errorText!),
                const SizedBox(height: AppSpacings.sm),
                FilledButton.icon(
                  onPressed:
                      _installing ||
                          _refreshingDue ||
                          !_consent ||
                          _selectedUdid == null ||
                          devices == null ||
                          devices.isEmpty
                      ? null
                      : _install,
                  icon: _installing
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.install_mobile),
                  label: Text(tr('ipaDesktopHelperInstall')),
                ),
                if (_dueRecords.isNotEmpty) ...[
                  const SizedBox(height: AppSpacings.md),
                  Text(
                    tr('ipaDesktopRefreshTitle'),
                    style: theme.textTheme.titleSmall,
                  ),
                  const SizedBox(height: AppSpacings.xs),
                  Text(
                    tr('ipaDesktopRefreshDue', args: ['${_dueRecords.length}']),
                    style: theme.textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                  for (final record in _dueRecords.take(6))
                    Padding(
                      padding: const EdgeInsets.only(top: AppSpacings.xs),
                      child: Text(
                        '• ${record.displayName ?? record.bundleIdentifier}',
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  const SizedBox(height: AppSpacings.sm),
                  OutlinedButton.icon(
                    key: const ValueKey('ipaDesktopRefreshDueButton'),
                    onPressed:
                        _refreshingDue ||
                            _installing ||
                            !_consent ||
                            _selectedUdid == null
                        ? null
                        : _refreshDue,
                    icon: _refreshingDue
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : const Icon(Icons.refresh),
                    label: Text(tr('ipaDesktopRefreshButton')),
                  ),
                ],
              ],
              if (!NexusPlatform.isDesktop && _errorText != null)
                _errorBox(context, _errorText!),
            ],
          ),
        ),
      ),
    );
  }
}

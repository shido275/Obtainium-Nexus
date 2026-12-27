import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/nexus/app_manager/app_manager_common.dart';
import 'package:obtainium/nexus/app_manager/system_app.dart';
import 'package:obtainium/nexus/app_manager/system_apps_service.dart';
import 'package:obtainium/nexus/app_manager/windows_actions.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/theme.dart';
import 'package:provider/provider.dart';

const String systemAppsAutoInstallConsentKey = 'systemAppsAutoInstallConsent';
const String systemAppsLinksFileName = 'nexus_app_manager_links.json';
const String systemAppsPortableFileName = 'nexus_portable_apps.json';

class SystemAppsPickedFile {
  final String path;
  final String name;

  const SystemAppsPickedFile(this.path, this.name);
}

typedef SystemAppsFilePicker =
    Future<SystemAppsPickedFile?> Function(List<String> allowedExtensions);
typedef SystemAppsDirectoryPicker = Future<String?> Function();

enum _SystemAppsTab { tracked, system }

class SystemAppsPage extends StatefulWidget {
  const SystemAppsPage({
    super.key,
    this.service,
    this.osOverride,
    this.linkService,
    this.portableStore,
    this.portableInspector,
    this.storageDirectoryProvider,
    this.pickFile,
    this.pickDirectory,
  });

  final SystemAppsService? service;
  final NexusOs? osOverride;
  final TrackedAppLinkService? linkService;
  final PortableAppStore? portableStore;
  final PortableFolderInspector? portableInspector;
  final Future<Directory> Function()? storageDirectoryProvider;
  final SystemAppsFilePicker? pickFile;
  final SystemAppsDirectoryPicker? pickDirectory;

  @override
  State<SystemAppsPage> createState() => _SystemAppsPageState();
}

class _SystemAppsPageState extends State<SystemAppsPage> {
  final TextEditingController _searchController = TextEditingController();
  final TextEditingController _wingetController = TextEditingController();
  late final NexusOs _os;
  SystemAppsService? _service;
  late TrackedAppLinkService _links;
  late PortableAppStore _portable;
  late PortableFolderInspector _portableInspector;
  Future<Directory>? _storageDirFuture;
  List<SystemApp> _systemApps = [];
  List<SystemAppsUpdate> _updates = [];
  final Set<String> _selectedUpdateIds = {};
  _SystemAppsTab _tab = _SystemAppsTab.system;
  SystemAppSortField _sortField = SystemAppSortField.name;
  bool _sortDescending = false;
  bool _loadingApps = false;
  bool _checkingUpdates = false;
  bool _updatesChecked = false;
  bool _busy = false;
  bool _autoInstallConsented = false;
  String? _errorText;
  String? _statusText;

  @override
  void initState() {
    super.initState();
    _os = widget.osOverride ?? NexusPlatform.os;
    _service = isSystemAppsSupportedOs(_os)
        ? (widget.service ?? createSystemAppsService(_os))
        : null;
    _links = widget.linkService ?? TrackedAppLinkService();
    _portable = widget.portableStore ?? PortableAppStore();
    _portableInspector = widget.portableInspector ?? PortableFolderInspector();
    if (_service != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) unawaited(_initialize());
      });
    }
  }

  @override
  void dispose() {
    _searchController.dispose();
    _wingetController.dispose();
    super.dispose();
  }

  Future<void> _initialize() async {
    await _loadStoredState();
    if (!mounted) return;
    final prefs = context.read<SettingsProvider>().prefs;
    _autoInstallConsented =
        prefs?.getBool(systemAppsAutoInstallConsentKey) ?? false;
    await _refreshApps();
  }

  Future<Directory> _storageDir() {
    return _storageDirFuture ??= () async {
      final dir = await (widget.storageDirectoryProvider ?? getAppStorageDir)();
      if (!await dir.exists()) await dir.create(recursive: true);
      return dir;
    }();
  }

  Future<void> _loadStoredState() async {
    final loadLinks = widget.linkService == null;
    final loadPortable = widget.portableStore == null;
    if (!loadLinks && !loadPortable) return;
    try {
      final dir = await _storageDir();
      final separator = Platform.pathSeparator;
      if (loadLinks) {
        final file = File('${dir.path}$separator$systemAppsLinksFileName');
        if (await file.exists()) await _links.loadFromFile(file);
      }
      if (loadPortable) {
        final file = File('${dir.path}$separator$systemAppsPortableFileName');
        if (await file.exists()) await _portable.loadFromFile(file);
      }
    } catch (e) {
      AppLogger.warn('Could not load system app manager state: $e');
      if (mounted) {
        setState(() {
          _errorText = tr('systemAppsStateLoadFailed', args: [_errorDetail(e)]);
        });
      }
    }
  }

  Future<void> _persistLinks() async {
    if (widget.linkService != null) return;
    try {
      final dir = await _storageDir();
      await _links.saveToFile(
        File('${dir.path}${Platform.pathSeparator}$systemAppsLinksFileName'),
      );
    } catch (e) {
      AppLogger.warn('Could not save desktop app links: $e');
      if (mounted) {
        setState(() {
          _errorText = tr('systemAppsStateSaveFailed', args: [_errorDetail(e)]);
        });
      }
    }
  }

  Future<void> _persistPortable() async {
    if (widget.portableStore != null) return;
    try {
      final dir = await _storageDir();
      await _portable.saveToFile(
        File('${dir.path}${Platform.pathSeparator}$systemAppsPortableFileName'),
      );
    } catch (e) {
      AppLogger.warn('Could not save portable app entries: $e');
      if (mounted) {
        setState(() {
          _errorText = tr('systemAppsStateSaveFailed', args: [_errorDetail(e)]);
        });
      }
    }
  }

  String _errorDetail(Object error) {
    if (error is AppManagerException) return error.message;
    return error.toString();
  }

  Future<void> _refreshApps() async {
    final service = _service;
    if (service == null || _loadingApps) return;
    if (mounted) {
      setState(() {
        _loadingApps = true;
        _errorText = null;
      });
    }
    try {
      final installed = await service.listInstalledApps();
      if (!mounted) return;
      setState(() {
        _systemApps = [
          ...installed.where(
            (app) => app.source != SystemAppSource.portableFolder,
          ),
          ..._portable.apps.map(_portableAsSystemApp),
        ];
        _loadingApps = false;
      });
    } catch (e) {
      AppLogger.warn('Could not list installed system apps: $e');
      if (!mounted) return;
      setState(() {
        _loadingApps = false;
        _errorText = tr('systemAppsLoadFailed', args: [_errorDetail(e)]);
      });
    }
  }

  Future<bool> _runAction({
    required Future<void> Function() action,
    String? successMessage,
    bool refresh = true,
  }) async {
    if (_busy) return false;
    setState(() {
      _busy = true;
      _errorText = null;
      _statusText = null;
    });
    var succeeded = false;
    try {
      await action();
      succeeded = true;
      if (!mounted) return succeeded;
      setState(() {
        _statusText = successMessage;
      });
      if (refresh) await _refreshApps();
    } catch (e) {
      AppLogger.warn('System app action failed: $e');
      if (!mounted) return succeeded;
      setState(() {
        _errorText = tr('systemAppsOperationFailed', args: [_errorDetail(e)]);
      });
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
        });
      }
    }
    return succeeded;
  }

  Future<void> _launch(SystemApp app) async {
    final service = _service;
    if (service == null) return;
    await _runAction(action: () => service.launch(app), refresh: false);
  }

  Future<void> _uninstall(SystemApp app) async {
    final service = _service;
    if (service == null || _busy) return;
    final AppManagerPlan plan;
    try {
      plan = service.planUninstall(app);
    } catch (e) {
      setState(() {
        _errorText = tr('systemAppsOperationFailed', args: [_errorDetail(e)]);
      });
      return;
    }
    final leftovers = plan.leftoverPaths;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) {
        final cs = Theme.of(ctx).colorScheme;
        final textTheme = Theme.of(ctx).textTheme;
        return AlertDialog(
          title: Text(tr('systemAppsUninstallConfirmTitle', args: [app.name])),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(
                      _os == NexusOs.macos
                          ? 'systemAppsUninstallConfirmBodyMac'
                          : 'systemAppsUninstallConfirmBodyWindows',
                      args: [app.name],
                    ),
                  ),
                  if (leftovers.isNotEmpty) ...[
                    const SizedBox(height: AppSpacings.md),
                    Text(
                      tr('systemAppsLeftoverFiles'),
                      style: textTheme.titleSmall,
                    ),
                    const SizedBox(height: AppSpacings.xs),
                    Text(
                      tr(
                        'systemAppsLeftoverFilesHelp',
                        args: [leftovers.length.toString()],
                      ),
                    ),
                    const SizedBox(height: AppSpacings.xs),
                    for (final path in leftovers.take(12))
                      Padding(
                        padding: const EdgeInsets.only(top: 2),
                        child: Text('• $path', style: textTheme.bodySmall),
                      ),
                    if (leftovers.length > 12)
                      Text(
                        tr(
                          'systemAppsMoreItems',
                          args: [(leftovers.length - 12).toString()],
                        ),
                        style: textTheme.bodySmall,
                      ),
                    const SizedBox(height: AppSpacings.xs),
                    Text(
                      tr('systemAppsLeftoverSeparateConfirmation'),
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('cancel')),
            ),
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(true),
              child: Text(tr('systemAppsUninstall')),
            ),
          ],
        );
      },
    );
    if (confirmed != true || !mounted) return;
    final removed = await _runAction(
      action: () => service.uninstall(app, confirmed: true),
      successMessage: tr('systemAppsUninstalled', args: [app.name]),
    );
    if (!removed || _os != NexusOs.macos || leftovers.isEmpty || !mounted) {
      return;
    }
    final removeLeftovers = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('systemAppsRemoveLeftoversTitle')),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('systemAppsRemoveLeftoversBody')),
                const SizedBox(height: AppSpacings.sm),
                for (final path in leftovers.take(12))
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '• $path',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ),
                if (leftovers.length > 12)
                  Text(
                    tr(
                      'systemAppsMoreItems',
                      args: [(leftovers.length - 12).toString()],
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr('systemAppsKeepLeftovers')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('systemAppsMoveLeftoversToTrash')),
          ),
        ],
      ),
    );
    if (removeLeftovers != true || !mounted) return;
    await _runAction(
      action: () => service.trashLeftovers(leftovers, confirmed: true),
      successMessage: tr('systemAppsLeftoversTrashed'),
      refresh: false,
    );
  }

  Future<void> _checkUpdates() async {
    final service = _service;
    if (service == null || _busy || _checkingUpdates) return;
    setState(() {
      _checkingUpdates = true;
      _errorText = null;
      _statusText = null;
    });
    try {
      final updates = await service.checkUpdates();
      if (!mounted) return;
      setState(() {
        _updates = updates;
        _selectedUpdateIds.clear();
        _updatesChecked = true;
        _statusText = updates.isEmpty
            ? tr('systemAppsNoUpdatesFound')
            : tr('systemAppsUpdatesFound', args: [updates.length.toString()]);
      });
    } catch (e) {
      AppLogger.warn('System app update check failed: $e');
      if (!mounted) return;
      setState(() {
        _errorText = tr('systemAppsUpdateCheckFailed', args: [_errorDetail(e)]);
      });
    } finally {
      if (mounted) {
        setState(() {
          _checkingUpdates = false;
        });
      }
    }
  }

  void _toggleUpdateSelection(String id, bool? selected) {
    setState(() {
      if (selected == true) {
        _selectedUpdateIds.add(id);
      } else {
        _selectedUpdateIds.remove(id);
      }
    });
  }

  Future<void> _confirmAndUpdate(List<SystemAppsUpdate> updates) async {
    final service = _service;
    if (service == null || _busy || updates.isEmpty) return;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(
          tr('systemAppsUpdateConfirmTitle', args: [updates.length.toString()]),
        ),
        content: SizedBox(
          width: double.maxFinite,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('systemAppsUpdateConfirmBody')),
                const SizedBox(height: AppSpacings.sm),
                for (final update in updates)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(
                      '• ${update.name}${update.availableVersion == null ? '' : ' → ${update.availableVersion}'}',
                      style: Theme.of(ctx).textTheme.bodySmall,
                    ),
                  ),
              ],
            ),
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('systemAppsUpdateConfirmAction')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    final ids = updates.map((update) => update.id).toSet();
    final succeeded = await _runAction(
      action: () => service.updateAll(updates, confirmed: true),
      successMessage: tr(
        'systemAppsUpdatedCount',
        args: [updates.length.toString()],
      ),
    );
    if (succeeded && mounted) {
      setState(() {
        _updates = _updates
            .where((update) => !ids.contains(update.id))
            .toList();
        _selectedUpdateIds.removeAll(ids);
      });
    }
  }

  void _toggleAutoInstallConsent(bool value) {
    unawaited(
      context.read<SettingsProvider>().prefs?.setBool(
            systemAppsAutoInstallConsentKey,
            value,
          ) ??
          Future<void>.value(),
    );
    setState(() {
      _autoInstallConsented = value;
    });
  }

  SystemApp _portableAsSystemApp(PortableApp app) => SystemApp(
    id: app.id,
    name: app.name,
    sizeBytes: app.sizeBytes,
    installLocation: app.folderPath,
    source: SystemAppSource.portableFolder,
    launchTarget: app.executablePath,
  );

  Future<SystemAppsPickedFile?> _defaultPickFile(
    List<String> allowedExtensions,
  ) async {
    final picked = await FilePicker.pickFile(
      dialogTitle: tr('systemAppsInstallFile'),
      type: FileType.custom,
      allowedExtensions: allowedExtensions,
    );
    final path = picked?.path;
    if (picked == null || path == null || path.isEmpty) return null;
    return SystemAppsPickedFile(path, picked.name);
  }

  Future<String?> _defaultPickDirectory() async {
    final path = await FilePicker.getDirectoryPath(
      dialogTitle: tr('systemAppsTrackPortableFolder'),
    );
    if (path == null || path.trim().isEmpty) return null;
    return path;
  }

  Future<void> _pickAndInstallFile() async {
    final service = _service;
    if (service == null || _busy || _loadingApps) return;
    final extensions = _os == NexusOs.windows
        ? const ['exe', 'msi', 'msix', 'appx', 'msixbundle', 'appxbundle']
        : const ['dmg', 'pkg', 'zip'];
    final SystemAppsPickedFile? picked;
    try {
      picked = await (widget.pickFile ?? _defaultPickFile)(extensions);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = tr('systemAppsOperationFailed', args: [_errorDetail(e)]);
        });
      }
      return;
    }
    if (picked == null || !mounted) return;
    final pickedFile = picked;
    final SystemInstallPreview preview;
    try {
      preview = await service.previewInstall(pickedFile.path);
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = tr('systemAppsOperationFailed', args: [_errorDetail(e)]);
        });
      }
      return;
    }
    if (!mounted) return;
    var acknowledged = !preview.quarantineDetected;
    var removeQuarantine = false;
    final cs = Theme.of(context).colorScheme;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(
            tr('systemAppsInstallConfirmTitle', args: [pickedFile.name]),
          ),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    tr(
                      _os == NexusOs.windows
                          ? 'systemAppsInstallFileWindowsWarning'
                          : 'systemAppsInstallFileMacWarning',
                      args: [pickedFile.name],
                    ),
                  ),
                  if (preview.quarantineDetected) ...[
                    const SizedBox(height: AppSpacings.md),
                    Text(
                      tr('systemAppsQuarantineWarning'),
                      style: TextStyle(
                        color: cs.error,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: AppSpacings.xs),
                    Text(tr('systemAppsQuarantineWarningDetail')),
                    const SizedBox(height: AppSpacings.xs),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: acknowledged,
                      onChanged: (value) => setDialogState(() {
                        acknowledged = value == true;
                      }),
                      title: Text(tr('systemAppsQuarantineAcknowledge')),
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      controlAffinity: ListTileControlAffinity.leading,
                      value: removeQuarantine,
                      onChanged: (value) => setDialogState(() {
                        removeQuarantine = value == true;
                      }),
                      title: Text(tr('systemAppsRemoveQuarantine')),
                      subtitle: Text(tr('systemAppsRemoveQuarantineHelp')),
                    ),
                  ],
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: Text(tr('cancel')),
            ),
            FilledButton(
              onPressed: acknowledged
                  ? () => Navigator.of(ctx).pop(true)
                  : null,
              child: Text(tr('systemAppsInstallContinue')),
            ),
          ],
        ),
      ),
    );
    if (confirmed != true || !mounted) return;
    await _runAction(
      action: () => service.installFile(
        pickedFile.path,
        confirmed: true,
        acknowledgeQuarantine: acknowledged,
        removeQuarantineAttribute: removeQuarantine,
      ),
      successMessage: tr('systemAppsInstallStarted'),
    );
  }

  Future<void> _promptWingetInstall() async {
    final service = _service;
    if (service == null || _busy) return;
    _wingetController.clear();
    String? validationError;
    final wingetId = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: Text(tr('systemAppsInstallWinget')),
          content: SizedBox(
            width: double.maxFinite,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('systemAppsWingetInstallNote')),
                const SizedBox(height: AppSpacings.md),
                TextField(
                  controller: _wingetController,
                  autofocus: true,
                  decoration: InputDecoration(
                    labelText: tr('systemAppsWingetId'),
                    hintText: tr('systemAppsWingetIdHint'),
                    errorText: validationError,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('cancel')),
            ),
            FilledButton(
              onPressed: () {
                final value = _wingetController.text.trim();
                if (!isValidWingetId(value)) {
                  setDialogState(() {
                    validationError = tr('systemAppsInvalidWingetId');
                  });
                  return;
                }
                Navigator.of(ctx).pop(value);
              },
              child: Text(tr('install')),
            ),
          ],
        ),
      ),
    );
    if (wingetId == null || !mounted) return;
    await _runAction(
      action: () => service.installWinget(wingetId, confirmed: true),
      successMessage: tr('systemAppsInstallStarted'),
    );
  }

  Future<void> _trackPortableFolder() async {
    final service = _service;
    if (service == null || _busy) return;
    final String? folderPath;
    try {
      folderPath = await (widget.pickDirectory ?? _defaultPickDirectory)();
    } catch (e) {
      if (mounted) {
        setState(() {
          _errorText = tr('systemAppsOperationFailed', args: [_errorDetail(e)]);
        });
      }
      return;
    }
    if (folderPath == null || !mounted) return;
    final PortableFolderInfo info;
    try {
      info = service.inspectPortableFolder(folderPath);
    } catch (e) {
      setState(() {
        _errorText = tr('systemAppsOperationFailed', args: [_errorDetail(e)]);
      });
      return;
    }
    final nameController = TextEditingController(text: _basename(folderPath));
    final name = await showDialog<String>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('systemAppsTrackPortableFolder')),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                tr(
                  'systemAppsPortableFolderSummary',
                  args: [
                    _formatBytes(info.sizeBytes),
                    info.executableCandidates.isEmpty
                        ? tr('none')
                        : info.executableCandidates.first,
                  ],
                ),
              ),
              const SizedBox(height: AppSpacings.md),
              TextField(
                controller: nameController,
                autofocus: true,
                decoration: InputDecoration(labelText: tr('systemAppsName')),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(nameController.text.trim()),
            child: Text(tr('save')),
          ),
        ],
      ),
    );
    nameController.dispose();
    if (name == null || name.isEmpty || !mounted) return;
    try {
      _portable.track(
        name: name,
        folderPath: folderPath,
        inspector: _portableInspector,
      );
    } catch (e) {
      setState(() {
        _errorText = tr('systemAppsOperationFailed', args: [_errorDetail(e)]);
      });
      return;
    }
    await _persistPortable();
    if (!mounted) return;
    setState(() {
      _statusText = tr('systemAppsPortableTracked', args: [name]);
      _errorText = null;
    });
    await _refreshApps();
  }

  Future<void> _untrackPortable(PortableApp app) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('systemAppsUntrackPortable')),
        content: Text(tr('systemAppsUntrackPortableConfirm', args: [app.name])),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr('cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(tr('remove')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    _portable.untrack(app.id);
    await _persistPortable();
    if (!mounted) return;
    setState(() {
      _statusText = tr('systemAppsUntrackedPortable', args: [app.name]);
      _errorText = null;
    });
    await _refreshApps();
  }

  Future<void> _pickSystemCopyForTracked(App tracked) async {
    if (_service == null || _busy) return;
    if (_systemApps.isEmpty) await _refreshApps();
    if (!mounted) return;
    final candidates = sortSystemApps(
      _systemApps.where((app) => app.source != SystemAppSource.portableFolder),
    );
    final selected = await showDialog<SystemApp>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(tr('systemAppsLinkTrackedAppTitle', args: [tracked.name])),
        content: SizedBox(
          width: double.maxFinite,
          child: candidates.isEmpty
              ? Text(tr('systemAppsNoAppsFound'))
              : SizedBox(
                  height: 360,
                  child: ListView(
                    shrinkWrap: true,
                    children: [
                      for (final app in candidates)
                        ListTile(
                          title: Text(app.name),
                          subtitle: Text(_appSubtitle(app)),
                          onTap: () => Navigator.of(ctx).pop(app),
                        ),
                    ],
                  ),
                ),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(),
            child: Text(tr('cancel')),
          ),
        ],
      ),
    );
    if (selected == null || !mounted) return;
    _links.link(tracked.id, selected.id, platform: _os.name);
    await _persistLinks();
    if (mounted) setState(() {});
  }

  Future<void> _unlinkTracked(String trackedAppId) async {
    if (!_links.unlink(trackedAppId)) return;
    await _persistLinks();
    if (mounted) setState(() {});
  }

  Future<void> _showDetails(SystemApp app) async {
    final portable = _portable.byId(app.id);
    await showDialog<void>(
      context: context,
      builder: (ctx) {
        final theme = Theme.of(ctx);
        final entries = <MapEntry<String, String>>[
          MapEntry(tr('systemAppsIdentifier'), app.id),
          MapEntry(
            tr('systemAppsVersion'),
            app.version?.trim().isNotEmpty == true
                ? app.version!
                : tr('unknown'),
          ),
          MapEntry(
            tr('systemAppsPublisher'),
            app.publisher?.trim().isNotEmpty == true
                ? app.publisher!
                : tr('unknown'),
          ),
          MapEntry(tr('source'), _sourceLabel(app.source)),
          MapEntry(tr('systemAppsSize'), _formatBytes(app.sizeBytes)),
          MapEntry(tr('systemAppsInstallDate'), _formatDate(app.installDate)),
          MapEntry(
            tr('systemAppsInstallLocation'),
            app.installLocation?.trim().isNotEmpty == true
                ? app.installLocation!
                : tr('unknown'),
          ),
          MapEntry(
            tr('systemAppsIconPath'),
            app.iconPath?.trim().isNotEmpty == true
                ? app.iconPath!
                : tr('none'),
          ),
          for (final entry in app.metadata.entries)
            if (entry.key != 'executablePath' && entry.key != 'bundlePath')
              MapEntry(entry.key, entry.value),
          if (portable != null)
            MapEntry(tr('systemAppsPortableFolder'), portable.folderPath),
          if (app.launchTarget != null && app.launchTarget!.isNotEmpty)
            MapEntry(tr('systemAppsLaunchTarget'), app.launchTarget!),
        ];
        final isPortable = app.source == SystemAppSource.portableFolder;
        return AlertDialog(
          title: Text(app.name),
          content: SizedBox(
            width: double.maxFinite,
            child: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  for (final entry in entries)
                    Padding(
                      padding: const EdgeInsets.only(bottom: AppSpacings.sm),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          SizedBox(
                            width: 130,
                            child: Text(
                              entry.key,
                              style: theme.textTheme.bodySmall?.copyWith(
                                color: theme.colorScheme.onSurfaceVariant,
                              ),
                            ),
                          ),
                          Expanded(
                            child: SelectableText(
                              entry.value,
                              style: theme.textTheme.bodyMedium,
                            ),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('close')),
            ),
            TextButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                unawaited(_launch(app));
              },
              child: Text(tr('systemAppsLaunch')),
            ),
            FilledButton(
              onPressed: () {
                Navigator.of(ctx).pop();
                if (isPortable) {
                  final entry = _portable.byId(app.id);
                  if (entry != null) unawaited(_untrackPortable(entry));
                } else {
                  unawaited(_uninstall(app));
                }
              },
              child: Text(
                isPortable
                    ? tr('systemAppsUntrackPortable')
                    : tr('systemAppsUninstall'),
              ),
            ),
          ],
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final supported = isSystemAppsSupportedOs(_os);
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: CustomScrollView(
        slivers: [
          CustomAppBar(title: tr('systemApps')),
          SliverPadding(
            padding: AppPaddings.page.copyWith(
              top: AppSpacings.lg,
              bottom: AppSpacings.xxl,
            ),
            sliver: SliverToBoxAdapter(
              child: supported
                  ? _buildBody(context)
                  : _buildUnsupportedNotice(context),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: MediaQuery.paddingOf(context).bottom),
          ),
        ],
      ),
    );
  }

  Widget _buildUnsupportedNotice(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.info_outline, color: cs.primary),
          const SizedBox(width: AppSpacings.md),
          Expanded(child: Text(tr('systemAppsUnsupportedPlatform'))),
        ],
      ),
    );
  }

  Widget _emptyCard(BuildContext context, String text) {
    return ConnectedCard(
      color: Theme.of(context).colorScheme.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Text(text),
    );
  }

  Widget _buildBody(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final trackedCount = context.watch<AppsProvider>().apps.length;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.sectionGap,
      children: [
        if (_errorText != null)
          ConnectedCard(
            color: cs.errorContainer,
            padding: AppPaddings.cardInner,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Icon(Icons.error_outline, color: cs.onErrorContainer),
                const SizedBox(width: AppSpacings.sm),
                Expanded(
                  child: Text(
                    _errorText!,
                    style: TextStyle(color: cs.onErrorContainer),
                  ),
                ),
              ],
            ),
          ),
        if (_statusText != null)
          ConnectedCard(
            color: cs.secondaryContainer,
            padding: AppPaddings.cardInner,
            child: Text(
              _statusText!,
              style: TextStyle(color: cs.onSecondaryContainer),
            ),
          ),
        SegmentedButton<_SystemAppsTab>(
          showSelectedIcon: false,
          segments: [
            ButtonSegment(
              value: _SystemAppsTab.tracked,
              icon: const Icon(Icons.track_changes_outlined),
              label: Text(
                tr('systemAppsTabTracked', args: [trackedCount.toString()]),
              ),
            ),
            ButtonSegment(
              value: _SystemAppsTab.system,
              icon: Icon(
                _os == NexusOs.macos
                    ? Icons.laptop_mac
                    : Icons.desktop_windows_outlined,
              ),
              label: Text(
                tr(
                  'systemAppsTabSystem',
                  args: [_systemApps.length.toString()],
                ),
              ),
            ),
          ],
          selected: {_tab},
          onSelectionChanged: (selection) {
            setState(() {
              _tab = selection.first;
            });
          },
        ),
        if (_tab == _SystemAppsTab.tracked)
          _buildTrackedSection(context)
        else
          _buildSystemSection(context),
      ],
    );
  }

  Widget _buildTrackedSection(BuildContext context) {
    final appsProvider = context.watch<AppsProvider>();
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final tracked = appsProvider.apps.values.map((entry) => entry.app).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
    if (tracked.isEmpty) {
      return _emptyCard(context, tr('systemAppsNoTrackedApps'));
    }
    final desktopApps = _systemApps
        .where((app) => app.source != SystemAppSource.portableFolder)
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.sm,
      children: [
        Text(
          tr('systemAppsTrackedHelp'),
          style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacings.connectedGap,
          children: [
            for (final app in tracked)
              _buildTrackedAppCard(context, app, desktopApps),
          ],
        ),
      ],
    );
  }

  Widget _buildTrackedAppCard(
    BuildContext context,
    App tracked,
    List<SystemApp> desktopApps,
  ) {
    final cs = Theme.of(context).colorScheme;
    final link = _links.linkForTracked(tracked.id);
    final comparison = _links.compareOne(
      tracked.id,
      tracked.latestVersion,
      desktopApps,
    );
    final linkedSystem = comparison.systemApp;
    final lines = <String>[
      tr('systemAppsTrackedLatestVersion', args: [tracked.latestVersion]),
      if (link != null && linkedSystem != null)
        tr(
          'systemAppsLinkedComparison',
          args: [
            linkedSystem.name,
            linkedSystem.version?.trim().isNotEmpty == true
                ? linkedSystem.version!
                : tr('unknown'),
            _linkedStateLabel(comparison.state),
          ],
        ),
      if (link != null && linkedSystem == null)
        tr('systemAppsLinkedMissing', args: [link.systemAppId]),
    ];
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      child: ListTile(
        contentPadding: AppPaddings.rowHorizontal,
        title: Text(tracked.name),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [for (final line in lines) Text(line)],
        ),
        trailing: link == null
            ? OutlinedButton(
                onPressed: _busy
                    ? null
                    : () => _pickSystemCopyForTracked(tracked),
                child: Text(tr('systemAppsLinkTrackedApp')),
              )
            : TextButton(
                onPressed: _busy ? null : () => _unlinkTracked(tracked.id),
                child: Text(tr('systemAppsUnlink')),
              ),
      ),
    );
  }

  Widget _buildSystemSection(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final filtered = sortSystemApps(
      SystemAppSearch.filter(_systemApps, _searchController.text),
      field: _sortField,
      descending: _sortDescending,
    );
    final selectedUpdates = _updates
        .where((update) => _selectedUpdateIds.contains(update.id))
        .toList();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.lg,
      children: [
        Wrap(
          spacing: AppSpacings.sm,
          runSpacing: AppSpacings.sm,
          children: [
            OutlinedButton.icon(
              onPressed: _busy || _loadingApps ? null : _refreshApps,
              icon: _loadingApps
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.refresh),
              label: Text(tr('refresh')),
            ),
            OutlinedButton.icon(
              onPressed: _busy || _checkingUpdates || _loadingApps
                  ? null
                  : _checkUpdates,
              icon: _checkingUpdates
                  ? const SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.system_update_alt),
              label: Text(tr('systemAppsCheckUpdates')),
            ),
            OutlinedButton.icon(
              onPressed: _busy || _loadingApps ? null : _pickAndInstallFile,
              icon: const Icon(Icons.download_outlined),
              label: Text(tr('systemAppsInstallFile')),
            ),
            if (_os == NexusOs.windows)
              OutlinedButton.icon(
                onPressed: _busy ? null : _promptWingetInstall,
                icon: const Icon(Icons.inventory_2_outlined),
                label: Text(tr('systemAppsInstallWinget')),
              ),
            if (_os == NexusOs.windows)
              OutlinedButton.icon(
                onPressed: _busy ? null : _trackPortableFolder,
                icon: const Icon(Icons.create_new_folder_outlined),
                label: Text(tr('systemAppsTrackPortableFolder')),
              ),
          ],
        ),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          child: ToggleTile(
            label: tr('systemAppsAutoInstallConsent'),
            value: _autoInstallConsented,
            subtitle: Text(tr('systemAppsAutoInstallConsentHelp')),
            onChanged: _busy ? null : _toggleAutoInstallConsent,
          ),
        ),
        if (_updates.isNotEmpty)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              Text(
                tr(
                  'systemAppsUpdatesAvailable',
                  args: [_updates.length.toString()],
                ),
                style: textTheme.titleMedium,
              ),
              for (final update in _updates)
                ConnectedCard(
                  color: cs.surfaceContainerHighest,
                  child: ListTile(
                    contentPadding: AppPaddings.rowHorizontal,
                    leading: Checkbox(
                      value: _selectedUpdateIds.contains(update.id),
                      onChanged: _busy
                          ? null
                          : (value) => _toggleUpdateSelection(update.id, value),
                    ),
                    title: Text(update.name),
                    subtitle: Text(
                      tr(
                        'systemAppsUpdateFromTo',
                        args: [
                          update.installedVersion ?? tr('unknown'),
                          update.availableVersion ?? tr('unknown'),
                          _updateSourceLabel(update.source),
                        ],
                      ),
                    ),
                    trailing: FilledButton.tonal(
                      onPressed: _busy
                          ? null
                          : () => _confirmAndUpdate([update]),
                      child: Text(tr('update')),
                    ),
                  ),
                ),
              Wrap(
                spacing: AppSpacings.sm,
                runSpacing: AppSpacings.sm,
                children: [
                  FilledButton.tonalIcon(
                    onPressed: _busy || selectedUpdates.isEmpty
                        ? null
                        : () => _confirmAndUpdate(selectedUpdates),
                    icon: const Icon(Icons.update),
                    label: Text(
                      tr(
                        'systemAppsUpdateSelected',
                        args: [selectedUpdates.length.toString()],
                      ),
                    ),
                  ),
                  FilledButton.icon(
                    onPressed: _busy ? null : () => _confirmAndUpdate(_updates),
                    icon: const Icon(Icons.system_update_alt),
                    label: Text(tr('systemAppsUpdateAll')),
                  ),
                ],
              ),
            ],
          )
        else if (_updatesChecked && !_checkingUpdates)
          Text(
            tr('systemAppsNoUpdatesFound'),
            style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        _buildSearchAndSort(context),
        if (_loadingApps && _systemApps.isEmpty)
          const Padding(
            padding: EdgeInsets.symmetric(vertical: AppSpacings.xxl),
            child: Center(child: CircularProgressIndicator()),
          )
        else if (_systemApps.isEmpty)
          _emptyCard(context, tr('systemAppsNoAppsFound'))
        else if (filtered.isEmpty)
          _emptyCard(context, tr('systemAppsNoSearchResults'))
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.connectedGap,
            children: [
              for (final app in filtered) _buildSystemAppTile(context, app),
            ],
          ),
      ],
    );
  }

  Widget _buildSearchAndSort(BuildContext context) {
    final searchField = TextField(
      controller: _searchController,
      onChanged: (_) => setState(() {}),
      decoration: InputDecoration(
        labelText: tr('search'),
        prefixIcon: const Icon(Icons.search),
        suffixIcon: _searchController.text.isEmpty
            ? null
            : IconButton(
                icon: const Icon(Icons.clear),
                tooltip: tr('systemAppsClearSearch'),
                onPressed: () {
                  _searchController.clear();
                  setState(() {});
                },
              ),
      ),
    );
    final sortField = TvDropdownMenu<SystemAppSortField>(
      expandedInsets: EdgeInsets.zero,
      label: Text(tr('systemAppsSortBy')),
      initialSelection: _sortField,
      dropdownMenuEntries: [
        DropdownMenuEntry(
          value: SystemAppSortField.name,
          label: tr('systemAppsSortName'),
        ),
        DropdownMenuEntry(
          value: SystemAppSortField.version,
          label: tr('systemAppsSortVersion'),
        ),
        DropdownMenuEntry(
          value: SystemAppSortField.publisher,
          label: tr('systemAppsSortPublisher'),
        ),
        DropdownMenuEntry(
          value: SystemAppSortField.size,
          label: tr('systemAppsSortSize'),
        ),
        DropdownMenuEntry(
          value: SystemAppSortField.installDate,
          label: tr('systemAppsSortInstallDate'),
        ),
        DropdownMenuEntry(
          value: SystemAppSortField.source,
          label: tr('systemAppsSortSource'),
        ),
      ],
      onSelected: (value) {
        if (value != null) {
          setState(() {
            _sortField = value;
          });
        }
      },
    );
    final directionButton = IconButton(
      tooltip: _sortDescending
          ? tr('systemAppsSortAscending')
          : tr('systemAppsSortDescending'),
      icon: Icon(_sortDescending ? Icons.arrow_downward : Icons.arrow_upward),
      onPressed: () {
        setState(() {
          _sortDescending = !_sortDescending;
        });
      },
    );
    return LayoutBuilder(
      builder: (context, constraints) {
        if (constraints.maxWidth >= 620) {
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: searchField),
              const SizedBox(width: AppSpacings.sm),
              SizedBox(width: 220, child: sortField),
              directionButton,
            ],
          );
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacings.sm,
          children: [
            searchField,
            Row(
              children: [
                Expanded(child: sortField),
                directionButton,
              ],
            ),
          ],
        );
      },
    );
  }

  Widget _buildSystemAppTile(BuildContext context, SystemApp app) {
    final cs = Theme.of(context).colorScheme;
    final portableEntry = _portable.byId(app.id);
    final isPortable = app.source == SystemAppSource.portableFolder;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      child: ListTile(
        contentPadding: AppPaddings.rowHorizontal,
        leading: Icon(_sourceIcon(app.source), color: cs.primary),
        title: Text(app.name),
        subtitle: Text(_appSubtitle(app)),
        onTap: () => _showDetails(app),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.play_arrow_rounded),
              tooltip: tr('systemAppsLaunch'),
              onPressed: _busy ? null : () => _launch(app),
            ),
            if (isPortable)
              IconButton(
                icon: const Icon(Icons.close_rounded),
                tooltip: tr('systemAppsUntrackPortable'),
                onPressed: _busy || portableEntry == null
                    ? null
                    : () => _untrackPortable(portableEntry),
              )
            else
              IconButton(
                icon: const Icon(Icons.delete_outline),
                tooltip: tr('systemAppsUninstall'),
                onPressed: _busy ? null : () => _uninstall(app),
              ),
          ],
        ),
      ),
    );
  }

  String _appSubtitle(SystemApp app) {
    final parts = <String>[
      tr(
        'systemAppsVersionValue',
        args: [
          app.version?.trim().isNotEmpty == true ? app.version! : tr('unknown'),
        ],
      ),
      _sourceLabel(app.source),
    ];
    if (app.publisher?.trim().isNotEmpty == true) {
      parts.add(app.publisher!.trim());
    }
    if (app.sizeBytes != null) parts.add(_formatBytes(app.sizeBytes));
    return parts.join(' · ');
  }

  String _sourceLabel(SystemAppSource source) => switch (source) {
    SystemAppSource.windowsRegistry => tr('systemAppsSourceWindowsRegistry'),
    SystemAppSource.windowsMsix => tr('systemAppsSourceMicrosoftStore'),
    SystemAppSource.winget => tr('systemAppsSourceWinget'),
    SystemAppSource.macosApplication => tr('systemAppsSourceApplications'),
    SystemAppSource.homebrewCask => tr('systemAppsSourceHomebrewCask'),
    SystemAppSource.homebrewFormula => tr('systemAppsSourceHomebrewFormula'),
    SystemAppSource.macAppStore => tr('systemAppsSourceMacAppStore'),
    SystemAppSource.portableFolder => tr('systemAppsSourcePortableFolder'),
  };

  String _updateSourceLabel(DesktopUpdateSource source) => switch (source) {
    DesktopUpdateSource.winget => tr('systemAppsSourceWinget'),
    DesktopUpdateSource.brewCask => tr('systemAppsSourceHomebrewCask'),
    DesktopUpdateSource.brewFormula => tr('systemAppsSourceHomebrewFormula'),
    DesktopUpdateSource.macAppStore => tr('systemAppsSourceMacAppStore'),
  };

  String _linkedStateLabel(LinkedVersionState state) => switch (state) {
    LinkedVersionState.noSystemApp => tr('systemAppsNoSystemCopy'),
    LinkedVersionState.unknown => tr('systemAppsVersionUnknown'),
    LinkedVersionState.equal => tr('systemAppsVersionEqual'),
    LinkedVersionState.systemNewer => tr('systemAppsVersionSystemNewer'),
    LinkedVersionState.trackedNewer => tr('systemAppsVersionTrackedNewer'),
  };

  IconData _sourceIcon(SystemAppSource source) => switch (source) {
    SystemAppSource.windowsRegistry => Icons.settings_applications_outlined,
    SystemAppSource.windowsMsix => Icons.shopping_bag_outlined,
    SystemAppSource.winget => Icons.inventory_2_outlined,
    SystemAppSource.macosApplication => Icons.apps,
    SystemAppSource.homebrewCask ||
    SystemAppSource.homebrewFormula => Icons.science_outlined,
    SystemAppSource.macAppStore => Icons.storefront_outlined,
    SystemAppSource.portableFolder => Icons.folder_outlined,
  };

  String _formatBytes(int? bytes) {
    if (bytes == null || bytes < 0) return tr('unknown');
    const units = ['B', 'KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    final text = unit == 0
        ? value.toStringAsFixed(0)
        : value.toStringAsFixed(value >= 100 ? 0 : 1);
    return '$text ${units[unit]}';
  }

  String _formatDate(DateTime? date) {
    if (date == null) return tr('unknown');
    final local = date.toLocal();
    String two(int value) => value.toString().padLeft(2, '0');
    return '${local.year}-${two(local.month)}-${two(local.day)}';
  }

  String _basename(String path) {
    final normalized = path.replaceAll('\\', '/');
    final trimmed = normalized.endsWith('/')
        ? normalized.substring(0, normalized.length - 1)
        : normalized;
    final index = trimmed.lastIndexOf('/');
    return index >= 0 ? trimmed.substring(index + 1) : trimmed;
  }
}

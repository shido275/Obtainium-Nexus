import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/app_manager/app_manager_common.dart';
import 'package:obtainium/nexus/app_manager/macos_inventory.dart';
import 'package:obtainium/nexus/app_manager/system_app.dart';

String? macFileExtension(String path) {
  final name = macBaseName(path).toLowerCase();
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(dot) : null;
}

String escapeAppleScriptString(String value) =>
    value.replaceAll('\\', '\\\\').replaceAll('"', '\\"');

class MacQuarantineInfo {
  final bool present;
  final String? value;

  const MacQuarantineInfo({required this.present, this.value});
}

class MacInstallPlan {
  final String filePath;
  final List<AppManagerCommand> commands;
  final String description;
  final bool quarantineDetected;
  final bool requiresQuarantineAcknowledgement;
  final AppManagerCommand? quarantineRemovalCommand;
  final List<String> warnings;

  const MacInstallPlan({
    required this.filePath,
    required this.commands,
    required this.description,
    this.quarantineDetected = false,
    this.requiresQuarantineAcknowledgement = false,
    this.quarantineRemovalCommand,
    this.warnings = const [],
  });
}

String? parseHdiutilMountPoint(String output) {
  final trimmed = output.trim();
  if (trimmed.isEmpty) return null;
  dynamic parsed;
  try {
    parsed = parseXmlPlist(trimmed);
  } catch (e) {
    AppLogger.warn('Could not parse hdiutil output: $e');
    return null;
  }
  if (parsed is! Map) return null;
  final entities = parsed['system-entities'];
  if (entities is! List) return null;
  for (final entity in entities) {
    if (entity is! Map) continue;
    final mountPoint = entity['mount-point'];
    if (mountPoint is String && mountPoint.trim().isNotEmpty) {
      return mountPoint.trim();
    }
  }
  return null;
}

class MacOsAppManager {
  final AppManagerProcessRunner _runner;
  final MacFileSystem fileSystem;
  final String brewExecutable;
  final String masExecutable;
  final MacOsInventoryReader _inventory;

  factory MacOsAppManager({
    AppManagerProcessRunner? runner,
    MacFileSystem? fileSystem,
    String brewExecutable = 'brew',
    String masExecutable = 'mas',
    MacOsInventoryReader? inventory,
  }) {
    final resolvedRunner = runner ?? defaultAppManagerProcessRunner;
    final resolvedFileSystem = fileSystem ?? IoMacFileSystem();
    return MacOsAppManager._(
      resolvedRunner,
      resolvedFileSystem,
      brewExecutable,
      masExecutable,
      inventory ??
          MacOsInventoryReader(
            runner: resolvedRunner,
            fileSystem: resolvedFileSystem,
            brewExecutable: brewExecutable,
            masExecutable: masExecutable,
          ),
    );
  }

  MacOsAppManager._(
    this._runner,
    this.fileSystem,
    this.brewExecutable,
    this.masExecutable,
    this._inventory,
  );

  Future<AppManagerOperationResult> _executeCommands(
    List<AppManagerCommand> commands,
  ) async {
    final results = <AppManagerProcessResult>[];
    for (final command in commands) {
      final result = await _runner(command);
      results.add(result);
      if (result.exitCode != 0) {
        throw AppManagerException(
          code: AppManagerErrorCode.commandFailed,
          message:
              'Command failed with exit code ${result.exitCode}: ${command.executable}',
          command: command,
          exitCode: result.exitCode,
          stderr: result.stderr,
        );
      }
    }
    return AppManagerOperationResult(commands: commands, results: results);
  }

  AppManagerCommand launchCommand(SystemApp app) {
    final bundlePath =
        app.metadata['bundlePath'] ?? app.installLocation ?? app.launchTarget;
    if (bundlePath != null && bundlePath.trim().isNotEmpty) {
      validateAbsolutePath(bundlePath, 'app path');
      return AppManagerCommand('open', [bundlePath]);
    }
    final bundleId = app.metadata['bundleId'];
    if (bundleId != null && bundleId.trim().isNotEmpty) {
      return AppManagerCommand('open', ['-b', validateBundleId(bundleId)]);
    }
    throw AppManagerException(
      code: AppManagerErrorCode.unsupportedAction,
      message: 'Launch is not available for "${app.name}".',
    );
  }

  Future<AppManagerOperationResult> launch(SystemApp app) =>
      _executeCommands([launchCommand(app)]);

  AppManagerCommand _finderTrashCommand(String path) {
    validateAbsolutePath(path, 'file path');
    final script =
        'tell application "Finder" to delete POSIX file "${escapeAppleScriptString(path)}"';
    return AppManagerCommand('osascript', ['-e', script]);
  }

  String _stripPrefix(String id, String prefix) =>
      id.startsWith(prefix) ? id.substring(prefix.length) : id;

  AppManagerPlan planUninstall(SystemApp app) {
    final scanner = MacLeftoverScanner(fileSystem);
    switch (app.source) {
      case SystemAppSource.macosApplication:
        final path =
            app.metadata['bundlePath'] ??
            app.installLocation ??
            app.launchTarget;
        if (path == null) {
          throw AppManagerException(
            code: AppManagerErrorCode.invalidInput,
            message: 'No app bundle path is available for "${app.name}".',
          );
        }
        validateAbsolutePath(path, 'app bundle path');
        final leftovers = scanner.findLeftovers(
          bundleId: app.metadata['bundleId'],
          appName: app.name,
        );
        return AppManagerPlan(
          commands: [_finderTrashCommand(path)],
          description:
              'Move "${app.name}" to the Trash. Leftover support files are listed separately and are removed only with a second confirmation.',
          leftoverPaths: leftovers,
        );
      case SystemAppSource.homebrewCask:
        final token = validateBrewToken(
          app.metadata['token'] ?? _stripPrefix(app.id, 'brew-cask:'),
        );
        final leftovers = scanner.findLeftovers(appName: app.name);
        return AppManagerPlan(
          commands: [
            AppManagerCommand(brewExecutable, ['uninstall', '--cask', token]),
          ],
          description: 'Uninstall the Homebrew cask "$token".',
          leftoverPaths: leftovers,
        );
      case SystemAppSource.homebrewFormula:
        final token = validateBrewToken(
          app.metadata['token'] ?? _stripPrefix(app.id, 'brew-formula:'),
        );
        return AppManagerPlan(
          commands: [
            AppManagerCommand(brewExecutable, ['uninstall', token]),
          ],
          description: 'Uninstall the Homebrew formula "$token".',
        );
      case SystemAppSource.macAppStore:
        throw const AppManagerException(
          code: AppManagerErrorCode.unsupportedAction,
          message:
              'App Store apps cannot be removed with mas. Remove them in Launchpad or Finder instead.',
        );
      default:
        throw AppManagerException(
          code: AppManagerErrorCode.unsupportedAction,
          message: 'Uninstall is not available for "${app.name}".',
        );
    }
  }

  Future<AppManagerOperationResult> uninstall(
    SystemApp app, {
    required bool confirmed,
    bool deleteLeftovers = false,
  }) {
    ensureConsent(confirmed, 'uninstalling "${app.name}"');
    final plan = planUninstall(app);
    final commands = <AppManagerCommand>[...plan.commands];
    if (deleteLeftovers) {
      for (final leftover in plan.leftoverPaths) {
        commands.add(_finderTrashCommand(leftover));
      }
    }
    return _executeCommands(commands);
  }

  Future<AppManagerOperationResult> trashLeftovers(
    List<String> paths, {
    required bool confirmed,
  }) {
    ensureConsent(confirmed, 'moving leftover files to the Trash');
    if (paths.isEmpty) {
      return Future.value(
        const AppManagerOperationResult(commands: [], results: []),
      );
    }
    return _executeCommands([
      for (final path in paths) _finderTrashCommand(path),
    ]);
  }

  Future<List<MacUpdateInfo>> checkUpdates() => _inventory.readUpdates();

  AppManagerCommand _updateCommand(MacUpdateInfo info) {
    return switch (info.source) {
      DesktopUpdateSource.brewCask => AppManagerCommand(brewExecutable, [
        'upgrade',
        '--cask',
        validateBrewToken(info.id),
      ]),
      DesktopUpdateSource.brewFormula => AppManagerCommand(brewExecutable, [
        'upgrade',
        validateBrewToken(info.id),
      ]),
      DesktopUpdateSource.macAppStore => AppManagerCommand(masExecutable, [
        'upgrade',
        validateMasId(info.id),
      ]),
      DesktopUpdateSource.winget => throw const AppManagerException(
        code: AppManagerErrorCode.unsupportedAction,
        message: 'winget updates are not supported on macOS.',
      ),
    };
  }

  Future<AppManagerOperationResult> update(
    MacUpdateInfo info, {
    required bool confirmed,
  }) {
    final command = _updateCommand(info);
    ensureConsent(confirmed, 'updating "${info.name}"');
    return _executeCommands([command]);
  }

  Future<AppManagerOperationResult> batchUpdate(
    Iterable<MacUpdateInfo> updates, {
    required bool confirmed,
    bool scheduled = false,
    bool autoInstallConsented = false,
  }) {
    final list = updates.toList();
    if (list.isEmpty) {
      return Future.value(
        const AppManagerOperationResult(commands: [], results: []),
      );
    }
    final commands = [for (final update in list) _updateCommand(update)];
    ensureConsent(confirmed, 'updating apps');
    if (scheduled && !autoInstallConsented) {
      throw const AppManagerException(
        code: AppManagerErrorCode.consentRequired,
        message: 'Automatic updates require explicit consent in settings.',
      );
    }
    return _executeCommands(commands);
  }

  Future<MacQuarantineInfo> inspectQuarantine(String filePath) async {
    validateAbsolutePath(filePath, 'installer path');
    try {
      final result = await _runner(
        AppManagerCommand('xattr', ['-p', 'com.apple.quarantine', filePath]),
      );
      if (result.exitCode == 0) {
        final value = result.stdout.trim();
        return MacQuarantineInfo(
          present: true,
          value: value.isEmpty ? null : value,
        );
      }
    } catch (e) {
      AppLogger.warn('Could not read quarantine attribute: $e');
    }
    return const MacQuarantineInfo(present: false, value: null);
  }

  MacInstallPlan buildInstallPlan(
    String filePath, {
    bool quarantineDetected = false,
    String destinationDirectory = '/Applications',
  }) {
    validateAbsolutePath(filePath, 'installer path');
    validateAbsolutePath(destinationDirectory, 'destination folder');
    final extension = macFileExtension(filePath);
    final List<AppManagerCommand> commands;
    final String description;
    switch (extension) {
      case '.pkg':
        commands = [
          AppManagerCommand('open', [filePath]),
        ];
        description =
            'Open the installer package. The macOS Installer asks for an administrator password and confirmation.';
        break;
      case '.zip':
        commands = [
          AppManagerCommand('ditto', [
            '-x',
            '-k',
            filePath,
            destinationDirectory,
          ]),
        ];
        description =
            'Extract the archive into $destinationDirectory. Only continue for archives you trust.';
        break;
      case '.dmg':
        throw const AppManagerException(
          code: AppManagerErrorCode.invalidInput,
          message: 'Disk images are installed with installDmg.',
        );
      default:
        throw AppManagerException(
          code: AppManagerErrorCode.unsupportedAction,
          message: 'Unsupported installer file type: ${extension ?? 'none'}.',
        );
    }
    final warnings = <String>[
      if (quarantineDetected)
        'This file has the macOS quarantine flag. Gatekeeper may warn you because it was downloaded from the internet.',
    ];
    return MacInstallPlan(
      filePath: filePath,
      commands: commands,
      description: description,
      quarantineDetected: quarantineDetected,
      requiresQuarantineAcknowledgement: quarantineDetected,
      quarantineRemovalCommand: quarantineDetected
          ? AppManagerCommand('xattr', ['-d', 'com.apple.quarantine', filePath])
          : null,
      warnings: List.unmodifiable(warnings),
    );
  }

  List<String> _findAppBundles(String directory) {
    final apps = <String>[];
    for (final path in fileSystem.listDirectory(directory)) {
      if (!path.toLowerCase().endsWith('.app')) continue;
      if (!fileSystem.isDirectory(path)) continue;
      apps.add(path);
    }
    apps.sort();
    return apps;
  }

  Future<AppManagerOperationResult> installDmg(
    String dmgPath, {
    required bool confirmed,
    String destinationDirectory = '/Applications',
    bool overwrite = false,
    bool acknowledgeQuarantine = false,
    bool removeQuarantineAttribute = false,
  }) async {
    ensureConsent(confirmed, 'installing a disk image');
    validateAbsolutePath(dmgPath, 'disk image path');
    validateAbsolutePath(destinationDirectory, 'destination folder');
    if (macFileExtension(dmgPath) != '.dmg') {
      throw AppManagerException(
        code: AppManagerErrorCode.invalidInput,
        message: 'Not a .dmg file: $dmgPath',
      );
    }
    if (!fileSystem.exists(dmgPath)) {
      throw AppManagerException(
        code: AppManagerErrorCode.notFound,
        message: 'Installer file not found: $dmgPath',
      );
    }
    final quarantine = await inspectQuarantine(dmgPath);
    if (quarantine.present && !acknowledgeQuarantine) {
      throw const AppManagerException(
        code: AppManagerErrorCode.consentRequired,
        message:
            'This disk image has the macOS quarantine flag. Confirm the Gatekeeper warning before installing.',
      );
    }
    final commands = <AppManagerCommand>[];
    final results = <AppManagerProcessResult>[];
    if (quarantine.present && removeQuarantineAttribute) {
      final remove = AppManagerCommand('xattr', [
        '-d',
        'com.apple.quarantine',
        dmgPath,
      ]);
      final result = await _runner(remove);
      commands.add(remove);
      results.add(result);
      if (result.exitCode != 0) {
        throw AppManagerException(
          code: AppManagerErrorCode.commandFailed,
          message:
              'Could not remove the quarantine attribute (exit code ${result.exitCode}).',
          command: remove,
          exitCode: result.exitCode,
          stderr: result.stderr,
        );
      }
    }
    final attach = AppManagerCommand('hdiutil', [
      'attach',
      '-nobrowse',
      '-noautoopen',
      '-plist',
      dmgPath,
    ]);
    final attachResult = await _runner(attach);
    commands.add(attach);
    results.add(attachResult);
    if (attachResult.exitCode != 0) {
      throw AppManagerException(
        code: AppManagerErrorCode.commandFailed,
        message:
            'Could not mount the disk image (exit code ${attachResult.exitCode}).',
        command: attach,
        exitCode: attachResult.exitCode,
        stderr: attachResult.stderr,
      );
    }
    final mountPoint = parseHdiutilMountPoint(attachResult.stdout);
    if (mountPoint == null) {
      throw const AppManagerException(
        code: AppManagerErrorCode.commandFailed,
        message: 'Could not find the mounted volume in hdiutil output.',
      );
    }
    try {
      final appBundles = _findAppBundles(mountPoint);
      if (appBundles.isEmpty) {
        throw const AppManagerException(
          code: AppManagerErrorCode.notFound,
          message: 'No app bundle was found in the disk image.',
        );
      }
      final sourceApp = appBundles.first;
      final appName = macBaseName(sourceApp);
      final destinationPath = macJoin(destinationDirectory, appName);
      if (fileSystem.exists(destinationPath) && !overwrite) {
        throw AppManagerException(
          code: AppManagerErrorCode.invalidInput,
          message:
              '"$appName" already exists in $destinationDirectory. Enable overwrite to replace it.',
        );
      }
      final copy = AppManagerCommand('ditto', [sourceApp, destinationPath]);
      final copyResult = await _runner(copy);
      commands.add(copy);
      results.add(copyResult);
      if (copyResult.exitCode != 0) {
        throw AppManagerException(
          code: AppManagerErrorCode.commandFailed,
          message:
              'Could not copy "$appName" to $destinationDirectory (exit code ${copyResult.exitCode}).',
          command: copy,
          exitCode: copyResult.exitCode,
          stderr: copyResult.stderr,
        );
      }
    } finally {
      final detach = AppManagerCommand('hdiutil', ['detach', mountPoint]);
      try {
        final detachResult = await _runner(detach);
        commands.add(detach);
        results.add(detachResult);
        if (detachResult.exitCode != 0) {
          AppLogger.warn(
            'Could not detach disk image at $mountPoint (exit code ${detachResult.exitCode})',
          );
        }
      } catch (e) {
        AppLogger.warn('Could not detach disk image at $mountPoint: $e');
      }
    }
    return AppManagerOperationResult(commands: commands, results: results);
  }

  Future<AppManagerOperationResult> installFile(
    String filePath, {
    required bool confirmed,
    String destinationDirectory = '/Applications',
    bool acknowledgeQuarantine = false,
    bool removeQuarantineAttribute = false,
  }) async {
    if (macFileExtension(filePath) == '.dmg') {
      return installDmg(
        filePath,
        confirmed: confirmed,
        destinationDirectory: destinationDirectory,
        acknowledgeQuarantine: acknowledgeQuarantine,
        removeQuarantineAttribute: removeQuarantineAttribute,
      );
    }
    ensureConsent(confirmed, 'installing a file');
    validateAbsolutePath(filePath, 'installer path');
    validateAbsolutePath(destinationDirectory, 'destination folder');
    if (!fileSystem.exists(filePath)) {
      throw AppManagerException(
        code: AppManagerErrorCode.notFound,
        message: 'Installer file not found: $filePath',
      );
    }
    final quarantine = await inspectQuarantine(filePath);
    if (quarantine.present && !acknowledgeQuarantine) {
      throw const AppManagerException(
        code: AppManagerErrorCode.consentRequired,
        message:
            'This file has the macOS quarantine flag. Confirm the Gatekeeper warning before installing.',
      );
    }
    final plan = buildInstallPlan(
      filePath,
      quarantineDetected: quarantine.present,
      destinationDirectory: destinationDirectory,
    );
    final commands = <AppManagerCommand>[
      if (quarantine.present && removeQuarantineAttribute)
        AppManagerCommand('xattr', ['-d', 'com.apple.quarantine', filePath]),
      ...plan.commands,
    ];
    return _executeCommands(commands);
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/app_manager/app_manager_common.dart';
import 'package:obtainium/nexus/app_manager/system_app.dart';
import 'package:obtainium/nexus/app_manager/windows_inventory.dart';

class ParsedWindowsCommand {
  final String executable;
  final List<String> arguments;

  const ParsedWindowsCommand(this.executable, this.arguments);
}

String windowsBaseName(String path) {
  final slash = path.lastIndexOf('/');
  final backslash = path.lastIndexOf('\\');
  final index = slash > backslash ? slash : backslash;
  return index >= 0 ? path.substring(index + 1) : path;
}

List<String> tokenizeWindowsCommandLine(String input) {
  final tokens = <String>[];
  final current = StringBuffer();
  var inQuotes = false;
  var hasToken = false;
  for (final rune in input.runes) {
    final ch = String.fromCharCode(rune);
    if (ch == '"') {
      inQuotes = !inQuotes;
      hasToken = true;
      continue;
    }
    if (!inQuotes && (ch == ' ' || ch == '\t' || ch == '\n' || ch == '\r')) {
      if (hasToken) {
        tokens.add(current.toString());
        current.clear();
        hasToken = false;
      }
      continue;
    }
    current.write(ch);
    hasToken = true;
  }
  if (hasToken) tokens.add(current.toString());
  return tokens;
}

ParsedWindowsCommand? parseWindowsUninstallString(String? raw) {
  if (raw == null) return null;
  final commandLine = raw.trim();
  if (commandLine.isEmpty) return null;
  String executable;
  String rest;
  if (commandLine.startsWith('"')) {
    final close = commandLine.indexOf('"', 1);
    if (close < 0) return null;
    executable = commandLine.substring(1, close).trim();
    rest = commandLine.substring(close + 1).trim();
  } else {
    final exeMatch = RegExp(
      r'\.exe(?=\s|$)',
      caseSensitive: false,
    ).firstMatch(commandLine);
    if (exeMatch != null) {
      executable = commandLine.substring(0, exeMatch.end).trim();
      rest = commandLine.substring(exeMatch.end).trim();
    } else {
      final tokens = tokenizeWindowsCommandLine(commandLine);
      if (tokens.isEmpty) return null;
      return ParsedWindowsCommand(tokens.first, tokens.skip(1).toList());
    }
  }
  if (executable.isEmpty) return null;
  return ParsedWindowsCommand(
    executable,
    rest.isEmpty ? const [] : tokenizeWindowsCommandLine(rest),
  );
}

String? fileExtensionOf(String path) {
  final name = windowsBaseName(path).toLowerCase();
  final dot = name.lastIndexOf('.');
  return dot > 0 ? name.substring(dot) : null;
}

class WindowsAppManager {
  final AppManagerProcessRunner _runner;
  final WindowsInventoryReader _inventory;
  final String powershellExecutable;
  final String wingetExecutable;
  final bool Function(String path) _fileExists;

  factory WindowsAppManager({
    AppManagerProcessRunner? runner,
    WindowsInventoryReader? inventory,
    String powershellExecutable = 'powershell.exe',
    String wingetExecutable = 'winget',
    bool Function(String path)? fileExists,
  }) {
    final resolvedRunner = runner ?? defaultAppManagerProcessRunner;
    return WindowsAppManager._(
      resolvedRunner,
      inventory ??
          WindowsInventoryReader(
            runner: resolvedRunner,
            powershellExecutable: powershellExecutable,
          ),
      powershellExecutable,
      wingetExecutable,
      fileExists ?? ((path) => File(path).existsSync()),
    );
  }

  WindowsAppManager._(
    this._runner,
    this._inventory,
    this.powershellExecutable,
    this.wingetExecutable,
    this._fileExists,
  );

  AppManagerCommand wingetListCommand() => AppManagerCommand(wingetExecutable, [
    'list',
    '--include-unknown',
    '--accept-source-agreements',
    '--disable-interactivity',
  ]);

  AppManagerCommand wingetUpgradeCheckCommand() =>
      AppManagerCommand(wingetExecutable, [
        'upgrade',
        '--include-unknown',
        '--accept-source-agreements',
        '--disable-interactivity',
      ]);

  AppManagerCommand wingetInstallCommand(String wingetId) =>
      AppManagerCommand(wingetExecutable, [
        'install',
        '--id',
        validateWingetId(wingetId),
        '--exact',
        '--accept-source-agreements',
        '--accept-package-agreements',
      ]);

  AppManagerCommand wingetUninstallCommand(String wingetId) =>
      AppManagerCommand(wingetExecutable, [
        'uninstall',
        '--id',
        validateWingetId(wingetId),
        '--exact',
        '--accept-source-agreements',
      ]);

  AppManagerCommand wingetUpgradeCommand(String wingetId) =>
      AppManagerCommand(wingetExecutable, [
        'upgrade',
        '--id',
        validateWingetId(wingetId),
        '--exact',
        '--accept-source-agreements',
        '--accept-package-agreements',
      ]);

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

  Future<List<SystemApp>> listInstalledApps() async {
    final apps = await _inventory.listInstalledApps();
    var wingetApps = const <WingetListedApp>[];
    try {
      final result = await _runner(wingetListCommand());
      if (result.exitCode == 0) {
        wingetApps = parseWingetInstalledApps(result.stdout);
      } else {
        AppLogger.warn('winget list failed with exit code ${result.exitCode}');
      }
    } catch (e) {
      AppLogger.warn('winget list failed: $e');
    }
    return mergeWingetApps(apps, wingetApps);
  }

  static List<SystemApp> mergeWingetApps(
    Iterable<SystemApp> installed,
    Iterable<WingetListedApp> wingetApps,
  ) {
    final result = <SystemApp>[...installed];
    final byName = <String, WingetListedApp>{};
    for (final app in wingetApps) {
      if (!isValidWingetId(app.id)) continue;
      byName.putIfAbsent(app.name.toLowerCase(), () => app);
    }
    final matchedIds = <String>{};
    for (var i = 0; i < result.length; i++) {
      final app = result[i];
      final match = byName[app.name.toLowerCase()];
      if (match == null || matchedIds.contains(match.id)) continue;
      final metadata = <String, String>{
        ...app.metadata,
        'wingetId': match.id,
        if (match.version != null) 'wingetVersion': match.version!,
        if (match.availableVersion != null)
          'wingetAvailableVersion': match.availableVersion!,
        if (match.source != null) 'wingetSource': match.source!,
      };
      result[i] = app.copyWith(metadata: Map.unmodifiable(metadata));
      matchedIds.add(match.id);
    }
    for (final app in wingetApps) {
      if (!isValidWingetId(app.id) || matchedIds.contains(app.id)) continue;
      result.add(
        SystemApp(
          id: 'winget:${app.id}',
          name: app.name,
          version: app.version,
          source: SystemAppSource.winget,
          metadata: Map.unmodifiable({
            'wingetId': app.id,
            if (app.availableVersion != null)
              'wingetAvailableVersion': app.availableVersion!,
            if (app.source != null) 'wingetSource': app.source!,
          }),
        ),
      );
      matchedIds.add(app.id);
    }
    return deduplicateSystemApps(result);
  }

  Future<List<WingetUpdateInfo>> checkUpdates() async {
    final result = await _runner(wingetUpgradeCheckCommand());
    final updates = parseWingetUpgradeRows(result.stdout);
    if (updates.isNotEmpty) return updates;
    if (result.exitCode != 0) {
      final combined = '${result.stdout}\n${result.stderr}'.toLowerCase();
      final noUpdates =
          combined.contains('no installed package') ||
          combined.contains('no applicable upgrade') ||
          combined.contains('no updates') ||
          combined.contains('0 package');
      if (!noUpdates) {
        throw AppManagerException(
          code: AppManagerErrorCode.commandFailed,
          message:
              'winget upgrade check failed with exit code ${result.exitCode}.',
          command: wingetUpgradeCheckCommand(),
          exitCode: result.exitCode,
          stderr: result.stderr,
        );
      }
    }
    return const [];
  }

  AppManagerCommand launchCommand(SystemApp app) {
    final target = app.launchTarget ?? app.metadata['executablePath'];
    if (target != null && target.trim().isNotEmpty) {
      validateAbsolutePath(target, 'launch target');
      final script = 'Start-Process -FilePath ${psQuote(target)}';
      return AppManagerCommand(powershellExecutable, [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        script,
      ]);
    }
    if (app.source == SystemAppSource.windowsMsix) {
      final family = app.metadata['packageFamilyName'];
      final primaryAppId = app.metadata['primaryAppId'];
      if (family != null && primaryAppId != null) {
        validateNoControlCharacters(family, 'package family name');
        validateNoControlCharacters(primaryAppId, 'package application ID');
        return AppManagerCommand('explorer.exe', [
          'shell:AppsFolder\\$family!$primaryAppId',
        ]);
      }
    }
    throw AppManagerException(
      code: AppManagerErrorCode.unsupportedAction,
      message: 'Launch is not available for "${app.name}".',
    );
  }

  Future<AppManagerOperationResult> launch(SystemApp app) =>
      _executeCommands([launchCommand(app)]);

  AppManagerCommand? _officialUninstallCommand(SystemApp app) {
    final raw = app.uninstallCommand;
    if (raw == null) return null;
    final parsed = parseWindowsUninstallString(raw);
    if (parsed == null) return null;
    validateNoControlCharacters(parsed.executable, 'uninstaller');
    for (final argument in parsed.arguments) {
      validateNoControlCharacters(argument, 'uninstaller argument');
    }
    final base = windowsBaseName(parsed.executable).toLowerCase();
    if (base == 'msiexec.exe' || base == 'msiexec') {
      final mapped = <String>[];
      for (final argument in parsed.arguments) {
        final match = RegExp(r'^/[iI](.*)$').firstMatch(argument);
        mapped.add(match != null ? '/x${match.group(1)}' : argument);
      }
      return AppManagerCommand('msiexec.exe', mapped);
    }
    if (parsed.executable.contains('\\') || parsed.executable.contains('/')) {
      validateAbsolutePath(parsed.executable, 'uninstaller path');
      if (!_fileExists(parsed.executable)) {
        throw AppManagerException(
          code: AppManagerErrorCode.notFound,
          message: 'Uninstaller not found: ${parsed.executable}',
        );
      }
    }
    return AppManagerCommand(parsed.executable, parsed.arguments);
  }

  AppManagerPlan planUninstall(SystemApp app) {
    if (app.source == SystemAppSource.windowsMsix) {
      final packageName =
          app.metadata['packageFullName'] ?? app.metadata['packageFamilyName'];
      if (packageName == null) {
        throw AppManagerException(
          code: AppManagerErrorCode.unsupportedAction,
          message: 'No package name is available for "${app.name}".',
        );
      }
      validateNoControlCharacters(packageName, 'package name');
      final script =
          'Get-AppxPackage -PackageFullName ${psQuote(packageName)} | Remove-AppxPackage';
      return AppManagerPlan(
        commands: [
          AppManagerCommand(powershellExecutable, [
            '-NoProfile',
            '-NonInteractive',
            '-Command',
            script,
          ]),
        ],
        description:
            'Uninstall "${app.name}" for the current Windows user. Apps that use it may close.',
      );
    }
    final wingetId = app.metadata['wingetId'];
    try {
      final official = _officialUninstallCommand(app);
      if (official != null) {
        return AppManagerPlan(
          commands: [official],
          description:
              'Run the uninstaller for "${app.name}". Windows may show a UAC prompt.',
        );
      }
    } on AppManagerException catch (e) {
      if (e.code != AppManagerErrorCode.notFound ||
          wingetId == null ||
          !isValidWingetId(wingetId)) {
        rethrow;
      }
    }
    if (wingetId != null && isValidWingetId(wingetId)) {
      return AppManagerPlan(
        commands: [wingetUninstallCommand(wingetId)],
        description: 'Uninstall "${app.name}" with winget.',
      );
    }
    throw AppManagerException(
      code: AppManagerErrorCode.notFound,
      message: 'No uninstall command is available for "${app.name}".',
    );
  }

  Future<AppManagerOperationResult> uninstall(
    SystemApp app, {
    required bool confirmed,
  }) {
    ensureConsent(confirmed, 'uninstalling "${app.name}"');
    final plan = planUninstall(app);
    return _executeCommands(plan.commands);
  }

  Future<AppManagerOperationResult> installFromFile(
    String filePath, {
    required bool confirmed,
  }) async {
    ensureConsent(confirmed, 'installing a file');
    validateAbsolutePath(filePath, 'installer path');
    if (!_fileExists(filePath)) {
      throw AppManagerException(
        code: AppManagerErrorCode.notFound,
        message: 'Installer file not found: $filePath',
      );
    }
    final extension = fileExtensionOf(filePath);
    final command = switch (extension) {
      '.msi' => AppManagerCommand('msiexec.exe', ['/i', filePath]),
      '.msix' ||
      '.appx' ||
      '.msixbundle' ||
      '.appxbundle' => AppManagerCommand(powershellExecutable, [
        '-NoProfile',
        '-NonInteractive',
        '-Command',
        'Add-AppxPackage -Path ${psQuote(filePath)}',
      ]),
      '.exe' => AppManagerCommand(filePath, const [], detached: true),
      _ => throw AppManagerException(
        code: AppManagerErrorCode.unsupportedAction,
        message: 'Unsupported installer file type: ${extension ?? 'none'}.',
      ),
    };
    return _executeCommands([command]);
  }

  Future<AppManagerOperationResult> installFromWinget(
    String wingetId, {
    required bool confirmed,
  }) {
    final command = wingetInstallCommand(wingetId);
    ensureConsent(confirmed, 'installing "${command.arguments[2]}"');
    return _executeCommands([command]);
  }

  Future<AppManagerOperationResult> batchUpdate(
    Iterable<WingetUpdateInfo> updates, {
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
    ensureConsent(confirmed, 'updating apps');
    if (scheduled && !autoInstallConsented) {
      throw const AppManagerException(
        code: AppManagerErrorCode.consentRequired,
        message: 'Automatic updates require explicit consent in settings.',
      );
    }
    final commands = [
      for (final update in list) wingetUpgradeCommand(update.id),
    ];
    return _executeCommands(commands);
  }
}

class PortableFileEntry {
  final String relativePath;
  final int sizeBytes;

  const PortableFileEntry(this.relativePath, this.sizeBytes);
}

typedef PortableDirectoryLister =
    List<PortableFileEntry> Function(String folderPath);

String joinPortablePath(String folderPath, String relativePath) {
  final separator =
      folderPath.contains('\\') || RegExp(r'^[A-Za-z]:').hasMatch(folderPath)
      ? '\\'
      : '/';
  final base = folderPath.replaceFirst(RegExp(r'[\\/]+$'), '');
  final normalizedRelative = relativePath.replaceAll(
    RegExp(r'[\\/]+'),
    separator,
  );
  return '$base$separator$normalizedRelative';
}

class PortableFolderInfo {
  final int sizeBytes;
  final String? executablePath;
  final List<String> executableCandidates;

  const PortableFolderInfo({
    required this.sizeBytes,
    required this.executablePath,
    required this.executableCandidates,
  });
}

class PortableFolderInspector {
  final PortableDirectoryLister _list;
  final bool Function(String folderPath) _directoryExists;

  factory PortableFolderInspector({
    PortableDirectoryLister? list,
    bool Function(String folderPath)? directoryExists,
  }) {
    return PortableFolderInspector._(
      list ?? _listDirectoryWithIo,
      directoryExists ?? ((path) => Directory(path).existsSync()),
    );
  }

  PortableFolderInspector._(this._list, this._directoryExists);

  static List<PortableFileEntry> _listDirectoryWithIo(String folderPath) {
    final dir = Directory(folderPath);
    if (!dir.existsSync()) return const [];
    final entries = <PortableFileEntry>[];
    for (final entity in dir.listSync(recursive: true, followLinks: false)) {
      if (entity is! File) continue;
      final relative = entity.path
          .substring(dir.path.length)
          .replaceFirst(RegExp(r'^[\\/]+'), '')
          .replaceAll('\\', '/');
      var size = 0;
      try {
        size = entity.lengthSync();
      } catch (e) {
        AppLogger.warn('Could not read file size for ${entity.path}: $e');
      }
      entries.add(PortableFileEntry(relative, size));
    }
    return entries;
  }

  PortableFolderInfo inspect(String folderPath) {
    final normalized = validateAbsolutePath(folderPath, 'portable app folder');
    if (!_directoryExists(normalized)) {
      throw AppManagerException(
        code: AppManagerErrorCode.notFound,
        message: 'Portable app folder not found: $normalized',
      );
    }
    final entries = _list(normalized);
    var total = 0;
    final candidates = <String>[];
    for (final entry in entries) {
      if (entry.sizeBytes > 0) total += entry.sizeBytes;
      final relative = entry.relativePath.replaceAll('\\', '/');
      if (relative.contains('/')) continue;
      final lower = relative.toLowerCase();
      if (!lower.endsWith('.exe')) continue;
      if (RegExp(
        r'^(unins|uninstall|update|setup|crash|helper|elevate|vc_redist|vcredist)',
        caseSensitive: false,
      ).hasMatch(lower)) {
        continue;
      }
      candidates.add(relative);
    }
    candidates.sort((a, b) => a.toLowerCase().compareTo(b.toLowerCase()));
    return PortableFolderInfo(
      sizeBytes: total,
      executablePath: candidates.isEmpty
          ? null
          : joinPortablePath(normalized, candidates.first),
      executableCandidates: List.unmodifiable(candidates),
    );
  }
}

class PortableApp {
  final String id;
  final String name;
  final String folderPath;
  final String? executablePath;
  final int? sizeBytes;
  final DateTime? trackedAt;

  const PortableApp({
    required this.id,
    required this.name,
    required this.folderPath,
    this.executablePath,
    this.sizeBytes,
    this.trackedAt,
  });

  Map<String, Object?> toJson() => {
    'id': id,
    'name': name,
    'folderPath': folderPath,
    if (executablePath != null) 'executablePath': executablePath,
    if (sizeBytes != null) 'sizeBytes': sizeBytes,
    if (trackedAt != null) 'trackedAt': trackedAt!.toIso8601String(),
  };

  factory PortableApp.fromJson(Map<String, Object?> json) {
    final id = json['id'];
    final name = json['name'];
    final folderPath = json['folderPath'];
    if (id is! String || id.trim().isEmpty) {
      throw const AppManagerException(
        code: AppManagerErrorCode.invalidInput,
        message: 'Invalid portable app entry: id is required.',
      );
    }
    if (name is! String || name.trim().isEmpty) {
      throw const AppManagerException(
        code: AppManagerErrorCode.invalidInput,
        message: 'Invalid portable app entry: name is required.',
      );
    }
    if (folderPath is! String || folderPath.trim().isEmpty) {
      throw const AppManagerException(
        code: AppManagerErrorCode.invalidInput,
        message: 'Invalid portable app entry: folderPath is required.',
      );
    }
    final executablePath = json['executablePath'];
    final sizeBytes = json['sizeBytes'];
    final trackedAt = json['trackedAt'];
    return PortableApp(
      id: id,
      name: name,
      folderPath: folderPath,
      executablePath: executablePath is String && executablePath.isNotEmpty
          ? executablePath
          : null,
      sizeBytes: sizeBytes is int ? sizeBytes : null,
      trackedAt: trackedAt is String ? DateTime.tryParse(trackedAt) : null,
    );
  }
}

class PortableAppStore {
  final Map<String, PortableApp> _apps = {};

  PortableAppStore([Iterable<PortableApp> initial = const []]) {
    for (final app in initial) {
      _apps[app.id] = app;
    }
  }

  List<PortableApp> get apps {
    final list = _apps.values.toList()
      ..sort((a, b) {
        final byName = a.name.toLowerCase().compareTo(b.name.toLowerCase());
        return byName != 0 ? byName : a.id.compareTo(b.id);
      });
    return List.unmodifiable(list);
  }

  PortableApp? byId(String id) => _apps[id];

  PortableApp track({
    required String name,
    required String folderPath,
    required PortableFolderInspector inspector,
    DateTime? trackedAt,
    String? id,
  }) {
    validateNonEmptyText(name, 'app name');
    final normalizedPath = validateAbsolutePath(
      folderPath.trim(),
      'portable app folder',
    );
    final info = inspector.inspect(normalizedPath);
    final resolvedId = id != null && id.trim().isNotEmpty
        ? validateNonEmptyText(id, 'portable app ID').trim()
        : 'portable:${normalizedPath.toLowerCase()}';
    final entry = PortableApp(
      id: resolvedId,
      name: name.trim(),
      folderPath: normalizedPath,
      executablePath: info.executablePath,
      sizeBytes: info.sizeBytes,
      trackedAt: trackedAt ?? _apps[resolvedId]?.trackedAt ?? DateTime.now(),
    );
    _apps[entry.id] = entry;
    return entry;
  }

  bool untrack(String id) => _apps.remove(id) != null;

  Map<String, Object?> toJson() => {
    'version': 1,
    'apps': [for (final app in _apps.values) app.toJson()],
  };

  factory PortableAppStore.fromJson(Map<String, Object?> json) {
    final rawApps = json['apps'];
    if (rawApps is! List) {
      throw const AppManagerException(
        code: AppManagerErrorCode.invalidInput,
        message: 'Invalid portable app file: apps must be a list.',
      );
    }
    final parsed = <PortableApp>[];
    for (final raw in rawApps) {
      if (raw is! Map) continue;
      parsed.add(PortableApp.fromJson(Map<String, Object?>.from(raw)));
    }
    return PortableAppStore(parsed);
  }

  Future<void> saveToFile(File file) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(toJson()));
  }

  Future<void> loadFromFile(File file) async {
    if (!await file.exists()) return;
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) {
      throw const AppManagerException(
        code: AppManagerErrorCode.invalidInput,
        message: 'Invalid portable app file.',
      );
    }
    final loaded = PortableAppStore.fromJson(
      Map<String, Object?>.from(decoded),
    );
    _apps
      ..clear()
      ..addAll(loaded._apps);
  }
}

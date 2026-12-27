import 'dart:convert';
import 'dart:io';

import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/app_manager/app_manager_common.dart';
import 'package:obtainium/nexus/app_manager/system_app.dart';
import 'package:xml/xml.dart';

String macBaseName(String path) {
  final normalized = path.endsWith('/') && path.length > 1
      ? path.substring(0, path.length - 1)
      : path;
  final slash = normalized.lastIndexOf('/');
  return slash >= 0 ? normalized.substring(slash + 1) : normalized;
}

String macJoin(String parent, String child) {
  final base = parent.endsWith('/') && parent.length > 1
      ? parent.substring(0, parent.length - 1)
      : parent;
  return '$base/$child';
}

String macParent(String path) {
  final normalized = path.endsWith('/') && path.length > 1
      ? path.substring(0, path.length - 1)
      : path;
  final slash = normalized.lastIndexOf('/');
  if (slash <= 0) return slash == 0 ? '/' : '.';
  return normalized.substring(0, slash);
}

dynamic parseXmlPlist(String xmlText) {
  final XmlDocument document;
  try {
    document = XmlDocument.parse(xmlText);
  } on XmlException catch (e) {
    throw AppManagerException(
      code: AppManagerErrorCode.invalidInput,
      message: 'Invalid plist XML: ${e.message}',
    );
  }
  final root = document.rootElement;
  if (root.name.local.toLowerCase() != 'plist') {
    throw const AppManagerException(
      code: AppManagerErrorCode.invalidInput,
      message: 'Invalid plist: missing plist root element.',
    );
  }
  final elements = root.children.whereType<XmlElement>().toList();
  if (elements.isEmpty) return null;
  return _parseXmlPlistElement(elements.first);
}

dynamic _parseXmlPlistElement(XmlElement element) {
  switch (element.name.local) {
    case 'dict':
      final map = <String, dynamic>{};
      final children = element.children.whereType<XmlElement>().toList();
      var index = 0;
      while (index < children.length) {
        final keyElement = children[index];
        if (keyElement.name.local != 'key') {
          index++;
          continue;
        }
        final key = keyElement.innerText;
        if (index + 1 < children.length) {
          map[key] = _parseXmlPlistElement(children[index + 1]);
        }
        index += 2;
      }
      return map;
    case 'array':
      return element.children
          .whereType<XmlElement>()
          .map(_parseXmlPlistElement)
          .toList();
    case 'string':
      return element.innerText;
    case 'integer':
      return int.tryParse(element.innerText.trim()) ?? 0;
    case 'real':
      return double.tryParse(element.innerText.trim()) ?? 0.0;
    case 'true':
      return true;
    case 'false':
      return false;
    case 'date':
      return element.innerText.trim();
    case 'data':
      return element.innerText.trim();
    default:
      return element.innerText;
  }
}

String? _nonEmptyString(dynamic value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

class MacAppBundleInfo {
  final String bundlePath;
  final String fallbackName;
  final String? bundleId;
  final String? name;
  final String? displayName;
  final String? shortVersion;
  final String? buildVersion;
  final String? minimumSystemVersion;
  final String? executableName;

  const MacAppBundleInfo({
    required this.bundlePath,
    required this.fallbackName,
    this.bundleId,
    this.name,
    this.displayName,
    this.shortVersion,
    this.buildVersion,
    this.minimumSystemVersion,
    this.executableName,
  });

  String get resolvedName => displayName ?? name ?? fallbackName;

  factory MacAppBundleInfo.fromInfoPlist(
    String bundlePath,
    Map<String, dynamic> plist,
  ) {
    final folderName = macBaseName(bundlePath);
    final fallbackName = folderName.toLowerCase().endsWith('.app')
        ? folderName.substring(0, folderName.length - 4)
        : folderName;
    return MacAppBundleInfo(
      bundlePath: bundlePath,
      fallbackName: fallbackName,
      bundleId: _nonEmptyString(plist['CFBundleIdentifier']),
      name: _nonEmptyString(plist['CFBundleName']),
      displayName: _nonEmptyString(plist['CFBundleDisplayName']),
      shortVersion: _nonEmptyString(plist['CFBundleShortVersionString']),
      buildVersion: _nonEmptyString(plist['CFBundleVersion']),
      minimumSystemVersion: _nonEmptyString(
        plist['LSMinimumSystemVersion'] ?? plist['MinimumOSVersion'],
      ),
      executableName: _nonEmptyString(plist['CFBundleExecutable']),
    );
  }
}

abstract class MacFileSystem {
  String get homeDirectory;

  String get trashDirectory;

  bool exists(String path);

  bool isDirectory(String path);

  List<String> listDirectory(String path);

  List<int>? readBytes(String path);
}

class IoMacFileSystem implements MacFileSystem {
  final String? homeOverride;

  IoMacFileSystem({String? homeDirectory}) : homeOverride = homeDirectory;

  @override
  String get homeDirectory =>
      homeOverride ?? Platform.environment['HOME'] ?? '';

  @override
  String get trashDirectory {
    final home = homeDirectory;
    return home.isEmpty ? '.Trash' : macJoin(home, '.Trash');
  }

  @override
  bool exists(String path) =>
      FileSystemEntity.isFileSync(path) ||
      FileSystemEntity.isDirectorySync(path) ||
      Link(path).existsSync();

  @override
  bool isDirectory(String path) => FileSystemEntity.isDirectorySync(path);

  @override
  List<String> listDirectory(String path) {
    final directory = Directory(path);
    if (!directory.existsSync()) return const [];
    try {
      return directory.listSync(followLinks: false).map((e) => e.path).toList();
    } catch (e) {
      AppLogger.warn('Could not list directory $path: $e');
      return const [];
    }
  }

  @override
  List<int>? readBytes(String path) {
    final file = File(path);
    if (!file.existsSync()) return null;
    try {
      return file.readAsBytesSync();
    } catch (e) {
      AppLogger.warn('Could not read file $path: $e');
      return null;
    }
  }
}

class MacUpdateInfo {
  final String id;
  final String name;
  final String? installedVersion;
  final String? availableVersion;
  final DesktopUpdateSource source;

  const MacUpdateInfo({
    required this.id,
    required this.name,
    this.installedVersion,
    this.availableVersion,
    required this.source,
  });

  DesktopUpdateItem toUpdateItem() => DesktopUpdateItem(
    id: id,
    name: name,
    installedVersion: installedVersion,
    availableVersion: availableVersion,
    source: source,
  );
}

List<SystemApp> parseBrewListVersions(String output, {required bool cask}) {
  final apps = <SystemApp>[];
  for (final rawLine in const LineSplitter().convert(output)) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final parts = line.split(RegExp(r'\s+'));
    final name = parts.first;
    if (!isValidBrewToken(name)) continue;
    final versions = parts.skip(1).toList();
    final metadata = <String, String>{
      'token': name,
      if (versions.isNotEmpty) 'installedVersions': versions.join(', '),
    };
    apps.add(
      SystemApp(
        id: '${cask ? 'brew-cask' : 'brew-formula'}:$name',
        name: name,
        version: versions.isEmpty ? null : versions.last,
        publisher: 'Homebrew',
        source: cask
            ? SystemAppSource.homebrewCask
            : SystemAppSource.homebrewFormula,
        metadata: Map.unmodifiable(metadata),
      ),
    );
  }
  return sortSystemApps(apps);
}

final RegExp _masListLine = RegExp(r'^\s*(\d+)\s+(.+?)\s+\(([^()]*)\)\s*$');

List<SystemApp> parseMasList(String output) {
  final apps = <SystemApp>[];
  for (final rawLine in const LineSplitter().convert(output)) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final match = _masListLine.firstMatch(line);
    if (match == null) continue;
    final id = match.group(1)!;
    final name = match.group(2)!.trim();
    final version = match.group(3)!.trim();
    apps.add(
      SystemApp(
        id: 'mas:$id',
        name: name,
        version: version.isEmpty ? null : version,
        publisher: 'Mac App Store',
        source: SystemAppSource.macAppStore,
        metadata: Map.unmodifiable({'masId': id}),
      ),
    );
  }
  return sortSystemApps(apps);
}

List<MacUpdateInfo> parseBrewOutdatedJson(String output) {
  final trimmed = output.trim();
  if (trimmed.isEmpty) return const [];
  dynamic decoded;
  try {
    decoded = jsonDecode(trimmed);
  } on FormatException {
    throw const AppManagerException(
      code: AppManagerErrorCode.commandFailed,
      message: 'Could not parse Homebrew outdated output.',
    );
  }
  if (decoded is! Map) return const [];
  final updates = <MacUpdateInfo>[];

  void addEntries(dynamic rawEntries, DesktopUpdateSource source) {
    if (rawEntries is! List) return;
    for (final raw in rawEntries) {
      if (raw is! Map) continue;
      final entry = Map<String, dynamic>.from(raw);
      final name = entry['name'];
      if (name is! String || !isValidBrewToken(name)) continue;
      if (entry['pinned'] == true) continue;
      String? installedVersion;
      final installedRaw = entry['installed_versions'];
      if (installedRaw is List && installedRaw.isNotEmpty) {
        final last = installedRaw.last;
        if (last is String && last.trim().isNotEmpty) {
          installedVersion = last.trim();
        }
      }
      final current = entry['current_version'];
      final availableVersion = current is String && current.trim().isNotEmpty
          ? current.trim()
          : null;
      updates.add(
        MacUpdateInfo(
          id: name,
          name: name,
          installedVersion: installedVersion,
          availableVersion: availableVersion,
          source: source,
        ),
      );
    }
  }

  addEntries(decoded['formulae'], DesktopUpdateSource.brewFormula);
  addEntries(decoded['casks'], DesktopUpdateSource.brewCask);
  return updates;
}

final RegExp _masOutdatedLine = RegExp(
  r'^\s*(\d+)\s+(.+?)\s+\(([^()]*?)\s*->\s*([^()]*?)\)\s*$',
);

List<MacUpdateInfo> parseMasOutdated(String output) {
  final updates = <MacUpdateInfo>[];
  for (final rawLine in const LineSplitter().convert(output)) {
    final line = rawLine.trim();
    if (line.isEmpty) continue;
    final match = _masOutdatedLine.firstMatch(line);
    if (match == null) continue;
    final id = match.group(1)!;
    final name = match.group(2)!.trim();
    final oldVersion = match.group(3)!.trim();
    final newVersion = match.group(4)!.trim();
    updates.add(
      MacUpdateInfo(
        id: id,
        name: name,
        installedVersion: oldVersion.isEmpty ? null : oldVersion,
        availableVersion: newVersion.isEmpty ? null : newVersion,
        source: DesktopUpdateSource.macAppStore,
      ),
    );
  }
  return updates;
}

class MacLeftoverScanner {
  static const List<String> libraryRoots = [
    'Library/Application Support',
    'Library/Caches',
    'Library/Preferences',
    'Library/Saved Application State',
    'Library/LaunchAgents',
    'Library/Logs',
  ];

  final MacFileSystem fileSystem;

  const MacLeftoverScanner(this.fileSystem);

  List<String> findLeftovers({
    String? bundleId,
    String? appName,
    String? homeDirectory,
  }) {
    final home = homeDirectory ?? fileSystem.homeDirectory;
    if (home.isEmpty) return const [];
    final names = <String>{};
    if (bundleId != null && bundleId.trim().isNotEmpty) {
      names.add(bundleId.trim().toLowerCase());
    }
    if (appName != null && appName.trim().isNotEmpty) {
      names.add(appName.trim().toLowerCase());
    }
    if (names.isEmpty) return const [];
    final found = <String>{};
    for (final root in libraryRoots) {
      final directory = macJoin(home, root);
      for (final entry in fileSystem.listDirectory(directory)) {
        final base = macBaseName(entry).toLowerCase();
        final matches = names.any(
          (name) =>
              base == name ||
              base == '$name.plist' ||
              base.startsWith('$name.') ||
              base.startsWith('$name-') ||
              base.endsWith('.$name'),
        );
        if (matches) found.add(entry);
      }
    }
    return found.toList()..sort();
  }
}

class MacOsInventoryReader {
  final AppManagerProcessRunner _runner;
  final MacFileSystem fileSystem;
  final String brewExecutable;
  final String masExecutable;

  factory MacOsInventoryReader({
    AppManagerProcessRunner? runner,
    MacFileSystem? fileSystem,
    String brewExecutable = 'brew',
    String masExecutable = 'mas',
  }) {
    return MacOsInventoryReader._(
      runner ?? defaultAppManagerProcessRunner,
      fileSystem ?? IoMacFileSystem(),
      brewExecutable,
      masExecutable,
    );
  }

  MacOsInventoryReader._(
    this._runner,
    this.fileSystem,
    this.brewExecutable,
    this.masExecutable,
  );

  Future<Map<String, dynamic>?> readInfoPlist(String appPath) async {
    final infoPath = macJoin(macJoin(appPath, 'Contents'), 'Info.plist');
    final bytes = fileSystem.readBytes(infoPath);
    String? xmlText;
    if (bytes != null && bytes.isNotEmpty) {
      final text = utf8.decode(bytes, allowMalformed: true);
      if (text.contains('<plist')) xmlText = text;
    }
    if (xmlText == null) {
      final result = await _runner(
        AppManagerCommand('plutil', ['-convert', 'xml1', '-o', '-', infoPath]),
      );
      if (result.exitCode == 0 && result.stdout.contains('<plist')) {
        xmlText = result.stdout;
      }
    }
    if (xmlText == null) return null;
    final parsed = parseXmlPlist(xmlText);
    if (parsed is! Map) return null;
    return Map<String, dynamic>.from(parsed);
  }

  Future<SystemApp> _readApplication(String appPath) async {
    final folderName = macBaseName(appPath);
    final fallbackName = folderName.toLowerCase().endsWith('.app')
        ? folderName.substring(0, folderName.length - 4)
        : folderName;
    Map<String, dynamic>? plist;
    try {
      plist = await readInfoPlist(appPath);
    } catch (e) {
      AppLogger.warn('Could not read Info.plist for $appPath: $e');
    }
    if (plist == null) {
      return SystemApp(
        id: 'macapp:$appPath',
        name: fallbackName,
        installLocation: appPath,
        source: SystemAppSource.macosApplication,
        launchTarget: appPath,
        metadata: Map.unmodifiable({'bundlePath': appPath}),
      );
    }
    final info = MacAppBundleInfo.fromInfoPlist(appPath, plist);
    final iconPath = macJoin(
      macJoin(appPath, 'Contents'),
      'Resources/AppIcon.icns',
    );
    final executablePath = info.executableName == null
        ? null
        : macJoin(macJoin(appPath, 'Contents'), 'MacOS/${info.executableName}');
    final metadata = <String, String>{
      'bundlePath': appPath,
      if (info.bundleId != null) 'bundleId': info.bundleId!,
      if (info.executableName != null) 'executableName': info.executableName!,
      'executablePath': ?executablePath,
      if (info.minimumSystemVersion != null)
        'minimumSystemVersion': info.minimumSystemVersion!,
      if (info.buildVersion != null) 'buildVersion': info.buildVersion!,
    };
    return SystemApp(
      id: 'macapp:${info.bundleId ?? appPath}',
      name: info.resolvedName,
      version: info.shortVersion ?? info.buildVersion,
      iconPath: fileSystem.exists(iconPath) ? iconPath : null,
      installLocation: appPath,
      source: SystemAppSource.macosApplication,
      launchTarget: appPath,
      metadata: Map.unmodifiable(metadata),
    );
  }

  Future<List<SystemApp>> readApplications() async {
    final directories = <String>['/Applications'];
    if (fileSystem.homeDirectory.isNotEmpty) {
      directories.add(macJoin(fileSystem.homeDirectory, 'Applications'));
    }
    final apps = <SystemApp>[];
    for (final directory in directories) {
      for (final path in fileSystem.listDirectory(directory)) {
        if (!path.toLowerCase().endsWith('.app')) continue;
        if (!fileSystem.isDirectory(path)) continue;
        apps.add(await _readApplication(path));
      }
    }
    return sortSystemApps(apps);
  }

  Future<AppManagerProcessResult> _runTolerant(
    AppManagerCommand command,
    String description,
  ) async {
    try {
      final result = await _runner(command);
      if (result.exitCode != 0) {
        AppLogger.warn('$description failed with exit code ${result.exitCode}');
      }
      return result;
    } catch (e) {
      AppLogger.warn('$description failed: $e');
      return const AppManagerProcessResult(exitCode: 1);
    }
  }

  Future<List<SystemApp>> readBrewApps() async {
    final apps = <SystemApp>[];
    final casks = await _runTolerant(
      AppManagerCommand(brewExecutable, ['list', '--cask', '--versions']),
      'brew list --cask',
    );
    if (casks.exitCode == 0) {
      apps.addAll(parseBrewListVersions(casks.stdout, cask: true));
    }
    final formulae = await _runTolerant(
      AppManagerCommand(brewExecutable, ['list', '--formula', '--versions']),
      'brew list --formula',
    );
    if (formulae.exitCode == 0) {
      apps.addAll(parseBrewListVersions(formulae.stdout, cask: false));
    }
    return apps;
  }

  Future<List<SystemApp>> readAppStoreApps() async {
    final result = await _runTolerant(
      AppManagerCommand(masExecutable, ['list']),
      'mas list',
    );
    if (result.exitCode != 0) return const [];
    return parseMasList(result.stdout);
  }

  Future<List<SystemApp>> listInstalledApps({
    bool includeApplications = true,
    bool includeBrew = true,
    bool includeAppStore = true,
  }) async {
    final apps = <SystemApp>[];
    if (includeApplications) {
      apps.addAll(await readApplications());
    }
    if (includeBrew) {
      apps.addAll(await readBrewApps());
    }
    if (includeAppStore) {
      apps.addAll(await readAppStoreApps());
    }
    return deduplicateSystemApps(apps);
  }

  Future<List<MacUpdateInfo>> readUpdates() async {
    final updates = <MacUpdateInfo>[];
    final brewResult = await _runTolerant(
      AppManagerCommand(brewExecutable, ['outdated', '--json=v2']),
      'brew outdated',
    );
    if (brewResult.exitCode == 0) {
      try {
        updates.addAll(parseBrewOutdatedJson(brewResult.stdout));
      } catch (e) {
        AppLogger.warn('Could not parse brew outdated output: $e');
      }
    }
    final masResult = await _runTolerant(
      AppManagerCommand(masExecutable, ['outdated']),
      'mas outdated',
    );
    if (masResult.exitCode == 0) {
      updates.addAll(parseMasOutdated(masResult.stdout));
    }
    return updates;
  }
}

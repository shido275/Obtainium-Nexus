import 'dart:convert';

import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/app_manager/app_manager_common.dart';
import 'package:obtainium/nexus/app_manager/system_app.dart';

const String windowsRegistryInventoryScript = r'''
$ErrorActionPreference = 'Stop'
$scopes = @(
  @{ Hive = 'HKLM'; View = '64'; Path = 'HKLM:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' },
  @{ Hive = 'HKLM'; View = '32'; Path = 'HKLM:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' },
  @{ Hive = 'HKCU'; View = '64'; Path = 'HKCU:\SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall\*' },
  @{ Hive = 'HKCU'; View = '32'; Path = 'HKCU:\SOFTWARE\WOW6432Node\Microsoft\Windows\CurrentVersion\Uninstall\*' }
)
$items = foreach ($scope in $scopes) {
  Get-ItemProperty -Path $scope.Path -ErrorAction SilentlyContinue | Where-Object { $_.DisplayName } | ForEach-Object {
    [PSCustomObject]@{
      Hive = $scope.Hive
      View = $scope.View
      Key = $_.PSChildName
      DisplayName = $_.DisplayName
      DisplayVersion = $_.DisplayVersion
      Publisher = $_.Publisher
      EstimatedSize = $_.EstimatedSize
      InstallDate = $_.InstallDate
      InstallLocation = $_.InstallLocation
      DisplayIcon = $_.DisplayIcon
      UninstallString = $_.UninstallString
      QuietUninstallString = $_.QuietUninstallString
      WindowsInstaller = $_.WindowsInstaller
      SystemComponent = $_.SystemComponent
      ReleaseType = $_.ReleaseType
      ParentKeyName = $_.ParentKeyName
      ParentDisplayName = $_.ParentDisplayName
    }
  }
}
ConvertTo-Json -InputObject @($items) -Depth 4 -Compress
''';

const String windowsAppxInventoryScript = r'''
$ErrorActionPreference = 'Stop'
$items = Get-AppxPackage -ErrorAction SilentlyContinue | ForEach-Object {
  $pkg = $_
  $primaryAppId = $null
  try {
    $manifest = Get-AppxPackageManifest -Package $pkg.PackageFullName -ErrorAction Stop
    $primaryAppId = @($manifest.Package.Applications.Application)[0].Id
  } catch { }
  [PSCustomObject]@{
    PackageFullName = $pkg.PackageFullName
    PackageFamilyName = $pkg.PackageFamilyName
    Name = $pkg.Name
    Version = $pkg.Version
    Publisher = $pkg.Publisher
    InstallLocation = $pkg.InstallLocation
    IsFramework = $pkg.IsFramework
    IsResourcePackage = $pkg.IsResourcePackage
    IsBundle = $pkg.IsBundle
    SignatureKind = if ($pkg.SignatureKind) { $pkg.SignatureKind.ToString() } else { $null }
    PrimaryAppId = $primaryAppId
  }
}
ConvertTo-Json -InputObject @($items) -Depth 4 -Compress
''';

List<Map<String, dynamic>> decodePowerShellObjectList(String output) {
  var text = output;
  if (text.startsWith('\uFEFF')) text = text.substring(1);
  final trimmed = text.trim();
  if (trimmed.isEmpty) return const [];
  dynamic decoded;
  try {
    decoded = jsonDecode(trimmed);
  } on FormatException {
    final starts = <int>[
      if (trimmed.contains('[')) trimmed.indexOf('['),
      if (trimmed.contains('{')) trimmed.indexOf('{'),
    ]..sort();
    if (starts.isEmpty) {
      throw const AppManagerException(
        code: AppManagerErrorCode.commandFailed,
        message: 'Could not parse PowerShell JSON output.',
      );
    }
    final start = starts.first;
    final closing = trimmed[start] == '[' ? ']' : '}';
    final end = trimmed.lastIndexOf(closing);
    if (end <= start) {
      throw const AppManagerException(
        code: AppManagerErrorCode.commandFailed,
        message: 'Could not parse PowerShell JSON output.',
      );
    }
    try {
      decoded = jsonDecode(trimmed.substring(start, end + 1));
    } on FormatException {
      throw const AppManagerException(
        code: AppManagerErrorCode.commandFailed,
        message: 'Could not parse PowerShell JSON output.',
      );
    }
  }
  if (decoded == null) return const [];
  if (decoded is Map) return [Map<String, dynamic>.from(decoded)];
  if (decoded is List) {
    return decoded
        .whereType<Map>()
        .map((e) => Map<String, dynamic>.from(e))
        .toList();
  }
  return const [];
}

String? _stringOrNull(dynamic value) {
  if (value == null) return null;
  final text = value.toString().trim();
  return text.isEmpty ? null : text;
}

int? _intOrNull(dynamic value) {
  if (value is int) return value;
  if (value is double && value == value.roundToDouble()) {
    return value.toInt();
  }
  if (value is String) return int.tryParse(value.trim());
  return null;
}

bool _isTruthy(dynamic value) {
  if (value == true) return true;
  if (value is num) return value != 0;
  if (value is String) {
    final normalized = value.trim().toLowerCase();
    return normalized == 'true' || normalized == '1' || normalized == 'yes';
  }
  return false;
}

DateTime? _parseRegistryDate(String? raw) {
  if (raw == null) return null;
  final match = RegExp(r'^(\d{4})(\d{2})(\d{2})$').firstMatch(raw.trim());
  if (match == null) return null;
  final year = int.parse(match.group(1)!);
  final month = int.parse(match.group(2)!);
  final day = int.parse(match.group(3)!);
  final date = DateTime(year, month, day);
  if (date.year != year || date.month != month || date.day != day) {
    return null;
  }
  return date;
}

String? stripDisplayIconIndex(String? raw) {
  if (raw == null) return null;
  var value = raw.trim();
  if (value.isEmpty) return null;
  if (value.startsWith('"')) {
    final close = value.indexOf('"', 1);
    value = close > 0 ? value.substring(1, close) : value.substring(1);
  }
  value = value.replaceFirst(RegExp(r',\s*-?\d+$'), '').trim();
  return value.isEmpty ? null : value;
}

String? _launchTargetFromDisplayIcon(String? raw) {
  final path = stripDisplayIconIndex(raw);
  if (path == null) return null;
  return RegExp(r'\.exe$', caseSensitive: false).hasMatch(path) ? path : null;
}

String? _friendlyAppxPublisher(String? raw) {
  if (raw == null) return null;
  final match = RegExp(r'(?:^|,\s*)CN=("(?:[^"]|"")*"|[^,]+)').firstMatch(raw);
  if (match == null) return raw;
  var cn = match.group(1)!.trim();
  if (cn.startsWith('"') && cn.endsWith('"') && cn.length >= 2) {
    cn = cn.substring(1, cn.length - 1).replaceAll('""', '"');
  }
  return cn.isEmpty ? raw : cn;
}

List<SystemApp> parseWindowsRegistryEntries(String output) {
  final entries = decodePowerShellObjectList(output);
  final apps = <SystemApp>[];
  for (final entry in entries) {
    final name = _stringOrNull(entry['DisplayName']);
    if (name == null) continue;
    if (_isTruthy(entry['SystemComponent'])) continue;
    final releaseType = _stringOrNull(entry['ReleaseType'])?.toLowerCase();
    if (releaseType != null &&
        (releaseType.contains('update') ||
            releaseType.contains('hotfix') ||
            releaseType.contains('security'))) {
      continue;
    }
    if (_stringOrNull(entry['ParentKeyName']) != null ||
        _stringOrNull(entry['ParentDisplayName']) != null) {
      continue;
    }
    final hive = _stringOrNull(entry['Hive']) ?? 'HKLM';
    final view = _stringOrNull(entry['View']) ?? '64';
    final key = _stringOrNull(entry['Key']);
    final version = _stringOrNull(entry['DisplayVersion']);
    final id = 'registry:$hive:$view:${key ?? '$name|${version ?? ''}'}';
    final estimatedKb = _intOrNull(entry['EstimatedSize']);
    final displayIcon = _stringOrNull(entry['DisplayIcon']);
    final quietUninstall = _stringOrNull(entry['QuietUninstallString']);
    final launchTarget = _launchTargetFromDisplayIcon(displayIcon);
    final metadata = <String, String>{
      'hive': hive,
      'view': view,
      'key': ?key,
      'quietUninstallString': ?quietUninstall,
      if (_isTruthy(entry['WindowsInstaller'])) 'windowsInstaller': 'true',
    };
    apps.add(
      SystemApp(
        id: id,
        name: name,
        version: version,
        publisher: _stringOrNull(entry['Publisher']),
        sizeBytes: estimatedKb != null && estimatedKb > 0
            ? estimatedKb * 1024
            : null,
        installDate: _parseRegistryDate(_stringOrNull(entry['InstallDate'])),
        iconPath: launchTarget ?? stripDisplayIconIndex(displayIcon),
        installLocation: _stringOrNull(entry['InstallLocation']),
        source: SystemAppSource.windowsRegistry,
        uninstallCommand: _stringOrNull(entry['UninstallString']),
        launchTarget: launchTarget,
        metadata: Map.unmodifiable(metadata),
      ),
    );
  }
  return sortSystemApps(apps);
}

List<SystemApp> parseWindowsAppxEntries(String output) {
  final entries = decodePowerShellObjectList(output);
  final apps = <SystemApp>[];
  for (final entry in entries) {
    if (_isTruthy(entry['IsFramework']) ||
        _isTruthy(entry['IsResourcePackage'])) {
      continue;
    }
    final name = _stringOrNull(entry['Name']);
    if (name == null) continue;
    final fullName = _stringOrNull(entry['PackageFullName']);
    final familyName = _stringOrNull(entry['PackageFamilyName']);
    final primaryAppId = _stringOrNull(entry['PrimaryAppId']);
    final signatureKind = _stringOrNull(entry['SignatureKind']);
    final metadata = <String, String>{
      'packageName': name,
      'packageFullName': ?fullName,
      'packageFamilyName': ?familyName,
      'primaryAppId': ?primaryAppId,
      'signatureKind': ?signatureKind,
      if (_isTruthy(entry['IsBundle'])) 'isBundle': 'true',
    };
    apps.add(
      SystemApp(
        id: 'msix:${familyName ?? fullName ?? name}',
        name: name,
        version: _stringOrNull(entry['Version']),
        publisher: _friendlyAppxPublisher(_stringOrNull(entry['Publisher'])),
        installLocation: _stringOrNull(entry['InstallLocation']),
        source: SystemAppSource.windowsMsix,
        metadata: Map.unmodifiable(metadata),
      ),
    );
  }
  return sortSystemApps(apps);
}

class WingetListedApp {
  final String name;
  final String id;
  final String? version;
  final String? availableVersion;
  final String? source;

  const WingetListedApp({
    required this.name,
    required this.id,
    this.version,
    this.availableVersion,
    this.source,
  });
}

class WingetUpdateInfo {
  final String id;
  final String name;
  final String? installedVersion;
  final String? availableVersion;
  final String? source;

  const WingetUpdateInfo({
    required this.id,
    required this.name,
    this.installedVersion,
    this.availableVersion,
    this.source,
  });

  DesktopUpdateItem toUpdateItem() => DesktopUpdateItem(
    id: id,
    name: name,
    installedVersion: installedVersion,
    availableVersion: availableVersion,
    source: DesktopUpdateSource.winget,
  );
}

bool _isWingetDashesLine(String line) {
  final trimmed = line.trim();
  if (trimmed.length < 3) return false;
  var dashes = 0;
  for (final rune in trimmed.runes) {
    if (rune == 0x2d || rune == 0x2500) {
      dashes++;
    } else if (rune != 0x20 && rune != 0x09) {
      return false;
    }
  }
  return dashes >= 3;
}

List<Map<String, String>> parseWingetRows(
  String output, {
  required bool upgradeTable,
}) {
  final lines = const LineSplitter().convert(
    output.replaceAll('\r\n', '\n').replaceAll('\r', '\n'),
  );
  final rows = <Map<String, String>>[];
  final headerPattern = RegExp(r'\S+(?: \S+)*');
  var i = 0;
  while (i < lines.length - 1) {
    final headerLine = lines[i];
    if (!_isWingetDashesLine(lines[i + 1]) ||
        headerLine.trim().isEmpty ||
        _isWingetDashesLine(headerLine)) {
      i++;
      continue;
    }
    final headerMatches = headerPattern.allMatches(headerLine).toList();
    if (headerMatches.length < 3) {
      i++;
      continue;
    }
    final starts = headerMatches.map((m) => m.start).toList();
    var j = i + 2;
    while (j < lines.length) {
      final line = lines[j];
      if (_isWingetDashesLine(line)) break;
      if (j + 1 < lines.length && _isWingetDashesLine(lines[j + 1])) break;
      if (line.trim().isNotEmpty) {
        final row = _sliceWingetRow(line, starts, upgradeTable: upgradeTable);
        if (row != null) rows.add(row);
      }
      j++;
    }
    i = j;
  }
  return rows;
}

Map<String, String>? _sliceWingetRow(
  String line,
  List<int> starts, {
  required bool upgradeTable,
}) {
  if (line.length <= starts[1]) return null;
  for (var k = 1; k < starts.length; k++) {
    final boundary = starts[k] - 1;
    if (boundary < line.length && line[boundary] != ' ') return null;
  }
  String cell(int index) {
    final start = starts[index];
    if (start >= line.length) return '';
    final end = index + 1 < starts.length ? starts[index + 1] : line.length;
    if (end <= start) return '';
    return line.substring(start, end > line.length ? line.length : end).trim();
  }

  final cells = [for (var k = 0; k < starts.length; k++) cell(k)];
  final name = cells[0];
  final id = cells[1];
  final version = cells[2];
  if (id.isEmpty) return null;
  var available = '';
  var source = '';
  if (starts.length >= 5) {
    available = cells[3];
    source = cells[4];
  } else if (starts.length == 4) {
    if (upgradeTable) {
      available = cells[3];
    } else {
      source = cells[3];
    }
  }
  return {
    'name': name,
    'id': id,
    'version': version,
    'available': available,
    'source': source,
  };
}

List<WingetListedApp> parseWingetInstalledApps(String output) {
  final rows = parseWingetRows(output, upgradeTable: false);
  final apps = <WingetListedApp>[];
  for (final row in rows) {
    final name = row['name'] ?? '';
    final id = row['id'] ?? '';
    if (id.isEmpty) continue;
    apps.add(
      WingetListedApp(
        name: name.isEmpty ? id : name,
        id: id,
        version: row['version']?.isEmpty ?? true ? null : row['version'],
        availableVersion: row['available']?.isEmpty ?? true
            ? null
            : row['available'],
        source: row['source']?.isEmpty ?? true ? null : row['source'],
      ),
    );
  }
  return apps;
}

List<WingetUpdateInfo> parseWingetUpgradeRows(String output) {
  final rows = parseWingetRows(output, upgradeTable: true);
  final updates = <WingetUpdateInfo>[];
  for (final row in rows) {
    final id = row['id'] ?? '';
    final available = row['available'] ?? '';
    if (id.isEmpty || available.isEmpty) continue;
    if (!isValidWingetId(id)) continue;
    final name = row['name'] ?? '';
    updates.add(
      WingetUpdateInfo(
        id: id,
        name: name.isEmpty ? id : name,
        installedVersion: row['version']?.isEmpty ?? true
            ? null
            : row['version'],
        availableVersion: available,
        source: row['source']?.isEmpty ?? true ? null : row['source'],
      ),
    );
  }
  return updates;
}

class WindowsInventoryReader {
  final AppManagerProcessRunner _runner;
  final String powershellExecutable;

  WindowsInventoryReader({
    AppManagerProcessRunner? runner,
    this.powershellExecutable = 'powershell.exe',
  }) : _runner = runner ?? defaultAppManagerProcessRunner;

  AppManagerCommand registryInventoryCommand() =>
      AppManagerCommand(powershellExecutable, [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-Command',
        windowsRegistryInventoryScript,
      ]);

  AppManagerCommand appxInventoryCommand() =>
      AppManagerCommand(powershellExecutable, [
        '-NoProfile',
        '-NonInteractive',
        '-ExecutionPolicy',
        'Bypass',
        '-Command',
        windowsAppxInventoryScript,
      ]);

  Future<AppManagerProcessResult> _run(AppManagerCommand command) async {
    final result = await _runner(command);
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
    return result;
  }

  Future<List<SystemApp>> readRegistryApps() async {
    final result = await _run(registryInventoryCommand());
    return parseWindowsRegistryEntries(result.stdout);
  }

  Future<List<SystemApp>> readAppxApps() async {
    final result = await _run(appxInventoryCommand());
    return parseWindowsAppxEntries(result.stdout);
  }

  Future<List<SystemApp>> listInstalledApps() async {
    final apps = <SystemApp>[];
    Object? failure;
    try {
      apps.addAll(await readRegistryApps());
    } catch (e) {
      failure = e;
      AppLogger.warn('Windows registry app inventory failed: $e');
    }
    try {
      apps.addAll(await readAppxApps());
    } catch (e) {
      failure ??= e;
      AppLogger.warn('Windows Store app inventory failed: $e');
    }
    if (apps.isEmpty && failure != null) {
      throw failure;
    }
    return deduplicateSystemApps(apps);
  }
}

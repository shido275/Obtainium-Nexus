import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/app_manager/app_manager_common.dart';
import 'package:obtainium/nexus/app_manager/system_app.dart';
import 'package:obtainium/nexus/app_manager/windows_actions.dart';
import 'package:obtainium/nexus/app_manager/windows_inventory.dart';

class FakeRunner {
  final List<AppManagerCommand> commands = [];
  final List<AppManagerProcessResult Function(AppManagerCommand)> handlers = [];
  AppManagerProcessResult? fallback;

  Future<AppManagerProcessResult> call(AppManagerCommand command) async {
    commands.add(command);
    if (handlers.isNotEmpty) {
      return handlers.removeAt(0)(command);
    }
    return fallback ?? const AppManagerProcessResult(exitCode: 0);
  }
}

SystemApp makeApp({
  String id = 'registry:app',
  String name = 'Example App',
  String? version = '1.0',
  SystemAppSource source = SystemAppSource.windowsRegistry,
  String? uninstallCommand,
  String? launchTarget,
  Map<String, String> metadata = const {},
}) {
  return SystemApp(
    id: id,
    name: name,
    version: version,
    source: source,
    uninstallCommand: uninstallCommand,
    launchTarget: launchTarget,
    metadata: metadata,
  );
}

String wingetTable({
  required List<String> headers,
  required List<List<String>> rows,
  List<int> starts = const [0, 40, 80, 100, 120],
}) {
  final width = starts.last + 20;
  final header = StringBuffer();
  for (var i = 0; i < headers.length; i++) {
    final start = starts[i];
    final end = i + 1 < starts.length ? starts[i + 1] : width;
    header.write(headers[i].padRight(end - start));
  }
  final separator = '-' * width;
  final buffer = StringBuffer()
    ..writeln(header.toString().trimRight())
    ..writeln(separator);
  for (final row in rows) {
    final line = StringBuffer();
    for (var i = 0; i < row.length; i++) {
      final start = starts[i];
      final end = i + 1 < row.length ? starts[i + 1] : width;
      line.write(row[i].padRight(end - start));
    }
    buffer.writeln(line.toString().trimRight());
  }
  return buffer.toString();
}

const String registryFixture = r'''
[
  {
    "Hive": "HKLM",
    "View": "64",
    "Key": "{1111-AAAA}",
    "DisplayName": "Example App",
    "DisplayVersion": "1.2.3",
    "Publisher": "Example Corp",
    "EstimatedSize": 10240,
    "InstallDate": "20240105",
    "InstallLocation": "C:\\Program Files\\Example",
    "DisplayIcon": "\"C:\\Program Files\\Example\\example.exe\",0",
    "UninstallString": "MsiExec.exe /I{1111-AAAA}",
    "QuietUninstallString": "MsiExec.exe /qn /I{1111-AAAA}",
    "WindowsInstaller": 1,
    "SystemComponent": 0,
    "ReleaseType": null,
    "ParentKeyName": null,
    "ParentDisplayName": null
  },
  {
    "Hive": "HKLM",
    "View": "64",
    "Key": "Hidden",
    "DisplayName": "Hidden Component",
    "SystemComponent": 1
  },
  {
    "Hive": "HKLM",
    "View": "64",
    "Key": "Update",
    "DisplayName": "Security Update for Example",
    "ReleaseType": "Security Update"
  },
  {
    "Hive": "HKCU",
    "View": "32",
    "Key": "Child",
    "DisplayName": "Child Entry",
    "ParentKeyName": "Parent",
    "ParentDisplayName": "Parent App"
  },
  {
    "Hive": "HKCU",
    "View": "32",
    "Key": "App2",
    "DisplayName": "Second App",
    "DisplayVersion": "2.0",
    "EstimatedSize": 0,
    "InstallDate": "bad-date",
    "DisplayIcon": "C:\\Apps\\second.exe",
    "UninstallString": "\"C:\\Program Files\\Second App\\unins000.exe\" /SILENT",
    "Publisher": ""
  }
]
''';

const String appxFixture = r'''
[
  {
    "PackageFullName": "Microsoft.WindowsCalculator_11.2210.0.0_x64__8wekyb3d8bbwe",
    "PackageFamilyName": "Microsoft.WindowsCalculator_8wekyb3d8bbwe",
    "Name": "Microsoft.WindowsCalculator",
    "Version": "11.2210.0.0",
    "Publisher": "CN=Microsoft Corporation, O=Microsoft Corporation, L=Redmond, S=Washington, C=US",
    "InstallLocation": "C:\\Program Files\\WindowsApps\\Microsoft.WindowsCalculator",
    "IsFramework": false,
    "IsResourcePackage": false,
    "IsBundle": false,
    "SignatureKind": "Store",
    "PrimaryAppId": "App"
  },
  {
    "PackageFullName": "Framework_1.0_x64__abc",
    "PackageFamilyName": "Framework_abc",
    "Name": "Framework",
    "Version": "1.0",
    "IsFramework": true,
    "IsResourcePackage": false,
    "SignatureKind": "Store"
  },
  {
    "PackageFullName": "Resource_1.0_x64__abc",
    "PackageFamilyName": "Resource_abc",
    "Name": "Resource",
    "Version": "1.0",
    "IsFramework": false,
    "IsResourcePackage": true
  },
  {
    "PackageFullName": "SingleApp_1.0.0.0_x64__abc",
    "PackageFamilyName": "SingleApp_abc",
    "Name": "SingleApp",
    "Version": "1.0.0.0",
    "Publisher": "CN=Contoso",
    "IsFramework": false,
    "IsResourcePackage": false
  }
]
''';

void main() {
  group('Windows registry parsing', () {
    test('parses entries, skips system components and updates', () {
      final apps = parseWindowsRegistryEntries(registryFixture);
      expect(apps.map((e) => e.name), ['Example App', 'Second App']);
      final example = apps.first;
      expect(example.id, 'registry:HKLM:64:{1111-AAAA}');
      expect(example.version, '1.2.3');
      expect(example.publisher, 'Example Corp');
      expect(example.sizeBytes, 10240 * 1024);
      expect(example.installDate, DateTime(2024, 1, 5));
      expect(example.installLocation, r'C:\Program Files\Example');
      expect(example.launchTarget, r'C:\Program Files\Example\example.exe');
      expect(example.iconPath, r'C:\Program Files\Example\example.exe');
      expect(example.uninstallCommand, 'MsiExec.exe /I{1111-AAAA}');
      expect(example.metadata['hive'], 'HKLM');
      expect(example.metadata['view'], '64');
      expect(example.metadata['key'], '{1111-AAAA}');
      expect(
        example.metadata['quietUninstallString'],
        'MsiExec.exe /qn /I{1111-AAAA}',
      );
      expect(example.metadata['windowsInstaller'], 'true');
      final second = apps.last;
      expect(second.id, 'registry:HKCU:32:App2');
      expect(second.publisher, isNull);
      expect(second.sizeBytes, isNull);
      expect(second.installDate, isNull);
      expect(second.installLocation, isNull);
      expect(second.launchTarget, r'C:\Apps\second.exe');
      expect(
        second.uninstallCommand,
        r'"C:\Program Files\Second App\unins000.exe" /SILENT',
      );
      expect(second.metadata['hive'], 'HKCU');
      expect(second.metadata['view'], '32');
    });

    test('accepts single objects, prefixes, BOM and empty output', () {
      expect(parseWindowsRegistryEntries(''), isEmpty);
      expect(parseWindowsRegistryEntries('null'), isEmpty);
      final single = parseWindowsRegistryEntries(
        '{"DisplayName":"Only App","Hive":"HKCU","View":"64","Key":"Only"}',
      );
      expect(single.single.name, 'Only App');
      expect(single.single.id, 'registry:HKCU:64:Only');
      final prefixed = parseWindowsRegistryEntries(
        '\uFEFFWARNING: something happened\n[{"DisplayName":"Prefixed","Key":"K"}]\n',
      );
      expect(prefixed.single.name, 'Prefixed');
      expect(
        () => parseWindowsRegistryEntries('{"DisplayName":"bad","Key":"P"'),
        throwsA(isA<AppManagerException>()),
      );
      expect(
        () => parseWindowsRegistryEntries('not json at all'),
        throwsA(isA<AppManagerException>()),
      );
    });

    test('strips icon indices and handles quoted paths', () {
      expect(stripDisplayIconIndex(r'"C:\App\app.exe",0'), r'C:\App\app.exe');
      expect(stripDisplayIconIndex(r'C:\App\app.exe,-101'), r'C:\App\app.exe');
      expect(stripDisplayIconIndex(r'"C:\App\app.exe"'), r'C:\App\app.exe');
      expect(stripDisplayIconIndex(''), isNull);
      expect(stripDisplayIconIndex(null), isNull);
    });
  });

  group('Windows Store app parsing', () {
    test('parses appx entries and skips frameworks and resource packages', () {
      final apps = parseWindowsAppxEntries(appxFixture);
      expect(apps.map((e) => e.name), [
        'Microsoft.WindowsCalculator',
        'SingleApp',
      ]);
      final calculator = apps.first;
      expect(calculator.id, 'msix:Microsoft.WindowsCalculator_8wekyb3d8bbwe');
      expect(calculator.source, SystemAppSource.windowsMsix);
      expect(calculator.version, '11.2210.0.0');
      expect(calculator.publisher, 'Microsoft Corporation');
      expect(
        calculator.installLocation,
        r'C:\Program Files\WindowsApps\Microsoft.WindowsCalculator',
      );
      expect(
        calculator.metadata['packageFullName'],
        'Microsoft.WindowsCalculator_11.2210.0.0_x64__8wekyb3d8bbwe',
      );
      expect(
        calculator.metadata['packageFamilyName'],
        'Microsoft.WindowsCalculator_8wekyb3d8bbwe',
      );
      expect(calculator.metadata['primaryAppId'], 'App');
      expect(calculator.metadata['signatureKind'], 'Store');
      final single = apps.last;
      expect(single.id, 'msix:SingleApp_abc');
      expect(single.publisher, 'Contoso');
      expect(single.metadata.containsKey('primaryAppId'), isFalse);
      expect(parseWindowsAppxEntries(''), isEmpty);
    });
  });

  group('winget table parsing', () {
    test('parses five-column installed apps including localized headers', () {
      final output = wingetTable(
        headers: const ['Name', 'Id', 'Version', 'Available', 'Source'],
        rows: const [
          ['Mozilla Firefox', 'Mozilla.Firefox', '120.0', '121.0', 'winget'],
          ['Notepad++', 'Notepad++.Notepad++', '8.5.8', '', 'winget'],
          ['Truncated', 'Microsoft.VCRedist…', '14.0', '', 'winget'],
        ],
      );
      final apps = parseWingetInstalledApps(output);
      expect(apps, hasLength(3));
      expect(apps[0].name, 'Mozilla Firefox');
      expect(apps[0].id, 'Mozilla.Firefox');
      expect(apps[0].version, '120.0');
      expect(apps[0].availableVersion, '121.0');
      expect(apps[0].source, 'winget');
      expect(apps[1].availableVersion, isNull);
      expect(apps[2].id, 'Microsoft.VCRedist…');
      final localized = wingetTable(
        headers: const ['Name', 'ID', 'Version', 'Verfügbar', 'Quelle'],
        rows: const [
          ['Firefox', 'Mozilla.Firefox', '120.0', '121.0', 'winget'],
        ],
      );
      final localizedApps = parseWingetInstalledApps(localized);
      expect(localizedApps.single.availableVersion, '121.0');
      expect(localizedApps.single.source, 'winget');
    });

    test('parses four-column list output', () {
      final output = wingetTable(
        headers: const ['Name', 'Id', 'Version', 'Source'],
        rows: const [
          ['7-Zip', '7zip.7zip', '23.01', 'winget'],
        ],
        starts: const [0, 40, 80, 110],
      );
      final app = parseWingetInstalledApps(output).single;
      expect(app.source, 'winget');
      expect(app.availableVersion, isNull);
    });

    test('parses multiple tables and ignores summaries', () {
      final first = wingetTable(
        headers: const ['Name', 'Id', 'Version', 'Source'],
        rows: const [
          ['Paint 3D', 'Microsoft.MSPaint_8wekyb3d8bbwe', '6.2009.30067.0', ''],
        ],
        starts: const [0, 40, 80, 110],
      );
      final second = wingetTable(
        headers: const ['Name', 'Id', 'Version', 'Available', 'Source'],
        rows: const [
          ['Firefox', 'Mozilla.Firefox', '120.0', '121.0', 'winget'],
        ],
      );
      final output = '$first\n$second\n2 upgrades available.\n';
      final apps = parseWingetInstalledApps(output);
      expect(apps.map((e) => e.id), [
        'Microsoft.MSPaint_8wekyb3d8bbwe',
        'Mozilla.Firefox',
      ]);
      expect(apps.last.availableVersion, '121.0');
    });

    test('parses upgrade rows and filters unusable entries', () {
      final output = wingetTable(
        headers: const ['Name', 'Id', 'Version', 'Available', 'Source'],
        rows: const [
          ['Mozilla Firefox', 'Mozilla.Firefox', '120.0', '121.0', 'winget'],
          ['Stardock Curtains', 'Stardock.Curtains', '1.2', '1.19.1', 'winget'],
          ['Up To Date', 'Example.UpToDate', '1.0', '', 'winget'],
          ['Truncated', 'Microsoft.VCRedist…', '14.0', '14.1', 'winget'],
        ],
      );
      final updates = parseWingetUpgradeRows(output);
      expect(updates.map((e) => e.id), [
        'Mozilla.Firefox',
        'Stardock.Curtains',
      ]);
      expect(updates.first.installedVersion, '120.0');
      expect(updates.first.availableVersion, '121.0');
      final item = updates.first.toUpdateItem();
      expect(item.source, DesktopUpdateSource.winget);
      expect(item.id, 'Mozilla.Firefox');
      expect(
        parseWingetUpgradeRows(
          'No installed package found matching input criteria.',
        ),
        isEmpty,
      );
    });
  });

  group('WindowsInventoryReader', () {
    test('runs both PowerShell inventories and combines results', () async {
      final runner = FakeRunner();
      final reader = WindowsInventoryReader(runner: runner.call);
      runner.handlers.addAll([
        (_) =>
            const AppManagerProcessResult(exitCode: 0, stdout: registryFixture),
        (_) => const AppManagerProcessResult(exitCode: 0, stdout: appxFixture),
      ]);
      final apps = await reader.listInstalledApps();
      expect(runner.commands, hasLength(2));
      expect(runner.commands.first.executable, 'powershell.exe');
      expect(
        runner.commands.first.arguments.join(' '),
        contains('ConvertTo-Json'),
      );
      expect(runner.commands.first.arguments.last, contains('Uninstall'));
      expect(runner.commands.last.arguments.last, contains('Get-AppxPackage'));
      expect(apps.map((e) => e.name), [
        'Example App',
        'Microsoft.WindowsCalculator',
        'Second App',
        'SingleApp',
      ]);
    });

    test('tolerates one failing source but throws when both fail', () async {
      final runner = FakeRunner();
      final reader = WindowsInventoryReader(runner: runner.call);
      runner.handlers.addAll([
        (_) => const AppManagerProcessResult(
          exitCode: 1,
          stderr: 'registry failed',
        ),
        (_) => const AppManagerProcessResult(exitCode: 0, stdout: appxFixture),
      ]);
      final apps = await reader.listInstalledApps();
      expect(apps.map((e) => e.name), [
        'Microsoft.WindowsCalculator',
        'SingleApp',
      ]);
      runner.handlers.addAll([
        (_) => const AppManagerProcessResult(
          exitCode: 1,
          stderr: 'registry failed',
        ),
        (_) =>
            const AppManagerProcessResult(exitCode: 1, stderr: 'appx failed'),
      ]);
      await expectLater(
        () => reader.listInstalledApps(),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.commandFailed,
          ),
        ),
      );
    });
  });

  group('WindowsAppManager inventory and updates', () {
    WindowsAppManager managerWith(
      FakeRunner runner, {
      Set<String> existingFiles = const {},
    }) {
      return WindowsAppManager(
        runner: runner.call,
        fileExists: existingFiles.contains,
      );
    }

    test('merges registry, Store and winget apps without duplicates', () async {
      final runner = FakeRunner();
      final manager = managerWith(runner);
      final registryJson = jsonEncode([
        {
          'Hive': 'HKLM',
          'View': '64',
          'Key': 'FirefoxKey',
          'DisplayName': 'Mozilla Firefox',
          'DisplayVersion': '120.0',
          'UninstallString': 'MsiExec.exe /I{GUID}',
        },
      ]);
      final wingetOutput = wingetTable(
        headers: const ['Name', 'Id', 'Version', 'Available', 'Source'],
        rows: const [
          ['Mozilla Firefox', 'Mozilla.Firefox', '120.0', '121.0', 'winget'],
          ['Git', 'Git.Git', '2.40.0', '', 'winget'],
          ['Broken', 'Microsoft.VCRedist…', '14.0', '', 'winget'],
        ],
      );
      runner.handlers.addAll([
        (_) => AppManagerProcessResult(exitCode: 0, stdout: registryJson),
        (_) => const AppManagerProcessResult(exitCode: 0, stdout: '[]'),
        (_) => AppManagerProcessResult(exitCode: 0, stdout: wingetOutput),
      ]);
      final apps = await manager.listInstalledApps();
      expect(runner.commands, hasLength(3));
      expect(runner.commands.last.arguments, [
        'list',
        '--include-unknown',
        '--accept-source-agreements',
        '--disable-interactivity',
      ]);
      expect(apps.map((e) => e.name), ['Git', 'Mozilla Firefox']);
      final firefox = apps.singleWhere((e) => e.name == 'Mozilla Firefox');
      expect(firefox.source, SystemAppSource.windowsRegistry);
      expect(firefox.metadata['wingetId'], 'Mozilla.Firefox');
      expect(firefox.metadata['wingetAvailableVersion'], '121.0');
      expect(firefox.metadata['wingetSource'], 'winget');
      final git = apps.singleWhere((e) => e.name == 'Git');
      expect(git.source, SystemAppSource.winget);
      expect(git.id, 'winget:Git.Git');
      expect(git.metadata['wingetId'], 'Git.Git');
    });

    test('keeps registry and Store apps when winget fails', () async {
      final runner = FakeRunner();
      final manager = managerWith(runner);
      runner.handlers.addAll([
        (_) =>
            const AppManagerProcessResult(exitCode: 0, stdout: registryFixture),
        (_) => const AppManagerProcessResult(exitCode: 0, stdout: appxFixture),
        (_) => const AppManagerProcessResult(
          exitCode: 1,
          stderr: 'winget missing',
        ),
      ]);
      final apps = await manager.listInstalledApps();
      expect(apps.map((e) => e.name), [
        'Example App',
        'Microsoft.WindowsCalculator',
        'Second App',
        'SingleApp',
      ]);
    });

    test('checks updates and handles no-update output', () async {
      final runner = FakeRunner();
      final manager = managerWith(runner);
      final output = wingetTable(
        headers: const ['Name', 'Id', 'Version', 'Available', 'Source'],
        rows: const [
          ['Mozilla Firefox', 'Mozilla.Firefox', '120.0', '121.0', 'winget'],
        ],
      );
      runner.handlers.add(
        (_) => AppManagerProcessResult(exitCode: 0, stdout: output),
      );
      final updates = await manager.checkUpdates();
      expect(updates.single.id, 'Mozilla.Firefox');
      expect(runner.commands.single.arguments.first, 'upgrade');
      runner.handlers.add(
        (_) => const AppManagerProcessResult(
          exitCode: 1,
          stdout: 'No installed package found matching input criteria.',
        ),
      );
      expect(await manager.checkUpdates(), isEmpty);
      runner.handlers.add(
        (_) => const AppManagerProcessResult(
          exitCode: 1,
          stderr: 'winget crashed',
        ),
      );
      await expectLater(
        () => manager.checkUpdates(),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.commandFailed,
          ),
        ),
      );
    });
  });

  group('WindowsAppManager actions', () {
    WindowsAppManager managerWith(
      FakeRunner runner, {
      Set<String> existingFiles = const {},
      String wingetExecutable = 'winget',
      String powershellExecutable = 'powershell.exe',
    }) {
      return WindowsAppManager(
        runner: runner.call,
        fileExists: existingFiles.contains,
        wingetExecutable: wingetExecutable,
        powershellExecutable: powershellExecutable,
      );
    }

    test('builds launch commands for desktop and Store apps', () async {
      final runner = FakeRunner();
      final manager = managerWith(runner, powershellExecutable: 'pwsh.exe');
      final registry = makeApp(
        launchTarget: r'C:\Program Files\Example\example.exe',
      );
      final launch = await manager.launch(registry);
      expect(launch.succeeded, isTrue);
      expect(runner.commands.single.executable, 'pwsh.exe');
      expect(
        runner.commands.single.arguments.last,
        r"Start-Process -FilePath 'C:\Program Files\Example\example.exe'",
      );
      final store = makeApp(
        id: 'msix:Family_abc',
        name: 'Store App',
        source: SystemAppSource.windowsMsix,
        metadata: const {
          'packageFamilyName': 'Family_abc',
          'primaryAppId': 'App',
        },
      );
      final storeCommand = manager.launchCommand(store);
      expect(storeCommand.executable, 'explorer.exe');
      expect(storeCommand.arguments, ['shell:AppsFolder\\Family_abc!App']);
      expect(
        () => manager.launchCommand(
          makeApp(
            id: 'msix:x',
            name: 'No App ID',
            source: SystemAppSource.windowsMsix,
            metadata: const {'packageFamilyName': 'Family_abc'},
          ),
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.unsupportedAction,
          ),
        ),
      );
      expect(
        () => manager.launchCommand(makeApp(name: 'No Target')),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.unsupportedAction,
          ),
        ),
      );
      expect(
        () => manager.launchCommand(makeApp(launchTarget: r'relative\app.exe')),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
    });

    test('parses uninstall command lines safely', () {
      final quoted = parseWindowsUninstallString(
        r'"C:\Program Files\Second App\unins000.exe" /SILENT',
      )!;
      expect(quoted.executable, r'C:\Program Files\Second App\unins000.exe');
      expect(quoted.arguments, ['/SILENT']);
      final unquoted = parseWindowsUninstallString(
        r'C:\Program Files\App\unins.exe /S /log "C:\Temp\log.txt"',
      )!;
      expect(unquoted.executable, r'C:\Program Files\App\unins.exe');
      expect(unquoted.arguments, ['/S', '/log', r'C:\Temp\log.txt']);
      final msi = parseWindowsUninstallString('MsiExec.exe /I{1111-AAAA}')!;
      expect(msi.executable, 'MsiExec.exe');
      expect(msi.arguments, ['/I{1111-AAAA}']);
      expect(parseWindowsUninstallString('   '), isNull);
      expect(parseWindowsUninstallString(null), isNull);
      expect(parseWindowsUninstallString('"unterminated'), isNull);
      expect(tokenizeWindowsCommandLine('a "b c" d'), ['a', 'b c', 'd']);
    });

    test('plans uninstall commands for MSI, uninstallers, Store and winget', () {
      final runner = FakeRunner();
      final manager = managerWith(
        runner,
        existingFiles: {r'C:\Program Files\Second App\unins000.exe'},
      );
      final msi = makeApp(uninstallCommand: r'MsiExec.exe /I{1111-AAAA}');
      final msiPlan = manager.planUninstall(msi);
      expect(msiPlan.requiresConfirmation, isTrue);
      expect(
        msiPlan.commands.single,
        const AppManagerCommand('msiexec.exe', ['/x{1111-AAAA}']),
      );
      final official = makeApp(
        id: 'registry:official',
        name: 'Second App',
        uninstallCommand: r'"C:\Program Files\Second App\unins000.exe" /SILENT',
      );
      final officialPlan = manager.planUninstall(official);
      expect(
        officialPlan.commands.single.executable,
        r'C:\Program Files\Second App\unins000.exe',
      );
      expect(officialPlan.commands.single.arguments, ['/SILENT']);
      final missingUninstaller = makeApp(
        id: 'registry:missing',
        uninstallCommand: r'"C:\Program Files\Gone\unins.exe" /S',
        metadata: const {'wingetId': 'Example.Gone'},
      );
      final fallbackPlan = manager.planUninstall(missingUninstaller);
      expect(fallbackPlan.commands.single.executable, 'winget');
      expect(fallbackPlan.commands.single.arguments, [
        'uninstall',
        '--id',
        'Example.Gone',
        '--exact',
        '--accept-source-agreements',
      ]);
      final wingetApp = makeApp(
        id: 'winget:Mozilla.Firefox',
        name: 'Firefox',
        source: SystemAppSource.winget,
        metadata: const {'wingetId': 'Mozilla.Firefox'},
      );
      expect(
        manager.planUninstall(wingetApp).commands.single.arguments.first,
        'uninstall',
      );
      final store = makeApp(
        id: 'msix:Family_abc',
        name: 'Store App',
        source: SystemAppSource.windowsMsix,
        metadata: const {'packageFullName': 'SingleApp_1.0.0.0_x64__abc'},
      );
      final storePlan = manager.planUninstall(store);
      expect(storePlan.commands.single.executable, 'powershell.exe');
      expect(
        storePlan.commands.single.arguments.last,
        "Get-AppxPackage -PackageFullName 'SingleApp_1.0.0.0_x64__abc' | Remove-AppxPackage",
      );
      expect(
        () => manager.planUninstall(makeApp(name: 'No Uninstaller')),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.notFound,
          ),
        ),
      );
      expect(
        () => manager.planUninstall(
          makeApp(
            id: 'msix:x',
            name: 'No Package',
            source: SystemAppSource.windowsMsix,
            metadata: const {},
          ),
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.unsupportedAction,
          ),
        ),
      );
    });

    test('requires confirmation and reports command failures', () async {
      final runner = FakeRunner();
      final manager = managerWith(runner);
      final app = makeApp(uninstallCommand: 'MsiExec.exe /I{1111-AAAA}');
      await expectLater(
        () => manager.uninstall(app, confirmed: false),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.consentRequired,
          ),
        ),
      );
      expect(runner.commands, isEmpty);
      final result = await manager.uninstall(app, confirmed: true);
      expect(result.succeeded, isTrue);
      expect(runner.commands.single.executable, 'msiexec.exe');
      runner.handlers.add(
        (_) => const AppManagerProcessResult(exitCode: 5, stderr: 'failed'),
      );
      await expectLater(
        () => manager.uninstall(app, confirmed: true),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.commandFailed,
          ),
        ),
      );
    });

    test('installs files and winget packages only with confirmation', () async {
      final runner = FakeRunner();
      final files = {
        r'C:\Downloads\setup.msi',
        r'C:\Downloads\app.msix',
        r'C:\Downloads\setup.exe',
        r'C:\Downloads\archive.zip',
      };
      final manager = managerWith(runner, existingFiles: files);
      await expectLater(
        () => manager.installFromFile(
          r'C:\Downloads\setup.msi',
          confirmed: false,
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.consentRequired,
          ),
        ),
      );
      await expectLater(
        () => manager.installFromFile(
          r'C:\Downloads\missing.msi',
          confirmed: true,
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.notFound,
          ),
        ),
      );
      await expectLater(
        () => manager.installFromFile('relative.msi', confirmed: true),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
      await manager.installFromFile(r'C:\Downloads\setup.msi', confirmed: true);
      await manager.installFromFile(r'C:\Downloads\app.msix', confirmed: true);
      await manager.installFromFile(r'C:\Downloads\setup.exe', confirmed: true);
      expect(
        runner.commands[0],
        const AppManagerCommand('msiexec.exe', [
          '/i',
          r'C:\Downloads\setup.msi',
        ]),
      );
      expect(runner.commands[1].executable, 'powershell.exe');
      expect(
        runner.commands[1].arguments.last,
        r"Add-AppxPackage -Path 'C:\Downloads\app.msix'",
      );
      expect(
        runner.commands[2],
        const AppManagerCommand(r'C:\Downloads\setup.exe', [], detached: true),
      );
      await expectLater(
        () => manager.installFromFile(
          r'C:\Downloads\archive.zip',
          confirmed: true,
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.unsupportedAction,
          ),
        ),
      );
      await expectLater(
        () => manager.installFromWinget('Mozilla.Firefox', confirmed: false),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.consentRequired,
          ),
        ),
      );
      await expectLater(
        () => manager.installFromWinget('-bad; calc', confirmed: true),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
      await manager.installFromWinget('Mozilla.Firefox', confirmed: true);
      expect(runner.commands.last.arguments, [
        'install',
        '--id',
        'Mozilla.Firefox',
        '--exact',
        '--accept-source-agreements',
        '--accept-package-agreements',
      ]);
    });

    test('batch updates honor consent and stop on failure', () async {
      final runner = FakeRunner();
      final manager = managerWith(runner);
      const updates = [
        WingetUpdateInfo(
          id: 'Mozilla.Firefox',
          name: 'Firefox',
          installedVersion: '120.0',
          availableVersion: '121.0',
        ),
        WingetUpdateInfo(
          id: 'Git.Git',
          name: 'Git',
          installedVersion: '2.40.0',
          availableVersion: '2.41.0',
        ),
      ];
      final empty = await manager.batchUpdate(const [], confirmed: false);
      expect(empty.succeeded, isTrue);
      expect(runner.commands, isEmpty);
      await expectLater(
        () => manager.batchUpdate(updates, confirmed: false),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.consentRequired,
          ),
        ),
      );
      await expectLater(
        () => manager.batchUpdate(updates, confirmed: true, scheduled: true),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.consentRequired,
          ),
        ),
      );
      expect(runner.commands, isEmpty);
      final result = await manager.batchUpdate(
        updates,
        confirmed: true,
        scheduled: true,
        autoInstallConsented: true,
      );
      expect(result.commands, hasLength(2));
      expect(runner.commands.map((c) => c.arguments[2]), [
        'Mozilla.Firefox',
        'Git.Git',
      ]);
      runner.handlers.add(
        (_) => const AppManagerProcessResult(exitCode: 1, stderr: 'failed'),
      );
      await expectLater(
        () => manager.batchUpdate(updates, confirmed: true),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.commandFailed,
          ),
        ),
      );
      expect(runner.commands, hasLength(3));
    });
  });

  group('portable apps', () {
    test('inspects folders and picks a launch executable', () {
      final inspector = PortableFolderInspector(
        list: (_) => const [
          PortableFileEntry('MyApp.exe', 1000),
          PortableFileEntry('uninstall.exe', 500),
          PortableFileEntry('data/readme.txt', 2000),
          PortableFileEntry('Helper.exe', 100),
        ],
        directoryExists: (path) => path == r'C:\Portable\MyApp',
      );
      final info = inspector.inspect(r'C:\Portable\MyApp');
      expect(info.sizeBytes, 3600);
      expect(info.executableCandidates, ['MyApp.exe']);
      expect(info.executablePath, r'C:\Portable\MyApp\MyApp.exe');
      expect(
        () => inspector.inspect(r'C:\Portable\Missing'),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.notFound,
          ),
        ),
      );
      expect(
        () => inspector.inspect('Portable/MyApp'),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
      final empty = PortableFolderInspector(
        list: (_) => const [PortableFileEntry('readme.txt', 10)],
        directoryExists: (_) => true,
      ).inspect('/opt/empty');
      expect(empty.executablePath, isNull);
      expect(empty.sizeBytes, 10);
    });

    test('tracks portable folders and persists the list', () async {
      final dir = await Directory.systemTemp.createTemp('nexus_portable_test_');
      addTearDown(() async {
        if (await dir.exists()) await dir.delete(recursive: true);
      });
      final inspector = PortableFolderInspector(
        list: (_) => const [
          PortableFileEntry('App.exe', 4000),
          PortableFileEntry('unins000.exe', 1000),
        ],
        directoryExists: (path) => path == '/opt/App' || path == '/opt/Other',
      );
      final store = PortableAppStore();
      final entry = store.track(
        name: 'Portable App',
        folderPath: '/opt/App',
        inspector: inspector,
        trackedAt: DateTime.utc(2024, 5, 1),
      );
      expect(entry.id, 'portable:/opt/app');
      expect(entry.executablePath, '/opt/App/App.exe');
      expect(entry.sizeBytes, 5000);
      expect(store.apps.single.name, 'Portable App');
      final second = store.track(
        name: 'Other App',
        folderPath: '/opt/Other',
        inspector: inspector,
        id: 'other',
      );
      expect(store.apps.map((e) => e.name), ['Other App', 'Portable App']);
      store.track(
        name: 'Portable App Updated',
        folderPath: '/opt/App',
        inspector: inspector,
      );
      expect(store.apps, hasLength(2));
      expect(store.byId(entry.id)?.name, 'Portable App Updated');
      expect(second.id, 'other');
      expect(store.untrack('other'), isTrue);
      expect(store.untrack('other'), isFalse);
      final file = File('${dir.path}/portable.json');
      await store.saveToFile(file);
      final loaded = PortableAppStore();
      await loaded.loadFromFile(file);
      expect(loaded.apps.single.id, entry.id);
      expect(loaded.apps.single.trackedAt, DateTime.utc(2024, 5, 1));
      await loaded.loadFromFile(File('${dir.path}/missing.json'));
      expect(loaded.apps, hasLength(1));
      expect(
        () => PortableAppStore.fromJson(const {'apps': 'bad'}),
        throwsA(isA<AppManagerException>()),
      );
      expect(
        () => PortableApp.fromJson(const {
          'id': '',
          'name': 'x',
          'folderPath': '/x',
        }),
        throwsA(isA<AppManagerException>()),
      );
      expect(
        () => store.track(
          name: ' ',
          folderPath: '/opt/App',
          inspector: inspector,
        ),
        throwsA(isA<AppManagerException>()),
      );
    });
  });
}

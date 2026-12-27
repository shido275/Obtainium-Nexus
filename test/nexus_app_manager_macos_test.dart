import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/app_manager/app_manager_common.dart';
import 'package:obtainium/nexus/app_manager/macos_actions.dart';
import 'package:obtainium/nexus/app_manager/macos_inventory.dart';
import 'package:obtainium/nexus/app_manager/system_app.dart';

class FakeRunner {
  final List<AppManagerCommand> commands = [];
  final List<AppManagerProcessResult> _queued = [];
  AppManagerProcessResult Function(AppManagerCommand)? handler;

  void enqueue(AppManagerProcessResult result) => _queued.add(result);

  Future<AppManagerProcessResult> call(AppManagerCommand command) async {
    commands.add(command);
    if (_queued.isNotEmpty) return _queued.removeAt(0);
    final custom = handler;
    if (custom != null) return custom(command);
    return const AppManagerProcessResult(exitCode: 0);
  }
}

class FakeMacFileSystem implements MacFileSystem {
  @override
  final String homeDirectory;

  final Map<String, List<int>> files;
  final Map<String, List<String>> directories;

  FakeMacFileSystem({
    this.homeDirectory = '/Users/tester',
    Map<String, List<int>>? files,
    Map<String, List<String>>? directories,
  }) : files = files ?? {},
       directories = directories ?? {};

  void addDirectory(String path, [List<String> children = const []]) {
    directories[path] = children;
  }

  void addFile(String path, [List<int> bytes = const [1, 2, 3]]) {
    files[path] = bytes;
  }

  @override
  String get trashDirectory => '$homeDirectory/.Trash';

  @override
  bool exists(String path) =>
      files.containsKey(path) || directories.containsKey(path);

  @override
  bool isDirectory(String path) => directories.containsKey(path);

  @override
  List<String> listDirectory(String path) => directories[path] ?? const [];

  @override
  List<int>? readBytes(String path) => files[path];
}

const String xcodePlist = '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.apple.dt.Xcode</string>
  <key>CFBundleName</key><string>Xcode</string>
  <key>CFBundleShortVersionString</key><string>15.0</string>
  <key>CFBundleVersion</key><string>15A240d</string>
  <key>LSMinimumSystemVersion</key><string>13.5</string>
  <key>CFBundleExecutable</key><string>Xcode</string>
</dict>
</plist>''';

const String notesPlist = '''<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>CFBundleIdentifier</key><string>com.apple.Notes</string>
  <key>CFBundleName</key><string>Notes</string>
  <key>CFBundleDisplayName</key><string>Notes Display</string>
  <key>CFBundleVersion</key><string>1.0</string>
</dict>
</plist>''';

const String personalPlist = '''<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>CFBundleName</key><string>Personal</string>
  <key>CFBundleShortVersionString</key><string>3.2.1</string>
</dict>
</plist>''';

const String hdiutilPlist = '''<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>system-entities</key>
  <array>
    <dict>
      <key>content-hint</key><string>GUID_partition_scheme</string>
    </dict>
    <dict>
      <key>dev-entry</key><string>/dev/disk4s1</string>
      <key>mount-point</key><string>/Volumes/MyApp</string>
    </dict>
  </array>
</dict>
</plist>''';

MacOsAppManager managerWith(
  FakeRunner runner,
  FakeMacFileSystem fs, {
  String brewExecutable = 'brew',
  String masExecutable = 'mas',
}) {
  return MacOsAppManager(
    runner: runner.call,
    fileSystem: fs,
    brewExecutable: brewExecutable,
    masExecutable: masExecutable,
  );
}

void main() {
  group('plist parsing', () {
    test('parses dictionaries, arrays and scalar types', () {
      const xml = '''<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>Name</key><string>Example</string>
  <key>Count</key><integer>42</integer>
  <key>Ratio</key><real>1.5</real>
  <key>Enabled</key><true/>
  <key>Disabled</key><false/>
  <key>Items</key><array><string>a</string><integer>2</integer></array>
  <key>Nested</key><dict><key>Inner</key><string>value</string></dict>
  <key>When</key><date>2024-01-02T03:04:05Z</date>
  <key>Blob</key><data>AQID</data>
  <key>Empty</key><string></string>
</dict>
</plist>''';
      final parsed = parseXmlPlist(xml) as Map<String, dynamic>;
      expect(parsed['Name'], 'Example');
      expect(parsed['Count'], 42);
      expect(parsed['Ratio'], 1.5);
      expect(parsed['Enabled'], isTrue);
      expect(parsed['Disabled'], isFalse);
      expect(parsed['Items'], ['a', 2]);
      expect(parsed['Nested'], {'Inner': 'value'});
      expect(parsed['When'], '2024-01-02T03:04:05Z');
      expect(parsed['Blob'], 'AQID');
      expect(parsed['Empty'], '');
    });

    test('rejects invalid plist documents', () {
      expect(
        () => parseXmlPlist('<not-xml'),
        throwsA(isA<AppManagerException>()),
      );
      expect(
        () => parseXmlPlist('<dict></dict>'),
        throwsA(isA<AppManagerException>()),
      );
      expect(parseXmlPlist('<plist version="1.0"></plist>'), isNull);
    });

    test('extracts bundle metadata with display name precedence', () {
      final info = MacAppBundleInfo.fromInfoPlist(
        '/Applications/Notes.app',
        parseXmlPlist(notesPlist) as Map<String, dynamic>,
      );
      expect(info.resolvedName, 'Notes Display');
      expect(info.name, 'Notes');
      expect(info.bundleId, 'com.apple.Notes');
      expect(info.shortVersion, isNull);
      expect(info.buildVersion, '1.0');
      final fallback = MacAppBundleInfo.fromInfoPlist(
        '/Applications/Some Folder.app',
        const {},
      );
      expect(fallback.resolvedName, 'Some Folder');
      expect(fallback.bundleId, isNull);
    });
  });

  group('application inventory', () {
    FakeMacFileSystem buildFs() {
      final fs = FakeMacFileSystem();
      fs.addDirectory('/Applications', [
        '/Applications/Xcode.app',
        '/Applications/Notes.app',
        '/Applications/Notes.app/Contents/Info.plist',
        '/Applications/readme.txt',
        '/Applications/NotAnApp.app',
      ]);
      fs.addDirectory('/Applications/Xcode.app');
      fs.addDirectory('/Applications/Xcode.app/Contents');
      fs.addFile(
        '/Applications/Xcode.app/Contents/Info.plist',
        xcodePlist.codeUnits,
      );
      fs.addDirectory('/Applications/Xcode.app/Contents/Resources');
      fs.addFile('/Applications/Xcode.app/Contents/Resources/AppIcon.icns');
      fs.addDirectory('/Applications/Notes.app');
      fs.addDirectory('/Applications/Notes.app/Contents');
      fs.addFile('/Applications/Notes.app/Contents/Info.plist', [
        0x62,
        0x70,
        0x6c,
        0x69,
        0x73,
        0x74,
        0x30,
        0x30,
      ]);
      fs.addFile('/Applications/NotAnApp.app');
      fs.addDirectory('/Users/tester/Applications', [
        '/Users/tester/Applications/Personal.app',
        '/Users/tester/Applications/Broken.app',
      ]);
      fs.addDirectory('/Users/tester/Applications/Personal.app');
      fs.addDirectory('/Users/tester/Applications/Personal.app/Contents');
      fs.addFile(
        '/Users/tester/Applications/Personal.app/Contents/Info.plist',
        personalPlist.codeUnits,
      );
      fs.addDirectory('/Users/tester/Applications/Broken.app');
      fs.addDirectory('/Users/tester/Applications/Broken.app/Contents');
      return fs;
    }

    test(
      'reads XML and binary plists, falls back on unreadable bundles',
      () async {
        final fs = buildFs();
        final runner = FakeRunner();
        runner.handler = (command) {
          if (command.executable == 'plutil') {
            final path = command.arguments.last;
            if (path == '/Applications/Notes.app/Contents/Info.plist') {
              return const AppManagerProcessResult(
                exitCode: 0,
                stdout: notesPlist,
              );
            }
            return const AppManagerProcessResult(
              exitCode: 1,
              stderr: 'no plist',
            );
          }
          return const AppManagerProcessResult(exitCode: 0);
        };
        final reader = MacOsInventoryReader(
          runner: runner.call,
          fileSystem: fs,
        );
        final apps = await reader.readApplications();
        expect(apps.map((e) => e.name), [
          'Broken',
          'Notes Display',
          'Personal',
          'Xcode',
        ]);
        final xcode = apps.singleWhere((e) => e.name == 'Xcode');
        expect(xcode.id, 'macapp:com.apple.dt.Xcode');
        expect(xcode.version, '15.0');
        expect(xcode.installLocation, '/Applications/Xcode.app');
        expect(xcode.launchTarget, '/Applications/Xcode.app');
        expect(
          xcode.iconPath,
          '/Applications/Xcode.app/Contents/Resources/AppIcon.icns',
        );
        expect(xcode.metadata['bundleId'], 'com.apple.dt.Xcode');
        expect(xcode.metadata['bundlePath'], '/Applications/Xcode.app');
        expect(
          xcode.metadata['executablePath'],
          '/Applications/Xcode.app/Contents/MacOS/Xcode',
        );
        expect(xcode.metadata['buildVersion'], '15A240d');
        expect(xcode.metadata['minimumSystemVersion'], '13.5');
        final notes = apps.singleWhere((e) => e.name == 'Notes Display');
        expect(notes.version, '1.0');
        expect(notes.iconPath, isNull);
        expect(notes.metadata['bundleId'], 'com.apple.Notes');
        final personal = apps.singleWhere((e) => e.name == 'Personal');
        expect(personal.id, 'macapp:/Users/tester/Applications/Personal.app');
        expect(personal.version, '3.2.1');
        final broken = apps.singleWhere((e) => e.name == 'Broken');
        expect(broken.id, 'macapp:/Users/tester/Applications/Broken.app');
        expect(broken.version, isNull);
        expect(broken.metadata, {
          'bundlePath': '/Users/tester/Applications/Broken.app',
        });
      },
    );

    test('reads Homebrew and App Store inventories', () async {
      final fs = buildFs();
      final runner = FakeRunner();
      runner.handler = (command) {
        if (command.executable == 'brew') {
          if (command.arguments.contains('--cask')) {
            return const AppManagerProcessResult(
              exitCode: 0,
              stdout: 'visual-studio-code 1.84.2\n',
            );
          }
          return const AppManagerProcessResult(
            exitCode: 0,
            stdout: 'git 2.42.0\npython@3.12 3.12.1_1 3.12.2\n',
          );
        }
        if (command.executable == 'mas') {
          return const AppManagerProcessResult(
            exitCode: 0,
            stdout: '497799835 Xcode (15.0)\n',
          );
        }
        if (command.executable == 'plutil') {
          if (command.arguments.last ==
              '/Applications/Notes.app/Contents/Info.plist') {
            return const AppManagerProcessResult(
              exitCode: 0,
              stdout: notesPlist,
            );
          }
          return const AppManagerProcessResult(exitCode: 1);
        }
        return const AppManagerProcessResult(exitCode: 0);
      };
      final reader = MacOsInventoryReader(runner: runner.call, fileSystem: fs);
      final apps = await reader.listInstalledApps();
      expect(
        apps.map((e) => e.id),
        containsAll([
          'macapp:com.apple.dt.Xcode',
          'brew-cask:visual-studio-code',
          'brew-formula:git',
          'brew-formula:python@3.12',
          'mas:497799835',
        ]),
      );
      final cask = apps.singleWhere(
        (e) => e.id == 'brew-cask:visual-studio-code',
      );
      expect(cask.version, '1.84.2');
      expect(cask.source, SystemAppSource.homebrewCask);
      expect(cask.metadata['token'], 'visual-studio-code');
      final formula = apps.singleWhere(
        (e) => e.id == 'brew-formula:python@3.12',
      );
      expect(formula.version, '3.12.2');
      expect(formula.metadata['installedVersions'], '3.12.1_1, 3.12.2');
      final mas = apps.singleWhere((e) => e.id == 'mas:497799835');
      expect(mas.version, '15.0');
      expect(mas.publisher, 'Mac App Store');
      expect(mas.metadata['masId'], '497799835');
    });

    test('tolerates missing brew and mas commands', () async {
      final fs = FakeMacFileSystem()..addDirectory('/Applications');
      final runner = FakeRunner();
      runner.handler = (command) {
        if (command.executable == 'brew' &&
            !command.arguments.contains('--cask')) {
          return const AppManagerProcessResult(
            exitCode: 0,
            stdout: 'git 2.42.0\n',
          );
        }
        return const AppManagerProcessResult(
          exitCode: 127,
          stderr: 'not found',
        );
      };
      final reader = MacOsInventoryReader(runner: runner.call, fileSystem: fs);
      final apps = await reader.listInstalledApps();
      expect(apps.map((e) => e.id), ['brew-formula:git']);
    });

    test('parses brew and mas output lists directly', () {
      final casks = parseBrewListVersions(
        'firefox 121.0\nbad/token 1.0\n',
        cask: true,
      );
      expect(casks.single.id, 'brew-cask:firefox');
      expect(casks.single.source, SystemAppSource.homebrewCask);
      final formulae = parseBrewListVersions('git 2.42.0\n', cask: false);
      expect(formulae.single.source, SystemAppSource.homebrewFormula);
      expect(formulae.single.version, '2.42.0');
      final masApps = parseMasList(
        '497799835 Xcode (15.0)\n123456 Some App (Beta) (1.2)\ninvalid line\n',
      );
      expect(masApps.map((e) => e.name), ['Some App (Beta)', 'Xcode']);
      expect(masApps.map((e) => e.version), ['1.2', '15.0']);
      expect(parseMasList(''), isEmpty);
    });
  });

  group('update parsing', () {
    test('parses Homebrew outdated JSON for formulae and casks', () {
      const output = '''
{
  "formulae": [
    {"name": "git", "installed_versions": ["2.41.0", "2.42.0"], "current_version": "2.43.0", "pinned": false},
    {"name": "pinned-app", "installed_versions": ["1.0"], "current_version": "2.0", "pinned": true},
    {"name": "bad/token", "installed_versions": ["1.0"], "current_version": "2.0"}
  ],
  "casks": [
    {"name": "firefox", "installed_versions": ["120.0"], "current_version": "121.0", "pinned": false}
  ]
}
''';
      final updates = parseBrewOutdatedJson(output);
      expect(updates.map((e) => e.id), ['git', 'firefox']);
      final git = updates.first;
      expect(git.source, DesktopUpdateSource.brewFormula);
      expect(git.installedVersion, '2.42.0');
      expect(git.availableVersion, '2.43.0');
      expect(git.toUpdateItem().source, DesktopUpdateSource.brewFormula);
      expect(updates.last.source, DesktopUpdateSource.brewCask);
      expect(parseBrewOutdatedJson(''), isEmpty);
      expect(parseBrewOutdatedJson('[]'), isEmpty);
      expect(parseBrewOutdatedJson('{"formulae": []}'), isEmpty);
      expect(
        () => parseBrewOutdatedJson('not json'),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.commandFailed,
          ),
        ),
      );
    });

    test('parses mas outdated lines', () {
      final updates = parseMasOutdated(
        '497799835 Xcode (15.0 -> 15.1)\n123456 Test App (1.0 -> 1.2)\nunknown\n',
      );
      expect(updates.map((e) => e.id), ['497799835', '123456']);
      expect(updates.first.name, 'Xcode');
      expect(updates.first.installedVersion, '15.0');
      expect(updates.first.availableVersion, '15.1');
      expect(updates.first.source, DesktopUpdateSource.macAppStore);
      expect(parseMasOutdated(''), isEmpty);
    });

    test('reads updates and tolerates tool failures', () async {
      final runner = FakeRunner();
      runner.handler = (command) {
        if (command.executable == 'brew' &&
            command.arguments.first == 'outdated') {
          return const AppManagerProcessResult(
            exitCode: 0,
            stdout:
                '{"formulae":[{"name":"git","installed_versions":["2.41.0"],"current_version":"2.42.0"}],"casks":[]}',
          );
        }
        if (command.executable == 'mas' &&
            command.arguments.first == 'outdated') {
          return const AppManagerProcessResult(
            exitCode: 0,
            stdout: '497799835 Xcode (15.0 -> 15.1)\n',
          );
        }
        return const AppManagerProcessResult(exitCode: 0);
      };
      final reader = MacOsInventoryReader(
        runner: runner.call,
        fileSystem: FakeMacFileSystem(),
      );
      final updates = await reader.readUpdates();
      expect(updates.map((e) => e.id), ['git', '497799835']);
      runner.handler = (_) => const AppManagerProcessResult(exitCode: 127);
      expect(await reader.readUpdates(), isEmpty);
    });
  });

  group('leftover scanner', () {
    FakeMacFileSystem buildFs() {
      final fs = FakeMacFileSystem();
      fs.addDirectory('/Users/tester/Library/Application Support', [
        '/Users/tester/Library/Application Support/com.example.app',
        '/Users/tester/Library/Application Support/Other App',
      ]);
      fs.addDirectory('/Users/tester/Library/Preferences', [
        '/Users/tester/Library/Preferences/com.example.app.plist',
        '/Users/tester/Library/Preferences/com.other.app.plist',
      ]);
      fs.addDirectory('/Users/tester/Library/Caches', [
        '/Users/tester/Library/Caches/com.example.app.helper',
        '/Users/tester/Library/Caches/Example App.savedState',
      ]);
      fs.addDirectory('/Users/tester/Library/Saved Application State', [
        '/Users/tester/Library/Saved Application State/com.example.app.savedState',
      ]);
      return fs;
    }

    test('finds matching support files by bundle ID and app name', () {
      final fs = buildFs();
      final scanner = MacLeftoverScanner(fs);
      final leftovers = scanner.findLeftovers(
        bundleId: 'com.example.app',
        appName: 'Example App',
      );
      expect(leftovers, [
        '/Users/tester/Library/Application Support/com.example.app',
        '/Users/tester/Library/Caches/Example App.savedState',
        '/Users/tester/Library/Caches/com.example.app.helper',
        '/Users/tester/Library/Preferences/com.example.app.plist',
        '/Users/tester/Library/Saved Application State/com.example.app.savedState',
      ]);
      expect(scanner.findLeftovers(bundleId: 'com.other.app'), [
        '/Users/tester/Library/Preferences/com.other.app.plist',
      ]);
      expect(scanner.findLeftovers(), isEmpty);
      expect(
        scanner.findLeftovers(
          bundleId: 'com.example.app',
          homeDirectory: '/Users/nobody',
        ),
        isEmpty,
      );
    });
  });

  group('MacOsAppManager actions', () {
    test('builds launch commands', () async {
      final runner = FakeRunner();
      final manager = managerWith(runner, FakeMacFileSystem());
      const app = SystemApp(
        id: 'macapp:com.example.app',
        name: 'Example',
        installLocation: '/Applications/Example.app',
        source: SystemAppSource.macosApplication,
        metadata: {'bundleId': 'com.example.app'},
      );
      final result = await manager.launch(app);
      expect(result.succeeded, isTrue);
      expect(
        runner.commands.single,
        const AppManagerCommand('open', ['/Applications/Example.app']),
      );
      const byId = SystemApp(
        id: 'macapp:com.only.id',
        name: 'By ID',
        source: SystemAppSource.macosApplication,
        metadata: {'bundleId': 'com.only.id'},
      );
      expect(
        manager.launchCommand(byId),
        const AppManagerCommand('open', ['-b', 'com.only.id']),
      );
      expect(
        () => manager.launchCommand(
          const SystemApp(
            id: 'brew-formula:git',
            name: 'git',
            source: SystemAppSource.homebrewFormula,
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
        () => manager.launchCommand(
          const SystemApp(
            id: 'macapp:bad',
            name: 'Bad',
            source: SystemAppSource.macosApplication,
            metadata: {'bundleId': 'bad id'},
          ),
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
      expect(
        () => manager.launchCommand(
          const SystemApp(
            id: 'macapp:relative',
            name: 'Relative',
            source: SystemAppSource.macosApplication,
            installLocation: 'relative/App.app',
          ),
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
    });

    test('plans uninstall for bundles, casks and formulae', () {
      final fs = FakeMacFileSystem();
      fs.addDirectory('/Applications', ['/Applications/My "App".app']);
      fs.addDirectory('/Applications/My "App".app');
      fs.addDirectory('/Users/tester/Library/Preferences', [
        '/Users/tester/Library/Preferences/com.example.myapp.plist',
      ]);
      final runner = FakeRunner();
      final manager = managerWith(runner, fs);
      const app = SystemApp(
        id: 'macapp:com.example.myapp',
        name: 'My App',
        installLocation: '/Applications/My "App".app',
        source: SystemAppSource.macosApplication,
        metadata: {
          'bundlePath': '/Applications/My "App".app',
          'bundleId': 'com.example.myapp',
        },
      );
      final plan = manager.planUninstall(app);
      expect(plan.requiresConfirmation, isTrue);
      expect(plan.leftoverPaths, [
        '/Users/tester/Library/Preferences/com.example.myapp.plist',
      ]);
      expect(plan.commands.single.executable, 'osascript');
      expect(plan.commands.single.arguments, [
        '-e',
        r'tell application "Finder" to delete POSIX file "/Applications/My \"App\".app"',
      ]);
      const cask = SystemApp(
        id: 'brew-cask:firefox',
        name: 'firefox',
        source: SystemAppSource.homebrewCask,
        metadata: {'token': 'firefox'},
      );
      final caskPlan = manager.planUninstall(cask);
      expect(
        caskPlan.commands.single,
        const AppManagerCommand('brew', ['uninstall', '--cask', 'firefox']),
      );
      const formula = SystemApp(
        id: 'brew-formula:git',
        name: 'git',
        source: SystemAppSource.homebrewFormula,
        metadata: {'token': 'git'},
      );
      expect(
        manager.planUninstall(formula).commands.single,
        const AppManagerCommand('brew', ['uninstall', 'git']),
      );
      const formulaWithoutMetadata = SystemApp(
        id: 'brew-formula:python@3.12',
        name: 'python@3.12',
        source: SystemAppSource.homebrewFormula,
      );
      expect(
        manager.planUninstall(formulaWithoutMetadata).commands.single.arguments,
        ['uninstall', 'python@3.12'],
      );
      expect(
        () => manager.planUninstall(
          const SystemApp(
            id: 'mas:497799835',
            name: 'Xcode',
            source: SystemAppSource.macAppStore,
            metadata: {'masId': '497799835'},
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
        () => manager.planUninstall(
          const SystemApp(
            id: 'brew-cask:-bad',
            name: 'Bad',
            source: SystemAppSource.homebrewCask,
            metadata: {'token': '-bad'},
          ),
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
      expect(
        () => manager.planUninstall(
          const SystemApp(
            id: 'brew-formula:x',
            name: 'x',
            source: SystemAppSource.homebrewFormula,
          ),
        ),
        returnsNormally,
      );
      expect(
        () => manager.planUninstall(
          const SystemApp(
            id: 'registry:x',
            name: 'Registry App',
            source: SystemAppSource.windowsRegistry,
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

    test(
      'requires confirmation and handles leftover deletion separately',
      () async {
        final fs = FakeMacFileSystem();
        fs.addDirectory('/Users/tester/Library/Preferences', [
          '/Users/tester/Library/Preferences/com.example.myapp.plist',
        ]);
        fs.addDirectory('/Users/tester/Library/Caches', [
          '/Users/tester/Library/Caches/com.example.myapp.helper',
        ]);
        final runner = FakeRunner();
        final manager = managerWith(runner, fs);
        const app = SystemApp(
          id: 'macapp:com.example.myapp',
          name: 'My App',
          installLocation: '/Applications/My App.app',
          source: SystemAppSource.macosApplication,
          metadata: {
            'bundlePath': '/Applications/My App.app',
            'bundleId': 'com.example.myapp',
          },
        );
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
        expect(runner.commands, hasLength(1));
        expect(
          runner.commands.single.arguments.last,
          contains('/Applications/My App.app'),
        );
        runner.commands.clear();
        final withLeftovers = await manager.uninstall(
          app,
          confirmed: true,
          deleteLeftovers: true,
        );
        expect(runner.commands, hasLength(3));
        expect(withLeftovers.succeeded, isTrue);
        expect(
          runner.commands[1].arguments.last,
          contains('com.example.myapp.helper'),
        );
        expect(
          runner.commands[2].arguments.last,
          contains('com.example.myapp.plist'),
        );
        await expectLater(
          () => manager.trashLeftovers(['/Users/tester/a'], confirmed: false),
          throwsA(
            isA<AppManagerException>().having(
              (e) => e.code,
              'code',
              AppManagerErrorCode.consentRequired,
            ),
          ),
        );
        final emptyTrash = await manager.trashLeftovers(
          const [],
          confirmed: true,
        );
        expect(emptyTrash.succeeded, isTrue);
        await expectLater(
          () => manager.trashLeftovers(['relative/path'], confirmed: true),
          throwsA(
            isA<AppManagerException>().having(
              (e) => e.code,
              'code',
              AppManagerErrorCode.invalidInput,
            ),
          ),
        );
      },
    );

    test('runs updates with consent and validates source IDs', () async {
      final runner = FakeRunner();
      final manager = managerWith(runner, FakeMacFileSystem());
      const cask = MacUpdateInfo(
        id: 'firefox',
        name: 'Firefox',
        installedVersion: '120.0',
        availableVersion: '121.0',
        source: DesktopUpdateSource.brewCask,
      );
      const formula = MacUpdateInfo(
        id: 'git',
        name: 'git',
        installedVersion: '2.41.0',
        availableVersion: '2.42.0',
        source: DesktopUpdateSource.brewFormula,
      );
      const mas = MacUpdateInfo(
        id: '497799835',
        name: 'Xcode',
        installedVersion: '15.0',
        availableVersion: '15.1',
        source: DesktopUpdateSource.macAppStore,
      );
      await expectLater(
        () => manager.update(cask, confirmed: false),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.consentRequired,
          ),
        ),
      );
      expect(runner.commands, isEmpty);
      await manager.update(cask, confirmed: true);
      await manager.update(formula, confirmed: true);
      await manager.update(mas, confirmed: true);
      expect(
        runner.commands[0],
        const AppManagerCommand('brew', ['upgrade', '--cask', 'firefox']),
      );
      expect(
        runner.commands[1],
        const AppManagerCommand('brew', ['upgrade', 'git']),
      );
      expect(
        runner.commands[2],
        const AppManagerCommand('mas', ['upgrade', '497799835']),
      );
      await expectLater(
        () => manager.update(
          const MacUpdateInfo(
            id: '-bad',
            name: 'Bad',
            source: DesktopUpdateSource.brewCask,
          ),
          confirmed: true,
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
      await expectLater(
        () => manager.update(
          const MacUpdateInfo(
            id: 'abc',
            name: 'Bad',
            source: DesktopUpdateSource.macAppStore,
          ),
          confirmed: true,
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
      await expectLater(
        () => manager.update(
          const MacUpdateInfo(
            id: 'Mozilla.Firefox',
            name: 'Firefox',
            source: DesktopUpdateSource.winget,
          ),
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
      expect(
        await manager.batchUpdate(const [], confirmed: false),
        isA<AppManagerOperationResult>(),
      );
      await expectLater(
        () => manager.batchUpdate([cask, formula], confirmed: false),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.consentRequired,
          ),
        ),
      );
      await expectLater(
        () => manager.batchUpdate([cask], confirmed: true, scheduled: true),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.consentRequired,
          ),
        ),
      );
      runner.commands.clear();
      final batch = await manager.batchUpdate(
        [cask, formula, mas],
        confirmed: true,
        scheduled: true,
        autoInstallConsented: true,
      );
      expect(batch.succeeded, isTrue);
      expect(batch.commands, hasLength(3));
      expect(runner.commands, hasLength(3));
    });
  });

  group('macOS installs and quarantine', () {
    test('parses hdiutil mount points', () {
      expect(parseHdiutilMountPoint(hdiutilPlist), '/Volumes/MyApp');
      expect(
        parseHdiutilMountPoint(
          '<plist version="1.0"><dict><key>system-entities</key><array><dict><key>content-hint</key><string>x</string></dict></array></dict></plist>',
        ),
        isNull,
      );
      expect(parseHdiutilMountPoint('not xml'), isNull);
      expect(parseHdiutilMountPoint(''), isNull);
    });

    test('inspects the quarantine attribute', () async {
      final runner = FakeRunner();
      final manager = managerWith(runner, FakeMacFileSystem());
      runner.enqueue(
        const AppManagerProcessResult(
          exitCode: 0,
          stdout: '0081;65a0;Safari;\n',
        ),
      );
      final present = await manager.inspectQuarantine(
        '/Users/tester/Downloads/App.dmg',
      );
      expect(present.present, isTrue);
      expect(present.value, '0081;65a0;Safari;');
      expect(
        runner.commands.single,
        const AppManagerCommand('xattr', [
          '-p',
          'com.apple.quarantine',
          '/Users/tester/Downloads/App.dmg',
        ]),
      );
      runner.enqueue(const AppManagerProcessResult(exitCode: 1));
      final absent = await manager.inspectQuarantine(
        '/Users/tester/Downloads/App.dmg',
      );
      expect(absent.present, isFalse);
      await expectLater(
        () => manager.inspectQuarantine('relative.dmg'),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
    });

    test('builds install plans for pkg and zip with quarantine warnings', () {
      final manager = managerWith(FakeRunner(), FakeMacFileSystem());
      final pkgPlan = manager.buildInstallPlan(
        '/Users/tester/Downloads/Setup.pkg',
      );
      expect(
        pkgPlan.commands.single,
        const AppManagerCommand('open', ['/Users/tester/Downloads/Setup.pkg']),
      );
      expect(pkgPlan.quarantineDetected, isFalse);
      expect(pkgPlan.requiresQuarantineAcknowledgement, isFalse);
      expect(pkgPlan.quarantineRemovalCommand, isNull);
      expect(pkgPlan.warnings, isEmpty);
      final zipPlan = manager.buildInstallPlan(
        '/Users/tester/Downloads/App.zip',
        quarantineDetected: true,
      );
      expect(
        zipPlan.commands.single,
        const AppManagerCommand('ditto', [
          '-x',
          '-k',
          '/Users/tester/Downloads/App.zip',
          '/Applications',
        ]),
      );
      expect(zipPlan.quarantineDetected, isTrue);
      expect(zipPlan.requiresQuarantineAcknowledgement, isTrue);
      expect(
        zipPlan.quarantineRemovalCommand,
        const AppManagerCommand('xattr', [
          '-d',
          'com.apple.quarantine',
          '/Users/tester/Downloads/App.zip',
        ]),
      );
      expect(zipPlan.warnings, hasLength(1));
      expect(
        () => manager.buildInstallPlan('/Users/tester/Downloads/App.dmg'),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
      expect(
        () => manager.buildInstallPlan('/Users/tester/Downloads/App.exe'),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.unsupportedAction,
          ),
        ),
      );
    });

    test(
      'installs pkg and zip files only after confirmation and quarantine ack',
      () async {
        final fs = FakeMacFileSystem();
        fs.addFile('/Users/tester/Downloads/Setup.pkg');
        fs.addFile('/Users/tester/Downloads/App.zip');
        fs.addFile('/Users/tester/Downloads/Other.dmg');
        final runner = FakeRunner();
        final manager = managerWith(runner, fs);
        await expectLater(
          () => manager.installFile(
            '/Users/tester/Downloads/Setup.pkg',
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
          () => manager.installFile(
            '/Users/tester/Downloads/Missing.pkg',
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
          () => manager.installFile('relative/Foo.pkg', confirmed: true),
          throwsA(
            isA<AppManagerException>().having(
              (e) => e.code,
              'code',
              AppManagerErrorCode.invalidInput,
            ),
          ),
        );
        runner.enqueue(const AppManagerProcessResult(exitCode: 1));
        final pkgResult = await manager.installFile(
          '/Users/tester/Downloads/Setup.pkg',
          confirmed: true,
        );
        expect(pkgResult.succeeded, isTrue);
        expect(
          runner.commands.last,
          const AppManagerCommand('open', [
            '/Users/tester/Downloads/Setup.pkg',
          ]),
        );
        runner.enqueue(
          const AppManagerProcessResult(
            exitCode: 0,
            stdout: '0081;abc;Safari;',
          ),
        );
        await expectLater(
          () => manager.installFile(
            '/Users/tester/Downloads/App.zip',
            confirmed: true,
          ),
          throwsA(
            isA<AppManagerException>().having(
              (e) => e.code,
              'code',
              AppManagerErrorCode.consentRequired,
            ),
          ),
        );
        expect(runner.commands.last.executable, 'xattr');
        runner.enqueue(
          const AppManagerProcessResult(
            exitCode: 0,
            stdout: '0081;abc;Safari;',
          ),
        );
        runner.commands.clear();
        await manager.installFile(
          '/Users/tester/Downloads/App.zip',
          confirmed: true,
          acknowledgeQuarantine: true,
          removeQuarantineAttribute: true,
        );
        expect(
          runner.commands[0],
          const AppManagerCommand('xattr', [
            '-p',
            'com.apple.quarantine',
            '/Users/tester/Downloads/App.zip',
          ]),
        );
        expect(
          runner.commands[1],
          const AppManagerCommand('xattr', [
            '-d',
            'com.apple.quarantine',
            '/Users/tester/Downloads/App.zip',
          ]),
        );
        expect(
          runner.commands[2],
          const AppManagerCommand('ditto', [
            '-x',
            '-k',
            '/Users/tester/Downloads/App.zip',
            '/Applications',
          ]),
        );
        runner.enqueue(const AppManagerProcessResult(exitCode: 1));
        runner.handler = (_) => const AppManagerProcessResult(exitCode: 1);
        await expectLater(
          () => manager.installFile(
            '/Users/tester/Downloads/Missing.zip',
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
        fs.addFile('/Users/tester/Downloads/App.exe');
        runner.handler = null;
        runner.enqueue(const AppManagerProcessResult(exitCode: 1));
        await expectLater(
          () => manager.installFile(
            '/Users/tester/Downloads/App.exe',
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
      },
    );

    test('installs disk images by mounting, copying and detaching', () async {
      FakeMacFileSystem buildFs() {
        final fs = FakeMacFileSystem();
        fs.addFile('/Users/tester/Downloads/MyApp.dmg');
        fs.addDirectory('/Applications', []);
        fs.addDirectory('/Volumes/MyApp', ['/Volumes/MyApp/My App.app']);
        fs.addDirectory('/Volumes/MyApp/My App.app');
        return fs;
      }

      final runner = FakeRunner();
      final fs = buildFs();
      final manager = managerWith(runner, fs);
      runner.handler = (command) {
        if (command.executable == 'xattr') {
          return const AppManagerProcessResult(exitCode: 1);
        }
        if (command.executable == 'hdiutil' &&
            command.arguments.first == 'attach') {
          return const AppManagerProcessResult(
            exitCode: 0,
            stdout: hdiutilPlist,
          );
        }
        return const AppManagerProcessResult(exitCode: 0);
      };
      await expectLater(
        () => manager.installDmg(
          '/Users/tester/Downloads/MyApp.dmg',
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
      final result = await manager.installDmg(
        '/Users/tester/Downloads/MyApp.dmg',
        confirmed: true,
      );
      expect(result.succeeded, isTrue);
      expect(
        runner.commands.where((c) => c.executable != 'xattr').toList(),
        const [
          AppManagerCommand('hdiutil', [
            'attach',
            '-nobrowse',
            '-noautoopen',
            '-plist',
            '/Users/tester/Downloads/MyApp.dmg',
          ]),
          AppManagerCommand('ditto', [
            '/Volumes/MyApp/My App.app',
            '/Applications/My App.app',
          ]),
          AppManagerCommand('hdiutil', ['detach', '/Volumes/MyApp']),
        ],
      );
      await expectLater(
        () => manager.installDmg(
          '/Users/tester/Downloads/MyApp.pkg',
          confirmed: true,
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
      await expectLater(
        () => manager.installDmg(
          '/Users/tester/Downloads/Missing.dmg',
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
      fs.addDirectory('/Applications', ['/Applications/My App.app']);
      fs.addDirectory('/Applications/My App.app');
      runner.commands.clear();
      await expectLater(
        () => manager.installDmg(
          '/Users/tester/Downloads/MyApp.dmg',
          confirmed: true,
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.invalidInput,
          ),
        ),
      );
      expect(
        runner.commands.last,
        const AppManagerCommand('hdiutil', ['detach', '/Volumes/MyApp']),
      );
      runner.commands.clear();
      final overwrite = await manager.installDmg(
        '/Users/tester/Downloads/MyApp.dmg',
        confirmed: true,
        overwrite: true,
      );
      expect(overwrite.succeeded, isTrue);
      expect(runner.commands.any((c) => c.executable == 'ditto'), isTrue);
      runner.commands.clear();
      runner.handler = (command) {
        if (command.executable == 'xattr') {
          return const AppManagerProcessResult(
            exitCode: 0,
            stdout: '0081;abc;Safari;',
          );
        }
        if (command.executable == 'hdiutil' &&
            command.arguments.first == 'attach') {
          return const AppManagerProcessResult(
            exitCode: 0,
            stdout: hdiutilPlist,
          );
        }
        return const AppManagerProcessResult(exitCode: 0);
      };
      await expectLater(
        () => manager.installDmg(
          '/Users/tester/Downloads/MyApp.dmg',
          confirmed: true,
          overwrite: true,
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.consentRequired,
          ),
        ),
      );
      runner.commands.clear();
      final quarantined = await manager.installDmg(
        '/Users/tester/Downloads/MyApp.dmg',
        confirmed: true,
        overwrite: true,
        acknowledgeQuarantine: true,
        removeQuarantineAttribute: true,
      );
      expect(quarantined.succeeded, isTrue);
      expect(
        runner.commands.first,
        const AppManagerCommand('xattr', [
          '-p',
          'com.apple.quarantine',
          '/Users/tester/Downloads/MyApp.dmg',
        ]),
      );
      expect(
        runner.commands[1],
        const AppManagerCommand('xattr', [
          '-d',
          'com.apple.quarantine',
          '/Users/tester/Downloads/MyApp.dmg',
        ]),
      );
      runner.handler = (command) {
        if (command.executable == 'xattr') {
          return const AppManagerProcessResult(exitCode: 1);
        }
        return const AppManagerProcessResult(
          exitCode: 1,
          stderr: 'attach failed',
        );
      };
      await expectLater(
        () => manager.installDmg(
          '/Users/tester/Downloads/MyApp.dmg',
          confirmed: true,
          overwrite: true,
        ),
        throwsA(
          isA<AppManagerException>().having(
            (e) => e.code,
            'code',
            AppManagerErrorCode.commandFailed,
          ),
        ),
      );
      runner.handler = (command) {
        if (command.executable == 'xattr') {
          return const AppManagerProcessResult(exitCode: 1);
        }
        if (command.executable == 'hdiutil' &&
            command.arguments.first == 'attach') {
          return const AppManagerProcessResult(
            exitCode: 0,
            stdout: hdiutilPlist,
          );
        }
        return const AppManagerProcessResult(exitCode: 0);
      };
      final emptyFs = buildFs()..addDirectory('/Volumes/MyApp', []);
      runner.commands.clear();
      final emptyManager = managerWith(runner, emptyFs);
      await expectLater(
        () => emptyManager.installDmg(
          '/Users/tester/Downloads/MyApp.dmg',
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
      expect(
        runner.commands.last,
        const AppManagerCommand('hdiutil', ['detach', '/Volumes/MyApp']),
      );
    });
  });
}

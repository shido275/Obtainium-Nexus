import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:easy_localization/easy_localization.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/nexus/downloads/download_engine.dart';
import 'package:obtainium/nexus/downloads/download_schedule.dart';
import 'package:obtainium/nexus/downloads/download_store.dart';
import 'package:obtainium/nexus/downloads/downloads_ui_controller.dart';
import 'package:obtainium/nexus/downloads/downloads_ui_settings.dart';
import 'package:obtainium/nexus/platform/desktop_auto_start.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

ProcessResult _result(int exitCode, [String stdout = '', String stderr = '']) =>
    ProcessResult(exitCode, exitCode, stdout, stderr);

DownloadEngine _testEngine(
  DownloadStore store,
  String directory,
  DownloadSettings settings,
) {
  return DownloadEngine(
    store: store,
    defaultDirectory: directory,
    config: DownloadEngineConfig(
      autoStart: false,
      maxConcurrent: settings.maxConcurrent,
      defaultSegments: settings.defaultSegments,
      schedule: settings.schedule,
    ),
  );
}

class _RecordedCall {
  final String executable;
  final List<String> args;

  const _RecordedCall(this.executable, this.args);
}

Future<void> _settle(WidgetTester tester) async {
  for (var i = 0; i < 20; i++) {
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 40)),
    );
    await tester.pump();
  }
  await tester.pump(const Duration(milliseconds: 300));
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('DesktopAutoStart', () {
    test('registers and removes the Windows Run entry', () async {
      final calls = <_RecordedCall>[];
      final autoStart = DesktopAutoStart(
        executablePath: r'C:\Program Files\Nexus\nexus.exe',
        osOverride: 'windows',
        runner: (executable, args) async {
          calls.add(_RecordedCall(executable, args));
          return _result(0);
        },
      );
      expect(autoStart.isSupported, isTrue);
      await autoStart.sync(enabled: true);
      expect(calls, hasLength(1));
      expect(calls.single.executable, 'reg.exe');
      expect(calls.single.args, [
        'add',
        DesktopAutoStart.windowsRunKey,
        '/v',
        DesktopAutoStart.windowsValueName,
        '/t',
        'REG_SZ',
        '/d',
        r'"C:\Program Files\Nexus\nexus.exe"',
        '/f',
      ]);
      await autoStart.sync(enabled: false);
      expect(calls, hasLength(2));
      expect(calls.last.args, [
        'delete',
        DesktopAutoStart.windowsRunKey,
        '/v',
        DesktopAutoStart.windowsValueName,
        '/f',
      ]);
    });

    test(
      'Windows delete tolerates a missing value but not other errors',
      () async {
        final calls = <_RecordedCall>[];
        final tolerant = DesktopAutoStart(
          executablePath: r'C:\Nexus\nexus.exe',
          osOverride: 'windows',
          runner: (executable, args) async {
            calls.add(_RecordedCall(executable, args));
            return _result(
              1,
              '',
              'ERROR: The system was unable to find the specified registry key or value.',
            );
          },
        );
        await tolerant.sync(enabled: false);
        expect(calls, hasLength(1));
        final failing = DesktopAutoStart(
          executablePath: r'C:\Nexus\nexus.exe',
          osOverride: 'windows',
          runner: (_, _) async => _result(1, '', 'access denied'),
        );
        await expectLater(
          failing.sync(enabled: false),
          throwsA(
            isA<DesktopAutoStartException>().having(
              (e) => e.message,
              'message',
              contains('access denied'),
            ),
          ),
        );
        await expectLater(
          failing.sync(enabled: true),
          throwsA(isA<DesktopAutoStartException>()),
        );
      },
    );

    test('Windows runner failures and bad paths throw clearly', () async {
      final failing = DesktopAutoStart(
        executablePath: r'C:\Nexus\nexus.exe',
        osOverride: 'windows',
        runner: (executable, args) async {
          throw ProcessException(executable, args, 'not found', 2);
        },
      );
      await expectLater(
        failing.sync(enabled: true),
        throwsA(
          isA<DesktopAutoStartException>().having(
            (e) => e.message,
            'message',
            contains('Could not run reg.exe'),
          ),
        ),
      );
      final badPath = DesktopAutoStart(
        executablePath: '   ',
        osOverride: 'linux',
        runner: (_, _) async => _result(0),
      );
      await expectLater(
        badPath.sync(enabled: true),
        throwsA(isA<DesktopAutoStartException>()),
      );
      final quoted = DesktopAutoStart(
        executablePath: r'C:\Nexus\"nexus.exe"',
        osOverride: 'windows',
        runner: (_, _) async => _result(0),
      );
      await expectLater(
        quoted.sync(enabled: true),
        throwsA(isA<DesktopAutoStartException>()),
      );
    });

    test('writes, loads and removes the macOS LaunchAgent plist', () async {
      final home = await Directory.systemTemp.createTemp(
        'nexus_autostart_mac_',
      );
      addTearDown(() async {
        if (await home.exists()) await home.delete(recursive: true);
      });
      final calls = <_RecordedCall>[];
      final autoStart = DesktopAutoStart(
        executablePath:
            '/Applications/Obtainium Nexus.app/Contents/MacOS/Nexus',
        homeDirectory: home,
        osOverride: 'macos',
        userId: '42',
        runner: (executable, args) async {
          calls.add(_RecordedCall(executable, args));
          if (args.first == 'bootout') return _result(1, '', 'not loaded');
          return _result(0);
        },
      );
      await autoStart.sync(enabled: true);
      final plist = autoStart.launchdPlist;
      expect(
        plist.path,
        endsWith(
          '/Library/LaunchAgents/${DesktopAutoStart.launchdLabel}.plist',
        ),
      );
      expect(await plist.exists(), isTrue);
      final contents = await plist.readAsString();
      expect(
        contents,
        contains('<string>${DesktopAutoStart.launchdLabel}</string>'),
      );
      expect(
        contents,
        contains(
          '<string>/Applications/Obtainium Nexus.app/Contents/MacOS/Nexus</string>',
        ),
      );
      expect(contents, contains('<key>RunAtLoad</key>'));
      expect(contents, contains('<true/>'));
      expect(contents, contains('<key>KeepAlive</key>'));
      expect(contents, contains('<false/>'));
      expect(calls.map((c) => c.args).toList(), [
        ['bootout', 'gui/42', plist.path],
        ['bootstrap', 'gui/42', plist.path],
      ]);
      calls.clear();
      await autoStart.sync(enabled: false);
      expect(await plist.exists(), isFalse);
      expect(calls.map((c) => c.args).toList(), [
        ['bootout', 'gui/42', plist.path],
      ]);
      calls.clear();
      await autoStart.sync(enabled: false);
      expect(calls, isEmpty);
    });

    test('macOS bootstrap failure throws and escapes XML', () async {
      final home = await Directory.systemTemp.createTemp(
        'nexus_autostart_mac_',
      );
      addTearDown(() async {
        if (await home.exists()) await home.delete(recursive: true);
      });
      final autoStart = DesktopAutoStart(
        executablePath: '/Apps/A & B <"x"> \'y\'.app/Nexus',
        homeDirectory: home,
        osOverride: 'macos',
        runner: (executable, args) async {
          if (args.first == 'bootstrap') {
            return _result(1, '', 'bootstrap failed');
          }
          return _result(0);
        },
      );
      final plistContents = autoStart.launchdPlistContents();
      expect(
        plistContents,
        contains('A &amp; B &lt;&quot;x&quot;&gt; &apos;y&apos;'),
      );
      expect(plistContents, isNot(contains('A & B <"x">')));
      await expectLater(
        autoStart.sync(enabled: true),
        throwsA(
          isA<DesktopAutoStartException>().having(
            (e) => e.message,
            'message',
            contains('bootstrap failed'),
          ),
        ),
      );
    });

    test('writes and removes the Linux autostart desktop entry', () async {
      final home = await Directory.systemTemp.createTemp(
        'nexus_autostart_linux_',
      );
      addTearDown(() async {
        if (await home.exists()) await home.delete(recursive: true);
      });
      final calls = <_RecordedCall>[];
      final autoStart = DesktopAutoStart(
        executablePath: '/opt/Obtainium Nexus/nexus',
        homeDirectory: home,
        osOverride: 'linux',
        runner: (executable, args) async {
          calls.add(_RecordedCall(executable, args));
          return _result(0);
        },
      );
      await autoStart.sync(enabled: true);
      final file = autoStart.linuxDesktopFile;
      expect(
        file.path,
        endsWith('/.config/autostart/${DesktopAutoStart.linuxDesktopFileName}'),
      );
      expect(await file.exists(), isTrue);
      final contents = await file.readAsString();
      expect(contents, startsWith('[Desktop Entry]\n'));
      expect(contents, contains('Type=Application\n'));
      expect(contents, contains('Name=Obtainium Nexus\n'));
      expect(contents, contains('Exec="/opt/Obtainium Nexus/nexus"\n'));
      expect(contents, contains('Terminal=false\n'));
      expect(contents, contains('X-GNOME-Autostart-enabled=true\n'));
      expect(calls, isEmpty);
      await autoStart.sync(enabled: false);
      expect(await file.exists(), isFalse);
      await autoStart.sync(enabled: false);
    });

    test('escapes Linux Exec special characters and percent signs', () {
      expect(
        DesktopAutoStart.desktopExecValue(r'/tmp/100% $x `y` "q" \z'),
        r'"/tmp/100%% \$x \`y\` \"q\" \\z"',
      );
    });

    test('unsupported OS is a no-op', () async {
      final calls = <_RecordedCall>[];
      final autoStart = DesktopAutoStart(
        executablePath: '/tmp/nexus',
        osOverride: 'ios',
        runner: (executable, args) async {
          calls.add(_RecordedCall(executable, args));
          return _result(0);
        },
      );
      expect(autoStart.isSupported, isFalse);
      await autoStart.sync(enabled: true);
      await autoStart.sync(enabled: false);
      expect(calls, isEmpty);
    });
  });

  group('DownloadsSettingsCard auto-start toggle', () {
    final baseTranslations =
        jsonDecode(File('assets/translations/en.json').readAsStringSync())
            as Map<String, dynamic>;
    final translations = <String, dynamic>{
      ...baseTranslations,
      'downloadsAutoStartOnBoot': 'Start Obtainium Nexus at login',
      'downloadsAutoStartHelp':
          'Opens Obtainium Nexus when you sign in to this computer.',
      'downloadsAutoStartFailed': 'Could not update auto-start: {}',
    };

    late Directory tempDir;
    late DownloadsController controller;
    late SettingsProvider settings;

    setUpAll(() {
      Localization.load(
        const Locale('en'),
        translations: Translations(translations),
      );
    });

    setUp(() async {
      SharedPreferences.setMockInitialValues({'tactileFeedbackEnabled': false});
      settings = SettingsProvider();
      settings.prefs = await SharedPreferences.getInstance();
      NexusPlatform.debugOsOverride = NexusOs.linux;
      tempDir = await Directory.systemTemp.createTemp('nexus_autostart_ui_');
      controller = DownloadsController(
        store: MemoryDownloadStore(),
        downloadDirectory: '${tempDir.path}${Platform.pathSeparator}out',
        engineFactory: _testEngine,
      );
      await controller.initialize();
    });

    tearDown(() async {
      NexusPlatform.debugOsOverride = null;
      controller.dispose();
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    Future<void> pumpCard(
      WidgetTester tester, {
      Future<void> Function(bool enabled)? autoStartSync,
    }) async {
      tester.view.physicalSize = const Size(1000, 3200);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        ChangeNotifierProvider<SettingsProvider>.value(
          value: settings,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: DownloadsSettingsCard(
                  controller: controller,
                  autoStartSync: autoStartSync,
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
    }

    testWidgets('shows the toggle, saves it and syncs auto-start', (
      tester,
    ) async {
      final synced = <bool>[];
      await pumpCard(
        tester,
        autoStartSync: (enabled) async => synced.add(enabled),
      );
      expect(find.byType(ToggleTile), findsWidgets);
      expect(find.text('Start Obtainium Nexus at login'), findsOneWidget);
      expect(
        find.text('Opens Obtainium Nexus when you sign in to this computer.'),
        findsOneWidget,
      );
      expect(controller.settings.autoStartOnBoot, isFalse);
      final autoStartSwitch = find.descendant(
        of: find.ancestor(
          of: find.text('Start Obtainium Nexus at login'),
          matching: find.byType(ToggleTile),
        ),
        matching: find.byType(Switch),
      );
      final switchWidget = tester.widget<Switch>(autoStartSwitch);
      expect(switchWidget.onChanged, isNotNull);
      switchWidget.onChanged!(true);
      await tester.pumpAndSettle();
      expect(tester.widget<Switch>(autoStartSwitch).value, isTrue);
      final saveButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, tr('save')),
      );
      saveButton.onPressed!();
      await _settle(tester);
      expect(controller.settings.autoStartOnBoot, isTrue);
      expect(NexusPlatform.isDesktop, isTrue);
      expect(find.text(tr('downloadsSettingsSaved')), findsOneWidget);
      expect(synced, [true]);
    });

    testWidgets('reports auto-start sync failures without claiming saved', (
      tester,
    ) async {
      var calls = 0;
      await pumpCard(
        tester,
        autoStartSync: (enabled) async {
          calls++;
          throw const DesktopAutoStartException('permission denied');
        },
      );
      final autoStartSwitch = find.descendant(
        of: find.ancestor(
          of: find.text('Start Obtainium Nexus at login'),
          matching: find.byType(ToggleTile),
        ),
        matching: find.byType(Switch),
      );
      tester.widget<Switch>(autoStartSwitch).onChanged!(true);
      await tester.pumpAndSettle();
      final saveButton = tester.widget<FilledButton>(
        find.widgetWithText(FilledButton, tr('save')),
      );
      saveButton.onPressed!();
      await _settle(tester);
      expect(calls, 1);
      expect(
        find.text(
          tr(
            'downloadsAutoStartFailed',
            args: ['DesktopAutoStartException: permission denied'],
          ),
        ),
        findsOneWidget,
      );
      expect(find.text(tr('downloadsSettingsSaved')), findsNothing);
    });
  });
}

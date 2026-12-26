import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/platform/desktop_background_scheduler.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/nexus/platform/platform_services.dart';
import 'package:obtainium/nexus/platform/single_instance.dart';

String _join(List<String> parts) => parts.join(Platform.pathSeparator);

void main() {
  tearDown(() {
    NexusPlatform.debugOsOverride = null;
  });

  group('NexusPlatform', () {
    test('derives capability flags from the active OS', () {
      NexusPlatform.debugOsOverride = NexusOs.android;
      expect(NexusPlatform.isAndroid, isTrue);
      expect(NexusPlatform.isDesktop, isFalse);
      expect(NexusPlatform.usesAndroidPackageInventory, isTrue);

      NexusPlatform.debugOsOverride = NexusOs.ios;
      expect(NexusPlatform.isApple, isTrue);
      expect(NexusPlatform.supportsAndroidBackgroundWork, isTrue);
      expect(NexusPlatform.usesDesktopNativeInstallHandoff, isFalse);

      NexusPlatform.debugOsOverride = NexusOs.linux;
      expect(NexusPlatform.isDesktop, isTrue);
      expect(NexusPlatform.usesDesktopNativeInstallHandoff, isTrue);
      expect(NexusPlatform.usesAndroidPackageInventory, isFalse);
    });
  });

  group('DesktopBackgroundScheduler', () {
    late Directory tempHome;
    late List<(String, List<String>)> commands;
    late SchedulerCommandRunner runner;

    setUp(() async {
      tempHome = await Directory.systemTemp.createTemp('nexus_sched_test_');
      commands = [];
      runner = (executable, args) async {
        commands.add((executable, args));
        return ProcessResult(0, 0, '', '');
      };
    });

    tearDown(() async {
      if (tempHome.existsSync()) await tempHome.delete(recursive: true);
    });

    test('registers and deletes the Windows scheduled task', () async {
      final scheduler = DesktopBackgroundScheduler(
        executablePath: r'C:\Apps\Obtainium Nexus\obtainium_nexus.exe',
        homeDirectory: tempHome,
        runner: runner,
        osOverride: 'windows',
      );

      await scheduler.syncPeriodic(enabled: true);
      expect(commands, hasLength(1));
      expect(commands.single.$1, 'schtasks.exe');
      expect(commands.single.$2, containsAll(['/Create', '/SC', 'MINUTE']));
      expect(commands.single.$2, contains('15'));
      expect(
        commands.single.$2[commands.single.$2.indexOf('/TR') + 1],
        contains('--bg-check'),
      );

      await scheduler.syncPeriodic(enabled: false);
      expect(commands.last.$1, 'schtasks.exe');
      expect(commands.last.$2, containsAll(['/Delete', '/TN', '/F']));
    });

    test('writes systemd user timer files on Linux and enables them', () async {
      final scheduler = DesktopBackgroundScheduler(
        executablePath: '/opt/Obtainium Nexus/obtainium_nexus',
        homeDirectory: tempHome,
        runner: runner,
        osOverride: 'linux',
      );

      await scheduler.syncPeriodic(enabled: true);
      final unitDir = Directory(
        _join([tempHome.path, '.config', 'systemd', 'user']),
      );
      final service = File(
        _join([unitDir.path, DesktopBackgroundScheduler.systemdService]),
      );
      final timerFile = File(
        _join([unitDir.path, DesktopBackgroundScheduler.systemdTimer]),
      );
      expect(service.existsSync(), isTrue);
      expect(timerFile.existsSync(), isTrue);
      expect(service.readAsStringSync(), contains('--bg-check'));
      expect(timerFile.readAsStringSync(), contains('OnUnitActiveSec=15min'));
      expect(
        commands.any(
          (c) =>
              c.$1 == 'systemctl' &&
              c.$2.join(' ') ==
                  '--user enable --now ${DesktopBackgroundScheduler.systemdTimer}',
        ),
        isTrue,
      );

      commands.clear();
      await scheduler.syncPeriodic(enabled: false);
      expect(service.existsSync(), isFalse);
      expect(timerFile.existsSync(), isFalse);
      expect(
        commands.any(
          (c) =>
              c.$1 == 'systemctl' &&
              c.$2.contains('disable') &&
              c.$2.contains(DesktopBackgroundScheduler.systemdTimer),
        ),
        isTrue,
      );
    });

    test(
      'writes a launchd plist on macOS with the 15 minute interval',
      () async {
        final scheduler = DesktopBackgroundScheduler(
          executablePath: '/Applications/Obtainium Nexus.app/obtainium_nexus',
          homeDirectory: tempHome,
          runner: runner,
          osOverride: 'macos',
          userId: '501',
        );

        await scheduler.syncPeriodic(enabled: true);
        final plist = File(
          _join([
            tempHome.path,
            'Library',
            'LaunchAgents',
            '${DesktopBackgroundScheduler.launchdLabel}.plist',
          ]),
        );
        expect(plist.existsSync(), isTrue);
        final contents = plist.readAsStringSync();
        expect(contents, contains('<string>--bg-check</string>'));
        expect(contents, contains('<integer>900</integer>'));
        expect(contents, contains(DesktopBackgroundScheduler.launchdLabel));
        expect(
          commands.any((c) => c.$1 == 'launchctl' && c.$2.first == 'bootstrap'),
          isTrue,
        );
      },
    );

    test('schedules and cancels one-off tasks on Windows', () async {
      final scheduler = DesktopBackgroundScheduler(
        executablePath: r'C:\Apps\obtainium_nexus.exe',
        homeDirectory: tempHome,
        runner: runner,
        osOverride: 'windows',
        clock: () => DateTime(2026, 12, 26, 10, 30),
      );
      await scheduler.scheduleOneOff(
        uniqueName: 'retry_1',
        delay: const Duration(minutes: 2),
      );
      expect(commands.single.$2, contains('/SC'));
      expect(commands.single.$2, contains('ONCE'));
      expect(commands.single.$2, contains('10:32'));
      commands.clear();
      await scheduler.cancelOneOff('retry_1');
      expect(
        commands.single.$2,
        containsAll([
          '/Delete',
          '/TN',
          '${DesktopBackgroundScheduler.taskName}_retry_1',
        ]),
      );
    });
  });

  group('DefaultFileAccess file operations', () {
    test('writes, reads, and deletes matching files in a directory', () async {
      final dir = await Directory.systemTemp.createTemp('nexus_files_test_');
      addTearDown(() => dir.delete(recursive: true));
      final access = DefaultFileAccess();
      await access.writeFile(dir.path, 'obtainium-export-auto.json', [1, 2, 3]);
      await access.writeFile(dir.path, 'keep.json', [4]);

      final bytes = await access.readFile(
        _join([dir.path, 'obtainium-export-auto.json']),
      );
      expect(bytes, [1, 2, 3]);

      await access.deleteFiles(dir.path, (name) => name.endsWith('-auto.json'));
      expect(
        File(_join([dir.path, 'obtainium-export-auto.json'])).existsSync(),
        isFalse,
      );
      expect(File(_join([dir.path, 'keep.json'])).existsSync(), isTrue);
    });
  });

  group('FileSecretStore', () {
    test('stores secrets in a private JSON file', () async {
      final dir = await Directory.systemTemp.createTemp('nexus_secrets_test_');
      addTearDown(() => dir.delete(recursive: true));
      final store = FileSecretStore(directoryProvider: () async => dir);

      expect(await store.read('github'), isNull);
      await store.write('github', 'token-1');
      expect(await store.read('github'), 'token-1');
      final file = File(_join([dir.path, 'nexus_secrets.json']));
      expect(jsonDecode(file.readAsStringSync()), {'github': 'token-1'});

      await store.delete('github');
      expect(await store.read('github'), isNull);
    });
  });

  group('SingleInstance', () {
    test('secondary forwards arguments to the primary instance', () async {
      final dir = await Directory.systemTemp.createTemp('nexus_lock_test_');
      addTearDown(() => dir.delete(recursive: true));
      final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
      final port = probe.port;
      await probe.close();

      final primary = SingleInstance(directory: dir, port: port);
      final secondary = SingleInstance(directory: dir, port: port);
      addTearDown(() async {
        await secondary.dispose();
        await primary.dispose();
      });

      expect(await primary.ensurePrimary(const []), isTrue);
      final received = primary.commands.first;
      expect(
        await secondary.ensurePrimary(const [
          'obtainiumnexus://add?url=https%3A%2F%2Fexample.com%2Fapp',
        ]),
        isFalse,
      );
      expect(
        await received.timeout(const Duration(seconds: 3)),
        'obtainiumnexus://add?url=https%3A%2F%2Fexample.com%2Fapp',
      );
    });
  });
}

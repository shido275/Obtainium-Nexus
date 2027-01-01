import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/install/adb_contracts.dart';
import 'package:obtainium/nexus/install/adb_installer.dart';
import 'package:obtainium/nexus/install/desktop_contracts.dart';
import 'package:obtainium/nexus/install/desktop_install_handoff.dart';

class _FakeAdbInstaller extends AdbInstaller {
  _FakeAdbInstaller() : super(operatingSystem: 'linux', environment: const {});

  List<String> installedPaths = [];
  String? lastSerial;
  bool uninstallOk = true;

  @override
  Future<List<AdbInstalledApp>> listInstalledApps({String? serial}) async => [
    const AdbInstalledApp(
      id: 'com.example.one',
      versionName: '1.2.3',
      versionCode: 7,
      label: 'One',
    ),
    const AdbInstalledApp(id: 'com.example.two', versionName: '2.0.0'),
  ];

  @override
  Future<AdbCommandResult> installApk(
    String filePath, {
    String? serial,
    bool reinstall = true,
    String? installerPackage,
    bool allowDowngrade = false,
  }) async {
    installedPaths.add(filePath);
    lastSerial = serial;
    return const AdbCommandResult(
      success: true,
      output: 'Success',
      error: '',
      exitCode: 0,
    );
  }

  @override
  Future<AdbCommandResult> uninstall(String packageId, {String? serial}) async {
    return AdbCommandResult(
      success: uninstallOk,
      output: uninstallOk ? 'Success' : '',
      error: uninstallOk ? '' : 'Failure',
      exitCode: 0,
    );
  }
}

void main() {
  group('AdbInstalledAppInventory', () {
    test('maps ADB inventory to platform records', () async {
      final inventory = AdbInstalledAppInventory(
        installer: _FakeAdbInstaller(),
      );
      final all = await inventory.listInstalled();
      expect(all.map((e) => e.packageName), [
        'com.example.one',
        'com.example.two',
      ]);
      expect(all.first.versionName, '1.2.3');
      expect(all.first.versionCode, 7);
      expect((await inventory.lookup('com.example.two'))?.versionName, '2.0.0');
      expect(await inventory.lookup('missing'), isNull);
    });
  });

  group('AdbInstallerAdapter', () {
    test('installs a single APK with the requested serial', () async {
      final fake = _FakeAdbInstaller();
      final adapter = AdbInstallerAdapter(installer: fake);
      expect(adapter.canInstallSilently, isFalse);
      expect(
        await adapter.installFiles(
          ['/tmp/app.apk'],
          appId: 'com.example.one',
          options: const {'serial': 'emulator-5554'},
        ),
        isTrue,
      );
      expect(fake.installedPaths, ['/tmp/app.apk']);
      expect(fake.lastSerial, 'emulator-5554');
      expect(
        await adapter.installFiles([
          '/tmp/a.apk',
          '/tmp/b.apk',
        ], appId: 'com.example.one'),
        isFalse,
      );
    });
  });

  group('DesktopHandoffInstaller', () {
    test('refuses to act without explicit confirmation', () async {
      final dir = await Directory.systemTemp.createTemp('nexus_handoff_test_');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/app.AppImage')..writeAsStringSync('x');
      final commands = <DesktopCommand>[];
      final handoff = DesktopInstallHandoff(
        os: DesktopOs.linux,
        fileExists: (path) => File(path).existsSync(),
        processRunner: (command) async {
          commands.add(command);
          return const ProcessOutcome(exitCode: 0);
        },
      );
      final installer = DesktopHandoffInstaller(handoff: handoff);
      expect(installer.canInstallSilently, isFalse);
      expect(
        await installer.installFiles(
          [file.path],
          appId: 'com.example',
          options: const {},
        ),
        isFalse,
      );
      expect(commands, isEmpty);
      expect(
        await installer.installFiles(
          [file.path],
          appId: 'com.example',
          options: const {'confirmed': true},
        ),
        isTrue,
      );
      expect(commands.map((c) => c.executable), ['chmod', file.path]);
    });
  });
}

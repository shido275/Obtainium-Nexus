import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/install/adb_installer.dart';

class _Call {
  final String executable;
  final List<String> args;

  const _Call(this.executable, this.args);
}

AdbInstaller _installer({
  required List<AdbProcessResult> results,
  List<_Call>? calls,
  String? explicitAdbPath = '/sdk/platform-tools/adb',
  Map<String, String>? environment,
  String? operatingSystem,
  bool Function(String path)? fileExists,
}) {
  var index = 0;
  return AdbInstaller(
    explicitAdbPath: explicitAdbPath,
    environment: environment ?? const {},
    operatingSystem: operatingSystem ?? 'linux',
    fileExists: fileExists ?? (path) => path.startsWith('/'),
    runner: (executable, args) async {
      calls?.add(_Call(executable, List.of(args)));
      if (index >= results.length) {
        throw StateError('Unexpected adb call: $args');
      }
      return results[index++];
    },
  );
}

AdbProcessResult _ok(String stdout, [String stderr = '']) =>
    AdbProcessResult(exitCode: 0, stdout: stdout, stderr: stderr);

AdbProcessResult _fail([String stdout = '', String stderr = 'error']) =>
    AdbProcessResult(exitCode: 1, stdout: stdout, stderr: stderr);

void main() {
  group('resolveAdb', () {
    test('prefers an explicit path', () {
      final installer = _installer(
        results: const [],
        explicitAdbPath: '/custom/adb',
        fileExists: (path) => path == '/custom/adb',
      );
      expect(installer.resolveAdb(), '/custom/adb');
    });

    test('uses ANDROID_HOME, then ANDROID_SDK_ROOT, then PATH', () {
      final home = _installer(
        results: const [],
        explicitAdbPath: null,
        environment: const {
          'ANDROID_HOME': '/home-sdk',
          'ANDROID_SDK_ROOT': '/root-sdk',
          'PATH': '/usr/bin',
        },
        fileExists: (path) =>
            path == '/home-sdk/platform-tools/adb' ||
            path == '/root-sdk/platform-tools/adb' ||
            path == '/usr/bin/adb',
      );
      expect(home.resolveAdb(), '/home-sdk/platform-tools/adb');

      final root = _installer(
        results: const [],
        explicitAdbPath: null,
        environment: const {
          'ANDROID_HOME': '/home-sdk',
          'ANDROID_SDK_ROOT': '/root-sdk',
          'PATH': '/usr/bin',
        },
        fileExists: (path) =>
            path == '/root-sdk/platform-tools/adb' || path == '/usr/bin/adb',
      );
      expect(root.resolveAdb(), '/root-sdk/platform-tools/adb');

      final path = _installer(
        results: const [],
        explicitAdbPath: null,
        environment: const {'PATH': '/usr/bin:/opt/bin'},
        fileExists: (path) => path == '/opt/bin/adb',
      );
      expect(path.resolveAdb(), '/opt/bin/adb');
    });

    test('uses adb.exe and semicolon PATH on Windows', () {
      final installer = _installer(
        results: const [],
        explicitAdbPath: null,
        operatingSystem: 'windows',
        environment: const {'Path': r'C:\tools;C:\Android\platform-tools'},
        fileExists: (path) => path == r'C:\Android\platform-tools\adb.exe',
      );
      expect(installer.resolveAdb(), r'C:\Android\platform-tools\adb.exe');
    });

    test('throws a typed error when adb is missing', () {
      final installer = _installer(
        results: const [],
        explicitAdbPath: null,
        environment: const {'PATH': '/usr/bin'},
        fileExists: (_) => false,
      );
      expect(installer.resolveAdb, throwsA(isA<AdbNotFoundException>()));
    });
  });

  group('listDevices', () {
    test('parses device list with attributes', () async {
      final calls = <_Call>[];
      final installer = _installer(
        results: [
          _ok(
            'List of devices attached\n'
            'emulator-5554 device product:sdk model:Pixel_8 device:emu transport_id:1\n'
            '192.168.1.9:5555 offline transport_id:2\n',
          ),
        ],
        calls: calls,
      );
      final devices = await installer.listDevices();
      expect(devices, hasLength(2));
      expect(devices[0].serial, 'emulator-5554');
      expect(devices[0].isReady, isTrue);
      expect(devices[0].model, 'Pixel_8');
      expect(devices[0].product, 'sdk');
      expect(devices[0].device, 'emu');
      expect(devices[0].transportId, '1');
      expect(devices[1].serial, '192.168.1.9:5555');
      expect(devices[1].state, 'offline');
      expect(devices[1].isReady, isFalse);
      expect(calls.single.args, ['devices', '-l']);
    });

    test('throws AdbCommandException on a failed command', () async {
      final installer = _installer(results: [_fail('', 'server error')]);
      expect(
        installer.listDevices,
        throwsA(
          isA<AdbCommandException>().having(
            (e) => e.stderr,
            'stderr',
            'server error',
          ),
        ),
      );
    });
  });

  group('device selection', () {
    const devicesOne =
        'List of devices attached\nSERIAL1\tdevice model:Pixel transport_id:1\n';
    const devicesTwo =
        'List of devices attached\nSERIAL1\tdevice model:Pixel transport_id:1\n'
        'SERIAL2\tdevice model:Galaxy transport_id:2\n';
    const devicesOffline =
        'List of devices attached\nSERIAL1\tunauthorized transport_id:1\n';

    test('uses the only connected device when serial is omitted', () async {
      final calls = <_Call>[];
      final installer = _installer(
        results: [_ok(devicesOne), _ok('Success')],
        calls: calls,
      );
      final result = await installer.uninstall('com.example.app');
      expect(result.success, isTrue);
      expect(calls[1].args, ['-s', 'SERIAL1', 'uninstall', 'com.example.app']);
    });

    test('fails with no devices', () async {
      final installer = _installer(
        results: [_ok('List of devices attached\n')],
      );
      expect(
        () => installer.uninstall('com.example.app'),
        throwsA(isA<AdbNoDevicesException>()),
      );
    });

    test('fails with multiple devices and no serial', () async {
      final installer = _installer(results: [_ok(devicesTwo)]);
      expect(
        () => installer.uninstall('com.example.app'),
        throwsA(isA<AdbMultipleDevicesException>()),
      );
    });

    test('fails when the requested serial is missing', () async {
      final installer = _installer(results: [_ok(devicesOne)]);
      expect(
        () => installer.uninstall('com.example.app', serial: 'OTHER'),
        throwsA(isA<AdbDeviceNotFoundException>()),
      );
    });

    test('fails when the device is not ready', () async {
      final installer = _installer(results: [_ok(devicesOffline)]);
      expect(
        () => installer.uninstall('com.example.app'),
        throwsA(isA<AdbDeviceUnavailableException>()),
      );
    });

    test('rejects unsafe serials and package IDs', () async {
      final installer = _installer(results: []);
      expect(
        () => installer.uninstall('com.example.app', serial: 'bad;reboot'),
        throwsA(isA<AdbInvalidArgumentException>()),
      );
      expect(
        () => installer.uninstall('com.example.app; rm -rf /'),
        throwsA(isA<AdbInvalidArgumentException>()),
      );
    });
  });

  group('installApk', () {
    const devicesOne =
        'List of devices attached\nSERIAL1\tdevice model:Pixel transport_id:1\n';

    test(
      'builds install arguments with reinstall and installer package',
      () async {
        final dir = Directory.systemTemp.createTempSync('adb_test');
        addTearDown(() => dir.deleteSync(recursive: true));
        final apk = File('${dir.path}/my app.apk')..writeAsBytesSync([0]);
        final calls = <_Call>[];
        final installer = AdbInstaller(
          explicitAdbPath: '/adb',
          environment: const {},
          fileExists: (path) => path == '/adb' || File(path).existsSync(),
          runner: (executable, args) async {
            calls.add(_Call(executable, List.of(args)));
            if (args.contains('devices')) return _ok(devicesOne);
            return _ok('Performing Streamed Install\nSuccess');
          },
        );
        final result = await installer.installApk(
          apk.path,
          serial: 'SERIAL1',
          installerPackage: 'com.example.installer',
          allowDowngrade: true,
        );
        expect(result.success, isTrue);
        expect(result.output, contains('Success'));
        expect(calls[1].args, [
          '-s',
          'SERIAL1',
          'install',
          '-r',
          '-d',
          '-i',
          'com.example.installer',
          apk.path,
        ]);
      },
    );

    test('returns a failure result instead of throwing', () async {
      final installer = _installer(
        results: [
          _ok(devicesOne),
          _fail('Failure [INSTALL_FAILED_VERSION_DOWNGRADE]', ''),
        ],
        fileExists: (path) => true,
      );
      final result = await installer.installApk(
        '/tmp/app.apk',
        serial: 'SERIAL1',
      );
      expect(result.success, isFalse);
      expect(result.exitCode, 1);
      expect(result.output, contains('INSTALL_FAILED_VERSION_DOWNGRADE'));
    });

    test('rejects missing files and bad installer package', () async {
      final installer = _installer(
        results: [],
        fileExists: (path) => path == '/sdk/platform-tools/adb',
      );
      expect(
        () => installer.installApk('/tmp/missing.apk', serial: 'SERIAL1'),
        throwsA(isA<AdbInvalidArgumentException>()),
      );
      final existingInstaller = _installer(
        results: [],
        fileExists: (path) =>
            path == '/sdk/platform-tools/adb' || path == '/tmp/app.apk',
      );
      await expectLater(
        existingInstaller.installApk(
          '/tmp/app.apk',
          serial: 'SERIAL1',
          installerPackage: 'bad package',
        ),
        throwsA(isA<AdbInvalidArgumentException>()),
      );
    });
  });

  group('uninstall', () {
    test('returns success and failure results', () async {
      const devicesOne =
          'List of devices attached\nSERIAL1\tdevice model:Pixel transport_id:1\n';
      final installer = _installer(
        results: [
          _ok(devicesOne),
          _ok('Success'),
          _ok(devicesOne),
          _ok('Failure [DELETE_FAILED_INTERNAL_ERROR]'),
        ],
      );
      final ok = await installer.uninstall(
        'com.example.app',
        serial: 'SERIAL1',
      );
      expect(ok.success, isTrue);
      final failed = await installer.uninstall(
        'com.example.app',
        serial: 'SERIAL1',
      );
      expect(failed.success, isFalse);
    });
  });

  group('listInstalledApps', () {
    const devicesOne =
        'List of devices attached\nSERIAL1\tdevice model:Pixel transport_id:1\n';

    test('parses versioned package list and dumpsys metadata', () async {
      final calls = <_Call>[];
      final installer = _installer(
        results: [
          _ok(devicesOne),
          _ok(
            'package:com.example.beta versionCode:42\n'
            'package:com.example.alpha\n',
          ),
          _ok(
            'Packages:\n'
            '  Package [com.example.alpha] (abc):\n'
            '    versionCode=7 minSdk=26 targetSdk=34\n'
            '    versionName=1.2.3\n'
            '  Package [com.example.beta] (def):\n'
            '    versionCode=41 minSdk=26 targetSdk=34\n'
            '    versionName=2.0\n',
          ),
        ],
        calls: calls,
      );
      final apps = await installer.listInstalledApps(serial: 'SERIAL1');
      expect(apps.map((a) => a.id), ['com.example.alpha', 'com.example.beta']);
      expect(apps[0].versionCode, 7);
      expect(apps[0].versionName, '1.2.3');
      expect(apps[1].versionCode, 42);
      expect(apps[1].versionName, '2.0');
      expect(calls[1].args, [
        '-s',
        'SERIAL1',
        'shell',
        'pm',
        'list',
        'packages',
        '-3',
        '--show-versioncode',
      ]);
    });

    test('falls back to plain package list on old Android', () async {
      final calls = <_Call>[];
      final installer = _installer(
        results: [
          _ok(devicesOne),
          _fail('Error: Unknown option: --show-versioncode'),
          _ok('package:com.example.old\n'),
          _ok(
            'Package [com.example.old] (abc):\n'
            '  versionCode=3\n'
            '  versionName=0.9\n',
          ),
        ],
        calls: calls,
      );
      final apps = await installer.listInstalledApps();
      expect(apps.single.id, 'com.example.old');
      expect(apps.single.versionCode, 3);
      expect(apps.single.versionName, '0.9');
      expect(calls[2].args, [
        '-s',
        'SERIAL1',
        'shell',
        'pm',
        'list',
        'packages',
        '-3',
      ]);
    });

    test('keeps package IDs when dumpsys fails', () async {
      final installer = _installer(
        results: [
          _ok(devicesOne),
          _ok('package:com.example.one versionCode:11\n'),
          _fail(),
        ],
      );
      final apps = await installer.listInstalledApps();
      expect(apps.single.id, 'com.example.one');
      expect(apps.single.versionCode, 11);
      expect(apps.single.versionName, isNull);
    });

    test('returns an empty list when no third-party apps exist', () async {
      final installer = _installer(results: [_ok(devicesOne), _ok('')]);
      expect(await installer.listInstalledApps(), isEmpty);
    });
  });
}

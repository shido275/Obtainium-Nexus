import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/ipa/ipa_desktop_helper.dart';

class _Call {
  final String executable;
  final List<String> args;

  const _Call(this.executable, this.args);
}

IpaDesktopProcessResult _ok(String stdout) =>
    IpaDesktopProcessResult(exitCode: 0, stdout: stdout, stderr: '');

IpaDesktopProcessResult _fail(String stderr) =>
    IpaDesktopProcessResult(exitCode: 1, stdout: '', stderr: stderr);

IpaDesktopHelper _helper(
  List<IpaDesktopProcessResult> results, {
  List<_Call>? calls,
  String ideviceIdPath = 'idevice_id',
  String ideviceInstallerPath = 'ideviceinstaller',
  String ideviceInfoPath = 'ideviceinfo',
  String zsignPath = 'zsign',
}) {
  var index = 0;
  return IpaDesktopHelper(
    ideviceIdPath: ideviceIdPath,
    ideviceInstallerPath: ideviceInstallerPath,
    ideviceInfoPath: ideviceInfoPath,
    zsignPath: zsignPath,
    runner: (executable, args) async {
      calls?.add(_Call(executable, List.of(args)));
      if (index >= results.length) {
        throw StateError('Unexpected call: $executable $args');
      }
      return results[index++];
    },
  );
}

const _udid = '00008110-001234567890001E';
const _udid2 = '00008030-0011223344556677';
const _udid3 = '00008101-00AABBCCDDEEFF00';

const _installedAppsXml = '''<?xml version="1.0" encoding="UTF-8"?>
<plist version="1.0">
<dict>
  <key>com.example.one</key>
  <dict>
    <key>CFBundleShortVersionString</key><string>1.2.3</string>
    <key>CFBundleVersion</key><string>123</string>
    <key>CFBundleDisplayName</key><string>Example One</string>
  </dict>
  <key>com.example.two</key>
  <string>2.0.0</string>
</dict>
</plist>''';

void main() {
  group('IpaDesktopHelper command builders', () {
    final helper = _helper(const []);

    test('builds idevice tool arguments', () {
      expect(helper.buildListDevicesArguments(), ['-l']);
      expect(helper.buildListNetworkDevicesArguments(), ['-n']);
      expect(helper.buildDeviceInfoArguments(_udid, 'DeviceName'), [
        '-u',
        _udid,
        '-k',
        'DeviceName',
      ]);
      expect(helper.buildListAppsArguments(_udid), [
        '-u',
        _udid,
        'list',
        '-o',
        'xml',
      ]);
      expect(helper.buildInstallArguments(_udid, '/tmp/App.ipa'), [
        '-u',
        _udid,
        'install',
        '/tmp/App.ipa',
      ]);
      expect(helper.buildUninstallArguments(_udid, 'com.example.app'), [
        '-u',
        _udid,
        'uninstall',
        'com.example.app',
      ]);
    });

    test('rejects unsafe device IDs, bundle IDs and paths', () {
      for (final udid in ['', 'short', 'bad id; rm -rf /', 'bad\nid']) {
        expect(
          () => helper.buildListAppsArguments(udid),
          throwsA(isA<IpaHelperException>()),
          reason: udid,
        );
      }
      for (final bundleId in ['', 'com/example', 'com..example', 'a b']) {
        expect(
          () => helper.buildUninstallArguments(_udid, bundleId),
          throwsA(isA<IpaHelperException>()),
          reason: bundleId,
        );
      }
      expect(
        () => helper.buildInstallArguments(_udid, ''),
        throwsA(isA<IpaHelperException>()),
      );
      expect(
        () => helper.buildInstallArguments(_udid, '/tmp/a\x00b.ipa'),
        throwsA(isA<IpaHelperException>()),
      );
      expect(
        () => IpaDesktopHelper.validateUdid('bad id'),
        throwsA(isA<IpaHelperException>()),
      );
    });

    test('builds signing arguments and redacts the password', () {
      const credentials = IpaSigningCredentials(
        certificatePath: '/keys/dev.p12',
        provisioningProfilePath: '/keys/profile.mobileprovision',
        certificatePassword: 'super-secret-password',
      );
      final args = helper.buildSignArguments(
        inputIpa: '/tmp/App.ipa',
        outputIpa: '/tmp/App.signed.ipa',
        credentials: credentials,
      );
      expect(args, [
        '-k',
        '/keys/dev.p12',
        '-p',
        'super-secret-password',
        '-m',
        '/keys/profile.mobileprovision',
        '-o',
        '/tmp/App.signed.ipa',
        '/tmp/App.ipa',
      ]);
      final redacted = credentials.toString();
      expect(redacted, isNot(contains('super-secret-password')));
      expect(redacted, contains('<redacted>'));
      expect(
        () => helper.buildSignArguments(
          inputIpa: '/tmp/App.ipa',
          outputIpa: '',
          credentials: credentials,
        ),
        throwsA(isA<IpaHelperException>()),
      );
    });
  });

  group('IpaDesktopHelper devices', () {
    test('lists USB and Wi-Fi devices and skips duplicates', () async {
      final calls = <_Call>[];
      final helper = _helper([
        _ok('$_udid\n$_udid2\n\nnot a udid!\n'),
        _ok('$_udid2\n$_udid3\n'),
      ], calls: calls);
      final devices = await helper.listDevices();
      expect(devices.map((d) => d.udid), [_udid, _udid2, _udid3]);
      expect(devices.map((d) => d.connection), [
        IosConnectionType.usb,
        IosConnectionType.usb,
        IosConnectionType.wifi,
      ]);
      expect(calls.map((c) => c.executable), ['idevice_id', 'idevice_id']);
      expect(calls.map((c) => c.args), [
        ['-l'],
        ['-n'],
      ]);
    });

    test(
      'throws when USB listing fails and tolerates network failure',
      () async {
        final usbFailure = _helper([_fail('usbmuxd not running')]);
        await expectLater(
          usbFailure.listDevices(),
          throwsA(
            isA<IpaHelperException>().having(
              (e) => e.message,
              'message',
              contains('usbmuxd not running'),
            ),
          ),
        );
        final networkFailure = _helper([
          _ok('$_udid\n'),
          _fail('network listing unsupported'),
        ]);
        final devices = await networkFailure.listDevices();
        expect(devices.single.udid, _udid);
        expect(devices.single.connection, IosConnectionType.usb);
      },
    );

    test('wraps a missing tool as IpaHelperException', () async {
      final helper = IpaDesktopHelper(
        runner: (executable, args) async => throw ProcessException(
          executable,
          args,
          'No such file or directory',
          2,
        ),
      );
      await expectLater(
        helper.listDevices(),
        throwsA(
          isA<IpaHelperException>().having(
            (e) => e.message,
            'message',
            contains('Could not run idevice_id'),
          ),
        ),
      );
    });

    test('reads the device name and tolerates failures', () async {
      final ok = _helper([_ok(' My iPhone \n')]);
      expect(await ok.getDeviceName(_udid), 'My iPhone');
      final failed = _helper([_fail('device not found')]);
      expect(await failed.getDeviceName(_udid), isNull);
      final empty = _helper([_ok('  ')]);
      expect(await empty.getDeviceName(_udid), isNull);
    });
  });

  group('IpaDesktopHelper installed apps', () {
    test('parses XML plist output', () async {
      final helper = _helper([_ok(_installedAppsXml)]);
      final apps = await helper.listInstalledApps(_udid);
      expect(apps, hasLength(2));
      expect(apps[0].bundleIdentifier, 'com.example.one');
      expect(apps[0].version, '1.2.3');
      expect(apps[0].buildNumber, '123');
      expect(apps[0].displayName, 'Example One');
      expect(apps[1].bundleIdentifier, 'com.example.two');
      expect(apps[1].version, '2.0.0');
    });

    test('parses a plist array of app dictionaries', () {
      final helper = _helper(const []);
      final apps = helper.parseInstalledApps('''<?xml version="1.0"?>
<plist version="1.0">
<array>
  <dict>
    <key>CFBundleIdentifier</key><string>com.example.one</string>
    <key>CFBundleShortVersionString</key><string>1.2.3</string>
    <key>CFBundleVersion</key><string>123</string>
    <key>CFBundleDisplayName</key><string>Example One</string>
  </dict>
</array>
</plist>''');
      expect(apps.single.bundleIdentifier, 'com.example.one');
      expect(apps.single.version, '1.2.3');
      expect(apps.single.displayName, 'Example One');
    });

    test('parses CSV output', () async {
      final helper = _helper([
        _ok(
          'CFBundleIdentifier, CFBundleShortVersionString, CFBundleVersion, '
          'CFBundleDisplayName\n'
          'com.example.one, 1.2.3, 123, Example One\n'
          'com.example.two, 2.0.0, 200, Example Two\n',
        ),
      ]);
      final apps = await helper.listInstalledApps(_udid);
      expect(apps, hasLength(2));
      expect(apps.first.bundleIdentifier, 'com.example.one');
      expect(apps.first.version, '1.2.3');
      expect(apps.first.displayName, 'Example One');
      expect(apps.last.version, '2.0.0');
    });

    test('handles empty output and rejects unrecognized output', () async {
      expect(await _helper([_ok('')]).listInstalledApps(_udid), isEmpty);
      expect(
        () => _helper([_ok('garbage output')]).listInstalledApps(_udid),
        throwsA(isA<IpaHelperException>()),
      );
      expect(
        () => _helper([_ok('<not-xml')]).listInstalledApps(_udid),
        throwsA(isA<IpaHelperException>()),
      );
    });

    test('throws when ideviceinstaller fails', () async {
      final helper = _helper([_fail('no device connected')]);
      await expectLater(
        helper.listInstalledApps(_udid),
        throwsA(
          isA<IpaHelperException>().having(
            (e) => e.message,
            'message',
            contains('no device connected'),
          ),
        ),
      );
    });
  });

  group('IpaDesktopHelper install and uninstall', () {
    test('requires explicit consent before installing', () async {
      final calls = <_Call>[];
      final helper = _helper([_ok('')], calls: calls);
      await expectLater(
        helper.installIpa(
          udid: _udid,
          ipaPath: '/tmp/App.ipa',
          userConfirmed: false,
        ),
        throwsA(isA<IpaHelperException>()),
      );
      expect(calls, isEmpty);
    });

    test('installs a signed IPA and uses custom tool paths', () async {
      final calls = <_Call>[];
      final helper = _helper(
        [_ok('')],
        calls: calls,
        ideviceInstallerPath: '/opt/libimobiledevice/bin/ideviceinstaller',
      );
      await helper.installIpa(
        udid: _udid,
        ipaPath: '/tmp/App.ipa',
        userConfirmed: true,
      );
      expect(calls, hasLength(1));
      expect(
        calls.single.executable,
        '/opt/libimobiledevice/bin/ideviceinstaller',
      );
      expect(calls.single.args, ['-u', _udid, 'install', '/tmp/App.ipa']);
    });

    test('signs before installing when credentials are supplied', () async {
      final calls = <_Call>[];
      final helper = _helper(
        [_ok(''), _ok('')],
        calls: calls,
        zsignPath: '/opt/zsign/zsign',
      );
      const credentials = IpaSigningCredentials(
        certificatePath: '/keys/dev.p12',
        provisioningProfilePath: '/keys/profile.mobileprovision',
        certificatePassword: 'signing-password',
      );
      await helper.installIpa(
        udid: _udid,
        ipaPath: '/tmp/App.ipa',
        signedOutputPath: '/tmp/App-signed.ipa',
        userConfirmed: true,
        signing: credentials,
      );
      expect(calls, hasLength(2));
      expect(calls[0].executable, '/opt/zsign/zsign');
      expect(calls[0].args, [
        '-k',
        '/keys/dev.p12',
        '-p',
        'signing-password',
        '-m',
        '/keys/profile.mobileprovision',
        '-o',
        '/tmp/App-signed.ipa',
        '/tmp/App.ipa',
      ]);
      expect(calls[1].args, ['-u', _udid, 'install', '/tmp/App-signed.ipa']);
    });

    test(
      'uses the default signed output path and stops on signing failure',
      () async {
        final calls = <_Call>[];
        final helper = _helper([_fail('bad certificate')], calls: calls);
        const credentials = IpaSigningCredentials(
          certificatePath: '/keys/dev.p12',
          provisioningProfilePath: '/keys/profile.mobileprovision',
          certificatePassword: 'p',
        );
        await expectLater(
          helper.installIpa(
            udid: _udid,
            ipaPath: '/tmp/Example.ipa',
            userConfirmed: true,
            signing: credentials,
          ),
          throwsA(
            isA<IpaHelperException>().having(
              (e) => e.message,
              'message',
              contains('bad certificate'),
            ),
          ),
        );
        expect(calls, hasLength(1));
        expect(calls.single.args, contains('/tmp/Example.signed.ipa'));
      },
    );

    test('reports an install failure', () async {
      final helper = _helper([_fail('signature invalid')]);
      await expectLater(
        helper.installIpa(
          udid: _udid,
          ipaPath: '/tmp/App.ipa',
          userConfirmed: true,
        ),
        throwsA(
          isA<IpaHelperException>().having(
            (e) => e.message,
            'message',
            contains('signature invalid'),
          ),
        ),
      );
    });

    test('requires consent and validates input before uninstalling', () async {
      final calls = <_Call>[];
      final helper = _helper([_ok('')], calls: calls);
      await expectLater(
        helper.uninstallApp(
          udid: _udid,
          bundleIdentifier: 'com.example.app',
          userConfirmed: false,
        ),
        throwsA(isA<IpaHelperException>()),
      );
      expect(calls, isEmpty);
      await expectLater(
        helper.uninstallApp(
          udid: _udid,
          bundleIdentifier: 'bad bundle',
          userConfirmed: true,
        ),
        throwsA(isA<IpaHelperException>()),
      );
      expect(calls, isEmpty);
      await helper.uninstallApp(
        udid: _udid,
        bundleIdentifier: 'com.example.app',
        userConfirmed: true,
      );
      expect(calls.single.args, ['-u', _udid, 'uninstall', 'com.example.app']);
    });

    test('reports an uninstall failure', () async {
      final helper = _helper([_fail('app not installed')]);
      await expectLater(
        helper.uninstallApp(
          udid: _udid,
          bundleIdentifier: 'com.example.app',
          userConfirmed: true,
        ),
        throwsA(
          isA<IpaHelperException>().having(
            (e) => e.message,
            'message',
            contains('app not installed'),
          ),
        ),
      );
    });
  });

  group('IpaRefreshPolicy', () {
    final installedAt = DateTime.utc(2026, 1, 1, 12);

    test('flags apps near the 7-day expiry', () {
      expect(
        IpaRefreshPolicy.needsRefresh(
          installedAt: installedAt,
          now: installedAt.add(const Duration(days: 5)),
        ),
        isFalse,
      );
      expect(
        IpaRefreshPolicy.needsRefresh(
          installedAt: installedAt,
          now: installedAt.add(const Duration(days: 6)),
        ),
        isTrue,
      );
      expect(
        IpaRefreshPolicy.needsRefresh(
          installedAt: installedAt,
          now: installedAt.add(const Duration(days: 8)),
        ),
        isTrue,
      );
    });

    test('supports a longer validity for paid accounts', () {
      expect(
        IpaRefreshPolicy.needsRefresh(
          installedAt: installedAt,
          now: installedAt.add(const Duration(days: 10)),
          validity: const Duration(days: 365),
        ),
        isFalse,
      );
      expect(
        IpaRefreshPolicy.needsRefresh(
          installedAt: installedAt,
          now: installedAt.add(const Duration(days: 365)),
          validity: const Duration(days: 365),
          refreshWindow: const Duration(days: 7),
        ),
        isTrue,
      );
    });

    test('filters apps due for refresh', () {
      final items = [
        (name: 'old', installed: installedAt),
        (name: 'recent', installed: installedAt.add(const Duration(days: 3))),
      ];
      final due = IpaRefreshPolicy.dueForRefresh(
        items,
        installedAt: (item) => item.installed,
        now: installedAt.add(const Duration(days: 6, hours: 12)),
      );
      expect(due.map((e) => e.name), ['old']);
    });
  });
}

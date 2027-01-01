import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/ipa/ipa_desktop_helper.dart';
import 'package:obtainium/nexus/ipa/ipa_refresh_service.dart';

const _udid = '00008110-001234567890001E';
const _udid2 = '00008030-0011223344556677';
const _bundle = 'com.example.one';
const _bundle2 = 'com.example.two';

IpaDesktopProcessResult _ok(String stdout) =>
    IpaDesktopProcessResult(exitCode: 0, stdout: stdout, stderr: '');

IpaDesktopProcessResult _fail(String stderr) =>
    IpaDesktopProcessResult(exitCode: 1, stdout: '', stderr: stderr);

IpaInstallRecord _record({
  String udid = _udid,
  String bundle = _bundle,
  String ipaPath = '/tmp/Example.ipa',
  DateTime? installedAt,
  bool usedSigning = false,
}) => IpaInstallRecord.validated(
  udid: udid,
  bundleIdentifier: bundle,
  displayName: 'Example',
  ipaPath: ipaPath,
  installedAt: installedAt ?? DateTime.utc(2026, 12, 1),
  usedSigning: usedSigning,
  certificatePath: usedSigning ? '/tmp/cert.p12' : null,
  provisioningProfilePath: usedSigning ? '/tmp/profile.mobileprovision' : null,
);

void main() {
  late Directory tempDir;

  setUp(() async {
    tempDir = await Directory.systemTemp.createTemp('nexus_ipa_refresh_');
  });

  tearDown(() async {
    if (await tempDir.exists()) await tempDir.delete(recursive: true);
  });

  group('IpaInstallRecord', () {
    test('round-trips without ever exposing a password field', () {
      final record = _record(
        installedAt: DateTime.utc(2026, 12, 26, 10),
        usedSigning: true,
      );
      final json = record.toJson();
      expect(json.containsKey('certificatePassword'), isFalse);
      expect(json['certificatePath'], '/tmp/cert.p12');
      expect(json['provisioningProfilePath'], '/tmp/profile.mobileprovision');
      final parsed = IpaInstallRecord.fromJson(Map<String, Object?>.from(json));
      expect(parsed.udid, record.udid);
      expect(parsed.bundleIdentifier, record.bundleIdentifier);
      expect(parsed.displayName, 'Example');
      expect(parsed.ipaPath, record.ipaPath);
      expect(parsed.installedAt, record.installedAt);
      expect(parsed.usedSigning, isTrue);
      expect(parsed.certificatePath, record.certificatePath);
      expect(parsed.provisioningProfilePath, record.provisioningProfilePath);
    });

    test('rejects records with missing or invalid fields', () {
      expect(
        () => IpaInstallRecord.fromJson(const {
          'udid': _udid,
          'bundleIdentifier': _bundle,
        }),
        throwsA(isA<IpaRefreshException>()),
      );
      expect(
        () => IpaInstallRecord.fromJson({
          'udid': _udid,
          'bundleIdentifier': _bundle,
          'ipaPath': '/tmp/Example.ipa',
          'installedAt': 'not-a-date',
          'usedSigning': false,
        }),
        throwsA(isA<IpaRefreshException>()),
      );
      expect(
        () => IpaInstallRecord.fromJson({
          'udid': _udid,
          'bundleIdentifier': _bundle,
          'ipaPath': '/tmp/Example.ipa',
          'installedAt': '2026-12-01T00:00:00Z',
          'usedSigning': true,
        }),
        throwsA(isA<IpaRefreshException>()),
      );
      expect(
        () => IpaInstallRecord.validated(
          udid: 'bad id',
          bundleIdentifier: _bundle,
          ipaPath: '/tmp/Example.ipa',
          installedAt: DateTime.utc(2026),
          usedSigning: false,
        ),
        throwsA(isA<IpaRefreshException>()),
      );
    });
  });

  group('IpaRefreshStore', () {
    test('saves and reloads records', () async {
      final store = IpaRefreshStore(tempDir);
      expect(await store.all(), isEmpty);
      await store.upsert(_record(installedAt: DateTime.utc(2026, 12, 26)));
      final file = File(
        '${tempDir.path}${Platform.pathSeparator}nexus_ipa_refresh.json',
      );
      expect(await file.exists(), isTrue);
      final raw = await file.readAsString();
      expect(raw.contains('password'), isFalse);
      final reloaded = IpaRefreshStore(tempDir);
      final records = await reloaded.all();
      expect(records.length, 1);
      expect(records.single.bundleIdentifier, _bundle);
      expect(records.single.installedAt, DateTime.utc(2026, 12, 26));
    });

    test('upserts duplicates by udid and bundle id', () async {
      final store = IpaRefreshStore(tempDir);
      await store.upsert(_record(installedAt: DateTime.utc(2026, 12, 1)));
      await store.upsert(
        _record(
          installedAt: DateTime.utc(2026, 12, 10),
          ipaPath: '/tmp/New.ipa',
        ),
      );
      await store.upsert(_record(bundle: _bundle2, udid: _udid2));
      final records = await store.all();
      expect(records.length, 2);
      final updated = records.firstWhere((r) => r.key == '$_udid|$_bundle');
      expect(updated.ipaPath, '/tmp/New.ipa');
      expect(updated.installedAt, DateTime.utc(2026, 12, 10));
      expect(await store.remove(_udid, _bundle), isTrue);
      expect(await store.remove(_udid, _bundle), isFalse);
      expect((await store.all()).length, 1);
      await store.clear();
      expect(await store.all(), isEmpty);
    });

    test('logs and starts empty for corrupt or invalid files', () async {
      final file = File(
        '${tempDir.path}${Platform.pathSeparator}nexus_ipa_refresh.json',
      );
      await file.writeAsString('not json');
      final corrupt = IpaRefreshStore(tempDir);
      expect(await corrupt.all(), isEmpty);

      await file.writeAsString(
        jsonEncode({
          'version': 1,
          'installs': [
            {'udid': _udid, 'bundleIdentifier': _bundle},
          ],
        }),
      );
      final invalid = IpaRefreshStore(
        tempDir,
        fileName: 'nexus_ipa_refresh.json',
      );
      expect(await invalid.all(), isEmpty);

      await file.writeAsString(
        jsonEncode({
          'version': 1,
          'installs': [
            _record(installedAt: DateTime.utc(2026, 12, 26)).toJson(),
          ],
        }),
      );
      final valid = IpaRefreshStore(tempDir);
      expect((await valid.all()).length, 1);
    });
  });

  group('IpaRefreshService', () {
    test('recordInstall stores trimmed validated records', () async {
      final store = IpaRefreshStore(tempDir);
      final service = IpaRefreshService(
        helper: IpaDesktopHelper(
          runner: (_, _) async => fail('should not run commands'),
        ),
        store: store,
        clock: () => DateTime.utc(2026, 12, 26, 9),
      );
      await service.recordInstall(
        udid: ' $_udid ',
        bundleIdentifier: ' $_bundle ',
        displayName: '  Example App  ',
        ipaPath: ' /tmp/Example.ipa ',
        usedSigning: false,
      );
      final records = await store.all();
      expect(records.single.udid, _udid);
      expect(records.single.bundleIdentifier, _bundle);
      expect(records.single.displayName, 'Example App');
      expect(records.single.ipaPath, '/tmp/Example.ipa');
      expect(records.single.installedAt, DateTime.utc(2026, 12, 26, 9));
    });

    test('dueRecords filters by policy, udid and clock', () async {
      final store = IpaRefreshStore(tempDir);
      await store.upsertAll([
        _record(
          bundle: 'com.example.fresh',
          installedAt: DateTime.utc(2026, 12, 26),
        ),
        _record(
          bundle: 'com.example.due',
          installedAt: DateTime.utc(2026, 12, 10),
        ),
        _record(
          bundle: 'com.example.other',
          udid: _udid2,
          installedAt: DateTime.utc(2026, 12, 10),
        ),
      ]);
      final now = DateTime.utc(2026, 12, 26, 12);
      final service = IpaRefreshService(
        helper: IpaDesktopHelper(runner: (_, _) async => _ok('')),
        store: store,
        clock: () => now,
      );
      final due = await service.dueRecords(udid: _udid);
      expect(due.map((r) => r.bundleIdentifier), ['com.example.due']);
      expect(due.length, 1);
      final allDue = await service.dueRecords();
      expect(allDue.map((r) => r.bundleIdentifier).toSet(), {
        'com.example.due',
        'com.example.other',
      });
      expect(
        await service.dueRecords(now: DateTime.utc(2026, 12, 17)),
        hasLength(2),
      );
    });

    test('refreshDue requires consent and a valid device id', () async {
      final store = IpaRefreshStore(tempDir);
      final service = IpaRefreshService(
        helper: IpaDesktopHelper(runner: (_, _) async => _ok('')),
        store: store,
      );
      await expectLater(
        service.refreshDue(udid: _udid, userConfirmed: false),
        throwsA(isA<IpaRefreshException>()),
      );
      await expectLater(
        service.refreshDue(udid: 'bad id', userConfirmed: true),
        throwsA(isA<IpaRefreshException>()),
      );
    });

    test(
      'refreshDue reinstalls due apps, updates times and persists',
      () async {
        final store = IpaRefreshStore(tempDir);
        final oldTime = DateTime.utc(2026, 12, 10);
        final now = DateTime.utc(2026, 12, 26, 12);
        final fresh = _record(
          bundle: 'com.example.fresh',
          installedAt: DateTime.utc(2026, 12, 26),
        );
        await store.upsertAll([
          _record(installedAt: oldTime),
          fresh,
          _record(
            bundle: 'com.example.other',
            udid: _udid2,
            installedAt: oldTime,
          ),
        ]);
        final calls = <String>[];
        final helper = IpaDesktopHelper(
          runner: (executable, args) async {
            calls.add('$executable ${args.join(' ')}');
            return _ok('');
          },
        );
        final service = IpaRefreshService(
          helper: helper,
          store: store,
          clock: () => now,
        );
        final result = await service.refreshDue(
          udid: _udid,
          userConfirmed: true,
        );
        expect(result.refreshedBundleIds, [_bundle]);
        expect(result.failures, isEmpty);
        expect(calls, ['ideviceinstaller -u $_udid install /tmp/Example.ipa']);
        final records = await store.all();
        final refreshed = records.firstWhere((r) => r.key == '$_udid|$_bundle');
        expect(refreshed.installedAt, now);
        final freshRecord = records.firstWhere(
          (r) => r.key == '$_udid|com.example.fresh',
        );
        expect(freshRecord.installedAt, DateTime.utc(2026, 12, 26));
        final otherDevice = records.firstWhere(
          (r) => r.key == '$_udid2|com.example.other',
        );
        expect(otherDevice.installedAt, oldTime);
        expect(await service.dueRecords(udid: _udid), isEmpty);
        final reloaded = IpaRefreshStore(tempDir);
        final elapsed = (await reloaded.all())
            .firstWhere((r) => r.key == '$_udid|$_bundle')
            .installedAt;
        expect(elapsed, now);
      },
    );

    test(
      'refreshDue signs when record used signing and keeps password out of disk',
      () async {
        final store = IpaRefreshStore(tempDir);
        final now = DateTime.utc(2026, 12, 26, 12);
        await store.upsert(
          _record(installedAt: DateTime.utc(2026, 12, 10), usedSigning: true),
        );
        final calls = <String>[];
        final helper = IpaDesktopHelper(
          runner: (executable, args) async {
            calls.add('$executable ${args.join(' ')}');
            return _ok('');
          },
        );
        final service = IpaRefreshService(
          helper: helper,
          store: store,
          clock: () => now,
        );
        const signing = IpaSigningCredentials(
          certificatePath: '/tmp/cert.p12',
          provisioningProfilePath: '/tmp/profile.mobileprovision',
          certificatePassword: 'super-secret-password',
        );
        final result = await service.refreshDue(
          udid: _udid,
          userConfirmed: true,
          signing: signing,
        );
        expect(result.refreshedBundleIds, [_bundle]);
        expect(result.failures, isEmpty);
        expect(calls.length, 2);
        expect(calls.first, startsWith('zsign '));
        expect(calls.first, contains('-p super-secret-password'));
        expect(calls.last, startsWith('ideviceinstaller '));
        expect(calls.last, contains('/tmp/Example.signed.ipa'));
        final raw = await File(
          '${tempDir.path}${Platform.pathSeparator}nexus_ipa_refresh.json',
        ).readAsString();
        expect(raw.contains('super-secret-password'), isFalse);
        expect(raw.contains('password'), isFalse);
      },
    );

    test('missing signing for a signed record is a per-app failure', () async {
      final store = IpaRefreshStore(tempDir);
      final now = DateTime.utc(2026, 12, 26, 12);
      await store.upsertAll([
        _record(
          bundle: 'com.example.signed',
          ipaPath: '/tmp/Signed.ipa',
          installedAt: DateTime.utc(2026, 12, 10),
          usedSigning: true,
        ),
        _record(
          bundle: 'com.example.unsigned',
          ipaPath: '/tmp/Unsigned.ipa',
          installedAt: DateTime.utc(2026, 12, 10),
        ),
      ]);
      final calls = <String>[];
      final helper = IpaDesktopHelper(
        runner: (executable, args) async {
          calls.add('$executable ${args.join(' ')}');
          return _ok('');
        },
      );
      final service = IpaRefreshService(
        helper: helper,
        store: store,
        clock: () => now,
      );
      final result = await service.refreshDue(udid: _udid, userConfirmed: true);
      expect(result.refreshedBundleIds, ['com.example.unsigned']);
      expect(result.failures.keys, ['com.example.signed']);
      expect(calls, ['ideviceinstaller -u $_udid install /tmp/Unsigned.ipa']);
      final records = await store.all();
      expect(
        records
            .firstWhere((r) => r.bundleIdentifier == 'com.example.signed')
            .installedAt,
        DateTime.utc(2026, 12, 10),
      );
      expect(
        records
            .firstWhere((r) => r.bundleIdentifier == 'com.example.unsigned')
            .installedAt,
        now,
      );
    });

    test(
      'failed install keeps the record due and does not block others',
      () async {
        final store = IpaRefreshStore(tempDir);
        final now = DateTime.utc(2026, 12, 26, 12);
        await store.upsertAll([
          _record(
            bundle: 'com.example.fail',
            ipaPath: '/tmp/Fail.ipa',
            installedAt: DateTime.utc(2026, 12, 10),
          ),
          _record(
            bundle: 'com.example.ok',
            ipaPath: '/tmp/Ok.ipa',
            installedAt: DateTime.utc(2026, 12, 10),
          ),
        ]);
        final helper = IpaDesktopHelper(
          runner: (executable, args) async {
            if (args.contains('/tmp/Fail.ipa')) return _fail('install failed');
            return _ok('');
          },
        );
        final service = IpaRefreshService(
          helper: helper,
          store: store,
          clock: () => now,
        );
        final result = await service.refreshDue(
          udid: _udid,
          userConfirmed: true,
        );
        expect(result.refreshedBundleIds, ['com.example.ok']);
        expect(result.failures.keys, ['com.example.fail']);
        final records = await store.all();
        expect(
          records
              .firstWhere((r) => r.bundleIdentifier == 'com.example.fail')
              .installedAt,
          DateTime.utc(2026, 12, 10),
        );
        expect(
          records
              .firstWhere((r) => r.bundleIdentifier == 'com.example.ok')
              .installedAt,
          now,
        );
        final due = await service.dueRecords(udid: _udid);
        expect(due.map((r) => r.bundleIdentifier), ['com.example.fail']);
      },
    );

    test('rejects a concurrent refresh while one is running', () async {
      final store = IpaRefreshStore(tempDir);
      await store.upsert(_record(installedAt: DateTime.utc(2026, 12, 10)));
      final completer = Completer<IpaDesktopProcessResult>();
      final helper = IpaDesktopHelper(runner: (_, _) => completer.future);
      final service = IpaRefreshService(
        helper: helper,
        store: store,
        clock: () => DateTime.utc(2026, 12, 26, 12),
      );
      final first = service.refreshDue(udid: _udid, userConfirmed: true);
      await Future<void>.delayed(Duration.zero);
      await expectLater(
        service.refreshDue(udid: _udid, userConfirmed: true),
        throwsA(isA<IpaRefreshException>()),
      );
      completer.complete(_ok(''));
      final result = await first;
      expect(result.refreshedBundleIds, [_bundle]);
    });
  });
}

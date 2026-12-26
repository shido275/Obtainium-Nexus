import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/install/desktop_install_handoff.dart';

class _RecordingRunner {
  final List<DesktopCommand> commands = [];
  final List<ProcessOutcome> outcomes;
  int _index = 0;

  _RecordingRunner([List<ProcessOutcome>? outcomes])
    : outcomes = outcomes ?? const [];

  Future<ProcessOutcome> call(DesktopCommand command) async {
    commands.add(command);
    if (_index < outcomes.length) {
      return outcomes[_index++];
    }
    return const ProcessOutcome(exitCode: 0);
  }
}

class _ExistingFiles {
  final Set<String> paths;
  _ExistingFiles(this.paths);

  bool call(String path) => paths.contains(path);
}

void main() {
  group('Windows handoff', () {
    test('opens a file through Explorer as a detached handoff', () async {
      const path = r'C:\Users\me\Downloads\Setup App.exe';
      final runner = _RecordingRunner();
      final handoff = DesktopInstallHandoff(
        os: DesktopOs.windows,
        processRunner: runner.call,
        fileExists: _ExistingFiles({path}).call,
      );

      final plan = handoff.planForFile(path);
      expect(plan.action, DesktopInstallAction.openWithHandler);
      expect(plan.requiresConfirmation, isTrue);
      expect(plan.description, contains('UAC'));
      expect(
        plan.primaryCommand,
        const DesktopCommand('explorer.exe', [path], detached: true),
      );

      final result = await handoff.executePlan(plan, confirmed: true);
      expect(result.succeeded, isTrue);
      expect(runner.commands.single.executable, 'explorer.exe');
      expect(runner.commands.single.arguments, [path]);
    });

    test('requires consent before running', () async {
      const path = r'C:\Users\me\Downloads\Setup App.exe';
      final runner = _RecordingRunner();
      final handoff = DesktopInstallHandoff(
        os: DesktopOs.windows,
        processRunner: runner.call,
        fileExists: _ExistingFiles({path}).call,
      );

      await expectLater(
        handoff.openFile(path),
        throwsA(
          isA<DesktopHandoffException>().having(
            (e) => e.code,
            'code',
            DesktopHandoffErrorCode.consentRequired,
          ),
        ),
      );
      expect(runner.commands, isEmpty);
    });

    test('reveals a file in File Explorer', () async {
      const path = r'C:\Users\me\Downloads\Setup App.exe';
      final runner = _RecordingRunner();
      final handoff = DesktopInstallHandoff(
        os: DesktopOs.windows,
        processRunner: runner.call,
        fileExists: _ExistingFiles({path}).call,
      );

      await handoff.revealInFolder(path, confirmed: true);
      expect(
        runner.commands.single,
        const DesktopCommand('explorer.exe', [
          '/select,',
          path,
        ], detached: true),
      );
    });

    test('has no package manager command', () {
      final handoff = DesktopInstallHandoff(os: DesktopOs.windows);
      expect(handoff.packageManagerCommandFor(r'C:\Downloads\app.msi'), isNull);
    });
  });

  group('macOS handoff', () {
    test('opens and reveals with open', () async {
      const path = '/Users/me/Downloads/App.dmg';
      final runner = _RecordingRunner();
      final handoff = DesktopInstallHandoff(
        os: DesktopOs.macos,
        processRunner: runner.call,
        fileExists: _ExistingFiles({path}).call,
      );

      final openPlan = handoff.planForFile(path);
      expect(openPlan.action, DesktopInstallAction.openWithHandler);
      expect(openPlan.primaryCommand, const DesktopCommand('open', [path]));

      await handoff.revealInFolder(path, confirmed: true);
      expect(
        runner.commands.single,
        const DesktopCommand('open', ['-R', path]),
      );
    });

    test('has no package manager command', () {
      final handoff = DesktopInstallHandoff(os: DesktopOs.macos);
      expect(
        handoff.packageManagerCommandFor('/Users/me/Downloads/App.pkg'),
        isNull,
      );
    });
  });

  group('Linux handoff', () {
    test(
      'AppImage plan makes the file executable and starts it detached',
      () async {
        const path = '/home/me/Downloads/My App.AppImage';
        final runner = _RecordingRunner();
        final handoff = DesktopInstallHandoff(
          os: DesktopOs.linux,
          processRunner: runner.call,
          fileExists: _ExistingFiles({path}).call,
        );

        final plan = handoff.planForFile(path);
        expect(plan.action, DesktopInstallAction.launchAppImage);
        expect(plan.commands, [
          const DesktopCommand('chmod', ['+x', path]),
          const DesktopCommand(path, [], detached: true),
        ]);

        await handoff.executePlan(plan, confirmed: true);
        expect(runner.commands, plan.commands);
      },
    );

    test('deb and rpm build pkexec package manager plans', () {
      final handoff = DesktopInstallHandoff(os: DesktopOs.linux);

      final debPlan = handoff.packageManagerCommandFor(
        '/home/me/Downloads/My App.deb',
      );
      expect(debPlan, isNotNull);
      expect(debPlan!.action, DesktopInstallAction.packageManagerInstall);
      expect(
        debPlan.primaryCommand,
        const DesktopCommand('pkexec', [
          'apt-get',
          'install',
          '-y',
          '/home/me/Downloads/My App.deb',
        ]),
      );

      final rpmPlan = handoff.packageManagerCommandFor('/tmp/app.rpm');
      expect(rpmPlan, isNotNull);
      expect(
        rpmPlan!.primaryCommand,
        const DesktopCommand('pkexec', [
          'dnf',
          'install',
          '-y',
          '/tmp/app.rpm',
        ]),
      );

      expect(handoff.packageManagerCommandFor('/tmp/archive.zip'), isNull);
    });

    test('deb default plan opens the software center handler', () {
      final handoff = DesktopInstallHandoff(os: DesktopOs.linux);
      final plan = handoff.planForFile('/tmp/app.deb');
      expect(plan.action, DesktopInstallAction.openWithHandler);
      expect(
        plan.primaryCommand,
        const DesktopCommand('xdg-open', ['/tmp/app.deb']),
      );
    });

    test('archives reveal the containing folder', () async {
      const path = '/home/me/Downloads/app.tar.gz';
      final runner = _RecordingRunner();
      final handoff = DesktopInstallHandoff(
        os: DesktopOs.linux,
        processRunner: runner.call,
        fileExists: _ExistingFiles({path}).call,
      );

      final plan = handoff.planForFile(path);
      expect(plan.action, DesktopInstallAction.revealInFolder);
      expect(
        plan.primaryCommand,
        const DesktopCommand('xdg-open', ['/home/me/Downloads']),
      );

      await handoff.executePlan(plan, confirmed: true);
      expect(runner.commands.single.arguments, ['/home/me/Downloads']);
    });

    test('package manager plan requires consent', () async {
      const path = '/tmp/app.deb';
      final runner = _RecordingRunner();
      final handoff = DesktopInstallHandoff(
        os: DesktopOs.linux,
        processRunner: runner.call,
        fileExists: _ExistingFiles({path}).call,
      );
      final plan = handoff.packageManagerCommandFor(path)!;

      await expectLater(
        handoff.executePlan(plan),
        throwsA(
          isA<DesktopHandoffException>().having(
            (e) => e.code,
            'code',
            DesktopHandoffErrorCode.consentRequired,
          ),
        ),
      );
      expect(runner.commands, isEmpty);
    });
  });

  group('errors and validation', () {
    test('rejects a missing file before running', () async {
      final runner = _RecordingRunner();
      final handoff = DesktopInstallHandoff(
        os: DesktopOs.linux,
        processRunner: runner.call,
        fileExists: (_) => false,
      );

      await expectLater(
        handoff.openFile('/tmp/missing.AppImage', confirmed: true),
        throwsA(
          isA<DesktopHandoffException>().having(
            (e) => e.code,
            'code',
            DesktopHandoffErrorCode.invalidPath,
          ),
        ),
      );
      expect(runner.commands, isEmpty);
    });

    test('rejects an empty path', () {
      final handoff = DesktopInstallHandoff(os: DesktopOs.linux);
      expect(
        () => handoff.planForFile('  '),
        throwsA(
          isA<DesktopHandoffException>().having(
            (e) => e.code,
            'code',
            DesktopHandoffErrorCode.invalidPath,
          ),
        ),
      );
    });

    test('reports a non-zero exit code as commandFailed', () async {
      const path = '/tmp/app.deb';
      final runner = _RecordingRunner([
        const ProcessOutcome(exitCode: 3, stderr: 'pkexec failed'),
      ]);
      final handoff = DesktopInstallHandoff(
        os: DesktopOs.linux,
        processRunner: runner.call,
        fileExists: _ExistingFiles({path}).call,
      );
      final plan = handoff.packageManagerCommandFor(path)!;

      await expectLater(
        handoff.executePlan(plan, confirmed: true),
        throwsA(
          isA<DesktopHandoffException>()
              .having(
                (e) => e.code,
                'code',
                DesktopHandoffErrorCode.commandFailed,
              )
              .having((e) => e.exitCode, 'exitCode', 3)
              .having((e) => e.stderr, 'stderr', 'pkexec failed')
              .having((e) => e.command?.executable, 'executable', 'pkexec'),
        ),
      );
    });

    test('does not run later steps when an earlier step fails', () async {
      const path = '/tmp/My App.AppImage';
      final runner = _RecordingRunner([
        const ProcessOutcome(exitCode: 1, stderr: 'chmod denied'),
      ]);
      final handoff = DesktopInstallHandoff(
        os: DesktopOs.linux,
        processRunner: runner.call,
        fileExists: _ExistingFiles({path}).call,
      );

      await expectLater(
        handoff.executePlan(handoff.planForFile(path), confirmed: true),
        throwsA(
          isA<DesktopHandoffException>().having(
            (e) => e.code,
            'code',
            DesktopHandoffErrorCode.commandFailed,
          ),
        ),
      );
      expect(runner.commands, [
        const DesktopCommand('chmod', ['+x', path]),
      ]);
    });
  });
}

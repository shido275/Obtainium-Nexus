import 'dart:convert';
import 'dart:io';

import 'package:obtainium/core/logging/app_logger.dart';

typedef SchedulerCommandRunner =
    Future<ProcessResult> Function(String executable, List<String> args);
typedef SchedulerClock = DateTime Function();

class DesktopBackgroundScheduler {
  DesktopBackgroundScheduler({
    String? executablePath,
    Directory? homeDirectory,
    SchedulerCommandRunner? runner,
    SchedulerClock? clock,
    this.osOverride,
    this.userId,
  }) : executablePath =
           executablePath ?? Platform.resolvedExecutable.replaceAll('\\', '/'),
       homeDirectory =
           homeDirectory ?? Directory(Platform.environment['HOME'] ?? ''),
       _runner = runner ?? _defaultRunner,
       _clock = clock ?? DateTime.now;

  static const taskName = 'ObtainiumNexusBgCheck';
  static const launchdLabel = 'io.github.shido275.obtainiumnexus.bgcheck';
  static const systemdService = 'obtainium-nexus-bgcheck.service';
  static const systemdTimer = 'obtainium-nexus-bgcheck.timer';
  static const intervalMinutes = 15;
  static const bgCheckArgument = '--bg-check';

  final String executablePath;
  final Directory homeDirectory;
  final SchedulerCommandRunner _runner;
  final SchedulerClock _clock;
  final Object? osOverride;
  final String? userId;

  static Future<ProcessResult> _defaultRunner(
    String executable,
    List<String> args,
  ) {
    return Process.run(executable, args, runInShell: false);
  }

  bool get _isWindows =>
      osOverride == 'windows' || (osOverride == null && Platform.isWindows);
  bool get _isMacOS =>
      osOverride == 'macos' || (osOverride == null && Platform.isMacOS);
  bool get _isLinux =>
      osOverride == 'linux' || (osOverride == null && Platform.isLinux);

  String get _windowsCommand => '"$executablePath" $bgCheckArgument';

  Future<void> syncPeriodic({required bool enabled}) async {
    if (_isWindows) {
      await _syncWindows(enabled);
    } else if (_isMacOS) {
      await _syncMacOS(enabled);
    } else if (_isLinux) {
      await _syncLinux(enabled);
    }
  }

  Future<void> _syncWindows(bool enabled) async {
    if (!enabled) {
      await _runner('schtasks.exe', ['/Delete', '/TN', taskName, '/F']);
      return;
    }
    await _runner('schtasks.exe', [
      '/Create',
      '/F',
      '/SC',
      'MINUTE',
      '/MO',
      '$intervalMinutes',
      '/TN',
      taskName,
      '/TR',
      _windowsCommand,
    ]);
  }

  File get _launchdPlist =>
      File('${homeDirectory.path}/Library/LaunchAgents/$launchdLabel.plist');

  String launchdPlistContents() {
    final args = [
      executablePath,
      bgCheckArgument,
    ].map((e) => '    <string>${_xmlEscape(e)}</string>').join('\n');
    return '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$launchdLabel</string>
  <key>ProgramArguments</key>
  <array>
$args
  </array>
  <key>StartInterval</key>
  <integer>${intervalMinutes * 60}</integer>
  <key>RunAtLoad</key>
  <false/>
</dict>
</plist>
''';
  }

  Future<void> _syncMacOS(bool enabled) async {
    final plist = _launchdPlist;
    final domain = 'gui/${_userId()}';
    if (!enabled) {
      if (plist.existsSync()) {
        await _runner('launchctl', ['bootout', domain, plist.path]);
        await plist.delete();
      }
      return;
    }
    await plist.parent.create(recursive: true);
    await plist.writeAsString(launchdPlistContents());
    await _runner('launchctl', ['bootout', domain, plist.path]);
    await _runner('launchctl', ['bootstrap', domain, plist.path]);
  }

  Directory get _systemdUserDir =>
      Directory('${homeDirectory.path}/.config/systemd/user');

  File get _systemdServiceFile =>
      File('${_systemdUserDir.path}/$systemdService');
  File get _systemdTimerFile => File('${_systemdUserDir.path}/$systemdTimer');

  String systemdServiceContents() {
    final quoted = executablePath.contains(' ')
        ? '"$executablePath"'
        : executablePath;
    return '[Unit]\nDescription=Obtainium Nexus background update check\n\n'
        '[Service]\nType=oneshot\nExecStart=$quoted $bgCheckArgument\n';
  }

  static const String systemdTimerContents =
      '[Unit]\nDescription=Periodic Obtainium Nexus update check\n\n'
      '[Timer]\nOnBootSec=5min\nOnUnitActiveSec=${intervalMinutes}min\n'
      'Persistent=true\n\n[Install]\nWantedBy=timers.target\n';

  Future<void> _syncLinux(bool enabled) async {
    if (!enabled) {
      await _runner('systemctl', ['--user', 'disable', '--now', systemdTimer]);
      for (final file in [_systemdTimerFile, _systemdServiceFile]) {
        if (file.existsSync()) await file.delete();
      }
      await _runner('systemctl', ['--user', 'daemon-reload']);
      return;
    }
    await _systemdUserDir.create(recursive: true);
    await _systemdServiceFile.writeAsString(systemdServiceContents());
    await _systemdTimerFile.writeAsString(systemdTimerContents);
    await _runner('systemctl', ['--user', 'daemon-reload']);
    await _runner('systemctl', ['--user', 'enable', '--now', systemdTimer]);
  }

  Future<void> scheduleOneOff({
    required String uniqueName,
    required Duration delay,
  }) async {
    final runAt = _clock().add(delay);
    if (_isWindows) {
      await _runner('schtasks.exe', [
        '/Create',
        '/F',
        '/SC',
        'ONCE',
        '/ST',
        _formatWindowsTime(runAt),
        '/SD',
        _formatWindowsDate(runAt),
        '/TN',
        '${taskName}_$uniqueName',
        '/TR',
        _windowsCommand,
      ]);
    } else if (_isLinux) {
      final timer = 'obtainium-nexus-once-$uniqueName.timer';
      final service = 'obtainium-nexus-once-$uniqueName.service';
      await _systemdUserDir.create(recursive: true);
      final delaySeconds = delay.inSeconds.clamp(1, 86400);
      await File(
        '${_systemdUserDir.path}/$service',
      ).writeAsString(systemdServiceContents());
      await File('${_systemdUserDir.path}/$timer').writeAsString(
        '[Unit]\nDescription=Obtainium Nexus one-off task\n\n'
        '[Timer]\nOnActiveSec=${delaySeconds}s\nAccuracySec=1s\n'
        'Unit=$service\n\n[Install]\nWantedBy=timers.target\n',
      );
      await _runner('systemctl', ['--user', 'daemon-reload']);
      await _runner('systemctl', ['--user', 'start', timer]);
    } else if (_isMacOS && delay <= const Duration(minutes: 1)) {
      await _runner('launchctl', [
        'kickstart',
        '-k',
        'gui/${_userId()}/$launchdLabel',
      ]);
    }
  }

  Future<void> cancelOneOff(String uniqueName) async {
    if (_isWindows) {
      await _runner('schtasks.exe', [
        '/Delete',
        '/TN',
        '${taskName}_$uniqueName',
        '/F',
      ]);
    } else if (_isLinux) {
      final timer = 'obtainium-nexus-once-$uniqueName.timer';
      final service = 'obtainium-nexus-once-$uniqueName.service';
      await _runner('systemctl', ['--user', 'stop', timer]);
      for (final name in [timer, service]) {
        final file = File('${_systemdUserDir.path}/$name');
        if (file.existsSync()) await file.delete();
      }
    }
  }

  String _userId() => userId ?? Platform.environment['UID'] ?? '501';

  static String _formatWindowsTime(DateTime t) =>
      '${t.hour.toString().padLeft(2, '0')}:${t.minute.toString().padLeft(2, '0')}';

  static String _formatWindowsDate(DateTime t) =>
      '${t.month.toString().padLeft(2, '0')}/${t.day.toString().padLeft(2, '0')}/${t.year}';

  static String _xmlEscape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;');
}

class DesktopBackgroundSchedulerIO extends DesktopBackgroundScheduler {
  DesktopBackgroundSchedulerIO({super.osOverride});
}

Future<void> runDesktopSchedulerSafely(Future<void> Function() action) async {
  try {
    await action();
  } catch (e, stack) {
    AppLogger.error(
      e,
      stackTrace: stack,
      message: 'Background scheduler failed',
    );
  }
}

String encodeSchedulerInput(Map<String, dynamic> input) => jsonEncode(input);

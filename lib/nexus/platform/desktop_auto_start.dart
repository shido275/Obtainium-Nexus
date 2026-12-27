import 'dart:io';

import 'package:obtainium/core/logging/app_logger.dart';

typedef AutoStartCommandRunner =
    Future<ProcessResult> Function(String executable, List<String> args);

class DesktopAutoStartException implements Exception {
  final String message;

  const DesktopAutoStartException(this.message);

  @override
  String toString() => 'DesktopAutoStartException: $message';
}

class DesktopAutoStart {
  DesktopAutoStart({
    String? executablePath,
    Directory? homeDirectory,
    AutoStartCommandRunner? runner,
    this.osOverride,
    this.userId,
  }) : executablePath = executablePath ?? Platform.resolvedExecutable,
       homeDirectory = homeDirectory ?? _defaultHomeDirectory(),
       _runner = runner ?? _defaultRunner;

  static const windowsRunKey =
      r'HKCU\Software\Microsoft\Windows\CurrentVersion\Run';
  static const windowsValueName = 'ObtainiumNexus';
  static const launchdLabel = 'io.github.shido275.obtainiumnexus.autostart';
  static const linuxDesktopFileName =
      'io.github.shido275.obtainiumnexus.desktop';

  final String executablePath;
  final Directory homeDirectory;
  final AutoStartCommandRunner _runner;
  final Object? osOverride;
  final String? userId;

  static Directory _defaultHomeDirectory() {
    final env = Platform.environment;
    final home = env['HOME'] ?? env['USERPROFILE'] ?? '';
    return Directory(home);
  }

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

  bool get isSupported => _isWindows || _isMacOS || _isLinux;

  File get launchdPlist =>
      File('${homeDirectory.path}/Library/LaunchAgents/$launchdLabel.plist');

  File get linuxDesktopFile =>
      File('${homeDirectory.path}/.config/autostart/$linuxDesktopFileName');

  String launchdPlistContents() {
    final escaped = _xmlEscape(executablePath);
    return '''<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
  <key>Label</key>
  <string>$launchdLabel</string>
  <key>ProgramArguments</key>
  <array>
    <string>$escaped</string>
  </array>
  <key>RunAtLoad</key>
  <true/>
  <key>KeepAlive</key>
  <false/>
</dict>
</plist>
''';
  }

  String linuxDesktopEntryContents() {
    return '[Desktop Entry]\n'
        'Type=Application\n'
        'Name=Obtainium Nexus\n'
        'Exec=${desktopExecValue(executablePath)}\n'
        'Terminal=false\n'
        'X-GNOME-Autostart-enabled=true\n';
  }

  static String desktopExecValue(String path) {
    final escaped = StringBuffer('"');
    for (final rune in path.runes) {
      final char = String.fromCharCode(rune);
      if (char == '%') {
        escaped.write('%%');
      } else if (char == '"' || char == '\\' || char == r'$' || char == '`') {
        escaped.write('\\');
        escaped.write(char);
      } else {
        escaped.write(char);
      }
    }
    escaped.write('"');
    return escaped.toString();
  }

  Future<void> sync({required bool enabled}) async {
    if (!isSupported) return;
    final path = executablePath.trim();
    if (path.isEmpty ||
        path.contains('\x00') ||
        path.contains('\n') ||
        path.contains('\r')) {
      throw const DesktopAutoStartException('Invalid executable path');
    }
    if (_isWindows) {
      await _syncWindows(enabled);
    } else if (_isMacOS) {
      await _syncMacOS(enabled);
    } else if (_isLinux) {
      await _syncLinux(enabled);
    }
  }

  Future<ProcessResult> _run(String executable, List<String> arguments) async {
    try {
      return await _runner(executable, arguments);
    } on ProcessException catch (e) {
      throw DesktopAutoStartException(
        'Could not run $executable: ${e.message}',
      );
    }
  }

  String _failureOutput(ProcessResult result) {
    final stderr = (result.stderr ?? '').toString().trim();
    if (stderr.isNotEmpty) return stderr;
    final stdout = (result.stdout ?? '').toString().trim();
    if (stdout.isNotEmpty) return stdout;
    return 'exit code ${result.exitCode}';
  }

  bool _isMissingRegistryValue(String output) {
    final lower = output.toLowerCase();
    return lower.contains('unable to find') ||
        lower.contains('not exist') ||
        lower.contains('cannot find') ||
        lower.contains('could not find');
  }

  Future<void> _syncWindows(bool enabled) async {
    if (!enabled) {
      final result = await _run('reg.exe', [
        'delete',
        windowsRunKey,
        '/v',
        windowsValueName,
        '/f',
      ]);
      if (result.exitCode != 0) {
        final output = _failureOutput(result);
        if (!_isMissingRegistryValue(output)) {
          throw DesktopAutoStartException('reg.exe delete failed: $output');
        }
        AppLogger.debug('Windows auto-start entry was already absent');
      }
      return;
    }
    if (executablePath.contains('"')) {
      throw const DesktopAutoStartException(
        'Executable path cannot contain quotes',
      );
    }
    final result = await _run('reg.exe', [
      'add',
      windowsRunKey,
      '/v',
      windowsValueName,
      '/t',
      'REG_SZ',
      '/d',
      '"$executablePath"',
      '/f',
    ]);
    if (result.exitCode != 0) {
      throw DesktopAutoStartException(
        'reg.exe add failed: ${_failureOutput(result)}',
      );
    }
  }

  Future<void> _syncMacOS(bool enabled) async {
    final plist = launchdPlist;
    final domain = 'gui/${_userId()}';
    if (!enabled) {
      if (await plist.exists()) {
        final result = await _run('launchctl', ['bootout', domain, plist.path]);
        if (result.exitCode != 0) {
          AppLogger.debug(
            'launchctl bootout failed while disabling auto-start: ${_failureOutput(result)}',
          );
        }
        await plist.delete();
      }
      return;
    }
    await plist.parent.create(recursive: true);
    await plist.writeAsString(launchdPlistContents(), flush: true);
    final bootout = await _run('launchctl', ['bootout', domain, plist.path]);
    if (bootout.exitCode != 0) {
      AppLogger.debug(
        'launchctl bootout before auto-start reload returned nonzero: ${_failureOutput(bootout)}',
      );
    }
    final bootstrap = await _run('launchctl', [
      'bootstrap',
      domain,
      plist.path,
    ]);
    if (bootstrap.exitCode != 0) {
      throw DesktopAutoStartException(
        'launchctl bootstrap failed: ${_failureOutput(bootstrap)}',
      );
    }
  }

  Future<void> _syncLinux(bool enabled) async {
    final file = linuxDesktopFile;
    if (!enabled) {
      if (await file.exists()) await file.delete();
      return;
    }
    await file.parent.create(recursive: true);
    await file.writeAsString(linuxDesktopEntryContents(), flush: true);
  }

  String _userId() => userId ?? Platform.environment['UID'] ?? '501';

  static String _xmlEscape(String value) => value
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll("'", '&apos;');
}

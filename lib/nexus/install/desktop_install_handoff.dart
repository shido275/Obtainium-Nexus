import 'dart:io';

enum DesktopOs { windows, macos, linux }

enum DesktopInstallAction {
  openWithHandler,
  revealInFolder,
  launchAppImage,
  packageManagerInstall,
}

enum DesktopHandoffErrorCode {
  unsupportedPlatform,
  invalidPath,
  consentRequired,
  commandFailed,
}

class DesktopCommand {
  final String executable;
  final List<String> arguments;
  final bool detached;

  const DesktopCommand(
    this.executable,
    this.arguments, {
    this.detached = false,
  });

  @override
  bool operator ==(Object other) =>
      other is DesktopCommand &&
      other.executable == executable &&
      other.detached == detached &&
      _listEquals(other.arguments, arguments);

  @override
  int get hashCode =>
      Object.hash(executable, Object.hashAll(arguments), detached);

  @override
  String toString() =>
      'DesktopCommand($executable, $arguments, detached: $detached)';
}

bool _listEquals(List<String> a, List<String> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

class ProcessOutcome {
  final int exitCode;
  final String stdout;
  final String stderr;

  const ProcessOutcome({
    required this.exitCode,
    this.stdout = '',
    this.stderr = '',
  });
}

typedef DesktopProcessRunner =
    Future<ProcessOutcome> Function(DesktopCommand command);

class DesktopHandoffException implements Exception {
  final DesktopHandoffErrorCode code;
  final String message;
  final DesktopCommand? command;
  final int? exitCode;
  final String? stderr;

  const DesktopHandoffException({
    required this.code,
    required this.message,
    this.command,
    this.exitCode,
    this.stderr,
  });

  @override
  String toString() => 'DesktopHandoffException(${code.name}): $message';
}

class DesktopInstallPlan {
  final DesktopOs os;
  final String filePath;
  final DesktopInstallAction action;
  final String description;
  final List<DesktopCommand> commands;

  const DesktopInstallPlan({
    required this.os,
    required this.filePath,
    required this.action,
    required this.description,
    required this.commands,
  });

  bool get requiresConfirmation => true;

  DesktopCommand? get primaryCommand =>
      commands.isEmpty ? null : commands.first;
}

class DesktopHandoffResult {
  final DesktopOs os;
  final DesktopInstallAction action;
  final List<DesktopCommand> commands;
  final int exitCode;
  final String stdout;
  final String stderr;

  const DesktopHandoffResult({
    required this.os,
    required this.action,
    required this.commands,
    required this.exitCode,
    this.stdout = '',
    this.stderr = '',
  });

  bool get succeeded => exitCode == 0;
}

Future<ProcessOutcome> _defaultRunner(DesktopCommand command) async {
  if (command.detached) {
    await Process.start(
      command.executable,
      command.arguments,
      runInShell: false,
      mode: ProcessStartMode.detached,
    );
    return const ProcessOutcome(exitCode: 0);
  }
  final result = await Process.run(
    command.executable,
    command.arguments,
    runInShell: false,
  );
  return ProcessOutcome(
    exitCode: result.exitCode,
    stdout: result.stdout.toString(),
    stderr: result.stderr.toString(),
  );
}

bool _defaultFileExists(String path) => File(path).existsSync();

DesktopOs? _detectOs() {
  if (Platform.isWindows) return DesktopOs.windows;
  if (Platform.isMacOS) return DesktopOs.macos;
  if (Platform.isLinux) return DesktopOs.linux;
  return null;
}

String _baseName(String path) {
  final slash = path.lastIndexOf('/');
  final backslash = path.lastIndexOf('\\');
  final index = slash > backslash ? slash : backslash;
  return index >= 0 ? path.substring(index + 1) : path;
}

String _parentPath(String path) {
  final slash = path.lastIndexOf('/');
  final backslash = path.lastIndexOf('\\');
  final index = slash > backslash ? slash : backslash;
  if (index > 0) return path.substring(0, index);
  if (index == 0) return path.substring(0, 1);
  return '.';
}

class DesktopInstallHandoff {
  final DesktopOs os;
  final DesktopProcessRunner _runner;
  final bool Function(String path) _fileExists;

  factory DesktopInstallHandoff({
    DesktopOs? os,
    DesktopProcessRunner? processRunner,
    bool Function(String path)? fileExists,
  }) {
    final resolvedOs = os ?? _detectOs();
    if (resolvedOs == null) {
      throw const DesktopHandoffException(
        code: DesktopHandoffErrorCode.unsupportedPlatform,
        message:
            'Desktop install actions are only available on Windows, macOS and Linux.',
      );
    }
    return DesktopInstallHandoff._(
      resolvedOs,
      processRunner ?? _defaultRunner,
      fileExists ?? _defaultFileExists,
    );
  }

  DesktopInstallHandoff._(this.os, this._runner, this._fileExists);

  void _ensurePath(String path) {
    if (path.trim().isEmpty) {
      throw const DesktopHandoffException(
        code: DesktopHandoffErrorCode.invalidPath,
        message: 'A file path is required.',
      );
    }
  }

  void _ensureFileExists(String path) {
    _ensurePath(path);
    if (!_fileExists(path)) {
      throw DesktopHandoffException(
        code: DesktopHandoffErrorCode.invalidPath,
        message: 'File not found: $path',
      );
    }
  }

  String _extensionOf(String path) {
    final name = _baseName(path).toLowerCase();
    if (name.endsWith('.tar.gz')) return '.tar.gz';
    if (name.endsWith('.tar.xz')) return '.tar.xz';
    if (name.endsWith('.tar.bz2')) return '.tar.bz2';
    final dot = name.lastIndexOf('.');
    return dot >= 0 ? name.substring(dot) : '';
  }

  DesktopInstallPlan _openPlan(String path) {
    final name = _baseName(path);
    switch (os) {
      case DesktopOs.windows:
        return DesktopInstallPlan(
          os: os,
          filePath: path,
          action: DesktopInstallAction.openWithHandler,
          description:
              'Open "$name" with its default Windows handler. Windows may show a UAC prompt.',
          commands: [
            DesktopCommand('explorer.exe', [path], detached: true),
          ],
        );
      case DesktopOs.macos:
        return DesktopInstallPlan(
          os: os,
          filePath: path,
          action: DesktopInstallAction.openWithHandler,
          description:
              'Open "$name" with its default macOS handler. macOS may ask for confirmation or your password.',
          commands: [
            DesktopCommand('open', [path]),
          ],
        );
      case DesktopOs.linux:
        return DesktopInstallPlan(
          os: os,
          filePath: path,
          action: DesktopInstallAction.openWithHandler,
          description: 'Open "$name" with the default Linux handler.',
          commands: [
            DesktopCommand('xdg-open', [path]),
          ],
        );
    }
  }

  DesktopInstallPlan _revealPlan(String path) {
    final name = _baseName(path);
    switch (os) {
      case DesktopOs.windows:
        return DesktopInstallPlan(
          os: os,
          filePath: path,
          action: DesktopInstallAction.revealInFolder,
          description: 'Show "$name" in File Explorer.',
          commands: [
            DesktopCommand('explorer.exe', ['/select,', path], detached: true),
          ],
        );
      case DesktopOs.macos:
        return DesktopInstallPlan(
          os: os,
          filePath: path,
          action: DesktopInstallAction.revealInFolder,
          description: 'Show "$name" in Finder.',
          commands: [
            DesktopCommand('open', ['-R', path]),
          ],
        );
      case DesktopOs.linux:
        final folder = _parentPath(path);
        return DesktopInstallPlan(
          os: os,
          filePath: path,
          action: DesktopInstallAction.revealInFolder,
          description: 'Show "$name" in its folder.',
          commands: [
            DesktopCommand('xdg-open', [folder]),
          ],
        );
    }
  }

  DesktopInstallPlan planForFile(String path) {
    _ensurePath(path);
    if (os != DesktopOs.linux) return _openPlan(path);
    final extension = _extensionOf(path);
    switch (extension) {
      case '.appimage':
        final name = _baseName(path);
        return DesktopInstallPlan(
          os: os,
          filePath: path,
          action: DesktopInstallAction.launchAppImage,
          description:
              'Make "$name" executable and run it. The app runs with your user permissions and is not sandboxed.',
          commands: [
            DesktopCommand('chmod', ['+x', path]),
            DesktopCommand(path, const [], detached: true),
          ],
        );
      case '.deb':
      case '.rpm':
        return _openPlan(path);
      case '.zip':
      case '.tar.gz':
      case '.tar.xz':
      case '.tar.bz2':
      case '.tgz':
        return _revealPlan(path);
      default:
        return _openPlan(path);
    }
  }

  DesktopInstallPlan? packageManagerCommandFor(String path) {
    _ensurePath(path);
    if (os != DesktopOs.linux) return null;
    final extension = _extensionOf(path);
    final name = _baseName(path);
    if (extension == '.deb') {
      return DesktopInstallPlan(
        os: os,
        filePath: path,
        action: DesktopInstallAction.packageManagerInstall,
        description:
            'Install "$name" with apt-get via pkexec. pkexec asks for an administrator password.',
        commands: [
          DesktopCommand('pkexec', ['apt-get', 'install', '-y', path]),
        ],
      );
    }
    if (extension == '.rpm') {
      return DesktopInstallPlan(
        os: os,
        filePath: path,
        action: DesktopInstallAction.packageManagerInstall,
        description:
            'Install "$name" with dnf via pkexec. pkexec asks for an administrator password.',
        commands: [
          DesktopCommand('pkexec', ['dnf', 'install', '-y', path]),
        ],
      );
    }
    return null;
  }

  Future<DesktopHandoffResult> _execute(
    DesktopInstallPlan plan, {
    required bool confirmed,
    required bool requireFileExists,
  }) async {
    if (!confirmed) {
      throw DesktopHandoffException(
        code: DesktopHandoffErrorCode.consentRequired,
        message:
            'User confirmation is required before running this desktop action.',
        command: plan.primaryCommand,
      );
    }
    if (requireFileExists) {
      _ensureFileExists(plan.filePath);
    } else {
      _ensurePath(plan.filePath);
    }
    ProcessOutcome? last;
    for (final command in plan.commands) {
      final outcome = await _runner(command);
      last = outcome;
      if (outcome.exitCode != 0) {
        throw DesktopHandoffException(
          code: DesktopHandoffErrorCode.commandFailed,
          message:
              'Command failed with exit code ${outcome.exitCode}: ${command.executable}',
          command: command,
          exitCode: outcome.exitCode,
          stderr: outcome.stderr,
        );
      }
    }
    return DesktopHandoffResult(
      os: plan.os,
      action: plan.action,
      commands: plan.commands,
      exitCode: last?.exitCode ?? 0,
      stdout: last?.stdout ?? '',
      stderr: last?.stderr ?? '',
    );
  }

  Future<DesktopHandoffResult> executePlan(
    DesktopInstallPlan plan, {
    bool confirmed = false,
  }) {
    return _execute(plan, confirmed: confirmed, requireFileExists: true);
  }

  Future<DesktopHandoffResult> openFile(String path, {bool confirmed = false}) {
    _ensurePath(path);
    return _execute(
      _openPlan(path),
      confirmed: confirmed,
      requireFileExists: true,
    );
  }

  Future<DesktopHandoffResult> revealInFolder(
    String path, {
    bool confirmed = false,
  }) {
    _ensurePath(path);
    return _execute(
      _revealPlan(path),
      confirmed: confirmed,
      requireFileExists: true,
    );
  }
}

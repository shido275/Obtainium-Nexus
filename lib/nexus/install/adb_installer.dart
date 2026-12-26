import 'dart:convert';
import 'dart:io';

class AdbProcessResult {
  final int exitCode;
  final String stdout;
  final String stderr;

  const AdbProcessResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });
}

typedef AdbProcessRunner = Future<AdbProcessResult> Function(
  String executable,
  List<String> args,
);

class AdbException implements Exception {
  final String message;

  const AdbException(this.message);

  @override
  String toString() => '$runtimeType: $message';
}

class AdbNotFoundException extends AdbException {
  final List<String> searchedPaths;

  AdbNotFoundException(super.message, {this.searchedPaths = const []});
}

class AdbNoDevicesException extends AdbException {
  const AdbNoDevicesException([super.message = 'No Android devices found']);
}

class AdbMultipleDevicesException extends AdbException {
  final List<AdbDevice> devices;

  AdbMultipleDevicesException(this.devices)
    : super(
        'More than one Android device is connected; choose a serial: '
        '${devices.map((d) => d.serial).join(', ')}',
      );
}

class AdbDeviceNotFoundException extends AdbException {
  final String serial;

  AdbDeviceNotFoundException(this.serial)
    : super('Android device with serial "$serial" was not found');
}

class AdbDeviceUnavailableException extends AdbException {
  final String serial;
  final String state;

  AdbDeviceUnavailableException(this.serial, this.state)
    : super('Android device "$serial" is not ready (state: $state)');
}

class AdbCommandException extends AdbException {
  final List<String> arguments;
  final int exitCode;
  final String stdout;
  final String stderr;

  AdbCommandException({
    required this.arguments,
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  }) : super(
         'adb ${arguments.join(' ')} failed with exit code $exitCode'
         '${stderr.trim().isNotEmpty
             ? ': ${stderr.trim()}'
             : stdout.trim().isNotEmpty
             ? ': ${stdout.trim()}'
             : ''}',
       );
}

class AdbInvalidArgumentException extends AdbException {
  const AdbInvalidArgumentException(super.message);
}

class AdbDevice {
  final String serial;
  final String state;
  final String? model;
  final String? product;
  final String? device;
  final String? transportId;
  final Map<String, String> attributes;

  const AdbDevice({
    required this.serial,
    required this.state,
    this.model,
    this.product,
    this.device,
    this.transportId,
    this.attributes = const {},
  });

  bool get isReady => state == 'device';
}

class AdbInstalledApp {
  final String id;
  final String? versionName;
  final int? versionCode;
  final String? label;

  const AdbInstalledApp({
    required this.id,
    this.versionName,
    this.versionCode,
    this.label,
  });
}

class AdbCommandResult {
  final bool success;
  final String output;
  final String error;
  final int exitCode;

  const AdbCommandResult({
    required this.success,
    required this.output,
    required this.error,
    required this.exitCode,
  });
}

class AdbInstaller {
  static final RegExp _serialPattern = RegExp(r'^[A-Za-z0-9._:-]+$');
  static final RegExp _packagePattern = RegExp(
    r'^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)+$',
  );
  static final RegExp _packageLinePattern = RegExp(
    r'^package:(\S+)(?:\s+versionCode:(\d+))?',
  );
  static final RegExp _dumpsysPackagePattern = RegExp(r'Package \[([^\]]+)\]');
  static final RegExp _dumpsysVersionCodePattern = RegExp(r'versionCode=(\d+)');
  static final RegExp _dumpsysVersionNamePattern = RegExp(
    r'versionName=([^\s]+)',
  );

  final String? explicitAdbPath;
  final Map<String, String> environment;
  final String operatingSystem;
  final AdbProcessRunner _runner;
  final bool Function(String path) _fileExists;

  AdbInstaller({
    this.explicitAdbPath,
    Map<String, String>? environment,
    String? operatingSystem,
    AdbProcessRunner? runner,
    bool Function(String path)? fileExists,
  }) : environment = environment ?? Platform.environment,
       operatingSystem = operatingSystem ?? Platform.operatingSystem,
       _runner = runner ?? _defaultRunner,
       _fileExists = fileExists ?? ((path) => File(path).existsSync());

  static Future<AdbProcessResult> _defaultRunner(
    String executable,
    List<String> arguments,
  ) async {
    final result = await Process.run(
      executable,
      arguments,
      stdoutEncoding: utf8,
      stderrEncoding: utf8,
      runInShell: false,
    );
    return AdbProcessResult(
      exitCode: result.exitCode,
      stdout: (result.stdout as String?) ?? '',
      stderr: (result.stderr as String?) ?? '',
    );
  }

  bool get _isWindows => operatingSystem == 'windows';

  String _env(String key) {
    if (environment.containsKey(key)) return environment[key]!;
    final lower = key.toLowerCase();
    for (final entry in environment.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return '';
  }

  String _join(String dir, String name) {
    if (dir.endsWith('/') || dir.endsWith('\\')) return '$dir$name';
    return '$dir${_isWindows ? '\\' : '/'}$name';
  }

  String _adbFileName() => _isWindows ? 'adb.exe' : 'adb';

  List<String> _pathEntries() {
    final raw = _env('PATH');
    if (raw.isEmpty) return const [];
    final separator = _isWindows ? ';' : ':';
    return raw
        .split(separator)
        .map((entry) => entry.trim().replaceAll('"', ''))
        .where((entry) => entry.isNotEmpty)
        .toList();
  }

  String resolveAdb() {
    final searched = <String>[];
    final explicit = explicitAdbPath?.trim() ?? '';
    if (explicit.isNotEmpty) {
      if (_fileExists(explicit)) return explicit;
      if (!explicit.contains('/') && !explicit.contains('\\')) {
        for (final dir in _pathEntries()) {
          final candidate = _join(dir, explicit);
          if (_fileExists(candidate)) return candidate;
        }
      }
      searched.add(explicit);
    }
    for (final key in const ['ANDROID_HOME', 'ANDROID_SDK_ROOT']) {
      final sdk = _env(key).trim();
      if (sdk.isEmpty) continue;
      final candidate = _join(_join(sdk, 'platform-tools'), _adbFileName());
      searched.add(candidate);
      if (_fileExists(candidate)) return candidate;
    }
    for (final dir in _pathEntries()) {
      final candidate = _join(dir, _adbFileName());
      searched.add(candidate);
      if (_fileExists(candidate)) return candidate;
    }
    throw AdbNotFoundException(
      'adb was not found. Install Android platform-tools or set ANDROID_HOME.',
      searchedPaths: searched,
    );
  }

  Future<AdbProcessResult> _runAdb(
    List<String> args, {
    bool allowFailure = false,
  }) async {
    final adb = resolveAdb();
    AdbProcessResult result;
    try {
      result = await _runner(adb, args);
    } on ProcessException catch (e) {
      throw AdbNotFoundException(
        'Could not start adb at "$adb": ${e.message}',
        searchedPaths: [adb],
      );
    }
    if (!allowFailure && result.exitCode != 0) {
      throw AdbCommandException(
        arguments: args,
        exitCode: result.exitCode,
        stdout: result.stdout,
        stderr: result.stderr,
      );
    }
    return result;
  }

  void _validateSerial(String serial) {
    if (!_serialPattern.hasMatch(serial)) {
      throw AdbInvalidArgumentException(
        'Invalid Android device serial: "$serial"',
      );
    }
  }

  void _validatePackageId(String packageId, String label) {
    if (!_packagePattern.hasMatch(packageId)) {
      throw AdbInvalidArgumentException('Invalid $label: "$packageId"');
    }
  }

  void _validateFilePath(String filePath) {
    if (filePath.isEmpty || filePath.contains('\u0000')) {
      throw const AdbInvalidArgumentException('Invalid file path');
    }
    if (!_fileExists(filePath)) {
      throw AdbInvalidArgumentException('File not found: "$filePath"');
    }
  }

  List<AdbDevice> _parseDevices(String output) {
    final devices = <AdbDevice>[];
    for (final rawLine in const LineSplitter().convert(output)) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith('List of devices')) continue;
      if (line.startsWith('*') || line.toLowerCase().startsWith('adb ')) {
        continue;
      }
      final parts = line.split(RegExp(r'\s+'));
      if (parts.length < 2) continue;
      final serial = parts[0];
      final state = parts[1];
      final attributes = <String, String>{};
      for (final part in parts.skip(2)) {
        final separator = part.indexOf(':');
        if (separator <= 0) continue;
        attributes[part.substring(0, separator)] = part.substring(
          separator + 1,
        );
      }
      devices.add(
        AdbDevice(
          serial: serial,
          state: state,
          model: attributes['model'],
          product: attributes['product'],
          device: attributes['device'],
          transportId: attributes['transport_id'],
          attributes: Map.unmodifiable(attributes),
        ),
      );
    }
    return devices;
  }

  Future<List<AdbDevice>> listDevices() async {
    final result = await _runAdb(const ['devices', '-l']);
    return _parseDevices(result.stdout);
  }

  Future<String> _selectSerial(String? requestedSerial) async {
    if (requestedSerial != null) {
      _validateSerial(requestedSerial);
    }
    final devices = await listDevices();
    if (requestedSerial != null) {
      AdbDevice? match;
      for (final device in devices) {
        if (device.serial == requestedSerial) {
          match = device;
          break;
        }
      }
      if (match == null) throw AdbDeviceNotFoundException(requestedSerial);
      if (!match.isReady) {
        throw AdbDeviceUnavailableException(match.serial, match.state);
      }
      return match.serial;
    }
    if (devices.isEmpty) throw const AdbNoDevicesException();
    if (devices.length > 1) throw AdbMultipleDevicesException(devices);
    final device = devices.single;
    if (!device.isReady) {
      throw AdbDeviceUnavailableException(device.serial, device.state);
    }
    return device.serial;
  }

  Future<AdbCommandResult> installApk(
    String filePath, {
    String? serial,
    bool reinstall = true,
    String? installerPackage,
    bool allowDowngrade = false,
  }) async {
    _validateFilePath(filePath);
    if (installerPackage != null) {
      _validatePackageId(installerPackage, 'installer package');
    }
    final target = await _selectSerial(serial);
    final args = <String>[
      '-s',
      target,
      'install',
      if (reinstall) '-r',
      if (allowDowngrade) '-d',
      if (installerPackage != null) ...['-i', installerPackage],
      filePath,
    ];
    final result = await _runAdb(args, allowFailure: true);
    return _toResult(result);
  }

  Future<AdbCommandResult> uninstall(String packageId, {String? serial}) async {
    _validatePackageId(packageId, 'package ID');
    final target = await _selectSerial(serial);
    final args = <String>['-s', target, 'uninstall', packageId];
    final result = await _runAdb(args, allowFailure: true);
    return _toResult(result);
  }

  AdbCommandResult _toResult(AdbProcessResult result) {
    final output = result.stdout.trim();
    final error = result.stderr.trim();
    final success =
        result.exitCode == 0 && '$output\n$error'.contains('Success');
    return AdbCommandResult(
      success: success,
      output: output,
      error: error,
      exitCode: result.exitCode,
    );
  }

  Map<String, ({String? versionName, int? versionCode})> _parseDumpsys(
    String output,
  ) {
    final result = <String, ({String? versionName, int? versionCode})>{};
    final matches = _dumpsysPackagePattern.allMatches(output).toList();
    for (var i = 0; i < matches.length; i++) {
      final id = matches[i].group(1)!;
      if (result.containsKey(id)) continue;
      final end = i + 1 < matches.length ? matches[i + 1].start : output.length;
      final block = output.substring(matches[i].end, end);
      final codeMatch = _dumpsysVersionCodePattern.firstMatch(block);
      final nameMatch = _dumpsysVersionNamePattern.firstMatch(block);
      var versionName = nameMatch?.group(1);
      if (versionName == 'null' || versionName == '') versionName = null;
      result[id] = (
        versionName: versionName,
        versionCode: codeMatch == null
            ? null
            : int.tryParse(codeMatch.group(1)!),
      );
    }
    return result;
  }

  Future<List<AdbInstalledApp>> listInstalledApps({String? serial}) async {
    final target = await _selectSerial(serial);
    final versionedResult = await _runAdb([
      '-s',
      target,
      'shell',
      'pm',
      'list',
      'packages',
      '-3',
      '--show-versioncode',
    ], allowFailure: true);
    final versionedOutput =
        '${versionedResult.stdout}\n${versionedResult.stderr}';
    final versionedUnsupported =
        versionedResult.exitCode != 0 ||
        versionedOutput.toLowerCase().contains('unknown option') ||
        versionedOutput.toLowerCase().contains('unrecognized option');

    late final AdbProcessResult listing;
    if (!versionedUnsupported) {
      listing = versionedResult;
    } else {
      listing = await _runAdb([
        '-s',
        target,
        'shell',
        'pm',
        'list',
        'packages',
        '-3',
      ]);
    }

    final ids = <String, int?>{};
    for (final rawLine in const LineSplitter().convert(listing.stdout)) {
      final match = _packageLinePattern.firstMatch(rawLine.trim());
      if (match == null) continue;
      final id = match.group(1)!;
      final codeText = match.group(2);
      ids[id] = codeText == null ? null : int.tryParse(codeText);
    }
    if (ids.isEmpty) return const [];

    Map<String, ({String? versionName, int? versionCode})> metadata = const {};
    final dumpsys = await _runAdb([
      '-s',
      target,
      'shell',
      'dumpsys',
      'package',
    ], allowFailure: true);
    if (dumpsys.exitCode == 0 && dumpsys.stdout.isNotEmpty) {
      metadata = _parseDumpsys(dumpsys.stdout);
    }

    final apps = ids.entries.map((entry) {
      final info = metadata[entry.key];
      return AdbInstalledApp(
        id: entry.key,
        versionName: info?.versionName,
        versionCode: entry.value ?? info?.versionCode,
      );
    }).toList()..sort((a, b) => a.id.compareTo(b.id));
    return apps;
  }
}

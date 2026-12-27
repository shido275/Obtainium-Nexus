import 'dart:convert';
import 'dart:io';

import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/ipa/plist.dart';

class IpaDesktopProcessResult {
  final int exitCode;
  final String stdout;
  final String stderr;

  const IpaDesktopProcessResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });
}

typedef IpaDesktopProcessRunner =
    Future<IpaDesktopProcessResult> Function(
      String executable,
      List<String> arguments,
    );

class IpaHelperException implements Exception {
  final String message;

  const IpaHelperException(this.message);

  @override
  String toString() => 'IpaHelperException: $message';
}

enum IosConnectionType { usb, wifi }

class IosDevice {
  final String udid;
  final String? name;
  final IosConnectionType connection;

  const IosDevice({
    required this.udid,
    this.name,
    this.connection = IosConnectionType.usb,
  });
}

class IosInstalledApp {
  final String bundleIdentifier;
  final String? version;
  final String? buildNumber;
  final String? displayName;

  const IosInstalledApp({
    required this.bundleIdentifier,
    this.version,
    this.buildNumber,
    this.displayName,
  });
}

class IpaSigningCredentials {
  final String certificatePath;
  final String provisioningProfilePath;
  final String certificatePassword;

  const IpaSigningCredentials({
    required this.certificatePath,
    required this.provisioningProfilePath,
    required this.certificatePassword,
  });

  @override
  String toString() =>
      'IpaSigningCredentials(certificate: $certificatePath, '
      'profile: $provisioningProfilePath, password: <redacted>)';
}

class IpaRefreshPolicy {
  static const Duration freeAccountValidity = Duration(days: 7);
  static const Duration defaultRefreshWindow = Duration(hours: 24);

  static bool needsRefresh({
    required DateTime installedAt,
    required DateTime now,
    Duration validity = freeAccountValidity,
    Duration refreshWindow = defaultRefreshWindow,
  }) {
    final expiresAt = installedAt.add(validity);
    return !now.isBefore(expiresAt.subtract(refreshWindow));
  }

  static List<T> dueForRefresh<T>(
    Iterable<T> items, {
    required DateTime Function(T item) installedAt,
    required DateTime now,
    Duration validity = freeAccountValidity,
    Duration refreshWindow = defaultRefreshWindow,
  }) {
    return items
        .where(
          (item) => needsRefresh(
            installedAt: installedAt(item),
            now: now,
            validity: validity,
            refreshWindow: refreshWindow,
          ),
        )
        .toList();
  }
}

class IpaDesktopHelper {
  IpaDesktopHelper({
    IpaDesktopProcessRunner? runner,
    this.ideviceIdPath = 'idevice_id',
    this.ideviceInstallerPath = 'ideviceinstaller',
    this.ideviceInfoPath = 'ideviceinfo',
    this.zsignPath = 'zsign',
  }) : _runner = runner ?? _defaultRunner;

  final IpaDesktopProcessRunner _runner;
  final String ideviceIdPath;
  final String ideviceInstallerPath;
  final String ideviceInfoPath;
  final String zsignPath;

  static final RegExp _udidPattern = RegExp(r'^[A-Za-z0-9-]{8,64}$');
  static final RegExp _bundleIdPattern = RegExp(
    r'^[A-Za-z0-9][A-Za-z0-9-]*(\.[A-Za-z0-9][A-Za-z0-9-]*)+$',
  );

  static Future<IpaDesktopProcessResult> _defaultRunner(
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
    return IpaDesktopProcessResult(
      exitCode: result.exitCode,
      stdout: (result.stdout as String?) ?? '',
      stderr: (result.stderr as String?) ?? '',
    );
  }

  static String validateUdid(String udid) {
    final trimmed = udid.trim();
    if (!_udidPattern.hasMatch(trimmed)) {
      throw const IpaHelperException('Invalid iOS device ID');
    }
    return trimmed;
  }

  static String validateBundleId(String bundleId) {
    final trimmed = bundleId.trim();
    if (!_bundleIdPattern.hasMatch(trimmed)) {
      throw const IpaHelperException('Invalid iOS bundle identifier');
    }
    return trimmed;
  }

  static String _validatePath(String path, String label) {
    final trimmed = path.trim();
    if (trimmed.isEmpty || trimmed.contains('\x00')) {
      throw IpaHelperException('Invalid $label path');
    }
    return trimmed;
  }

  List<String> buildListDevicesArguments() => const ['-l'];

  List<String> buildListNetworkDevicesArguments() => const ['-n'];

  List<String> buildDeviceInfoArguments(String udid, String key) => [
    '-u',
    validateUdid(udid),
    '-k',
    key,
  ];

  List<String> buildListAppsArguments(String udid) => [
    '-u',
    validateUdid(udid),
    'list',
    '-o',
    'xml',
  ];

  List<String> buildInstallArguments(String udid, String ipaPath) => [
    '-u',
    validateUdid(udid),
    'install',
    _validatePath(ipaPath, 'IPA'),
  ];

  List<String> buildUninstallArguments(String udid, String bundleIdentifier) =>
      [
        '-u',
        validateUdid(udid),
        'uninstall',
        validateBundleId(bundleIdentifier),
      ];

  List<String> buildSignArguments({
    required String inputIpa,
    required String outputIpa,
    required IpaSigningCredentials credentials,
  }) {
    final input = _validatePath(inputIpa, 'input IPA');
    final output = _validatePath(outputIpa, 'output IPA');
    final certificate = _validatePath(
      credentials.certificatePath,
      'certificate',
    );
    final profile = _validatePath(
      credentials.provisioningProfilePath,
      'provisioning profile',
    );
    return [
      '-k',
      certificate,
      '-p',
      credentials.certificatePassword,
      '-m',
      profile,
      '-o',
      output,
      input,
    ];
  }

  Future<IpaDesktopProcessResult> _run(
    String executable,
    List<String> arguments,
  ) async {
    try {
      return await _runner(executable, arguments);
    } on ProcessException catch (e) {
      throw IpaHelperException('Could not run $executable: ${e.message}');
    }
  }

  String _failure(IpaDesktopProcessResult result) {
    final stderr = result.stderr.trim();
    if (stderr.isNotEmpty) return stderr;
    final stdout = result.stdout.trim();
    if (stdout.isNotEmpty) return stdout;
    return 'exit code ${result.exitCode}';
  }

  Future<List<IosDevice>> listDevices() async {
    final devices = <IosDevice>[];
    final seen = <String>{};
    final usb = await _run(ideviceIdPath, buildListDevicesArguments());
    if (usb.exitCode != 0) {
      throw IpaHelperException('idevice_id failed: ${_failure(usb)}');
    }
    _collectDevices(usb.stdout, IosConnectionType.usb, devices, seen);
    final network = await _run(
      ideviceIdPath,
      buildListNetworkDevicesArguments(),
    );
    if (network.exitCode == 0) {
      _collectDevices(network.stdout, IosConnectionType.wifi, devices, seen);
    } else {
      AppLogger.debug(
        'idevice_id network listing failed: ${_failure(network)}',
      );
    }
    return devices;
  }

  void _collectDevices(
    String output,
    IosConnectionType connection,
    List<IosDevice> devices,
    Set<String> seen,
  ) {
    for (final line in output.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      final udid = trimmed.split(RegExp(r'\s+')).first;
      if (!_udidPattern.hasMatch(udid)) continue;
      if (!seen.add(udid)) continue;
      devices.add(IosDevice(udid: udid, connection: connection));
    }
  }

  Future<String?> getDeviceName(String udid) async {
    final result = await _run(
      ideviceInfoPath,
      buildDeviceInfoArguments(udid, 'DeviceName'),
    );
    if (result.exitCode != 0) return null;
    final name = result.stdout.trim();
    return name.isEmpty ? null : name;
  }

  Future<List<IosInstalledApp>> listInstalledApps(String udid) async {
    final result = await _run(
      ideviceInstallerPath,
      buildListAppsArguments(udid),
    );
    if (result.exitCode != 0) {
      throw IpaHelperException('ideviceinstaller failed: ${_failure(result)}');
    }
    return parseInstalledApps(result.stdout);
  }

  List<IosInstalledApp> parseInstalledApps(String output) {
    final trimmed = output.trim();
    if (trimmed.isEmpty) return const [];
    if (trimmed.startsWith('<')) {
      return _parseInstalledAppsPlist(trimmed);
    }
    return _parseInstalledAppsCsv(trimmed);
  }

  List<IosInstalledApp> _parseInstalledAppsPlist(String output) {
    final dynamic parsed;
    try {
      parsed = PlistParser.parse(utf8.encode(output));
    } on PlistFormatException catch (e) {
      throw IpaHelperException(
        'Invalid ideviceinstaller XML output: ${e.message}',
      );
    }
    final apps = <IosInstalledApp>[];
    if (parsed is Map) {
      for (final entry in parsed.entries) {
        final bundleId = entry.key.toString();
        if (!_bundleIdPattern.hasMatch(bundleId)) continue;
        final value = entry.value;
        if (value is String) {
          apps.add(
            IosInstalledApp(
              bundleIdentifier: bundleId,
              version: value.trim().isEmpty ? null : value.trim(),
            ),
          );
        } else if (value is Map) {
          apps.add(
            IosInstalledApp(
              bundleIdentifier: bundleId,
              version:
                  _plistString(value['CFBundleShortVersionString']) ??
                  _plistString(value['CFBundleVersion']),
              buildNumber: _plistString(value['CFBundleVersion']),
              displayName:
                  _plistString(value['CFBundleDisplayName']) ??
                  _plistString(value['CFBundleName']),
            ),
          );
        }
      }
      return apps;
    }
    if (parsed is List) {
      for (final entry in parsed) {
        if (entry is! Map) continue;
        final bundleId = _plistString(entry['CFBundleIdentifier']);
        if (bundleId == null || !_bundleIdPattern.hasMatch(bundleId)) continue;
        apps.add(
          IosInstalledApp(
            bundleIdentifier: bundleId,
            version:
                _plistString(entry['CFBundleShortVersionString']) ??
                _plistString(entry['CFBundleVersion']),
            buildNumber: _plistString(entry['CFBundleVersion']),
            displayName:
                _plistString(entry['CFBundleDisplayName']) ??
                _plistString(entry['CFBundleName']),
          ),
        );
      }
    }
    return apps;
  }

  String? _plistString(dynamic value) {
    if (value is String && value.trim().isNotEmpty) return value.trim();
    if (value is num) return value.toString();
    return null;
  }

  List<IosInstalledApp> _parseInstalledAppsCsv(String output) {
    final apps = <IosInstalledApp>[];
    var sawContent = false;
    for (final line in output.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) continue;
      if (trimmed.startsWith('CFBundleIdentifier')) continue;
      sawContent = true;
      final fields = trimmed.split(',').map((e) => e.trim()).toList();
      if (fields.isEmpty) continue;
      final bundleId = fields[0];
      if (!_bundleIdPattern.hasMatch(bundleId)) continue;
      String? fieldAt(int index) {
        if (index >= fields.length) return null;
        final value = fields[index];
        return value.isEmpty ? null : value;
      }

      apps.add(
        IosInstalledApp(
          bundleIdentifier: bundleId,
          version: fieldAt(1),
          buildNumber: fieldAt(2),
          displayName: fieldAt(3),
        ),
      );
    }
    if (sawContent && apps.isEmpty) {
      throw const IpaHelperException('Unrecognized ideviceinstaller output');
    }
    return apps;
  }

  Future<String> signIpa({
    required String inputIpa,
    required String outputIpa,
    required IpaSigningCredentials credentials,
  }) async {
    final arguments = buildSignArguments(
      inputIpa: inputIpa,
      outputIpa: outputIpa,
      credentials: credentials,
    );
    final result = await _run(zsignPath, arguments);
    if (result.exitCode != 0) {
      throw IpaHelperException('IPA signing failed: ${_failure(result)}');
    }
    return outputIpa.trim();
  }

  Future<void> installIpa({
    required String udid,
    required String ipaPath,
    required bool userConfirmed,
    IpaSigningCredentials? signing,
    String? signedOutputPath,
  }) async {
    if (!userConfirmed) {
      throw const IpaHelperException(
        'User consent is required before installing an IPA',
      );
    }
    final validatedUdid = validateUdid(udid);
    var installPath = _validatePath(ipaPath, 'IPA');
    if (signing != null) {
      final output = signedOutputPath != null
          ? _validatePath(signedOutputPath, 'signed IPA output')
          : '${installPath.replaceFirst(RegExp(r'\.ipa$', caseSensitive: false), '')}.signed.ipa';
      buildSignArguments(
        inputIpa: installPath,
        outputIpa: output,
        credentials: signing,
      );
      installPath = await signIpa(
        inputIpa: installPath,
        outputIpa: output,
        credentials: signing,
      );
    }
    final result = await _run(
      ideviceInstallerPath,
      buildInstallArguments(validatedUdid, installPath),
    );
    if (result.exitCode != 0) {
      throw IpaHelperException('IPA install failed: ${_failure(result)}');
    }
  }

  Future<void> uninstallApp({
    required String udid,
    required String bundleIdentifier,
    required bool userConfirmed,
  }) async {
    if (!userConfirmed) {
      throw const IpaHelperException(
        'User consent is required before uninstalling an app',
      );
    }
    final result = await _run(
      ideviceInstallerPath,
      buildUninstallArguments(udid, bundleIdentifier),
    );
    if (result.exitCode != 0) {
      throw IpaHelperException('IPA uninstall failed: ${_failure(result)}');
    }
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:obtainium/nexus/convert/conversion_models.dart';

class ConversionProcessResult {
  final int exitCode;
  final String stdout;
  final String stderr;

  const ConversionProcessResult({
    required this.exitCode,
    required this.stdout,
    required this.stderr,
  });
}

typedef ConversionProcessRunner =
    Future<ConversionProcessResult> Function(
      String executable,
      List<String> arguments,
    );

Future<ConversionProcessResult> defaultConversionProcessRunner(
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
  return ConversionProcessResult(
    exitCode: result.exitCode,
    stdout: (result.stdout as String?) ?? '',
    stderr: (result.stderr as String?) ?? '',
  );
}

class ConversionTools {
  final String javaPath;
  final String bundletoolJar;
  final String? aapt2Path;
  final String? apksignerPath;

  const ConversionTools({
    required this.javaPath,
    required this.bundletoolJar,
    this.aapt2Path,
    this.apksignerPath,
  });
}

class ConversionToolLocator {
  final Map<String, String> environment;
  final String operatingSystem;
  final bool Function(String path) fileExists;
  final List<String> Function(String path) listDirectories;
  final String? explicitJavaPath;
  final String? explicitBundletoolJar;
  final String? explicitAapt2Path;
  final String? explicitApksignerPath;
  final String? explicitKeytoolPath;

  ConversionToolLocator({
    Map<String, String>? environment,
    String? operatingSystem,
    bool Function(String path)? fileExists,
    List<String> Function(String path)? listDirectories,
    this.explicitJavaPath,
    this.explicitBundletoolJar,
    this.explicitAapt2Path,
    this.explicitApksignerPath,
    this.explicitKeytoolPath,
  }) : environment = environment ?? Platform.environment,
       operatingSystem = operatingSystem ?? Platform.operatingSystem,
       fileExists = fileExists ?? ((path) => File(path).existsSync()),
       listDirectories = listDirectories ?? _defaultListDirectories;

  static List<String> _defaultListDirectories(String path) {
    final dir = Directory(path);
    if (!dir.existsSync()) return const [];
    return dir
        .listSync()
        .whereType<Directory>()
        .map((entry) => entry.path)
        .toList();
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

  String _exe(String name) => _isWindows ? '$name.exe' : name;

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

  String? _findOnPath(String executable) {
    for (final dir in _pathEntries()) {
      final candidate = _join(dir, executable);
      if (fileExists(candidate)) return candidate;
    }
    return null;
  }

  String? _findExplicitOrPath(String? explicit, String executable) {
    final value = explicit?.trim() ?? '';
    if (value.isNotEmpty) {
      if (fileExists(value)) return value;
      if (!value.contains('/') && !value.contains('\\')) {
        return _findOnPath(value);
      }
      return null;
    }
    return _findOnPath(executable);
  }

  String? findJava() {
    final explicit = _findExplicitOrPath(explicitJavaPath, _exe('java'));
    if (explicit != null) return explicit;
    final javaHome = _env('JAVA_HOME').trim();
    if (javaHome.isNotEmpty) {
      final candidate = _join(_join(javaHome, 'bin'), _exe('java'));
      if (fileExists(candidate)) return candidate;
    }
    return null;
  }

  String? findKeytool() {
    final explicit = _findExplicitOrPath(explicitKeytoolPath, _exe('keytool'));
    if (explicit != null) return explicit;
    final javaHome = _env('JAVA_HOME').trim();
    if (javaHome.isNotEmpty) {
      final candidate = _join(_join(javaHome, 'bin'), _exe('keytool'));
      if (fileExists(candidate)) return candidate;
    }
    return null;
  }

  String? findBundletoolJar() {
    final explicit = explicitBundletoolJar?.trim() ?? '';
    if (explicit.isNotEmpty) {
      return fileExists(explicit) ? explicit : null;
    }
    final envPath = _env('BUNDLETOOL_JAR').trim();
    if (envPath.isNotEmpty && fileExists(envPath)) return envPath;
    return null;
  }

  List<String> _sdkBuildToolDirs() {
    final dirs = <String>[];
    for (final key in const ['ANDROID_HOME', 'ANDROID_SDK_ROOT']) {
      final sdk = _env(key).trim();
      if (sdk.isEmpty) continue;
      final buildTools = _join(sdk, 'build-tools');
      final versions = [...listDirectories(buildTools)]
        ..sort((a, b) => b.compareTo(a));
      dirs.addAll(versions);
    }
    return dirs;
  }

  String? _findInBuildTools(String executable) {
    for (final dir in _sdkBuildToolDirs()) {
      final candidate = _join(dir, executable);
      if (fileExists(candidate)) return candidate;
    }
    return null;
  }

  String? findAapt2() {
    final explicit = _findExplicitOrPath(explicitAapt2Path, _exe('aapt2'));
    if (explicit != null) return explicit;
    return _findInBuildTools(_exe('aapt2'));
  }

  String? findApksigner() {
    final explicit = _findExplicitOrPath(
      explicitApksignerPath,
      _exe('apksigner'),
    );
    if (explicit != null) return explicit;
    return _findInBuildTools(_exe('apksigner'));
  }

  ConversionTools resolve({
    bool requireBundletool = true,
    bool requireAapt2 = false,
    bool requireApksigner = false,
    bool requireJava = true,
  }) {
    final missing = <String>[];
    final java = findJava();
    if (requireJava && java == null) missing.add('java');
    final bundletool = findBundletoolJar();
    if (requireBundletool && bundletool == null) missing.add('bundletool');
    final aapt2 = findAapt2();
    if (requireAapt2 && aapt2 == null) missing.add('aapt2');
    final apksigner = findApksigner();
    if (requireApksigner && apksigner == null) missing.add('apksigner');
    if (missing.isNotEmpty) {
      throw ToolNotFoundException(
        'Required conversion tools are missing: ${missing.join(', ')}',
        missingTools: missing,
      );
    }
    return ConversionTools(
      javaPath: java ?? '',
      bundletoolJar: bundletool ?? '',
      aapt2Path: aapt2,
      apksignerPath: apksigner,
    );
  }
}

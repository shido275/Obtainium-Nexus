import 'dart:io';
import 'dart:typed_data';

import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/convert/apk_to_aab.dart';
import 'package:obtainium/nexus/convert/conversion_engine.dart';
import 'package:obtainium/nexus/convert/conversion_models.dart';
import 'package:obtainium/nexus/convert/conversion_process.dart';
import 'package:obtainium/nexus/convert/keystore_service.dart';
import 'package:obtainium/nexus/convert/zip_bundle.dart';

class DesktopConversionEngine implements ConversionEngine {
  static final RegExp _aliasPattern = RegExp(r'^[A-Za-z0-9._-]{1,64}$');
  static final RegExp _unsafeLabelPattern = RegExp(r'[^A-Za-z0-9._-]');

  final ConversionToolLocator toolLocator;
  final ConversionProcessRunner _runner;
  final KeystoreService? keystoreService;
  final ApkToAabBuilder builder;
  final Future<Directory> Function() _createWorkDir;
  final bool Function(String path) _fileExists;

  DesktopConversionEngine({
    ConversionToolLocator? toolLocator,
    ConversionProcessRunner? runner,
    this.keystoreService,
    ApkToAabBuilder? builder,
    Future<Directory> Function()? createWorkDir,
    bool Function(String path)? fileExists,
  }) : toolLocator = toolLocator ?? ConversionToolLocator(),
       _runner = runner ?? defaultConversionProcessRunner,
       builder = builder ?? const ApkToAabBuilder(),
       _createWorkDir =
           createWorkDir ??
           (() => Directory.systemTemp.createTemp('obtainium_nexus_convert_')),
       _fileExists = fileExists ?? ((path) => File(path).existsSync());

  @override
  bool get supported {
    try {
      toolLocator.resolve(requireBundletool: true);
      return true;
    } on ConversionException {
      return false;
    }
  }

  @override
  Future<ConversionResult> aabToApk(
    String inputPath, {
    ConversionOptions options = const ConversionOptions(),
    KeystoreCredentials? keystore,
    ConversionProgressCallback? onProgress,
  }) async {
    _validateOptions(options);
    _validateInputPath(inputPath, allowedExtensions: const ['.aab']);
    _report(
      onProgress,
      const ConversionProgress(ConversionStage.preparing, 0.05),
    );
    final tools = toolLocator.resolve(requireBundletool: true);
    final warnings = <ConversionWarning>[];
    final secrets = <String>[];
    KeystoreCredentials? signingKey;
    if (options.signApk) {
      if (keystore != null) {
        _validateCredentials(keystore);
        signingKey = keystore;
        secrets.addAll(keystore.secrets);
      } else if (keystoreService != null) {
        final reusable = await keystoreService!.findReusableDebugKeystore();
        if (reusable != null) {
          signingKey = KeystoreCredentials(
            path: keystoreService!.pathFor(reusable),
            alias: reusable.alias,
            storePassword: defaultDebugKeystorePassword,
          );
          secrets.addAll(signingKey.secrets);
        } else {
          final generated = await keystoreService!.generateDebugKeystore();
          signingKey = generated.credentials;
          secrets.addAll(signingKey.secrets);
          warnings.add(
            const ConversionWarning(ConversionWarningType.debugKeyGenerated),
          );
        }
      } else {
        warnings.add(
          const ConversionWarning(ConversionWarningType.unsignedOutput),
        );
      }
    } else {
      warnings.add(
        const ConversionWarning(ConversionWarningType.unsignedOutput),
      );
    }
    final workDir = await _createWorkDir();
    try {
      final apksPath = _join(workDir.path, 'app.apks');
      final mode = options.apkOutputMode == ApkOutputMode.universal
          ? 'universal'
          : 'default';
      final args = <String>[
        '-jar',
        tools.bundletoolJar,
        'build-apks',
        '--bundle=$inputPath',
        '--output=$apksPath',
        '--mode=$mode',
        '--overwrite',
        if (tools.aapt2Path != null) '--aapt2=${tools.aapt2Path}',
        if (signingKey != null) ...[
          '--ks=${signingKey.path}',
          '--ks-key-alias=${signingKey.alias}',
          '--ks-pass=pass:${signingKey.storePassword}',
          '--key-pass=pass:${signingKey.keyPassword}',
        ],
      ];
      _report(
        onProgress,
        const ConversionProgress(ConversionStage.converting, 0.2),
      );
      await _runTool(
        executable: tools.javaPath,
        args: args,
        toolName: 'bundletool',
        secrets: secrets,
        failureCode: ConversionErrorCode.toolFailed,
      );
      if (signingKey != null) {
        _report(
          onProgress,
          const ConversionProgress(ConversionStage.signing, 0.6),
        );
      }
      final apksBytes = await _readFileBytes(
        apksPath,
        'bundletool did not produce an APK set',
      );
      final apksEntries = SafeZip.decode(apksBytes, limits: options.zipLimits);
      final selected = options.apkOutputMode == ApkOutputMode.universal
          ? _selectUniversalApk(apksEntries)
          : _selectSplitApks(apksEntries);
      if (selected.isEmpty) {
        throw ConversionException(
          ConversionErrorCode.noOutputProduced,
          'bundletool APK set contains no usable APK'
          '${options.apkOutputMode == ApkOutputMode.universal ? ' (universal mode)' : ''}',
        );
      }
      final outputDir = Directory(
        options.outputDirectory ?? _parentDir(inputPath),
      );
      await outputDir.create(recursive: true);
      final stem = _stem(inputPath);
      final outputs = <ConversionOutput>[];
      for (final entry in selected) {
        if (entry.bytes.isEmpty) {
          throw const ConversionException(
            ConversionErrorCode.noOutputProduced,
            'bundletool produced an empty APK',
          );
        }
        final File outputFile;
        if (options.apkOutputMode == ApkOutputMode.universal) {
          outputFile = _outputFile(
            inputPath: inputPath,
            options: options,
            defaultSuffix: '-universal',
            extension: '.apk',
          );
        } else {
          final prefix = _hasCustomOutputName(options)
              ? _stripExtension(options.outputFileName!.trim())
              : stem;
          final label = _labelFor(entry.name);
          outputFile = File(_join(outputDir.path, '$prefix-$label.apk'));
          _ensureNotSameAsInput(outputFile.path, inputPath);
        }
        await outputFile.writeAsBytes(entry.bytes, flush: true);
        outputs.add(
          ConversionOutput(
            path: outputFile.path,
            sizeBytes: entry.bytes.length,
            label: options.apkOutputMode == ApkOutputMode.universal
                ? 'universal'
                : _labelFor(entry.name),
          ),
        );
      }
      if (signingKey != null && options.verifySignedApks) {
        _report(
          onProgress,
          const ConversionProgress(ConversionStage.verifying, 0.85),
        );
        if (tools.apksignerPath != null) {
          await _runTool(
            executable: tools.apksignerPath!,
            args: ['verify', '--verbose', '--print-certs', outputs.first.path],
            toolName: 'apksigner',
            secrets: secrets,
            failureCode: ConversionErrorCode.verificationFailed,
          );
        } else {
          warnings.add(
            const ConversionWarning(ConversionWarningType.unverifiedSignature),
          );
        }
      }
      _report(
        onProgress,
        const ConversionProgress(ConversionStage.completed, 1),
      );
      return ConversionResult(
        direction: ConversionDirection.aabToApk,
        outputs: List.unmodifiable(outputs),
        warnings: List.unmodifiable(warnings),
        signed: signingKey != null,
        validated: false,
      );
    } finally {
      await _cleanup(workDir);
    }
  }

  @override
  Future<ConversionResult> apkToAab(
    String inputPath, {
    ConversionOptions options = const ConversionOptions(),
    ConversionProgressCallback? onProgress,
  }) async {
    _validateOptions(options);
    _validateInputPath(inputPath, allowedExtensions: const ['.apk', '.apks']);
    _report(
      onProgress,
      const ConversionProgress(ConversionStage.preparing, 0.05),
    );
    final bundletoolAvailable = toolLocator.findBundletoolJar() != null;
    if (!bundletoolAvailable && !options.allowPureDartBundle) {
      throw ToolNotFoundException(
        'bundletool is required for APK to AAB conversion',
        missingTools: const ['bundletool'],
      );
    }
    final tools = toolLocator.resolve(
      requireBundletool: bundletoolAvailable,
      requireAapt2: true,
      requireJava: bundletoolAvailable,
    );
    final workDir = await _createWorkDir();
    try {
      final protoPath = _join(workDir.path, 'proto.apk');
      _report(
        onProgress,
        const ConversionProgress(ConversionStage.converting, 0.15),
      );
      await _runTool(
        executable: tools.aapt2Path!,
        args: [
          'convert',
          '--output-format',
          'proto',
          '-o',
          protoPath,
          inputPath,
        ],
        toolName: 'aapt2',
        secrets: const [],
        failureCode: ConversionErrorCode.toolFailed,
      );
      final protoBytes = await _readFileBytes(
        protoPath,
        'aapt2 did not produce a proto APK',
      );
      _report(
        onProgress,
        const ConversionProgress(ConversionStage.assembling, 0.45),
      );
      final assembly = builder.buildAab(protoBytes, limits: options.zipLimits);
      final warnings = <ConversionWarning>[
        ...assembly.warnings,
        const ConversionWarning(ConversionWarningType.apkToAabBestEffort),
      ];
      var validated = false;
      var finalBytes = assembly.aabBytes;
      if (bundletoolAvailable) {
        final baseZipPath = _join(workDir.path, 'base.zip');
        final builtPath = _join(workDir.path, 'out.aab');
        await File(
          baseZipPath,
        ).writeAsBytes(assembly.baseModuleZip, flush: true);
        await _runTool(
          executable: tools.javaPath,
          args: [
            '-jar',
            tools.bundletoolJar,
            'build-bundle',
            '--modules=$baseZipPath',
            '--output=$builtPath',
            '--overwrite',
          ],
          toolName: 'bundletool',
          secrets: const [],
          failureCode: ConversionErrorCode.toolFailed,
        );
        finalBytes = await _readFileBytes(
          builtPath,
          'bundletool did not produce an app bundle',
        );
        if (options.validateBundle) {
          _report(
            onProgress,
            const ConversionProgress(ConversionStage.verifying, 0.85),
          );
          await _runTool(
            executable: tools.javaPath,
            args: [
              '-jar',
              tools.bundletoolJar,
              'validate',
              '--bundle=$builtPath',
            ],
            toolName: 'bundletool',
            secrets: const [],
            failureCode: ConversionErrorCode.validationFailed,
          );
          validated = true;
        } else {
          warnings.add(
            const ConversionWarning(ConversionWarningType.bundleNotValidated),
          );
        }
      } else {
        warnings.add(
          const ConversionWarning(ConversionWarningType.bundleNotValidated),
        );
      }
      final outputFile = _outputFile(
        inputPath: inputPath,
        options: options,
        defaultSuffix: '',
        extension: '.aab',
      );
      await outputFile.parent.create(recursive: true);
      await outputFile.writeAsBytes(finalBytes, flush: true);
      _report(
        onProgress,
        const ConversionProgress(ConversionStage.completed, 1),
      );
      return ConversionResult(
        direction: ConversionDirection.apkToAab,
        outputs: List.unmodifiable([
          ConversionOutput(path: outputFile.path, sizeBytes: finalBytes.length),
        ]),
        warnings: List.unmodifiable(warnings),
        lostParts: assembly.lostParts,
        signed: false,
        validated: validated,
        bestEffort: true,
      );
    } finally {
      await _cleanup(workDir);
    }
  }

  void _report(
    ConversionProgressCallback? callback,
    ConversionProgress progress,
  ) {
    callback?.call(progress);
  }

  void _validateOptions(ConversionOptions options) {
    if (options.zipLimits.maxEntries <= 0 ||
        options.zipLimits.maxEntryBytes <= 0 ||
        options.zipLimits.maxTotalBytes <= 0) {
      throw const ConversionException(
        ConversionErrorCode.invalidOptions,
        'ZIP limits must be positive',
      );
    }
    final name = options.outputFileName;
    if (name != null &&
        (name.contains('/') ||
            name.contains('\\') ||
            name.contains('..') ||
            name.contains('\u0000'))) {
      throw const ConversionException(
        ConversionErrorCode.invalidOptions,
        'Invalid output file name',
      );
    }
    final dir = options.outputDirectory;
    if (dir != null && (dir.isEmpty || dir.contains('\u0000'))) {
      throw const ConversionException(
        ConversionErrorCode.invalidOptions,
        'Invalid output directory',
      );
    }
  }

  void _validateInputPath(
    String inputPath, {
    required List<String> allowedExtensions,
  }) {
    if (inputPath.isEmpty || inputPath.contains('\u0000')) {
      throw const ConversionException(
        ConversionErrorCode.inputNotFound,
        'Invalid input file path',
      );
    }
    if (!_fileExists(inputPath)) {
      throw ConversionException(
        ConversionErrorCode.inputNotFound,
        'Input file not found: $inputPath',
      );
    }
    final lower = inputPath.toLowerCase();
    if (!allowedExtensions.any(lower.endsWith)) {
      throw ConversionException(
        ConversionErrorCode.unsupportedInput,
        'Unsupported input file type; expected ${allowedExtensions.join(' or ')}',
        detail: _baseName(inputPath),
      );
    }
  }

  void _validateCredentials(KeystoreCredentials credentials) {
    if (credentials.path.isEmpty || credentials.path.contains('\u0000')) {
      throw const ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Invalid keystore path',
      );
    }
    if (!_aliasPattern.hasMatch(credentials.alias)) {
      throw const ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Invalid keystore alias',
      );
    }
    if (credentials.storePassword.isEmpty ||
        credentials.storePassword.contains('\u0000') ||
        credentials.keyPassword.isEmpty ||
        credentials.keyPassword.contains('\u0000')) {
      throw const ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Keystore passwords must not be empty',
      );
    }
    if (!_fileExists(credentials.path)) {
      throw ConversionException(
        ConversionErrorCode.keystoreInvalid,
        'Keystore file not found: ${credentials.path}',
      );
    }
  }

  Future<ConversionProcessResult> _runTool({
    required String executable,
    required List<String> args,
    required String toolName,
    required Iterable<String> secrets,
    required ConversionErrorCode failureCode,
  }) async {
    ConversionProcessResult result;
    try {
      result = await _runner(executable, args);
    } on ProcessException catch (e) {
      throw ToolNotFoundException(
        'Could not start $toolName: ${e.message}',
        missingTools: [toolName],
      );
    }
    if (result.exitCode != 0) {
      final detail = redactSecrets(
        '${result.stderr}\n${result.stdout}'.trim(),
        secrets,
      );
      AppLogger.warn('$toolName failed with exit code ${result.exitCode}');
      throw ConversionException(
        failureCode,
        '$toolName failed with exit code ${result.exitCode}',
        detail: detail.isEmpty ? null : detail,
      );
    }
    return result;
  }

  Future<Uint8List> _readFileBytes(String path, String missingMessage) async {
    final file = File(path);
    Uint8List bytes;
    try {
      if (!await file.exists()) {
        throw ConversionException(
          ConversionErrorCode.noOutputProduced,
          missingMessage,
        );
      }
      bytes = await file.readAsBytes();
    } on ConversionException {
      rethrow;
    } on FileSystemException catch (e) {
      throw ConversionException(
        ConversionErrorCode.noOutputProduced,
        missingMessage,
        detail: e.message,
      );
    }
    if (bytes.isEmpty) {
      throw ConversionException(
        ConversionErrorCode.noOutputProduced,
        missingMessage,
      );
    }
    return bytes;
  }

  Future<void> _cleanup(Directory workDir) async {
    try {
      if (await workDir.exists()) {
        await workDir.delete(recursive: true);
      }
    } on FileSystemException catch (e) {
      AppLogger.debug('Could not remove conversion work folder: ${e.message}');
    }
  }

  List<ZipEntryData> _selectUniversalApk(List<ZipEntryData> entries) {
    final apks = entries
        .where((e) => e.name.toLowerCase().endsWith('.apk'))
        .toList(growable: false);
    for (final entry in apks) {
      if (_baseName(entry.name).toLowerCase() == 'universal.apk') {
        return [entry];
      }
    }
    if (apks.length == 1) return [apks.single];
    return const [];
  }

  List<ZipEntryData> _selectSplitApks(List<ZipEntryData> entries) {
    List<ZipEntryData> collect(String prefix) {
      final matches =
          entries
              .where(
                (e) =>
                    e.name.startsWith(prefix) &&
                    e.name.toLowerCase().endsWith('.apk'),
              )
              .toList()
            ..sort((a, b) => a.name.compareTo(b.name));
      return matches;
    }

    final splits = collect('splits/');
    if (splits.isNotEmpty) return splits;
    final standalones = collect('standalones/');
    if (standalones.isNotEmpty) return standalones;
    final all =
        entries.where((e) => e.name.toLowerCase().endsWith('.apk')).toList()
          ..sort((a, b) => a.name.compareTo(b.name));
    return all;
  }

  bool _hasCustomOutputName(ConversionOptions options) =>
      options.outputFileName != null &&
      options.outputFileName!.trim().isNotEmpty;

  File _outputFile({
    required String inputPath,
    required ConversionOptions options,
    required String defaultSuffix,
    required String extension,
  }) {
    final directory = options.outputDirectory ?? _parentDir(inputPath);
    final rawName = _hasCustomOutputName(options)
        ? options.outputFileName!.trim()
        : '${_stem(inputPath)}$defaultSuffix';
    final fileName = rawName.toLowerCase().endsWith(extension)
        ? rawName
        : '$rawName$extension';
    final path = _join(directory, fileName);
    _ensureNotSameAsInput(path, inputPath);
    return File(path);
  }

  void _ensureNotSameAsInput(String outputPath, String inputPath) {
    if (File(outputPath).absolute.path == File(inputPath).absolute.path) {
      throw const ConversionException(
        ConversionErrorCode.invalidOptions,
        'Output path must differ from the input path',
      );
    }
  }

  String _labelFor(String apkEntryName) {
    final withoutExtension = _stripExtension(_baseName(apkEntryName));
    final sanitized = withoutExtension.replaceAll(_unsafeLabelPattern, '_');
    return sanitized.isEmpty ? 'split' : sanitized;
  }

  String _stem(String path) {
    final name = _baseName(path);
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  String _stripExtension(String name) {
    final dot = name.lastIndexOf('.');
    return dot > 0 ? name.substring(0, dot) : name;
  }

  String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final parts = normalized.split('/');
    return parts.isEmpty ? path : parts.last;
  }

  String _parentDir(String path) {
    final file = File(path);
    return file.parent.path;
  }

  String _join(String dir, String name) {
    if (dir.endsWith('/') || dir.endsWith('\\')) return '$dir$name';
    return '$dir${Platform.pathSeparator}$name';
  }
}

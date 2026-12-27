import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/installers/installer.dart';
import 'package:obtainium/installers/stock_installer.dart';
import 'package:obtainium/nexus/aab/aab_install_service.dart';
import 'package:obtainium/nexus/aab/aab_models.dart';
import 'package:obtainium/nexus/convert/bundletool_engine.dart';
import 'package:obtainium/nexus/convert/conversion_engine.dart';
import 'package:obtainium/nexus/convert/conversion_models.dart';
import 'package:obtainium/nexus/convert/conversion_process.dart';
import 'package:obtainium/nexus/convert/keystore_service.dart';
import 'package:obtainium/nexus/install/desktop_install_flow.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/nexus/platform/platform_services.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/theme.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

const String aabInstallerTitleKey = 'aabInstallerTitle';

typedef AabFilePicker =
    Future<String?> Function({FileType? type, List<String>? allowedExtensions});
typedef AabInstallApks =
    Future<InstallResult> Function(List<String> apkPaths, String appId);
typedef AabDesktopInstall =
    Future<bool> Function(File file, BuildContext context);

class _AabOutputItem {
  final String path;
  final String label;
  final int sizeBytes;

  const _AabOutputItem({
    required this.path,
    required this.label,
    required this.sizeBytes,
  });
}

class AabInstallerPage extends StatefulWidget {
  const AabInstallerPage({
    super.key,
    this.service,
    this.pickFile,
    this.platformOverride,
    this.device,
    this.installApks,
    this.identityPath,
    this.outputDirectory,
    this.desktopEngine,
    this.keystoreService,
    this.toolLocator,
    this.installDesktop,
  });

  final AabInstallService? service;
  final AabFilePicker? pickFile;
  final NexusOs? platformOverride;
  final AabProbedDevice? device;
  final AabInstallApks? installApks;
  final String? identityPath;
  final String? outputDirectory;
  final ConversionEngine? desktopEngine;
  final KeystoreService? keystoreService;
  final ConversionToolLocator? toolLocator;
  final AabDesktopInstall? installDesktop;

  @override
  State<AabInstallerPage> createState() => _AabInstallerPageState();
}

class _AabInstallerPageState extends State<AabInstallerPage> {
  bool _initializing = true;
  String? _initError;
  ConversionEngine? _desktopEngine;
  ConversionToolLocator? _toolLocator;
  List<KeystoreMetadata> _keystores = const [];

  String? _inputPath;
  AabInspection? _inspection;
  bool _inspecting = false;
  bool _running = false;
  bool _installing = false;
  AabStage? _stage;
  bool _conversionDone = false;
  bool _identityRegenerated = false;
  bool _installRequested = false;
  List<_AabOutputItem> _outputs = const [];
  String? _packageName;
  String? _errorText;
  String? _errorDetail;
  String? _formError;

  AabInstallService get _service => widget.service ?? const AabInstallService();

  NexusOs get _platform => widget.platformOverride ?? NexusPlatform.os;

  bool _isDesktop(NexusOs os) =>
      os == NexusOs.windows || os == NexusOs.macos || os == NexusOs.linux;

  @override
  void initState() {
    super.initState();
    if (_isDesktop(_platform)) {
      unawaited(_initDesktopServices());
    } else {
      _initializing = false;
    }
  }

  Future<void> _initDesktopServices() async {
    final locator = widget.toolLocator ?? ConversionToolLocator();
    KeystoreService? keystore = widget.keystoreService;
    try {
      if (keystore == null && widget.desktopEngine == null) {
        final dir = await getAppStorageDir();
        keystore = KeystoreService(
          directory: Directory('${dir.path}${Platform.pathSeparator}keystores'),
          toolLocator: locator,
        );
      }
      final engine =
          widget.desktopEngine ??
          DesktopConversionEngine(
            toolLocator: locator,
            keystoreService: keystore,
          );
      final saved = keystore == null
          ? const <KeystoreMetadata>[]
          : await keystore.listKeystores();
      if (!mounted) return;
      setState(() {
        _toolLocator = locator;
        _desktopEngine = engine;
        _keystores = saved;
        _initializing = false;
      });
    } catch (e) {
      AppLogger.warn('Could not initialize AAB installer services: $e');
      if (!mounted) return;
      setState(() {
        _toolLocator = locator;
        _desktopEngine = widget.desktopEngine;
        _initializing = false;
        _initError = tr('aabInstallerInitFailed', args: [e.toString()]);
      });
    }
  }

  List<String> _missingToolNames() {
    if (!_isDesktop(_platform)) return const [];
    final locator = _toolLocator;
    if (locator == null) return const [];
    final missing = <String>[];
    if (locator.findJava() == null) missing.add('Java');
    if (locator.findBundletoolJar() == null) missing.add('bundletool');
    final hasReusableKey = _keystores.any(
      (entry) =>
          entry.kind == KeystoreKind.generatedDebug &&
          entry.alias == defaultDebugKeyAlias,
    );
    if (!hasReusableKey && locator.findKeytool() == null) {
      missing.add('keytool');
    }
    return missing;
  }

  Future<String?> _pickPlatformFile() async {
    final picker = widget.pickFile;
    if (picker != null) {
      return picker(type: FileType.custom, allowedExtensions: const ['aab']);
    }
    final file = await FilePicker.pickFile(
      type: FileType.custom,
      allowedExtensions: const ['aab'],
    );
    if (file == null) return null;
    final path = file.path;
    if (path != null && path.isNotEmpty) return path;
    final dir = await getTemporaryDirectory();
    await dir.create(recursive: true);
    final safeName = file.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final target = File(
      '${dir.path}${Platform.pathSeparator}aab_${DateTime.now().microsecondsSinceEpoch}_$safeName',
    );
    await target.writeAsBytes(await file.readAsBytes(), flush: true);
    return target.path;
  }

  Future<void> _pickInputFile() async {
    if (_running || _inspecting || _installing) return;
    context.read<SettingsProvider>().selectionClick();
    setState(() {
      _formError = null;
      _errorText = null;
      _errorDetail = null;
    });
    final String? path;
    try {
      path = await _pickPlatformFile();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _formError = tr('aabInstallerPickFileFailed', args: [e.toString()]);
      });
      return;
    }
    if (!mounted || path == null || path.isEmpty) return;
    if (!path.toLowerCase().endsWith('.aab')) {
      setState(() {
        _formError = tr('aabInstallerSelectAabFile');
      });
      return;
    }
    setState(() {
      _inputPath = path;
      _inspection = null;
      _conversionDone = false;
      _outputs = const [];
      _packageName = null;
      _identityRegenerated = false;
      _installRequested = false;
      _stage = null;
      _formError = null;
      _errorText = null;
      _errorDetail = null;
    });
    await _inspect(path);
  }

  Future<void> _inspect(String path) async {
    setState(() {
      _inspecting = true;
      _stage = AabStage.reading;
    });
    try {
      final inspection = await _service.inspect(path);
      if (!mounted) return;
      setState(() {
        _inspection = inspection;
        _inspecting = false;
        _stage = null;
      });
    } on AabException catch (e) {
      AppLogger.warn('AAB inspection failed (${e.code.name}): ${e.detail}');
      if (!mounted) return;
      setState(() {
        _inspecting = false;
        _stage = null;
        _errorText = _describeAabError(e.code);
        _errorDetail = e.detail.isEmpty ? null : e.detail;
      });
    } catch (e) {
      AppLogger.warn('AAB inspection failed: $e');
      if (!mounted) return;
      setState(() {
        _inspecting = false;
        _stage = null;
        _errorText = tr('aabErrorUnexpected', args: [e.toString()]);
        _errorDetail = null;
      });
    }
  }

  Future<String> _createOutputDir() async {
    final cache = await PlatformServices.fileAccess.cacheDirectory();
    final base = Directory('${cache.path}${Platform.pathSeparator}aab_install');
    try {
      if (await base.exists()) {
        await base.delete(recursive: true);
      }
    } catch (e) {
      AppLogger.warn('Could not clean old AAB cache: $e');
    }
    final dir = Directory(
      '${base.path}${Platform.pathSeparator}${DateTime.now().millisecondsSinceEpoch}',
    );
    await dir.create(recursive: true);
    return dir.path;
  }

  Future<String> _identityFilePath() async {
    final dir = await getAppStorageDir();
    return '${dir.path}${Platform.pathSeparator}aab-signer.json';
  }

  String _desktopStem(String input) {
    var name = aabBaseName(input);
    if (name.toLowerCase().endsWith('.aab')) {
      name = name.substring(0, name.length - 4);
    }
    final safe = name.replaceAll(RegExp(r'[^A-Za-z0-9_-]'), '_');
    return safe.isEmpty ? 'app' : safe;
  }

  AabStage _stageForDesktopConversion(ConversionStage stage) => switch (stage) {
    ConversionStage.preparing => AabStage.reading,
    ConversionStage.converting => AabStage.converting,
    ConversionStage.signing => AabStage.signing,
    ConversionStage.assembling => AabStage.converting,
    ConversionStage.verifying => AabStage.signing,
    ConversionStage.completed => AabStage.completed,
  };

  Future<void> _convert() async {
    if (_running || _installing || _inspecting || _initializing) return;
    context.read<SettingsProvider>().selectionClick();
    FocusScope.of(context).unfocus();
    setState(() {
      _errorText = null;
      _errorDetail = null;
      _formError = null;
    });
    final input = _inputPath;
    if (input == null || input.isEmpty || _inspection == null) {
      setState(() {
        _formError = tr('aabInstallerSelectFileFirst');
      });
      return;
    }
    if (!input.toLowerCase().endsWith('.aab')) {
      setState(() {
        _formError = tr('aabInstallerSelectAabFile');
      });
      return;
    }
    if (_platform == NexusOs.ios) {
      setState(() {
        _formError = tr('aabErrorUnsupportedPlatform');
      });
      return;
    }
    final missingTools = _missingToolNames();
    if (missingTools.isNotEmpty) {
      setState(() {
        _formError = tr('convertMissingTools', args: [missingTools.join(', ')]);
      });
      return;
    }
    if (_isDesktop(_platform) && _desktopEngine == null) {
      setState(() {
        _formError = tr('aabInstallerInitFailed', args: [tr('unknown')]);
      });
      return;
    }
    setState(() {
      _running = true;
      _stage = AabStage.converting;
      _conversionDone = false;
      _outputs = const [];
      _packageName = null;
      _identityRegenerated = false;
      _installRequested = false;
    });
    try {
      if (_platform == NexusOs.android) {
        await _convertAndroid(input);
      } else {
        await _convertDesktop(input);
      }
    } on AabException catch (e) {
      AppLogger.warn('AAB conversion failed (${e.code.name}): ${e.detail}');
      if (!mounted) return;
      setState(() {
        _errorText = _describeAabError(e.code);
        _errorDetail = e.detail.isEmpty ? null : e.detail;
      });
    } on ConversionException catch (e) {
      AppLogger.warn('AAB conversion failed (${e.code.name}): ${e.message}');
      if (!mounted) return;
      setState(() {
        _errorText = _describeConversionError(e);
        _errorDetail = e.detail;
      });
    } catch (e) {
      AppLogger.warn('AAB conversion failed: $e');
      if (!mounted) return;
      setState(() {
        _errorText = tr('aabErrorUnexpected', args: [e.toString()]);
        _errorDetail = null;
      });
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
          if (!_installing) {
            _stage = _conversionDone ? AabStage.completed : null;
          }
        });
      }
    }
  }

  Future<void> _convertAndroid(String input) async {
    final service = _service;
    final device = widget.device ?? await service.probeDevice();
    final outputDir = widget.outputDirectory ?? await _createOutputDir();
    final identityPath = widget.identityPath ?? await _identityFilePath();
    if (!mounted) return;
    setState(() {
      _stage = AabStage.converting;
    });
    final prepared = await service.convert(
      inputPath: input,
      outputDir: outputDir,
      identityPath: identityPath,
      device: device.profile,
      features: device.features,
    );
    if (!mounted) return;
    final result = prepared.result;
    setState(() {
      _outputs = [
        for (final output in result.outputs)
          _AabOutputItem(
            path: output.path,
            label: output.isBase
                ? tr('aabInstallerModuleBase')
                : output.moduleName,
            sizeBytes: output.sizeBytes,
          ),
      ];
      _packageName = result.packageName;
      _identityRegenerated = prepared.identityRegenerated;
      _conversionDone = true;
      _stage = AabStage.completed;
    });
    AppLogger.info(
      'AAB converted: ${result.outputs.length} APK files for ${result.packageName}',
    );
    await _installOutputs();
  }

  Future<void> _convertDesktop(String input) async {
    final engine = _desktopEngine;
    if (engine == null) {
      throw const AabException(
        AabErrorCode.unsupportedPlatform,
        'Desktop engine is not ready',
      );
    }
    final outputDir = widget.outputDirectory ?? await _createOutputDir();
    final stem = _desktopStem(input);
    final result = await engine.aabToApk(
      input,
      options: ConversionOptions(
        apkOutputMode: ApkOutputMode.universal,
        outputDirectory: outputDir,
        outputFileName: '$stem-universal.apk',
      ),
      onProgress: (progress) {
        if (!mounted) return;
        setState(() {
          _stage = _stageForDesktopConversion(progress.stage);
        });
      },
    );
    if (!mounted) return;
    setState(() {
      _outputs = [
        for (final output in result.outputs)
          _AabOutputItem(
            path: output.path,
            label: output.label ?? '',
            sizeBytes: output.sizeBytes,
          ),
      ];
      _packageName = _inspection?.packageName;
      _identityRegenerated = result.warnings.any(
        (warning) => warning.type == ConversionWarningType.debugKeyGenerated,
      );
      _conversionDone = true;
      _stage = AabStage.completed;
    });
    AppLogger.info(
      'AAB converted on desktop: ${result.outputs.length} APK file(s)',
    );
  }

  Future<InstallResult> _installWithSystemInstaller(
    List<String> apkPaths,
    String appId,
  ) async {
    final settings = context.read<SettingsProvider>();
    Installer installer;
    try {
      installer = context.read<AppsProvider>().getInstaller();
    } catch (_) {
      installer = StockInstaller(settings);
    }
    if (installer.modeKey == 'external') {
      installer = StockInstaller(settings);
    }
    await installer.ensurePermission();
    return installer.installApk(apkPaths, appId: appId);
  }

  Future<void> _installOutputs() async {
    if (_installing || _outputs.isEmpty) return;
    setState(() {
      _installing = true;
      _errorText = null;
      _errorDetail = null;
    });
    try {
      final install = widget.installApks ?? _installWithSystemInstaller;
      final result = await install([
        for (final output in _outputs) output.path,
      ], _packageName ?? 'aab');
      if (!mounted) return;
      if (result.isError) {
        setState(() {
          _errorText = tr(
            'aabInstallerInstallFailed',
            args: ['${result.errorCode ?? ''}'],
          );
        });
      } else if (result.isSuccess) {
        setState(() {
          _installRequested = true;
        });
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(tr('aabInstallerInstallRequested'))),
        );
      }
    } catch (e) {
      AppLogger.warn('AAB install failed: $e');
      if (!mounted) return;
      setState(() {
        _errorText = tr('aabInstallerInstallFailed', args: [_errorMessage(e)]);
      });
    } finally {
      if (mounted) {
        setState(() {
          _installing = false;
        });
      }
    }
  }

  Future<void> _installViaAdb() async {
    if (_running || _installing || _outputs.length != 1) return;
    context.read<SettingsProvider>().selectionClick();
    final confirmed = await showConfirmDialog(
      context,
      title: tr('convertInstallConfirmTitle'),
      content: Text(tr('convertInstallConfirmAdb')),
      confirmText: tr('continue'),
      autofocusConfirm: true,
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _installing = true;
      _errorText = null;
      _errorDetail = null;
    });
    try {
      final install =
          widget.installDesktop ??
          (File file, BuildContext context) =>
              installDownloadedFileOnDesktop(file: file, context: context);
      final installed = await install(File(_outputs.first.path), context);
      if (!mounted) return;
      if (installed) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('convertInstallSuccess'))));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = tr('aabInstallerInstallFailed', args: [_errorMessage(e)]);
      });
    } finally {
      if (mounted) {
        setState(() {
          _installing = false;
        });
      }
    }
  }

  Future<void> _shareOutputs() async {
    if (_outputs.isEmpty) return;
    context.read<SettingsProvider>().selectionClick();
    try {
      await PlatformServices.systemIntegration.shareFiles([
        for (final output in _outputs) output.path,
      ], subject: 'Obtainium Nexus');
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = tr('aabInstallerShareFailed', args: [_errorMessage(e)]);
      });
    }
  }

  Future<void> _revealOutput() async {
    if (_outputs.isEmpty) return;
    try {
      final ok = await PlatformServices.systemIntegration.revealInFolder(
        _outputs.first.path,
      );
      if (!mounted || ok) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('convertOpenFolderFailed'))));
    } catch (e) {
      AppLogger.warn('Could not reveal AAB output: $e');
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('convertOpenFolderFailed'))));
    }
  }

  String _errorMessage(Object e) => e is ObtainiumError ? e.message : '$e';

  String _describeAabError(AabErrorCode code) => tr(switch (code) {
    AabErrorCode.inputNotFound => 'aabErrorInputNotFound',
    AabErrorCode.unsupportedInput => 'aabErrorUnsupportedInput',
    AabErrorCode.invalidArchive => 'aabErrorInvalidArchive',
    AabErrorCode.notAppBundle => 'aabErrorNotAppBundle',
    AabErrorCode.notAnApp => 'aabErrorNotAnApp',
    AabErrorCode.sdkTooNew => 'aabErrorSdkTooNew',
    AabErrorCode.needsRuntimeSdk => 'aabErrorNeedsRuntimeSdk',
    AabErrorCode.noAbiForDevice => 'aabErrorNoAbiForDevice',
    AabErrorCode.damagedProtobuf => 'aabErrorDamagedProtobuf',
    AabErrorCode.unsupportedQualifier => 'aabErrorUnsupportedQualifier',
    AabErrorCode.tooManyResources => 'aabErrorTooManyResources',
    AabErrorCode.resourcesTooLarge => 'aabErrorResourcesTooLarge',
    AabErrorCode.archiveTooLarge => 'aabErrorArchiveTooLarge',
    AabErrorCode.outputFailed => 'aabErrorOutputFailed',
    AabErrorCode.signingFailed => 'aabErrorSigningFailed',
    AabErrorCode.noOutput => 'aabErrorNoOutput',
    AabErrorCode.readFailed => 'aabErrorReadFailed',
    AabErrorCode.conversionFailed => 'aabErrorConversionFailed',
    AabErrorCode.unsupportedPlatform => 'aabErrorUnsupportedPlatform',
  });

  String _describeConversionError(ConversionException e) {
    if (e is ToolNotFoundException && e.missingTools.isNotEmpty) {
      return tr('convertMissingTools', args: [e.missingTools.join(', ')]);
    }
    return tr(switch (e.code) {
      ConversionErrorCode.inputNotFound => 'convertErrorInputNotFound',
      ConversionErrorCode.unsupportedInput => 'convertErrorUnsupportedInput',
      ConversionErrorCode.invalidOptions => 'convertErrorInvalidOptions',
      ConversionErrorCode.toolNotFound => 'convertErrorToolNotFound',
      ConversionErrorCode.toolFailed => 'convertErrorToolFailed',
      ConversionErrorCode.invalidArchive => 'convertErrorInvalidArchive',
      ConversionErrorCode.unsafeArchivePath => 'convertErrorUnsafeArchivePath',
      ConversionErrorCode.archiveTooLarge => 'convertErrorArchiveTooLarge',
      ConversionErrorCode.notProtoApk => 'convertErrorNotProtoApk',
      ConversionErrorCode.unsupportedApkSet => 'convertErrorUnsupportedApkSet',
      ConversionErrorCode.noOutputProduced => 'convertErrorNoOutputProduced',
      ConversionErrorCode.verificationFailed =>
        'convertErrorVerificationFailed',
      ConversionErrorCode.validationFailed => 'convertErrorValidationFailed',
      ConversionErrorCode.keystoreInvalid => 'convertErrorKeystoreInvalid',
    });
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB', 'TB'];
    var value = bytes / 1024;
    var unit = 0;
    while (value >= 1024 && unit < units.length - 1) {
      value /= 1024;
      unit++;
    }
    return '${value.toStringAsFixed(value >= 10 ? 1 : 2)} ${units[unit]}';
  }

  String _progressLabel() {
    if (_installing) return tr('aabInstallerStageInstalling');
    return switch (_stage) {
      AabStage.reading => tr('aabInstallerStageReading'),
      AabStage.converting => tr('aabInstallerStageConverting'),
      AabStage.signing => tr('aabInstallerStageSigning'),
      AabStage.completed => tr('aabInstallerStageDone'),
      null => tr('aabInstallerStageReading'),
    };
  }

  String _moduleTypeLabel(AabModuleSummary module) {
    if (module.isBase) return tr('aabInstallerModuleBase');
    if (module.isAssetPack) return tr('aabInstallerModuleAssetPack');
    return tr('aabInstallerModuleFeature');
  }

  Widget _noticeCard(ColorScheme cs) {
    final theme = Theme.of(context).textTheme;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacings.sm,
        children: [
          Text(tr('aabInstallerIntro'), style: theme.bodyMedium),
          Text(
            tr('aabInstallerNoAds'),
            style: theme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          Text(tr('aabInstallerLegalNotice'), style: theme.titleSmall),
          Text(
            tr('aabInstallerKeyNotice'),
            style: theme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _errorCard(ColorScheme cs, String message, {String? detail}) {
    final theme = Theme.of(context).textTheme;
    return ConnectedCard(
      color: cs.errorContainer,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacings.xs,
        children: [
          Text(
            message,
            style: theme.bodyMedium?.copyWith(color: cs.onErrorContainer),
          ),
          if (detail != null && detail.isNotEmpty)
            SelectableText(
              detail,
              style: theme.bodySmall?.copyWith(color: cs.onErrorContainer),
            ),
        ],
      ),
    );
  }

  Widget _missingToolsCard(ColorScheme cs, List<String> missingTools) {
    final theme = Theme.of(context).textTheme;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(Icons.warning_amber_rounded, color: cs.error),
          const SizedBox(width: AppSpacings.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacings.xs,
              children: [
                Text(
                  tr('convertMissingTools', args: [missingTools.join(', ')]),
                  style: theme.bodyMedium,
                ),
                Text(
                  tr('aabInstallerToolsMissingHint'),
                  style: theme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _fileCard(ColorScheme cs) {
    final theme = Theme.of(context).textTheme;
    final path = _inputPath;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Text(tr('aabInstallerFileSection'), style: theme.titleMedium),
          Text(
            path == null ? tr('aabInstallerNoFile') : aabBaseName(path),
            style: theme.bodyLarge,
          ),
          if (path != null)
            SelectableText(
              path,
              style: theme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              key: const ValueKey('aabInstallerPickFileButton'),
              onPressed: _running || _inspecting || _installing
                  ? null
                  : _pickInputFile,
              icon: const Icon(Icons.insert_drive_file),
              label: Text(tr('aabInstallerPickFile')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _infoRow(ColorScheme cs, String label, String value) {
    final theme = Theme.of(context).textTheme;
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Expanded(
          flex: 2,
          child: Text(
            label,
            style: theme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ),
        const SizedBox(width: AppSpacings.sm),
        Expanded(
          flex: 3,
          child: SelectableText(value, style: theme.bodyMedium),
        ),
      ],
    );
  }

  Widget _detailsCard(ColorScheme cs, AabInspection inspection) {
    final theme = Theme.of(context).textTheme;
    final versionName = inspection.versionName;
    final versionCode = inspection.versionCode;
    final version = [
      if (versionName != null && versionName.isNotEmpty) versionName,
      if (versionCode != null) '($versionCode)',
    ].join(' ');
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Text(tr('aabInstallerDetails'), style: theme.titleMedium),
          if (inspection.packageName.isNotEmpty)
            _infoRow(cs, tr('aabInstallerPackage'), inspection.packageName),
          if (version.isNotEmpty)
            _infoRow(cs, tr('aabInstallerVersion'), version),
          if (inspection.minSdk != null)
            _infoRow(cs, tr('aabInstallerMinSdk'), '${inspection.minSdk}'),
          if (inspection.targetSdk != null)
            _infoRow(
              cs,
              tr('aabInstallerTargetSdk'),
              '${inspection.targetSdk}',
            ),
          _infoRow(cs, tr('convertSize'), _formatBytes(inspection.sizeBytes)),
          if (inspection.abis.isNotEmpty)
            _infoRow(cs, tr('aabInstallerAbis'), inspection.abis.join(', ')),
          if (inspection.modules.isNotEmpty) ...[
            Text(
              tr('aabInstallerModules'),
              style: theme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
            for (final module in inspection.modules)
              Text(
                '• ${module.name} (${_moduleTypeLabel(module)})'
                '${module.abis.isEmpty ? '' : ' · ${module.abis.join(', ')}'}',
                style: theme.bodyMedium,
              ),
          ],
        ],
      ),
    );
  }

  Widget _progressCard(ColorScheme cs) {
    final theme = Theme.of(context).textTheme;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Text(_progressLabel(), style: theme.bodyMedium),
          const LinearProgressIndicator(),
        ],
      ),
    );
  }

  Widget _statusChip(ColorScheme cs, String label, bool positive) {
    return Container(
      padding: const EdgeInsets.symmetric(
        horizontal: AppSpacings.sm,
        vertical: 2,
      ),
      decoration: BoxDecoration(
        color: positive ? cs.primaryContainer : cs.surfaceContainerHigh,
        borderRadius: BorderRadius.circular(AppRadii.xs),
      ),
      child: Text(
        label,
        style: Theme.of(context).textTheme.labelSmall?.copyWith(
          color: positive ? cs.onPrimaryContainer : cs.onSurfaceVariant,
        ),
      ),
    );
  }

  Widget _outputRow(ColorScheme cs, _AabOutputItem output) {
    final theme = Theme.of(context).textTheme;
    return Container(
      padding: const EdgeInsets.all(AppSpacings.md),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(AppRadii.small),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacings.xs,
              children: [
                Text(aabBaseName(output.path), style: theme.bodyLarge),
                if (output.label.isNotEmpty)
                  Text(
                    output.label,
                    style: theme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                SelectableText(
                  output.path,
                  style: theme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
                Text(
                  '${tr('convertSize')}: ${_formatBytes(output.sizeBytes)}',
                  style: theme.bodySmall,
                ),
              ],
            ),
          ),
          IconButton(
            icon: const Icon(Icons.copy),
            tooltip: tr('copyToClipboard'),
            onPressed: () => copyToClipboard(context, output.path),
          ),
        ],
      ),
    );
  }

  Widget _resultSection(ColorScheme cs) {
    final isDesktop = _isDesktop(_platform);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.sm,
      children: [
        SectionHeader(tr('aabInstallerResult'), padding: EdgeInsets.zero),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              Wrap(
                spacing: AppSpacings.sm,
                runSpacing: AppSpacings.xs,
                children: [
                  if (!isDesktop)
                    _statusChip(
                      cs,
                      tr(
                        _installRequested
                            ? 'aabInstallerInstallStatus'
                            : 'aabInstallerStageDone',
                      ),
                      _installRequested,
                    ),
                  if (_identityRegenerated)
                    _statusChip(cs, tr('aabInstallerKeyCreated'), false),
                ],
              ),
              for (final output in _outputs) _outputRow(cs, output),
              Wrap(
                spacing: AppSpacings.sm,
                runSpacing: AppSpacings.sm,
                children: [
                  if (isDesktop)
                    FilledButton.icon(
                      key: const ValueKey('aabInstallerInstallButton'),
                      onPressed: _running || _installing || _outputs.length != 1
                          ? null
                          : _installViaAdb,
                      icon: const Icon(Icons.phone_android),
                      label: Text(tr('convertInstallViaAdb')),
                    )
                  else
                    FilledButton.icon(
                      key: const ValueKey('aabInstallerInstallButton'),
                      onPressed: _running || _installing
                          ? null
                          : _installOutputs,
                      icon: const Icon(Icons.install_mobile),
                      label: Text(
                        tr(
                          _installRequested
                              ? 'aabInstallerInstallAgain'
                              : 'aabInstallerInstall',
                        ),
                      ),
                    ),
                  OutlinedButton.icon(
                    key: const ValueKey('aabInstallerShareButton'),
                    onPressed: _installing ? null : _shareOutputs,
                    icon: const Icon(Icons.share_outlined),
                    label: Text(tr('aabInstallerShare')),
                  ),
                  if (isDesktop)
                    OutlinedButton.icon(
                      onPressed: _installing ? null : _revealOutput,
                      icon: const Icon(Icons.folder_open_outlined),
                      label: Text(tr('openContainingFolder')),
                    ),
                ],
              ),
            ],
          ),
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final platform = _platform;
    final supported = platform != NexusOs.ios;
    final isDesktop = _isDesktop(platform);
    final missingTools = _missingToolNames();
    final ready = !_initializing && _initError == null && !_inspecting;
    final hasInput =
        _inputPath != null && _inputPath!.isNotEmpty && _inspection != null;
    final engineReady = !isDesktop || _desktopEngine != null;
    final canConvert =
        supported &&
        ready &&
        engineReady &&
        hasInput &&
        missingTools.isEmpty &&
        !_running &&
        !_installing;
    return Scaffold(
      backgroundColor: cs.surface,
      body: CustomScrollView(
        slivers: <Widget>[
          CustomAppBar(title: tr(aabInstallerTitleKey)),
          SliverPadding(
            padding: AppPaddings.page,
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppSpacings.lg,
                children: [
                  _noticeCard(cs),
                  if (!supported)
                    _errorCard(cs, tr('aabErrorUnsupportedPlatform')),
                  if (supported) ...[
                    if (_initializing)
                      const Padding(
                        padding: EdgeInsets.symmetric(vertical: 32),
                        child: Center(child: CircularProgressIndicator()),
                      ),
                    if (_initError != null) _errorCard(cs, _initError!),
                    if (!_initializing && _initError == null) ...[
                      if (missingTools.isNotEmpty)
                        _missingToolsCard(cs, missingTools),
                      _fileCard(cs),
                      if (_inspecting) _progressCard(cs),
                      if (_inspection != null && !_inspecting)
                        _detailsCard(cs, _inspection!),
                      if (_formError != null) _errorCard(cs, _formError!),
                      FilledButton.icon(
                        key: const ValueKey('aabInstallerStartButton'),
                        onPressed: canConvert ? _convert : null,
                        icon: _running || _installing
                            ? const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : Icon(
                                isDesktop ? Icons.build : Icons.install_mobile,
                              ),
                        label: Text(
                          _installing
                              ? tr('aabInstallerStageInstalling')
                              : _running
                              ? tr('aabInstallerRunning')
                              : tr(
                                  isDesktop
                                      ? 'aabInstallerConvertStart'
                                      : 'aabInstallerStart',
                                ),
                        ),
                      ),
                      if (_running || _installing) _progressCard(cs),
                      if (_conversionDone) _resultSection(cs),
                      if (_errorText != null)
                        _errorCard(cs, _errorText!, detail: _errorDetail),
                    ],
                  ],
                ],
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: MediaQuery.of(context).padding.bottom),
          ),
        ],
      ),
    );
  }
}

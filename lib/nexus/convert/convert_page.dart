import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/installers/stock_installer.dart';
import 'package:obtainium/nexus/convert/bundletool_engine.dart';
import 'package:obtainium/nexus/convert/conversion_engine.dart';
import 'package:obtainium/nexus/convert/conversion_models.dart';
import 'package:obtainium/nexus/convert/conversion_process.dart';
import 'package:obtainium/nexus/convert/conversion_routing.dart';
import 'package:obtainium/nexus/convert/keystore_service.dart';
import 'package:obtainium/nexus/install/desktop_install_flow.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/nexus/platform/platform_services.dart';
import 'package:obtainium/providers/apps_provider.dart' show getAppStorageDir;
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/theme.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

const String convertTitleKey = 'convertTitle';

typedef ConvertFilePicker =
    Future<String?> Function({FileType type, List<String>? allowedExtensions});

typedef ConvertDirectoryPicker = Future<String?> Function();

enum _SigningMode { generateDebug, existing, unsigned }

class ConvertPage extends StatefulWidget {
  const ConvertPage({
    super.key,
    this.engine,
    this.keystoreService,
    this.toolLocator,
    this.pickFile,
    this.pickDirectory,
    this.platformOverride,
  });

  final ConversionEngine? engine;
  final KeystoreService? keystoreService;
  final ConversionToolLocator? toolLocator;
  final ConvertFilePicker? pickFile;
  final ConvertDirectoryPicker? pickDirectory;
  final NexusOs? platformOverride;

  @override
  State<ConvertPage> createState() => _ConvertPageState();
}

class _ConvertPageState extends State<ConvertPage> {
  static final List<String> _keystoreExtensions = KeystoreService
      .supportedExtensions
      .map((e) => e.startsWith('.') ? e.substring(1) : e)
      .toList(growable: false);
  final TextEditingController _outputFileNameController =
      TextEditingController();
  final TextEditingController _storePasswordController =
      TextEditingController();
  final TextEditingController _keyPasswordController = TextEditingController();

  ConversionEngine? _engine;
  KeystoreService? _keystoreService;
  ConversionToolLocator? _toolLocator;
  bool _initializing = true;
  String? _initError;

  ConversionDirection _direction = ConversionDirection.aabToApk;
  ApkOutputMode _apkOutputMode = ApkOutputMode.universal;
  _SigningMode _signingMode = _SigningMode.generateDebug;
  String? _inputPath;
  String? _outputDirectory;
  List<KeystoreMetadata> _keystores = const [];
  String? _selectedKeystoreId;

  bool _running = false;
  bool _installing = false;
  ConversionProgress? _progress;
  ConversionResult? _result;
  String? _errorText;
  String? _errorDetail;
  String? _formError;

  @override
  void initState() {
    super.initState();
    unawaited(_initServices());
  }

  @override
  void dispose() {
    _outputFileNameController.dispose();
    _storePasswordController.dispose();
    _keyPasswordController.dispose();
    super.dispose();
  }

  Future<void> _initServices() async {
    final locator = widget.toolLocator ?? ConversionToolLocator();
    KeystoreService? keystore = widget.keystoreService;
    try {
      if (keystore == null && widget.engine == null) {
        final dir = await getAppStorageDir();
        keystore = KeystoreService(
          directory: Directory('${dir.path}${Platform.pathSeparator}keystores'),
          toolLocator: locator,
        );
      }
      final engine =
          widget.engine ??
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
        _keystoreService = keystore;
        _engine = engine;
        _keystores = saved;
        _initializing = false;
      });
    } catch (e) {
      AppLogger.warn('Could not initialize conversion services: $e');
      if (!mounted) return;
      setState(() {
        _toolLocator = locator;
        _keystoreService = keystore;
        _engine = widget.engine;
        _initializing = false;
        _initError = tr('convertInitFailed', args: [e.toString()]);
      });
    }
  }

  NexusOs get _platform => widget.platformOverride ?? NexusPlatform.os;

  String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final index = normalized.lastIndexOf('/');
    return index < 0 ? path : normalized.substring(index + 1);
  }

  List<String> _inputExtensions(ConversionDirection direction) =>
      direction == ConversionDirection.aabToApk
      ? const ['aab']
      : const ['apk', 'apks'];

  bool _isInputCompatible(String path) {
    final lower = path.toLowerCase();
    return _inputExtensions(_direction).any((ext) => lower.endsWith('.$ext'));
  }

  List<String> _missingTools() {
    final locator = _toolLocator;
    if (locator == null) return const [];
    final missing = <String>[];
    if (_direction == ConversionDirection.aabToApk) {
      if (locator.findJava() == null) missing.add('Java');
      final hasBundletool = locator.findBundletoolJar() != null;
      if (!hasBundletool) missing.add('bundletool');
      if (_signingMode == _SigningMode.generateDebug) {
        final hasReusableDebugKey = _keystores.any(
          (entry) =>
              entry.kind == KeystoreKind.generatedDebug &&
              entry.alias == defaultDebugKeyAlias,
        );
        if (!hasReusableDebugKey && locator.findKeytool() == null) {
          missing.add('keytool');
        }
      }
    } else {
      if (locator.findAapt2() == null) missing.add('aapt2');
      if (locator.findBundletoolJar() != null && locator.findJava() == null) {
        missing.add('Java');
      }
    }
    return missing;
  }

  KeystoreMetadata? get _selectedKeystore {
    for (final entry in _keystores) {
      if (entry.id == _selectedKeystoreId) return entry;
    }
    return null;
  }

  Future<String?> _pickPlatformFile({
    required FileType type,
    required List<String> allowedExtensions,
  }) async {
    final picker = widget.pickFile;
    if (picker != null) {
      return picker(type: type, allowedExtensions: allowedExtensions);
    }
    final file = await FilePicker.pickFile(
      type: type,
      allowedExtensions: allowedExtensions,
    );
    if (file == null) return null;
    final path = file.path;
    if (path != null && path.isNotEmpty) return path;
    final dir = await getTemporaryDirectory();
    await dir.create(recursive: true);
    final safeName = file.name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    final target = File(
      '${dir.path}${Platform.pathSeparator}convert_${DateTime.now().microsecondsSinceEpoch}_$safeName',
    );
    await target.writeAsBytes(await file.readAsBytes(), flush: true);
    return target.path;
  }

  Future<void> _pickInputFile() async {
    if (_running) return;
    context.read<SettingsProvider>().selectionClick();
    try {
      final path = await _pickPlatformFile(
        type: FileType.custom,
        allowedExtensions: _inputExtensions(_direction),
      );
      if (!mounted || path == null || path.isEmpty) return;
      setState(() {
        _inputPath = path;
        _result = null;
        _errorText = null;
        _errorDetail = null;
        _formError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _formError = tr('convertPickFileFailed', args: [e.toString()]);
      });
    }
  }

  Future<void> _pickOutputDirectory() async {
    if (_running) return;
    context.read<SettingsProvider>().selectionClick();
    try {
      final inputDir = _inputPath == null || _inputPath!.isEmpty
          ? null
          : File(_inputPath!).parent.path;
      final selected = widget.pickDirectory != null
          ? await widget.pickDirectory!()
          : await FilePicker.getDirectoryPath(
              dialogTitle: tr('convertOutputFolder'),
              initialDirectory: _outputDirectory ?? inputDir,
            );
      if (!mounted || selected == null || selected.isEmpty) return;
      setState(() {
        _outputDirectory = selected;
        _result = null;
        _formError = null;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _formError = tr('convertPickFolderFailed', args: [e.toString()]);
      });
    }
  }

  void _setDirection(ConversionDirection direction) {
    if (_running || direction == _direction) return;
    context.read<SettingsProvider>().selectionClick();
    setState(() {
      _direction = direction;
      _result = null;
      _errorText = null;
      _errorDetail = null;
      _formError = null;
      _progress = null;
      if (_inputPath != null && !_isInputCompatible(_inputPath!)) {
        _inputPath = null;
      }
    });
  }

  void _setSigningMode(_SigningMode mode) {
    if (_running || mode == _signingMode) return;
    context.read<SettingsProvider>().selectionClick();
    setState(() {
      _signingMode = mode;
      _result = null;
      _formError = null;
      _errorText = null;
      _errorDetail = null;
    });
  }

  void _selectKeystore(String? id) {
    if (_running) return;
    context.read<SettingsProvider>().selectionClick();
    KeystoreMetadata? metadata;
    for (final entry in _keystores) {
      if (entry.id == id) {
        metadata = entry;
        break;
      }
    }
    setState(() {
      _selectedKeystoreId = id;
      _formError = null;
      _result = null;
      if (metadata != null && metadata.kind == KeystoreKind.generatedDebug) {
        _storePasswordController.text = defaultDebugKeystorePassword;
        _keyPasswordController.clear();
      }
    });
  }

  String _defaultAliasFor(String path) {
    var name = _baseName(path);
    final dot = name.lastIndexOf('.');
    if (dot > 0) name = name.substring(0, dot);
    var alias = name.replaceAll(RegExp(r'[^A-Za-z0-9._-]'), '_');
    alias = alias.replaceFirst(RegExp(r'^[._-]+'), '');
    if (alias.isEmpty) alias = 'key';
    if (alias.length > 64) alias = alias.substring(0, 64);
    return alias;
  }

  Future<void> _importKeystore() async {
    if (_running) return;
    final service = _keystoreService;
    if (service == null) {
      setState(() {
        _formError = tr('convertKeystoreUnavailable');
      });
      return;
    }
    context.read<SettingsProvider>().selectionClick();
    String? sourcePath;
    try {
      sourcePath = await _pickPlatformFile(
        type: FileType.custom,
        allowedExtensions: _keystoreExtensions,
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _formError = tr('convertPickFileFailed', args: [e.toString()]);
      });
      return;
    }
    if (!mounted || sourcePath == null || sourcePath.isEmpty) return;
    final result = await showDialog<({String alias, String displayName})>(
      context: context,
      builder: (_) => _ImportKeystoreDialog(
        defaultAlias: _defaultAliasFor(sourcePath!),
        suggestedName: _baseName(sourcePath),
      ),
    );
    if (!mounted || result == null) return;
    try {
      final metadata = await service.importKeystore(
        sourcePath: sourcePath,
        alias: result.alias,
        displayName: result.displayName,
      );
      final saved = await service.listKeystores();
      if (!mounted) return;
      setState(() {
        _keystores = saved;
        _selectedKeystoreId = metadata.id;
        _storePasswordController.clear();
        _keyPasswordController.clear();
        _formError = null;
        _errorText = null;
        _errorDetail = null;
        _result = null;
      });
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('convertKeystoreImported'))));
    } on ConversionException catch (e) {
      if (!mounted) return;
      setState(() {
        _formError = tr(
          'convertKeystoreImportFailed',
          args: [_describeConversionError(e)],
        );
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _formError = tr('convertKeystoreImportFailed', args: [e.toString()]);
      });
    }
  }

  String _describeConversionError(ConversionException e) {
    if (e is ToolNotFoundException && e.missingTools.isNotEmpty) {
      return tr('convertMissingTools', args: [e.missingTools.join(', ')]);
    }
    return switch (e.code) {
      ConversionErrorCode.inputNotFound => tr('convertErrorInputNotFound'),
      ConversionErrorCode.unsupportedInput => tr(
        'convertErrorUnsupportedInput',
      ),
      ConversionErrorCode.invalidOptions => tr('convertErrorInvalidOptions'),
      ConversionErrorCode.toolNotFound => tr('convertErrorToolNotFound'),
      ConversionErrorCode.toolFailed => tr('convertErrorToolFailed'),
      ConversionErrorCode.invalidArchive => tr('convertErrorInvalidArchive'),
      ConversionErrorCode.unsafeArchivePath => tr(
        'convertErrorUnsafeArchivePath',
      ),
      ConversionErrorCode.archiveTooLarge => tr('convertErrorArchiveTooLarge'),
      ConversionErrorCode.notProtoApk => tr('convertErrorNotProtoApk'),
      ConversionErrorCode.unsupportedApkSet => tr(
        'convertErrorUnsupportedApkSet',
      ),
      ConversionErrorCode.noOutputProduced => tr(
        'convertErrorNoOutputProduced',
      ),
      ConversionErrorCode.verificationFailed => tr(
        'convertErrorVerificationFailed',
      ),
      ConversionErrorCode.validationFailed => tr(
        'convertErrorValidationFailed',
      ),
      ConversionErrorCode.keystoreInvalid => tr('convertErrorKeystoreInvalid'),
    };
  }

  void _onProgress(ConversionProgress progress) {
    if (!mounted) return;
    setState(() {
      _progress = progress;
    });
  }

  Future<void> _convert() async {
    if (_running || _initializing || _installing) return;
    context.read<SettingsProvider>().selectionClick();
    FocusScope.of(context).unfocus();
    setState(() {
      _errorText = null;
      _errorDetail = null;
      _formError = null;
      _result = null;
      _progress = null;
    });
    final engine = _engine;
    if (engine == null) {
      setState(() {
        _formError = tr('convertInitFailed', args: [tr('unknown')]);
      });
      return;
    }
    final missingTools = _missingTools();
    if (missingTools.isNotEmpty) {
      setState(() {
        _formError = tr('convertMissingTools', args: [missingTools.join(', ')]);
      });
      return;
    }
    final inputPath = _inputPath;
    if (inputPath == null || inputPath.isEmpty) {
      setState(() {
        _formError = tr('convertSelectFileFirst');
      });
      return;
    }
    if (!_isInputCompatible(inputPath)) {
      setState(() {
        _formError = tr('convertUnsupportedFileType');
      });
      return;
    }
    final trimmedName = _outputFileNameController.text.trim();
    final options = ConversionOptions(
      apkOutputMode: _apkOutputMode,
      outputDirectory: _outputDirectory,
      outputFileName: trimmedName.isEmpty ? null : trimmedName,
      signApk:
          _direction == ConversionDirection.aabToApk &&
          _signingMode != _SigningMode.unsigned,
    );
    KeystoreCredentials? credentials;
    if (_direction == ConversionDirection.aabToApk &&
        _signingMode == _SigningMode.existing) {
      final metadata = _selectedKeystore;
      final service = _keystoreService;
      if (metadata == null) {
        setState(() {
          _formError = tr('convertKeystoreSelect');
        });
        return;
      }
      if (service == null) {
        setState(() {
          _formError = tr('convertKeystoreUnavailable');
        });
        return;
      }
      final storePassword = _storePasswordController.text;
      if (storePassword.isEmpty) {
        setState(() {
          _formError = tr('convertPasswordRequired');
        });
        return;
      }
      final keyPassword = _keyPasswordController.text;
      credentials = KeystoreCredentials(
        path: service.pathFor(metadata),
        alias: metadata.alias,
        storePassword: storePassword,
        keyPassword: keyPassword.isEmpty ? storePassword : keyPassword,
      );
    }
    setState(() {
      _running = true;
    });
    try {
      final ConversionResult result;
      if (_direction == ConversionDirection.aabToApk) {
        result = await engine.aabToApk(
          inputPath,
          options: options,
          keystore: credentials,
          onProgress: _onProgress,
        );
      } else {
        result = await engine.apkToAab(
          inputPath,
          options: options,
          onProgress: _onProgress,
        );
      }
      if (!mounted) return;
      setState(() {
        _result = result;
        _progress = null;
        if (_signingMode == _SigningMode.existing) {
          _storePasswordController.clear();
          _keyPasswordController.clear();
        }
      });
    } on ConversionException catch (e) {
      AppLogger.warn('Conversion failed (${e.code.name}): ${e.message}');
      if (!mounted) return;
      setState(() {
        _errorText = _describeConversionError(e);
        _errorDetail = e.detail;
      });
    } catch (e) {
      AppLogger.warn('Conversion failed: $e');
      if (!mounted) return;
      setState(() {
        _errorText = tr('convertErrorUnexpected', args: [e.toString()]);
        _errorDetail = null;
      });
    } finally {
      if (mounted) {
        setState(() {
          _running = false;
        });
      }
    }
  }

  String _errorMessage(Object e) => e is ObtainiumError ? e.message : '$e';

  Future<void> _installOnAndroid(ConversionRoute route) async {
    if (_running || _installing) return;
    context.read<SettingsProvider>().selectionClick();
    final confirmed = await showConfirmDialog(
      context,
      title: tr('convertInstallConfirmTitle'),
      content: Text(tr('convertInstallConfirmAndroid')),
      confirmText: tr('install'),
      autofocusConfirm: true,
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      _installing = true;
      _errorText = null;
      _errorDetail = null;
    });
    try {
      final installer = StockInstaller(context.read<SettingsProvider>());
      await installer.ensurePermission();
      final result = await installer.installApk(
        route.outputPaths,
        appId: 'converted',
      );
      if (!mounted) return;
      if (result.isError) {
        setState(() {
          _errorText = tr(
            'convertInstallFailed',
            args: ['${result.errorCode ?? ''}'],
          );
        });
      } else if (result.isSuccess) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('convertInstallRequested'))));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = tr('convertInstallFailed', args: [_errorMessage(e)]);
      });
    } finally {
      if (mounted) {
        setState(() {
          _installing = false;
        });
      }
    }
  }

  Future<void> _installViaAdb(ConversionRoute route) async {
    if (_running || _installing || route.outputPaths.isEmpty) return;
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
      final installed = await installDownloadedFileOnDesktop(
        file: File(route.outputPaths.first),
        context: context,
      );
      if (!mounted) return;
      if (installed) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(tr('convertInstallSuccess'))));
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = tr('convertInstallFailed', args: [_errorMessage(e)]);
      });
    } finally {
      if (mounted) {
        setState(() {
          _installing = false;
        });
      }
    }
  }

  Future<void> _shareOutputs(ConversionRoute route) async {
    try {
      await PlatformServices.systemIntegration.shareFiles(
        route.outputPaths,
        subject: 'Obtainium Nexus',
      );
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorText = tr('convertShareFailed', args: [_errorMessage(e)]);
      });
    }
  }

  Future<void> _revealOutput(ConversionRoute route) async {
    if (route.outputPaths.isEmpty) return;
    try {
      final ok = await PlatformServices.systemIntegration.revealInFolder(
        route.outputPaths.first,
      );
      if (!mounted || ok) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('convertOpenFolderFailed'))));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(tr('convertOpenFolderFailed'))));
    }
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

  String _directionLabel(ConversionDirection direction) => tr(
    direction == ConversionDirection.aabToApk
        ? 'convertDirectionAabToApk'
        : 'convertDirectionApkToAab',
  );

  String _stageLabel(ConversionStage stage) => switch (stage) {
    ConversionStage.preparing => tr('convertStagePreparing'),
    ConversionStage.converting => tr('convertStageConverting'),
    ConversionStage.signing => tr('convertStageSigning'),
    ConversionStage.assembling => tr('convertStageAssembling'),
    ConversionStage.verifying => tr('convertStageVerifying'),
    ConversionStage.completed => tr('convertStageCompleted'),
  };

  String _warningLabel(ConversionWarning warning) {
    final key = switch (warning.type) {
      ConversionWarningType.debugKeyGenerated => 'convertWarningDebugKey',
      ConversionWarningType.unsignedOutput => 'convertWarningUnsigned',
      ConversionWarningType.apkToAabBestEffort => 'convertWarningBestEffort',
      ConversionWarningType.bundleNotValidated => 'convertWarningNotValidated',
      ConversionWarningType.signatureDropped =>
        'convertWarningSignatureDropped',
      ConversionWarningType.splitApksDropped => 'convertWarningSplitDropped',
      ConversionWarningType.unknownFilesKeptUnderRoot =>
        'convertWarningUnknownFiles',
      ConversionWarningType.unverifiedSignature =>
        'convertWarningUnverifiedSignature',
    };
    final label = tr(key);
    final detail = warning.detail;
    if (detail == null || detail.isEmpty) return label;
    return '$label: $detail';
  }

  String _lostPartLabel(LostPart part) {
    final key = switch (part.type) {
      LostPartType.signature => 'convertLostSignature',
      LostPartType.splitApk => 'convertLostSplitApk',
      LostPartType.appFeature => 'convertLostAppFeature',
      LostPartType.unknownFile => 'convertLostUnknownFile',
    };
    return '${tr(key)}: ${part.path}';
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
          Text(tr('convertIntro'), style: theme.bodyMedium),
          Text(tr(conversionLegalNoticeKey), style: theme.titleSmall),
          Text(
            tr(conversionSameKeyNoticeKey),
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
                  tr('convertToolsMissingHint'),
                  style: theme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _directionCard(ColorScheme cs) {
    final theme = Theme.of(context).textTheme;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Text(tr('convertDirection'), style: theme.titleMedium),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: SegmentedButton<ConversionDirection>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: ConversionDirection.aabToApk,
                  label: Text(tr('convertDirectionAabToApk')),
                ),
                ButtonSegment(
                  value: ConversionDirection.apkToAab,
                  label: Text(tr('convertDirectionApkToAab')),
                ),
              ],
              selected: {_direction},
              onSelectionChanged: _running
                  ? null
                  : (selection) {
                      if (selection.isNotEmpty) {
                        _setDirection(selection.first);
                      }
                    },
            ),
          ),
        ],
      ),
    );
  }

  Widget _inputCard(ColorScheme cs) {
    final theme = Theme.of(context).textTheme;
    final path = _inputPath;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Text(tr('convertInputFile'), style: theme.titleMedium),
          Text(
            path == null ? tr('convertNoFileSelected') : _baseName(path),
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
              key: const ValueKey('convertPickFileButton'),
              onPressed: _running ? null : _pickInputFile,
              icon: const Icon(Icons.insert_drive_file),
              label: Text(tr('convertPickFile')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _outputCard(ColorScheme cs) {
    final theme = Theme.of(context).textTheme;
    final outputDir = _outputDirectory;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Text(tr('convertOutput'), style: theme.titleMedium),
          if (_direction == ConversionDirection.aabToApk) ...[
            Text(tr('convertOutputMode'), style: theme.bodyMedium),
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: SegmentedButton<ApkOutputMode>(
                showSelectedIcon: false,
                segments: [
                  ButtonSegment(
                    value: ApkOutputMode.universal,
                    label: Text(tr('convertModeUniversal')),
                  ),
                  ButtonSegment(
                    value: ApkOutputMode.splitSet,
                    label: Text(tr('convertModeSplitSet')),
                  ),
                ],
                selected: {_apkOutputMode},
                onSelectionChanged: _running
                    ? null
                    : (selection) {
                        if (selection.isEmpty) return;
                        context.read<SettingsProvider>().selectionClick();
                        setState(() {
                          _apkOutputMode = selection.first;
                          _result = null;
                        });
                      },
              ),
            ),
          ],
          TextField(
            controller: _outputFileNameController,
            enabled: !_running,
            decoration: InputDecoration(
              labelText: tr('convertOutputFileName'),
              helperText: tr('convertOutputFileNameHelp'),
            ),
          ),
          Text(tr('convertOutputFolder'), style: theme.bodyMedium),
          Text(
            outputDir ?? tr('convertOutputDefaultFolder'),
            style: theme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          if (outputDir != null)
            SelectableText(
              outputDir,
              style: theme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          Wrap(
            spacing: AppSpacings.sm,
            runSpacing: AppSpacings.sm,
            children: [
              OutlinedButton.icon(
                key: const ValueKey('convertPickFolderButton'),
                onPressed: _running ? null : _pickOutputDirectory,
                icon: const Icon(Icons.folder_open),
                label: Text(tr('convertChangeFolder')),
              ),
              if (outputDir != null)
                TextButton(
                  onPressed: _running
                      ? null
                      : () {
                          context.read<SettingsProvider>().selectionClick();
                          setState(() {
                            _outputDirectory = null;
                            _result = null;
                          });
                        },
                  child: Text(tr('convertUseInputFolder')),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _signingCard(ColorScheme cs) {
    final theme = Theme.of(context).textTheme;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.xs,
        children: [
          Text(tr('convertSigning'), style: theme.titleMedium),
          RadioGroup<_SigningMode>(
            groupValue: _signingMode,
            onChanged: (value) {
              if (value != null) _setSigningMode(value);
            },
            child: Column(
              children: [
                RadioListTile<_SigningMode>(
                  value: _SigningMode.generateDebug,
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('convertSignGenerateDebug')),
                  subtitle: Text(tr('convertSignGenerateDebugHelp')),
                ),
                RadioListTile<_SigningMode>(
                  value: _SigningMode.existing,
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('convertSignExisting')),
                  subtitle: Text(tr('convertSignExistingHelp')),
                ),
                RadioListTile<_SigningMode>(
                  value: _SigningMode.unsigned,
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('convertSignUnsigned')),
                  subtitle: Text(tr('convertSignUnsignedHelp')),
                ),
              ],
            ),
          ),
          if (_signingMode == _SigningMode.existing)
            ..._existingKeystoreFields(cs),
        ],
      ),
    );
  }

  List<Widget> _existingKeystoreFields(ColorScheme cs) {
    final theme = Theme.of(context).textTheme;
    return [
      const Divider(),
      if (_keystores.isEmpty)
        Text(
          tr('convertNoKeystores'),
          style: theme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        )
      else
        RadioGroup<String>(
          groupValue: _selectedKeystoreId,
          onChanged: _selectKeystore,
          child: Column(
            children: [
              for (final keystore in _keystores)
                RadioListTile<String>(
                  value: keystore.id,
                  contentPadding: EdgeInsets.zero,
                  title: Text(keystore.displayName ?? keystore.alias),
                  subtitle: Text(
                    '${keystore.alias} · ${tr(keystore.kind == KeystoreKind.generatedDebug ? 'convertKeystoreGenerated' : 'convertKeystoreImportedLabel')}',
                  ),
                ),
            ],
          ),
        ),
      Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          key: const ValueKey('convertImportKeystoreButton'),
          onPressed: _running ? null : _importKeystore,
          icon: const Icon(Icons.file_open),
          label: Text(tr('convertImportKeystore')),
        ),
      ),
      if (_selectedKeystore != null) ...[
        const SizedBox(height: AppSpacings.sm),
        TextField(
          controller: _storePasswordController,
          enabled: !_running,
          obscureText: true,
          decoration: InputDecoration(
            labelText: tr('convertKeystoreStorePassword'),
          ),
        ),
        const SizedBox(height: AppSpacings.sm),
        TextField(
          controller: _keyPasswordController,
          enabled: !_running,
          obscureText: true,
          decoration: InputDecoration(
            labelText: tr('convertKeystoreKeyPassword'),
            helperText: tr('convertKeystoreKeyPasswordHelp'),
          ),
        ),
        const SizedBox(height: AppSpacings.sm),
        Text(
          tr('convertPasswordsMemoryOnly'),
          style: theme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
      ],
    ];
  }

  Widget _progressCard(ColorScheme cs) {
    final progress = _progress;
    if (progress == null) return const SizedBox.shrink();
    final fraction = progress.fraction.clamp(0.0, 1.0);
    final theme = Theme.of(context).textTheme;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  _stageLabel(progress.stage),
                  style: theme.bodyMedium,
                ),
              ),
              Text('${(fraction * 100).round()}%', style: theme.bodySmall),
            ],
          ),
          LinearProgressIndicator(value: fraction),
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

  Widget _outputRow(ColorScheme cs, ConversionOutput output) {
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
          Padding(
            padding: const EdgeInsets.only(top: 2),
            child: Icon(Icons.insert_drive_file, size: 20, color: cs.primary),
          ),
          const SizedBox(width: AppSpacings.sm),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              spacing: AppSpacings.xs,
              children: [
                Text(_baseName(output.path), style: theme.bodyLarge),
                if (output.label != null && output.label!.isNotEmpty)
                  Text(
                    output.label!,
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

  Widget _resultSection(ColorScheme cs, ConversionResult result) {
    final route = ConversionRoutePlanner.plan(result: result, os: _platform);
    final theme = Theme.of(context).textTheme;
    final singleOutput = route.outputPaths.length == 1;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.sm,
      children: [
        SectionHeader(tr('convertResult'), padding: EdgeInsets.zero),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              Text(_directionLabel(result.direction), style: theme.titleSmall),
              Wrap(
                spacing: AppSpacings.sm,
                runSpacing: AppSpacings.xs,
                children: [
                  _statusChip(
                    cs,
                    tr(
                      result.signed
                          ? 'convertStatusSigned'
                          : 'convertStatusUnsigned',
                    ),
                    result.signed,
                  ),
                  _statusChip(
                    cs,
                    tr(
                      result.validated
                          ? 'convertStatusValidated'
                          : 'convertStatusNotValidated',
                    ),
                    result.validated,
                  ),
                  if (result.bestEffort)
                    _statusChip(cs, tr('convertStatusBestEffort'), false),
                ],
              ),
              for (final output in result.outputs) _outputRow(cs, output),
              if (result.warnings.isNotEmpty) ...[
                Text(tr('convertWarnings'), style: theme.titleSmall),
                for (final warning in result.warnings)
                  Padding(
                    padding: const EdgeInsets.only(left: AppSpacings.sm),
                    child: Text(
                      '• ${_warningLabel(warning)}',
                      style: theme.bodySmall,
                    ),
                  ),
              ],
              if (result.lostParts.isNotEmpty) ...[
                Text(tr('convertLostParts'), style: theme.titleSmall),
                for (final part in result.lostParts)
                  Padding(
                    padding: const EdgeInsets.only(left: AppSpacings.sm),
                    child: Text(
                      '• ${_lostPartLabel(part)}',
                      style: theme.bodySmall,
                    ),
                  ),
              ],
              const SizedBox(height: AppSpacings.xs),
              Wrap(
                spacing: AppSpacings.sm,
                runSpacing: AppSpacings.sm,
                children: [
                  if (route.target == ConversionInstallTarget.androidInstaller)
                    FilledButton.icon(
                      key: const ValueKey('convertInstallButton'),
                      onPressed: _running || _installing
                          ? null
                          : () => _installOnAndroid(route),
                      icon: const Icon(Icons.install_mobile),
                      label: Text(tr('install')),
                    ),
                  if (route.target == ConversionInstallTarget.adbInstaller)
                    FilledButton.icon(
                      key: const ValueKey('convertInstallButton'),
                      onPressed: _running || _installing || !singleOutput
                          ? null
                          : () => _installViaAdb(route),
                      icon: const Icon(Icons.phone_android),
                      label: Text(tr('convertInstallViaAdb')),
                    ),
                  if (route.target == ConversionInstallTarget.saveAndShare)
                    FilledButton.icon(
                      key: const ValueKey('convertShareButton'),
                      onPressed: _installing
                          ? null
                          : () => _shareOutputs(route),
                      icon: const Icon(Icons.share_outlined),
                      label: Text(tr('share')),
                    ),
                  OutlinedButton.icon(
                    onPressed: _installing ? null : () => _revealOutput(route),
                    icon: const Icon(Icons.folder_open_outlined),
                    label: Text(tr('openContainingFolder')),
                  ),
                ],
              ),
              if (route.target == ConversionInstallTarget.adbInstaller &&
                  !singleOutput)
                Text(
                  tr('convertInstallSplitUnsupported'),
                  style: theme.bodySmall?.copyWith(color: cs.error),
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
    final missingTools = _missingTools();
    final ready = !_initializing && _initError == null && _engine != null;
    final canConvert =
        ready && !_running && !_installing && missingTools.isEmpty;
    final result = _result;
    return Scaffold(
      backgroundColor: cs.surface,
      body: CustomScrollView(
        slivers: <Widget>[
          CustomAppBar(title: tr(convertTitleKey)),
          SliverPadding(
            padding: AppPaddings.page,
            sliver: SliverToBoxAdapter(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppSpacings.lg,
                children: [
                  _noticeCard(cs),
                  if (_initializing)
                    const Padding(
                      padding: EdgeInsets.symmetric(vertical: 32),
                      child: Center(child: CircularProgressIndicator()),
                    ),
                  if (_initError != null) _errorCard(cs, _initError!),
                  if (!_initializing && _initError == null) ...[
                    if (missingTools.isNotEmpty)
                      _missingToolsCard(cs, missingTools),
                    _directionCard(cs),
                    _inputCard(cs),
                    _outputCard(cs),
                    if (_direction == ConversionDirection.aabToApk)
                      _signingCard(cs),
                    if (_formError != null) _errorCard(cs, _formError!),
                    FilledButton.icon(
                      key: const ValueKey('convertStartButton'),
                      onPressed: canConvert ? _convert : null,
                      icon: _running
                          ? const SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(strokeWidth: 2),
                            )
                          : const Icon(Icons.build),
                      label: Text(
                        _running ? tr('convertRunning') : tr('convertStart'),
                      ),
                    ),
                    if (_running && _progress != null) _progressCard(cs),
                    if (_errorText != null)
                      _errorCard(cs, _errorText!, detail: _errorDetail),
                    if (result != null) _resultSection(cs, result),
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

class _ImportKeystoreDialog extends StatefulWidget {
  const _ImportKeystoreDialog({
    required this.defaultAlias,
    required this.suggestedName,
  });

  final String defaultAlias;
  final String suggestedName;

  @override
  State<_ImportKeystoreDialog> createState() => _ImportKeystoreDialogState();
}

class _ImportKeystoreDialogState extends State<_ImportKeystoreDialog> {
  static final RegExp _aliasPattern = RegExp(r'^[A-Za-z0-9._-]{1,64}$');

  late final TextEditingController _aliasController;
  late final TextEditingController _displayNameController;
  String? _aliasError;

  @override
  void initState() {
    super.initState();
    _aliasController = TextEditingController(text: widget.defaultAlias);
    _displayNameController = TextEditingController(text: widget.suggestedName);
  }

  @override
  void dispose() {
    _aliasController.dispose();
    _displayNameController.dispose();
    super.dispose();
  }

  void _submit() {
    final alias = _aliasController.text.trim();
    if (!_aliasPattern.hasMatch(alias)) {
      setState(() {
        _aliasError = tr('convertKeystoreAliasInvalid');
      });
      return;
    }
    final displayName = _displayNameController.text.trim();
    Navigator.of(context).pop((
      alias: alias,
      displayName: displayName.isEmpty ? widget.suggestedName : displayName,
    ));
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('convertImportKeystore')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          TextField(
            controller: _aliasController,
            autofocus: true,
            decoration: InputDecoration(
              labelText: tr('convertKeystoreAlias'),
              helperText: tr('convertKeystoreAliasHelp'),
              errorText: _aliasError,
            ),
            onChanged: (_) {
              if (_aliasError != null) {
                setState(() {
                  _aliasError = null;
                });
              }
            },
            onSubmitted: (_) => _submit(),
          ),
          TextField(
            controller: _displayNameController,
            decoration: InputDecoration(
              labelText: tr('convertKeystoreDisplayName'),
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('cancel')),
        ),
        FilledButton(onPressed: _submit, child: Text(tr('import'))),
      ],
    );
  }
}

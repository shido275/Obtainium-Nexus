import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/downloads/download_engine.dart';
import 'package:obtainium/nexus/downloads/download_models.dart';
import 'package:obtainium/nexus/downloads/download_schedule.dart';
import 'package:obtainium/nexus/downloads/download_store.dart';
import 'package:obtainium/nexus/downloads/link_capture.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/nexus/platform/platform_services.dart';
import 'package:obtainium/providers/apps_provider.dart' show getAppStorageDir;
import 'package:path_provider/path_provider.dart';

class DownloadsPreferences {
  const DownloadsPreferences({
    this.settings = const DownloadSettings(),
    this.speedLimitBytesPerSecond,
    this.proxy = '',
    this.clipboardWatch = false,
  });

  final DownloadSettings settings;
  final int? speedLimitBytesPerSecond;
  final String proxy;
  final bool clipboardWatch;

  DownloadsPreferences copyWith({
    DownloadSettings? settings,
    Object? speedLimitBytesPerSecond = _keep,
    String? proxy,
    bool? clipboardWatch,
  }) {
    return DownloadsPreferences(
      settings: settings ?? this.settings,
      speedLimitBytesPerSecond: speedLimitBytesPerSecond == _keep
          ? this.speedLimitBytesPerSecond
          : speedLimitBytesPerSecond as int?,
      proxy: proxy ?? this.proxy,
      clipboardWatch: clipboardWatch ?? this.clipboardWatch,
    );
  }

  Map<String, dynamic> toJson() => {
    'version': 1,
    'settings': settings.toJson(),
    'speedLimitBytesPerSecond': speedLimitBytesPerSecond,
    'proxy': proxy,
    'clipboardWatch': clipboardWatch,
  };

  factory DownloadsPreferences.fromJson(Map<String, dynamic> json) {
    final rawLimit = json['speedLimitBytesPerSecond'];
    final parsedLimit = rawLimit is num ? rawLimit.toInt() : null;
    return DownloadsPreferences(
      settings: json['settings'] is Map
          ? DownloadSettings.fromJson(
              Map<String, dynamic>.from(json['settings'] as Map),
            )
          : const DownloadSettings(),
      speedLimitBytesPerSecond: parsedLimit != null && parsedLimit > 0
          ? parsedLimit
          : null,
      proxy: json['proxy'] as String? ?? '',
      clipboardWatch: json['clipboardWatch'] == true,
    );
  }
}

const _keep = Object();

enum DownloadBatchErrorKind { invalidUrl, unsupportedScheme, invalidDeepLink }

class DownloadBatchError {
  const DownloadBatchError({
    required this.lineNumber,
    required this.input,
    required this.kind,
    this.detail,
  });

  final int lineNumber;
  final String input;
  final DownloadBatchErrorKind kind;
  final String? detail;
}

class DownloadBatchResult {
  const DownloadBatchResult({required this.added, required this.errors});

  final List<DownloadTask> added;
  final List<DownloadBatchError> errors;
}

class DownloadsController extends ChangeNotifier {
  DownloadsController({
    DownloadStore? store,
    DownloadEngine? engine,
    String? downloadDirectory,
    this.storageDirectory,
    this.engineFactory,
  }) : _injectedStore = store,
       _injectedEngine = engine,
       _injectedDirectory = downloadDirectory;

  static DownloadsController? _instance;

  static DownloadsController get instance =>
      _instance ??= DownloadsController();

  static void resetInstanceForTest() {
    _instance = null;
  }

  final DownloadStore? _injectedStore;
  final DownloadEngine? _injectedEngine;
  final String? _injectedDirectory;
  final String? storageDirectory;
  final DownloadEngine Function(
    DownloadStore store,
    String directory,
    DownloadSettings settings,
  )?
  engineFactory;

  DownloadEngine? _engine;
  DownloadStore? _store;
  String? _downloadDirectory;
  File? _preferencesFile;
  DownloadsPreferences _preferences = const DownloadsPreferences();
  StreamSubscription<DownloadTask>? _updatesSubscription;
  StreamSubscription<String>? _removalsSubscription;
  Timer? _scheduleTimer;
  Future<void>? _initFuture;
  bool _initialized = false;
  String? _initError;
  bool _disposed = false;
  bool _reconfiguring = false;

  bool get isInitialized => _initialized;

  bool get isReconfiguring => _reconfiguring;

  String? get initError => _initError;

  DownloadEngine? get engine => _engine;

  String? get downloadDirectory => _downloadDirectory;

  DownloadsPreferences get preferences => _preferences;

  DownloadSettings get settings => _preferences.settings;

  int? get speedLimitBytesPerSecond => _preferences.speedLimitBytesPerSecond;

  String get proxy => _preferences.proxy;

  bool get clipboardWatch => _preferences.clipboardWatch;

  List<DownloadTask> get tasks => _engine?.tasks ?? const <DownloadTask>[];

  List<DownloadHistoryEntry> get history =>
      _engine?.history ?? const <DownloadHistoryEntry>[];

  bool get hasActiveTasks => tasks.any(
    (task) =>
        task.status == DownloadStatus.running ||
        task.status == DownloadStatus.queued ||
        task.status == DownloadStatus.paused ||
        task.status == DownloadStatus.scheduled,
  );

  Future<void> initialize() => _initFuture ??= _doInitialize();

  Future<void> retryInitialize() async {
    if (_initialized) return;
    _initFuture = null;
    _initError = null;
    _notify();
    await initialize();
  }

  Future<void> _doInitialize() async {
    try {
      Directory? storageDir;
      final storagePath = storageDirectory;
      if (storagePath != null) {
        storageDir = Directory(storagePath);
      } else if (_injectedStore == null && _injectedEngine == null) {
        storageDir = await getAppStorageDir();
      }
      if (storageDir != null) {
        try {
          if (!await storageDir.exists()) {
            await storageDir.create(recursive: true);
          }
          _preferencesFile = File(
            '${storageDir.path}${Platform.pathSeparator}nexus_downloads_preferences.json',
          );
          await _loadPreferences();
        } catch (e, stack) {
          AppLogger.warn(
            'Could not load download preferences',
            error: e,
            stackTrace: stack,
          );
        }
      }

      final downloadDirectory =
          _injectedDirectory ?? await _resolveDefaultDownloadDirectory();
      await Directory(downloadDirectory).create(recursive: true);
      _downloadDirectory = downloadDirectory;

      final injected = _injectedEngine;
      if (injected != null && _preferencesFile == null) {
        _preferences = _preferences.copyWith(
          settings: DownloadSettings(
            autoStartOnBoot: _preferences.settings.autoStartOnBoot,
            silentMode: _preferences.settings.silentMode,
            maxConcurrent: injected.config.maxConcurrent,
            defaultSegments: injected.config.defaultSegments,
            schedule: injected.config.schedule,
          ),
        );
      }

      final store =
          _injectedStore ??
          injected?.store ??
          JsonFileDownloadStore(
            '${(storageDir ?? Directory(downloadDirectory)).path}${Platform.pathSeparator}nexus_downloads_state.json',
          );
      _store = store;

      final engine =
          injected ??
          engineFactory?.call(store, downloadDirectory, settings) ??
          _buildEngine(store, downloadDirectory, settings);
      _engine = engine;
      await engine.initialize();
      _subscribe(engine);
      _configureScheduleTimer();
      _initialized = true;
      _initError = null;
      _notify();
    } catch (e, stack) {
      _initialized = false;
      _initError = e.toString();
      AppLogger.error(
        e,
        stackTrace: stack,
        message: 'Failed to initialize download manager',
      );
      _notify();
    }
  }

  DownloadEngine _buildEngine(
    DownloadStore store,
    String directory,
    DownloadSettings settings,
  ) {
    return DownloadEngine(
      store: store,
      defaultDirectory: directory,
      config: DownloadEngineConfig(
        maxConcurrent: settings.maxConcurrent,
        defaultSegments: settings.defaultSegments,
        schedule: settings.schedule,
      ),
    );
  }

  Future<String> _resolveDefaultDownloadDirectory() async {
    Directory base;
    try {
      base =
          await getDownloadsDirectory() ??
          await getApplicationDocumentsDirectory();
    } catch (_) {
      base = await getApplicationDocumentsDirectory();
    }
    return '${base.path}${Platform.pathSeparator}Obtainium Nexus';
  }

  Future<void> _loadPreferences() async {
    final file = _preferencesFile;
    if (file == null) return;
    if (!await file.exists()) return;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        _preferences = DownloadsPreferences.fromJson(
          Map<String, dynamic>.from(decoded),
        );
      }
    } catch (e, stack) {
      AppLogger.warn(
        'Could not read download preferences',
        error: e,
        stackTrace: stack,
      );
    }
  }

  Future<void> _savePreferences() async {
    final file = _preferencesFile;
    if (file == null) return;
    try {
      await file.parent.create(recursive: true);
      final temp = File(
        '${file.path}.tmp-${DateTime.now().microsecondsSinceEpoch}',
      );
      await temp.writeAsString(jsonEncode(_preferences.toJson()), flush: true);
      if (await file.exists()) await file.delete();
      await temp.rename(file.path);
    } catch (e, stack) {
      AppLogger.warn(
        'Could not save download preferences',
        error: e,
        stackTrace: stack,
      );
    }
  }

  void _subscribe(DownloadEngine engine) {
    _updatesSubscription = engine.updates.listen((_) => _notify());
    _removalsSubscription = engine.removedTaskIds.listen((_) => _notify());
  }

  Future<void> _cancelSubscriptions() async {
    await _updatesSubscription?.cancel();
    await _removalsSubscription?.cancel();
    _updatesSubscription = null;
    _removalsSubscription = null;
  }

  void _configureScheduleTimer() {
    _scheduleTimer?.cancel();
    _scheduleTimer = null;
    if (_disposed) return;
    if (!settings.schedule.enabled) return;
    _scheduleTimer = Timer.periodic(const Duration(minutes: 1), (_) {
      final engine = _engine;
      if (engine != null && settings.schedule.enabled) {
        unawaited(engine.applySchedule());
      }
    });
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  DownloadEngine _requireEngine() {
    final engine = _engine;
    if (engine == null || !_initialized) {
      throw const DownloadException('Download manager is not initialized');
    }
    return engine;
  }

  DownloadRequest _requestForLink(
    CapturedDownloadLink link, {
    DownloadPriority priority = DownloadPriority.normal,
    String? fileName,
    String? sha256,
    Map<String, String> headers = const {},
  }) {
    final proxyValue = proxy.trim();
    return DownloadRequest(
      url: link.url,
      fileName: fileName ?? link.fileName,
      headers: headers,
      sha256: sha256,
      priority: priority,
      speedLimitBytesPerSecond: _preferences.speedLimitBytesPerSecond,
      proxy: proxyValue.isEmpty ? null : proxyValue,
    );
  }

  Future<DownloadTask> addLink(
    String rawUrl, {
    String? fileName,
    DownloadPriority priority = DownloadPriority.normal,
    String? sha256,
    Map<String, String> headers = const {},
  }) async {
    final engine = _requireEngine();
    final uri = parseDownloadAddress(rawUrl);
    final name = fileName?.trim();
    final request = DownloadRequest(
      url: uri.toString(),
      fileName: name == null || name.isEmpty ? null : name,
      headers: headers,
      sha256: sha256,
      priority: priority,
      speedLimitBytesPerSecond: _preferences.speedLimitBytesPerSecond,
      proxy: proxy.trim().isEmpty ? null : proxy.trim(),
    );
    return engine.enqueue(request);
  }

  Future<List<DownloadTask>> addFromText(
    String? text, {
    CaptureSource source = CaptureSource.clipboard,
  }) async {
    final engine = _requireEngine();
    final links = DownloadLinkCapture.parseClipboardText(text, source: source);
    final added = <DownloadTask>[];
    for (final link in links) {
      added.add(await engine.enqueue(_requestForLink(link)));
    }
    return added;
  }

  Future<List<DownloadTask>> addFromClipboard() async {
    final data = await Clipboard.getData(Clipboard.kTextPlain);
    return addFromText(data?.text, source: CaptureSource.clipboard);
  }

  Future<DownloadBatchResult> addBatchList(String text) async {
    final engine = _requireEngine();
    final added = <DownloadTask>[];
    final errors = <DownloadBatchError>[];
    final seen = <String>{};
    final lines = text.split(RegExp(r'\r\n|\r|\n'));
    for (var i = 0; i < lines.length; i++) {
      final line = lines[i].trim();
      if (line.isEmpty || line.startsWith('#')) continue;
      final parsed = Uri.tryParse(line);
      if (parsed == null) {
        errors.add(
          DownloadBatchError(
            lineNumber: i + 1,
            input: line,
            kind: DownloadBatchErrorKind.invalidUrl,
          ),
        );
        continue;
      }
      List<CapturedDownloadLink> links;
      if (isDownloadDeepLink(parsed)) {
        try {
          links = [
            for (final link in DownloadLinkCapture.parseDeepLink(parsed))
              CapturedDownloadLink(
                uri: link.uri,
                source: CaptureSource.batchList,
                fileName: link.fileName,
              ),
          ];
        } on FormatException catch (e) {
          errors.add(
            DownloadBatchError(
              lineNumber: i + 1,
              input: line,
              kind: DownloadBatchErrorKind.invalidDeepLink,
              detail: e.message,
            ),
          );
          continue;
        }
      } else if (!parsed.hasScheme) {
        errors.add(
          DownloadBatchError(
            lineNumber: i + 1,
            input: line,
            kind: DownloadBatchErrorKind.invalidUrl,
          ),
        );
        continue;
      } else if (!isSupportedDownloadScheme(parsed.scheme) ||
          parsed.host.isEmpty) {
        errors.add(
          DownloadBatchError(
            lineNumber: i + 1,
            input: line,
            kind: DownloadBatchErrorKind.unsupportedScheme,
          ),
        );
        continue;
      } else {
        links = [
          CapturedDownloadLink(uri: parsed, source: CaptureSource.batchList),
        ];
      }
      for (final link in links) {
        if (!seen.add(link.url)) continue;
        try {
          added.add(await engine.enqueue(_requestForLink(link)));
        } catch (e) {
          errors.add(
            DownloadBatchError(
              lineNumber: i + 1,
              input: line,
              kind: DownloadBatchErrorKind.invalidUrl,
              detail: e.toString(),
            ),
          );
        }
      }
    }
    return DownloadBatchResult(added: added, errors: errors);
  }

  Future<void> updateSettings(DownloadSettings newSettings) async {
    _requireEngine();
    _preferences = _preferences.copyWith(settings: newSettings);
    await _savePreferences();
    await _reconfigure();
  }

  Future<void> updateSpeedLimit(int? bytesPerSecond) async {
    if (bytesPerSecond != null && bytesPerSecond <= 0) {
      throw ArgumentError('Speed limit must be positive');
    }
    _preferences = _preferences.copyWith(
      speedLimitBytesPerSecond: bytesPerSecond,
    );
    await _savePreferences();
    _notify();
  }

  Future<void> updateProxy(String value) async {
    final trimmed = value.trim();
    if (trimmed.isNotEmpty) proxySettingFor(trimmed);
    _preferences = _preferences.copyWith(proxy: trimmed);
    await _savePreferences();
    _notify();
  }

  Future<void> updateClipboardWatch(bool enabled) async {
    _preferences = _preferences.copyWith(clipboardWatch: enabled);
    await _savePreferences();
    _notify();
  }

  Future<void> _reconfigure() async {
    final old = _engine;
    if (old == null || _reconfiguring || _disposed) return;
    final store = _store ?? old.store;
    final directory = _downloadDirectory;
    if (directory == null) return;
    _reconfiguring = true;
    _notify();
    try {
      await _cancelSubscriptions();
      await old.dispose();
      final engine =
          engineFactory?.call(store, directory, settings) ??
          _buildEngine(store, directory, settings);
      await engine.initialize();
      if (_disposed) {
        await engine.dispose();
        return;
      }
      _engine = engine;
      _subscribe(engine);
      _configureScheduleTimer();
    } catch (e, stack) {
      AppLogger.error(
        e,
        stackTrace: stack,
        message: 'Failed to apply download settings',
      );
      rethrow;
    } finally {
      _reconfiguring = false;
      _notify();
    }
  }

  Future<void> pause(String id) async {
    await _requireEngine().pause(id);
  }

  Future<void> resume(String id) async {
    await _requireEngine().resume(id);
  }

  Future<void> retry(String id) async {
    await _requireEngine().retry(id);
  }

  Future<void> cancel(String id) async {
    await _requireEngine().cancel(id);
  }

  Future<void> remove(String id) async {
    await _requireEngine().remove(id);
  }

  Future<void> clearFinished() async {
    await _requireEngine().clearFinished();
  }

  Future<void> clearHistory() async {
    await _requireEngine().clearHistory();
  }

  Future<void> applySchedule() async {
    await _requireEngine().applySchedule();
  }

  Future<bool> openContainingFolder([DownloadTask? task]) async {
    final target = task?.destinationPath;
    if (target != null && target.isNotEmpty) {
      try {
        final type = FileSystemEntity.typeSync(target);
        if (type != FileSystemEntityType.notFound) {
          return await PlatformServices.systemIntegration.revealInFolder(
            target,
          );
        }
      } catch (e) {
        AppLogger.warn('Could not reveal download in folder: $e');
      }
    }
    final directory = _downloadDirectory;
    if (directory == null) return false;
    try {
      if (NexusPlatform.isWindows) {
        final result = await Process.run('explorer.exe', [directory]);
        return result.exitCode == 0;
      }
      if (NexusPlatform.isMacOS) {
        final result = await Process.run('open', [directory]);
        return result.exitCode == 0;
      }
      if (NexusPlatform.isLinux) {
        final result = await Process.run('xdg-open', [directory]);
        return result.exitCode == 0;
      }
    } catch (e) {
      AppLogger.warn('Could not open download folder: $e');
    }
    return false;
  }

  Future<void> shutdown() async {
    if (_disposed) return;
    _disposed = true;
    _scheduleTimer?.cancel();
    _scheduleTimer = null;
    await _cancelSubscriptions();
    await _engine?.dispose();
    _engine = null;
  }

  @override
  void dispose() {
    if (!_disposed) {
      _disposed = true;
      _scheduleTimer?.cancel();
      _scheduleTimer = null;
      unawaited(_updatesSubscription?.cancel() ?? Future.value());
      unawaited(_removalsSubscription?.cancel() ?? Future.value());
      unawaited(_engine?.dispose() ?? Future.value());
    }
    super.dispose();
  }
}

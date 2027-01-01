import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:android_package_manager/android_package_manager.dart'
    hide LaunchMode;
import 'package:file_picker/file_picker.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:fluttertoast/fluttertoast.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/installers/installer.dart';
import 'package:obtainium/nexus/platform/contracts.dart';
import 'package:obtainium/nexus/platform/desktop_background_scheduler.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/providers/notifications_provider.dart';
import 'package:obtainium/utils/native_features.dart';
import 'package:path_provider/path_provider.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:share_plus/share_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:workmanager/workmanager.dart';

const String nexusWorkManagerTaskName = 'obtainiumBgUpdateCheck';

class AndroidInstalledAppInventory implements InstalledAppInventory {
  AndroidInstalledAppInventory({AndroidPackageManager? manager})
    : _manager = manager ?? AndroidPackageManager();

  final AndroidPackageManager _manager;
  static final PackageInfoFlags _flags = PackageInfoFlags({
    PMFlag.getSigningCertificates,
  });

  InstalledAppRecord _toRecord(PackageInfo info) => InstalledAppRecord(
    packageName: info.packageName ?? '',
    versionName: info.versionName,
    versionCode: info.versionCode,
  );

  @override
  Future<List<InstalledAppRecord>> listInstalled() async {
    final packages = await _manager.getInstalledPackages(flags: _flags) ?? [];
    return packages
        .where((p) => p.packageName != null)
        .map(_toRecord)
        .toList(growable: false);
  }

  @override
  Future<InstalledAppRecord?> lookup(String packageName) async {
    try {
      final info = await _manager.getPackageInfo(
        packageName: packageName,
        flags: _flags,
      );
      return info == null ? null : _toRecord(info);
    } catch (_) {
      return null;
    }
  }
}

class AndroidInstallerAdapter implements NexusInstaller {
  AndroidInstallerAdapter(this.delegate);

  final Installer delegate;

  @override
  bool get supported => true;

  @override
  bool get canInstallSilently => true;

  @override
  Future<bool> installFiles(
    List<String> paths, {
    required String appId,
    Map<String, dynamic> options = const {},
  }) async {
    final result = await delegate.installApk(
      paths,
      appId: appId,
      installOptions: options,
    );
    if (result.isError) {
      throw InstallError(result.errorCode ?? -1);
    }
    return result.isSuccess;
  }

  @override
  Future<void> uninstall(String appId) async {
    throw UnsupportedError('Uninstall is handled by the Android UI flow.');
  }
}

class AndroidNotificationsAdapter implements NexusNotifications {
  AndroidNotificationsAdapter(this.provider);

  final NotificationsProvider provider;

  @override
  Future<bool> initialize() async {
    await provider.initialize();
    return provider.isInitialized;
  }

  Importance _importance(String value) {
    return switch (value) {
      'min' => Importance.min,
      'low' => Importance.low,
      'high' => Importance.high,
      'max' => Importance.max,
      'none' => Importance.none,
      _ => Importance.defaultImportance,
    };
  }

  @override
  Future<void> show(NexusNotificationPayload payload) {
    return provider.notifyRaw(
      payload.id,
      payload.title,
      payload.message,
      payload.channelId,
      payload.channelName,
      payload.channelDescription,
      _importance(payload.importance),
      onlyAlertOnce: payload.onlyAlertOnce,
      progPercent: payload.progress,
      payload: payload.payload,
    );
  }

  @override
  Future<void> cancel(int id) => provider.cancel(id);
}

class AndroidBackgroundScheduler implements NexusBackgroundScheduler {
  AndroidBackgroundScheduler(this.dispatcher);

  final Function dispatcher;
  bool _initialized = false;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    await Workmanager().initialize(dispatcher);
    _initialized = true;
  }

  @override
  Future<void> syncPeriodic({required bool enabled}) async {
    if (!enabled) {
      await Workmanager().cancelByUniqueName(nexusWorkManagerTaskName);
      return;
    }
    await Workmanager().registerPeriodicTask(
      nexusWorkManagerTaskName,
      nexusWorkManagerTaskName,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(
        networkType: NetworkType.connected,
        requiresBatteryNotLow: false,
        requiresDeviceIdle: false,
        requiresStorageNotLow: false,
      ),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    );
  }

  @override
  Future<void> scheduleOneOff({
    required String uniqueName,
    required Duration delay,
    Map<String, dynamic> inputData = const {},
    bool unmetered = false,
    bool requiresCharging = false,
  }) {
    return Workmanager().registerOneOffTask(
      uniqueName,
      uniqueName,
      initialDelay: delay,
      constraints: Constraints(
        networkType: unmetered ? NetworkType.unmetered : NetworkType.connected,
        requiresCharging: requiresCharging,
        requiresBatteryNotLow: false,
        requiresDeviceIdle: false,
        requiresStorageNotLow: false,
      ),
      inputData: inputData,
    );
  }

  @override
  Future<void> cancelOneOff(String uniqueName) {
    return Workmanager().cancelByUniqueName(uniqueName);
  }
}

class _SchedulerAdapter implements NexusBackgroundScheduler {
  _SchedulerAdapter({DesktopBackgroundScheduler? scheduler})
    : _scheduler = scheduler ?? DesktopBackgroundSchedulerIO();

  final DesktopBackgroundScheduler _scheduler;

  @override
  Future<void> initialize() async {}

  @override
  Future<void> syncPeriodic({required bool enabled}) async {
    await runDesktopSchedulerSafely(
      () => _scheduler.syncPeriodic(enabled: enabled),
    );
  }

  @override
  Future<void> scheduleOneOff({
    required String uniqueName,
    required Duration delay,
    Map<String, dynamic> inputData = const {},
    bool unmetered = false,
    bool requiresCharging = false,
  }) async {
    await runDesktopSchedulerSafely(
      () => _scheduler.scheduleOneOff(uniqueName: uniqueName, delay: delay),
    );
  }

  @override
  Future<void> cancelOneOff(String uniqueName) async {
    await runDesktopSchedulerSafely(() => _scheduler.cancelOneOff(uniqueName));
  }
}

class WorkManagerIosScheduler implements NexusBackgroundScheduler {
  WorkManagerIosScheduler(this.dispatcher);

  final Function dispatcher;
  bool _initialized = false;

  @override
  Future<void> initialize() async {
    if (_initialized) return;
    await Workmanager().initialize(dispatcher);
    _initialized = true;
  }

  @override
  Future<void> syncPeriodic({required bool enabled}) async {
    if (!enabled) {
      await Workmanager().cancelByUniqueName(nexusWorkManagerTaskName);
      return;
    }
    await Workmanager().registerPeriodicTask(
      nexusWorkManagerTaskName,
      nexusWorkManagerTaskName,
      frequency: const Duration(minutes: 15),
      constraints: Constraints(networkType: NetworkType.connected),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update,
    );
  }

  @override
  Future<void> scheduleOneOff({
    required String uniqueName,
    required Duration delay,
    Map<String, dynamic> inputData = const {},
    bool unmetered = false,
    bool requiresCharging = false,
  }) {
    return Workmanager().registerOneOffTask(
      uniqueName,
      uniqueName,
      initialDelay: delay,
      constraints: Constraints(
        networkType: unmetered ? NetworkType.unmetered : NetworkType.connected,
        requiresCharging: requiresCharging,
      ),
      inputData: inputData,
    );
  }

  @override
  Future<void> cancelOneOff(String uniqueName) {
    return Workmanager().cancelByUniqueName(uniqueName);
  }
}

class DefaultFileAccess implements NexusFileAccess {
  @override
  Future<Directory> appDataDirectory() async {
    if (NexusPlatform.isAndroid) {
      try {
        final ext = await getExternalStorageDirectory();
        if (ext != null) return ext;
      } catch (_) {}
      return getApplicationDocumentsDirectory();
    }
    return getApplicationSupportDirectory();
  }

  @override
  Future<Directory> cacheDirectory() => getApplicationCacheDirectory();

  @override
  Future<String?> defaultExportDirectory() async {
    Directory base;
    if (NexusPlatform.isIOS) {
      base = await getApplicationDocumentsDirectory();
    } else {
      base =
          await getDownloadsDirectory() ??
          await getApplicationDocumentsDirectory();
    }
    final directory = Directory(
      '${base.path}${Platform.pathSeparator}'
      '${NexusPlatform.isIOS ? 'Exports' : 'Obtainium Nexus'}',
    );
    await directory.create(recursive: true);
    return directory.path;
  }

  @override
  Future<String?> pickExportDirectory() async {
    if (!NexusPlatform.isDesktop) return null;
    final current = await defaultExportDirectory();
    return FilePicker.getDirectoryPath(initialDirectory: current);
  }

  @override
  Future<String?> pickImportFile() async {
    final picked = await FilePicker.pickFile();
    return picked?.path;
  }

  @override
  Future<Uint8List?> readFile(String path) async {
    final file = File(path);
    if (!await file.exists()) return null;
    return file.readAsBytes();
  }

  @override
  Future<void> writeFile(String directory, String name, List<int> bytes) async {
    final dir = Directory(directory);
    await dir.create(recursive: true);
    await File('${dir.path}${Platform.pathSeparator}$name').writeAsBytes(bytes);
  }

  @override
  Future<void> deleteFiles(
    String directory,
    bool Function(String name) test,
  ) async {
    final dir = Directory(directory);
    if (!await dir.exists()) return;
    await for (final entity in dir.list()) {
      if (entity is File && test(entity.uri.pathSegments.last)) {
        await entity.delete();
      }
    }
  }
}

class AndroidFileAccess extends DefaultFileAccess {
  @override
  Future<Directory> appDataDirectory() async {
    try {
      final ext = await getExternalStorageDirectory();
      if (ext != null) return ext;
    } catch (_) {}
    return getApplicationDocumentsDirectory();
  }

  @override
  Future<String?> defaultExportDirectory() async => null;

  @override
  Future<String?> pickExportDirectory() async => null;
}

class PrefsSecretStore implements NexusSecretStore {
  static const prefix = 'nexus_secret_';

  @override
  Future<String?> read(String key) async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('$prefix$key');
  }

  @override
  Future<void> write(String key, String value) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('$prefix$key', value);
  }

  @override
  Future<void> delete(String key) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove('$prefix$key');
  }
}

class FileSecretStore implements NexusSecretStore {
  FileSecretStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directoryProvider;

  Future<File> _file() async {
    final dir = await _directoryProvider();
    await dir.create(recursive: true);
    return File('${dir.path}${Platform.pathSeparator}nexus_secrets.json');
  }

  Future<Map<String, String>> _readAll() async {
    final file = await _file();
    if (!await file.exists()) return {};
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is Map) {
        return decoded.map((k, v) => MapEntry(k.toString(), v.toString()));
      }
    } catch (e) {
      AppLogger.warn('Could not parse stored secrets: $e');
    }
    return {};
  }

  Future<void> _writeAll(Map<String, String> values) async {
    final file = await _file();
    await file.writeAsString(jsonEncode(values), flush: true);
    if (!Platform.isWindows) {
      try {
        await Process.run('chmod', ['600', file.path]);
      } catch (_) {}
    }
  }

  @override
  Future<String?> read(String key) async => (await _readAll())[key];

  @override
  Future<void> write(String key, String value) async {
    final values = await _readAll();
    values[key] = value;
    await _writeAll(values);
  }

  @override
  Future<void> delete(String key) async {
    final values = await _readAll();
    if (values.remove(key) != null) await _writeAll(values);
  }
}

class DefaultSystemIntegration implements NexusSystemIntegration {
  @override
  Future<bool> openUrl(Uri uri) =>
      launchUrl(uri, mode: LaunchMode.externalApplication);

  @override
  Future<void> shareText(String text, {String? subject}) async {
    await SharePlus.instance.share(ShareParams(text: text, subject: subject));
  }

  @override
  Future<void> shareFiles(List<String> paths, {String? subject}) async {
    await SharePlus.instance.share(
      ShareParams(files: paths.map(XFile.new).toList(), subject: subject),
    );
  }

  @override
  Future<bool> requestNotificationPermission() async {
    if (NexusPlatform.isAndroid) {
      final status = await Permission.notification.request();
      return status.isGranted;
    }
    return true;
  }

  @override
  Future<void> loadSystemFont() async {
    if (NexusPlatform.isAndroid) {
      await NativeFeatures.loadSystemFont();
    }
  }

  @override
  Future<void> showToast(String message) async {
    if (NexusPlatform.isAndroid) {
      await Fluttertoast.showToast(
        msg: message,
        toastLength: Toast.LENGTH_LONG,
      );
    } else {
      AppLogger.info(message);
    }
  }

  @override
  Future<bool> revealInFolder(String path) async {
    if (NexusPlatform.isIOS) return false;
    final dir = File(path).parent.path;
    if (Platform.isWindows) {
      final result = await Process.run('explorer.exe', ['/select,', path]);
      return result.exitCode == 0;
    }
    if (Platform.isMacOS) {
      final result = await Process.run('open', ['-R', path]);
      return result.exitCode == 0;
    }
    final result = await Process.run('xdg-open', [dir]);
    return result.exitCode == 0;
  }
}

class PlatformServices {
  PlatformServices._();

  static DefaultFileAccess? _fileAccess;
  static NexusSecretStore? _secrets;
  static NexusSystemIntegration? _system;
  static NexusBackgroundScheduler? _background;
  static Function? _workManagerDispatcher;

  static void configureWorkManagerDispatcher(Function dispatcher) {
    _workManagerDispatcher = dispatcher;
  }

  static NexusFileAccess get fileAccess {
    if (NexusPlatform.isAndroid) {
      return _fileAccess ??= AndroidFileAccess();
    }
    return _fileAccess ??= DefaultFileAccess();
  }

  static NexusSecretStore get secretStore {
    if (NexusPlatform.isAndroid) {
      return _secrets ??= PrefsSecretStore();
    }
    return _secrets ??= FileSecretStore(
      directoryProvider: () => fileAccess.appDataDirectory(),
    );
  }

  static NexusSystemIntegration get systemIntegration =>
      _system ??= DefaultSystemIntegration();

  static NexusBackgroundScheduler get backgroundScheduler {
    final existing = _background;
    if (existing != null) return existing;
    if (NexusPlatform.isAndroid) {
      return _background = AndroidBackgroundScheduler(
        _workManagerDispatcher ?? _emptyDispatcher,
      );
    }
    if (NexusPlatform.isIOS) {
      return _background = WorkManagerIosScheduler(
        _workManagerDispatcher ?? _emptyDispatcher,
      );
    }
    return _background = _SchedulerAdapter();
  }

  static void _emptyDispatcher() {}

  static void resetForTests() {
    _fileAccess = null;
    _secrets = null;
    _system = null;
    _background = null;
  }
}

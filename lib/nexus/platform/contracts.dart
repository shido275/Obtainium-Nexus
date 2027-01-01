import 'dart:io';
import 'dart:typed_data';

class InstalledAppRecord {
  const InstalledAppRecord({
    required this.packageName,
    this.versionName,
    this.versionCode,
    this.label,
    this.installerPackage,
    this.enabled = true,
  });

  final String packageName;
  final String? versionName;
  final int? versionCode;
  final String? label;
  final String? installerPackage;
  final bool enabled;
}

abstract class InstalledAppInventory {
  Future<List<InstalledAppRecord>> listInstalled();
  Future<InstalledAppRecord?> lookup(String packageName);
}

abstract class NexusInstaller {
  bool get supported;
  bool get canInstallSilently;
  Future<bool> installFiles(
    List<String> paths, {
    required String appId,
    Map<String, dynamic> options = const {},
  });
  Future<void> uninstall(String appId);
}

class NexusNotificationPayload {
  const NexusNotificationPayload({
    required this.id,
    required this.title,
    required this.message,
    this.channelId = 'obtainium',
    this.channelName = 'Obtainium Nexus',
    this.channelDescription = 'Obtainium Nexus notifications',
    this.importance = 'default',
    this.onlyAlertOnce = false,
    this.progress,
    this.payload,
  });

  final int id;
  final String title;
  final String message;
  final String channelId;
  final String channelName;
  final String channelDescription;
  final String importance;
  final bool onlyAlertOnce;
  final int? progress;
  final String? payload;
}

abstract class NexusNotifications {
  Future<bool> initialize();
  Future<void> show(NexusNotificationPayload payload);
  Future<void> cancel(int id);
}

abstract class NexusBackgroundScheduler {
  Future<void> initialize();
  Future<void> syncPeriodic({required bool enabled});
  Future<void> scheduleOneOff({
    required String uniqueName,
    required Duration delay,
    Map<String, dynamic> inputData = const {},
    bool unmetered = false,
    bool requiresCharging = false,
  });
  Future<void> cancelOneOff(String uniqueName);
}

abstract class NexusFileAccess {
  Future<Directory> appDataDirectory();
  Future<Directory> cacheDirectory();
  Future<String?> defaultExportDirectory();
  Future<String?> pickExportDirectory();
  Future<String?> pickImportFile();
  Future<Uint8List?> readFile(String path);
  Future<void> writeFile(String directory, String name, List<int> bytes);
  Future<void> deleteFiles(String directory, bool Function(String name) test);
}

abstract class NexusSecretStore {
  Future<String?> read(String key);
  Future<void> write(String key, String value);
  Future<void> delete(String key);
}

abstract class NexusSystemIntegration {
  Future<bool> openUrl(Uri uri);
  Future<void> shareText(String text, {String? subject});
  Future<void> shareFiles(List<String> paths, {String? subject});
  Future<bool> requestNotificationPermission();
  Future<void> loadSystemFont();
  Future<void> showToast(String message);
  Future<bool> revealInFolder(String path);
}

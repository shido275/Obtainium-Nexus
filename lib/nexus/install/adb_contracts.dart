import 'package:obtainium/nexus/install/adb_installer.dart';
import 'package:obtainium/nexus/platform/contracts.dart';

class AdbInstalledAppInventory implements InstalledAppInventory {
  AdbInstalledAppInventory({AdbInstaller? installer})
    : _installer = installer ?? AdbInstaller();

  final AdbInstaller _installer;

  @override
  Future<List<InstalledAppRecord>> listInstalled() async {
    final apps = await _installer.listInstalledApps();
    return apps
        .map(
          (app) => InstalledAppRecord(
            packageName: app.id,
            versionName: app.versionName,
            versionCode: app.versionCode,
            label: app.label,
          ),
        )
        .toList(growable: false);
  }

  @override
  Future<InstalledAppRecord?> lookup(String packageName) async {
    for (final app in await listInstalled()) {
      if (app.packageName == packageName) return app;
    }
    return null;
  }
}

class AdbInstallerAdapter implements NexusInstaller {
  AdbInstallerAdapter({AdbInstaller? installer})
    : _installer = installer ?? AdbInstaller();

  final AdbInstaller _installer;

  @override
  bool get supported => true;

  @override
  bool get canInstallSilently => false;

  @override
  Future<bool> installFiles(
    List<String> paths, {
    required String appId,
    Map<String, dynamic> options = const {},
  }) async {
    if (paths.length != 1) return false;
    final result = await _installer.installApk(
      paths.single,
      serial: options['serial'] as String?,
      reinstall: options['reinstall'] != false,
      installerPackage: options['installerPackage'] as String?,
      allowDowngrade: options['allowDowngrade'] == true,
    );
    return result.success;
  }

  @override
  Future<void> uninstall(String appId) async {
    final result = await _installer.uninstall(appId);
    if (!result.success) {
      throw StateError(
        result.error.isNotEmpty ? result.error : 'ADB uninstall failed',
      );
    }
  }
}

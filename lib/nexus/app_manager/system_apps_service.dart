import 'package:obtainium/nexus/app_manager/app_manager_common.dart';
import 'package:obtainium/nexus/app_manager/macos_actions.dart';
import 'package:obtainium/nexus/app_manager/macos_inventory.dart';
import 'package:obtainium/nexus/app_manager/system_app.dart';
import 'package:obtainium/nexus/app_manager/windows_actions.dart';
import 'package:obtainium/nexus/app_manager/windows_inventory.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';

bool isSystemAppsSupportedOs(NexusOs os) =>
    os == NexusOs.windows || os == NexusOs.macos;

class SystemAppsUpdate {
  final String id;
  final String name;
  final String? installedVersion;
  final String? availableVersion;
  final DesktopUpdateSource source;
  final Object? delegate;

  const SystemAppsUpdate({
    required this.id,
    required this.name,
    this.installedVersion,
    this.availableVersion,
    required this.source,
    this.delegate,
  });
}

class SystemInstallPreview {
  final String filePath;
  final bool quarantineDetected;
  final String? quarantineValue;

  const SystemInstallPreview({
    required this.filePath,
    this.quarantineDetected = false,
    this.quarantineValue,
  });
}

abstract class SystemAppsService {
  Future<List<SystemApp>> listInstalledApps();
  Future<List<SystemAppsUpdate>> checkUpdates();
  Future<void> launch(SystemApp app);
  AppManagerPlan planUninstall(SystemApp app);
  Future<void> uninstall(SystemApp app, {required bool confirmed});
  Future<void> trashLeftovers(List<String> paths, {required bool confirmed});
  Future<void> updateAll(
    List<SystemAppsUpdate> updates, {
    required bool confirmed,
  });
  Future<SystemInstallPreview> previewInstall(String filePath);
  Future<void> installFile(
    String filePath, {
    required bool confirmed,
    bool acknowledgeQuarantine = false,
    bool removeQuarantineAttribute = false,
  });
  Future<void> installWinget(String wingetId, {required bool confirmed});
  PortableFolderInfo inspectPortableFolder(String folderPath);
}

SystemAppsService? createSystemAppsService(
  NexusOs os, {
  AppManagerProcessRunner? runner,
}) {
  switch (os) {
    case NexusOs.windows:
      return _WindowsSystemAppsService(WindowsAppManager(runner: runner));
    case NexusOs.macos:
      final effectiveRunner = runner ?? defaultAppManagerProcessRunner;
      final inventory = MacOsInventoryReader(runner: effectiveRunner);
      final manager = MacOsAppManager(
        runner: effectiveRunner,
        inventory: inventory,
      );
      return _MacSystemAppsService(manager: manager, inventory: inventory);
    case NexusOs.android:
    case NexusOs.ios:
    case NexusOs.linux:
      return null;
  }
}

class _WindowsSystemAppsService implements SystemAppsService {
  _WindowsSystemAppsService(this.manager);

  final WindowsAppManager manager;

  @override
  Future<List<SystemApp>> listInstalledApps() => manager.listInstalledApps();

  @override
  Future<List<SystemAppsUpdate>> checkUpdates() async {
    final raw = await manager.checkUpdates();
    return [
      for (final update in raw)
        SystemAppsUpdate(
          id: update.id,
          name: update.name,
          installedVersion: update.installedVersion,
          availableVersion: update.availableVersion,
          source: DesktopUpdateSource.winget,
          delegate: update,
        ),
    ];
  }

  @override
  Future<void> launch(SystemApp app) async {
    await manager.launch(app);
  }

  @override
  AppManagerPlan planUninstall(SystemApp app) => manager.planUninstall(app);

  @override
  Future<void> uninstall(SystemApp app, {required bool confirmed}) async {
    await manager.uninstall(app, confirmed: confirmed);
  }

  @override
  Future<void> trashLeftovers(
    List<String> paths, {
    required bool confirmed,
  }) async {
    if (paths.isEmpty) return;
    throw const AppManagerException(
      code: AppManagerErrorCode.unsupportedAction,
      message: 'Leftover removal is only available on macOS.',
    );
  }

  @override
  Future<void> updateAll(
    List<SystemAppsUpdate> updates, {
    required bool confirmed,
  }) async {
    final items = updates
        .map((update) => update.delegate)
        .whereType<WingetUpdateInfo>()
        .toList();
    await manager.batchUpdate(items, confirmed: confirmed);
  }

  @override
  Future<SystemInstallPreview> previewInstall(String filePath) async {
    return SystemInstallPreview(filePath: filePath);
  }

  @override
  Future<void> installFile(
    String filePath, {
    required bool confirmed,
    bool acknowledgeQuarantine = false,
    bool removeQuarantineAttribute = false,
  }) async {
    await manager.installFromFile(filePath, confirmed: confirmed);
  }

  @override
  Future<void> installWinget(String wingetId, {required bool confirmed}) async {
    await manager.installFromWinget(wingetId, confirmed: confirmed);
  }

  @override
  PortableFolderInfo inspectPortableFolder(String folderPath) =>
      PortableFolderInspector().inspect(folderPath);
}

class _MacSystemAppsService implements SystemAppsService {
  _MacSystemAppsService({required this.manager, required this.inventory});

  final MacOsAppManager manager;
  final MacOsInventoryReader inventory;

  @override
  Future<List<SystemApp>> listInstalledApps() => inventory.listInstalledApps();

  @override
  Future<List<SystemAppsUpdate>> checkUpdates() async {
    final raw = await manager.checkUpdates();
    return [
      for (final update in raw)
        SystemAppsUpdate(
          id: update.id,
          name: update.name,
          installedVersion: update.installedVersion,
          availableVersion: update.availableVersion,
          source: update.source,
          delegate: update,
        ),
    ];
  }

  @override
  Future<void> launch(SystemApp app) async {
    await manager.launch(app);
  }

  @override
  AppManagerPlan planUninstall(SystemApp app) => manager.planUninstall(app);

  @override
  Future<void> uninstall(SystemApp app, {required bool confirmed}) async {
    await manager.uninstall(app, confirmed: confirmed);
  }

  @override
  Future<void> trashLeftovers(
    List<String> paths, {
    required bool confirmed,
  }) async {
    await manager.trashLeftovers(paths, confirmed: confirmed);
  }

  @override
  Future<void> updateAll(
    List<SystemAppsUpdate> updates, {
    required bool confirmed,
  }) async {
    final items = updates
        .map((update) => update.delegate)
        .whereType<MacUpdateInfo>()
        .toList();
    await manager.batchUpdate(items, confirmed: confirmed);
  }

  @override
  Future<SystemInstallPreview> previewInstall(String filePath) async {
    final info = await manager.inspectQuarantine(filePath);
    return SystemInstallPreview(
      filePath: filePath,
      quarantineDetected: info.present,
      quarantineValue: info.value,
    );
  }

  @override
  Future<void> installFile(
    String filePath, {
    required bool confirmed,
    bool acknowledgeQuarantine = false,
    bool removeQuarantineAttribute = false,
  }) async {
    await manager.installFile(
      filePath,
      confirmed: confirmed,
      acknowledgeQuarantine: acknowledgeQuarantine,
      removeQuarantineAttribute: removeQuarantineAttribute,
    );
  }

  @override
  Future<void> installWinget(String wingetId, {required bool confirmed}) async {
    throw const AppManagerException(
      code: AppManagerErrorCode.unsupportedAction,
      message: 'winget is not available on macOS.',
    );
  }

  @override
  PortableFolderInfo inspectPortableFolder(String folderPath) =>
      PortableFolderInspector().inspect(folderPath);
}

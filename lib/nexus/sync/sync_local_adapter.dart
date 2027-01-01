import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/nexus/sync/sync_payload.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/utils/app_id_utils.dart';

abstract class SyncLocalAdapter {
  Map<String, Map<String, dynamic>> readApps();
  Map<String, Object?> readSettings();
  Future<void> applyApps({
    required Map<String, Map<String, dynamic>> upserts,
    required List<String> deletes,
  });
  Future<void> applySettings({
    required Map<String, Object?> upserts,
    required List<String> deletes,
  });
}

class ObtainiumSyncLocalAdapter implements SyncLocalAdapter {
  ObtainiumSyncLocalAdapter({
    required this.appsProvider,
    required this.settingsProvider,
  });

  final AppsProvider appsProvider;
  final SettingsProvider settingsProvider;

  @override
  Map<String, Map<String, dynamic>> readApps() {
    final result = <String, Map<String, dynamic>>{};
    for (final entry in appsProvider.apps.entries) {
      if (!isValidAppId(entry.key)) continue;
      result[entry.key] = extractSharedAppJson(entry.value.app);
    }
    return result;
  }

  @override
  Map<String, Object?> readSettings() {
    final prefs = settingsProvider.prefs;
    final result = <String, Object?>{};
    if (prefs == null) return result;
    for (final key in prefs.getKeys()) {
      if (!isPortableSettingKey(key)) continue;
      final value = normalizePortableSettingValue(prefs.get(key));
      if (value != null) result[key] = value;
    }
    return result;
  }

  @override
  Future<void> applyApps({
    required Map<String, Map<String, dynamic>> upserts,
    required List<String> deletes,
  }) async {
    final appsToSave = <App>[];
    for (final entry in upserts.entries) {
      if (!isValidAppId(entry.key)) continue;
      final existing = appsProvider.apps[entry.key]?.app;
      if (existing != null) {
        appsToSave.add(applySharedAppToExisting(existing, entry.value));
      } else {
        appsToSave.add(appFromSharedJson(entry.value));
      }
    }
    if (appsToSave.isNotEmpty) {
      await appsProvider.saveApps(
        appsToSave,
        onlyIfExists: false,
        attemptToCorrectInstallStatus: false,
      );
    }
    if (deletes.isNotEmpty) {
      await appsProvider.removeApps(deletes);
    }
  }

  @override
  Future<void> applySettings({
    required Map<String, Object?> upserts,
    required List<String> deletes,
  }) async {
    final prefs = settingsProvider.prefs;
    if (prefs == null) return;
    var changed = false;
    for (final entry in upserts.entries) {
      if (!isPortableSettingKey(entry.key)) continue;
      final value = normalizePortableSettingValue(entry.value);
      if (value == null) continue;
      bool ok;
      if (value is bool) {
        ok = await prefs.setBool(entry.key, value);
      } else if (value is int) {
        ok = await prefs.setInt(entry.key, value);
      } else if (value is double) {
        ok = await prefs.setDouble(entry.key, value);
      } else if (value is String) {
        ok = await prefs.setString(entry.key, value);
      } else if (value is List<String>) {
        ok = await prefs.setStringList(entry.key, value);
      } else {
        continue;
      }
      if (!ok) AppLogger.warn('Failed to save synced setting ${entry.key}');
      changed = changed || ok;
    }
    for (final key in deletes) {
      if (!isPortableSettingKey(key)) continue;
      if (await prefs.remove(key)) changed = true;
    }
    if (changed) settingsProvider.notifySettingsChanged();
  }
}

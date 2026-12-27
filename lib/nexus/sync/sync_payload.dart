import 'dart:convert';

import 'package:obtainium/models/app.dart';
import 'package:obtainium/utils/app_id_utils.dart';

const List<String> sharedAppKeys = [
  'id',
  'url',
  'overrideSource',
  'preferredApkIndex',
  'pinned',
  'disabled',
  'categories',
  'skippedVersion',
  'additionalSettings',
];

const Set<String> portableSettingKeys = {
  'allowAddingAppsWithoutCheck',
  'appFont',
  'appListDensity',
  'buryNonInstalled',
  'categories',
  'categoriesExcludedFromChecks',
  'checkOnStart',
  'checkUpdateOnDetailPage',
  'collapseGroupsOnStartup',
  'colourSchemeMode',
  'disableSwipeActions',
  'exportInstalledOnly',
  'exportSettings',
  'forcedLocale',
  'groupBy',
  'groupByCategory',
  'hideAPKOriginWarning',
  'hideDowngrades',
  'hideTrackOnlyWarning',
  'highlightTouchTargets',
  'includePrereleasesByDefault',
  'minimumUpdateAgeDays',
  'onlyCheckInstalledOrTrackOnlyApps',
  'pinUpdates',
  'removeDialogRemoveEntryDefault',
  'removeDialogUninstallDefault',
  'showActionBannerForUpdateOnly',
  'showAppDowngradeError',
  'showAppWebpage',
  'showUpdateHealthIndicator',
  'skipBulkUpdateConfirmation',
  'sortColumn',
  'sortOrder',
  'tactileFeedbackEnabled',
  'theme',
  'themeColor',
  'updateHealthArchivedEnabled',
  'updateHealthFailedChecksCount',
  'updateHealthFilteredReleasesCount',
  'updateHealthHideNonInstalled',
  'updateHealthMultipleApksEnabled',
  'updateHealthStaleReleaseDays',
  'updateHealthStaleVersionDays',
  'useBlackTheme',
  'useRefreshButton',
  'useSystemFont',
  'verifySigningCertHashes',
};

bool isPortableSettingKey(String key) => portableSettingKeys.contains(key);

bool isSecretOrDeviceLocalAppSetting(String key) {
  final lower = key.toLowerCase();
  return lower.endsWith('-creds') ||
      lower.endsWith('_creds') ||
      lower == 'skipauth' ||
      lower.contains('apikey') ||
      lower.contains('api_key') ||
      lower.contains('token') ||
      lower.contains('password') ||
      lower.contains('secret') ||
      lower.contains('keystore');
}

Map<String, dynamic> sanitizeAdditionalSettings(Map<String, dynamic> settings) {
  final keys =
      settings.keys
          .where((key) => !isSecretOrDeviceLocalAppSetting(key))
          .toList()
        ..sort();
  return {for (final key in keys) key: settings[key]};
}

Map<String, dynamic> extractSharedAppJson(App app) {
  final shared = <String, dynamic>{
    'id': app.id,
    'url': app.url,
    'overrideSource': app.overrideSource,
    'preferredApkIndex': app.preferredApkIndex,
    'pinned': app.pinned,
    'disabled': app.disabled,
    'categories': List<String>.from(app.categories),
    'skippedVersion': app.skippedVersion,
    'additionalSettings': jsonEncode(
      sanitizeAdditionalSettings(app.additionalSettings),
    ),
  };
  return shared;
}

Map<String, dynamic> normalizeSharedAppJson(Map<String, dynamic> json) {
  final id = json['id'];
  final url = json['url'];
  if (id is! String || !isValidAppId(id)) {
    throw const FormatException('Invalid app ID in sync data');
  }
  if (url is! String || url.isEmpty) {
    throw const FormatException('Invalid app URL in sync data');
  }
  final rawSettings = json['additionalSettings'];
  Map<String, dynamic> additionalSettings;
  if (rawSettings == null) {
    additionalSettings = {};
  } else if (rawSettings is String) {
    final dynamic decoded = jsonDecode(rawSettings);
    if (decoded is! Map) {
      throw const FormatException('Invalid additionalSettings in sync data');
    }
    additionalSettings = Map<String, dynamic>.from(decoded);
  } else if (rawSettings is Map) {
    additionalSettings = Map<String, dynamic>.from(rawSettings);
  } else {
    throw const FormatException('Invalid additionalSettings in sync data');
  }
  final prefix = json['overrideSource'];
  if (prefix != null && prefix is! String) {
    throw const FormatException('Invalid overrideSource in sync data');
  }
  final preferredApkIndex = json['preferredApkIndex'] ?? -1;
  if (preferredApkIndex is! int) {
    throw const FormatException('Invalid preferredApkIndex in sync data');
  }
  final pinned = json['pinned'] ?? false;
  final disabled = json['disabled'] ?? false;
  if (pinned is! bool || disabled is! bool) {
    throw const FormatException('Invalid flags in sync data');
  }
  final categoriesRaw = json['categories'] ?? const [];
  if (categoriesRaw is! List ||
      categoriesRaw.any((category) => category is! String)) {
    throw const FormatException('Invalid categories in sync data');
  }
  final skippedVersion = json['skippedVersion'];
  if (skippedVersion != null && skippedVersion is! String) {
    throw const FormatException('Invalid skippedVersion in sync data');
  }
  return {
    'id': id,
    'url': url,
    'overrideSource': prefix,
    'preferredApkIndex': preferredApkIndex,
    'pinned': pinned,
    'disabled': disabled,
    'categories': List<String>.from(categoriesRaw),
    'skippedVersion': skippedVersion,
    'additionalSettings': jsonEncode(
      sanitizeAdditionalSettings(additionalSettings),
    ),
  };
}

Map<String, dynamic> _mergedAdditionalSettings(
  Map<String, dynamic> sharedSettings,
  Map<String, dynamic> localSettings,
) {
  final merged = <String, dynamic>{...sharedSettings};
  for (final entry in localSettings.entries) {
    if (isSecretOrDeviceLocalAppSetting(entry.key)) {
      merged[entry.key] = entry.value;
    }
  }
  final keys = merged.keys.toList()..sort();
  return {for (final key in keys) key: merged[key]};
}

Map<String, dynamic> _decodeSettings(Object? value) {
  if (value is String) {
    final decoded = jsonDecode(value);
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } else if (value is Map) {
    return Map<String, dynamic>.from(value);
  }
  return {};
}

App applySharedAppToExisting(App existing, Map<String, dynamic> shared) {
  final normalized = normalizeSharedAppJson(shared);
  final merged = Map<String, dynamic>.from(existing.toJson());
  final localSettings = _decodeSettings(merged['additionalSettings']);
  final sharedSettings = _decodeSettings(normalized['additionalSettings']);
  for (final key in sharedAppKeys) {
    if (key == 'additionalSettings') {
      merged[key] = jsonEncode(
        _mergedAdditionalSettings(sharedSettings, localSettings),
      );
    } else {
      merged[key] = normalized[key];
    }
  }
  merged['id'] = existing.id;
  return App.fromJson(merged);
}

App appFromSharedJson(Map<String, dynamic> shared) {
  final normalized = normalizeSharedAppJson(shared);
  final id = normalized['id'] as String;
  return App.fromJson({
    'id': id,
    'url': normalized['url'],
    'author': '',
    'name': id,
    'installedVersion': null,
    'latestVersion': '',
    'packageFormat': PackageFormat.apk.name,
    'apkUrls': '[]',
    'otherAssetUrls': '[]',
    'preferredApkIndex': normalized['preferredApkIndex'],
    'additionalSettings': normalized['additionalSettings'],
    'lastUpdateCheck': null,
    'pinned': normalized['pinned'],
    'disabled': normalized['disabled'],
    'categories': normalized['categories'],
    'releaseDate': null,
    'changeLog': null,
    'releaseUrl': null,
    'overrideSource': normalized['overrideSource'],
    'skippedVersion': normalized['skippedVersion'],
  });
}

Object? normalizePortableSettingValue(Object? value) {
  if (value is bool || value is int || value is double || value is String) {
    return value;
  }
  if (value is List) {
    if (value.every((element) => element is String)) {
      return List<String>.from(value);
    }
  }
  return null;
}

bool isJsonSafeSyncValue(Object? value) {
  if (value == null || value is bool || value is num || value is String) {
    return true;
  }
  if (value is List) return value.every(isJsonSafeSyncValue);
  if (value is Map) {
    return value.keys.every((key) => key is String) &&
        value.values.every(isJsonSafeSyncValue);
  }
  return false;
}

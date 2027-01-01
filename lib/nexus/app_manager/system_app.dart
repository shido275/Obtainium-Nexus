import 'dart:convert';
import 'dart:io';

import 'package:obtainium/nexus/app_manager/app_manager_common.dart';

enum SystemAppSource {
  windowsRegistry,
  windowsMsix,
  winget,
  macosApplication,
  homebrewCask,
  homebrewFormula,
  macAppStore,
  portableFolder,
}

String systemAppSourceLabel(SystemAppSource source) => switch (source) {
  SystemAppSource.windowsRegistry => 'Windows registry',
  SystemAppSource.windowsMsix => 'Microsoft Store',
  SystemAppSource.winget => 'winget',
  SystemAppSource.macosApplication => 'Applications',
  SystemAppSource.homebrewCask => 'Homebrew Cask',
  SystemAppSource.homebrewFormula => 'Homebrew',
  SystemAppSource.macAppStore => 'Mac App Store',
  SystemAppSource.portableFolder => 'Portable folder',
};

class SystemApp {
  final String id;
  final String name;
  final String? version;
  final String? publisher;
  final int? sizeBytes;
  final DateTime? installDate;
  final String? iconPath;
  final String? installLocation;
  final SystemAppSource source;
  final String? uninstallCommand;
  final String? launchTarget;
  final Map<String, String> metadata;

  const SystemApp({
    required this.id,
    required this.name,
    this.version,
    this.publisher,
    this.sizeBytes,
    this.installDate,
    this.iconPath,
    this.installLocation,
    required this.source,
    this.uninstallCommand,
    this.launchTarget,
    this.metadata = const {},
  });

  String? metadataValue(String key) => metadata[key];

  bool get isStoreApp => source == SystemAppSource.windowsMsix;

  SystemApp copyWith({
    String? id,
    String? name,
    String? version,
    String? publisher,
    int? sizeBytes,
    DateTime? installDate,
    String? iconPath,
    String? installLocation,
    SystemAppSource? source,
    String? uninstallCommand,
    String? launchTarget,
    Map<String, String>? metadata,
  }) {
    return SystemApp(
      id: id ?? this.id,
      name: name ?? this.name,
      version: version ?? this.version,
      publisher: publisher ?? this.publisher,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      installDate: installDate ?? this.installDate,
      iconPath: iconPath ?? this.iconPath,
      installLocation: installLocation ?? this.installLocation,
      source: source ?? this.source,
      uninstallCommand: uninstallCommand ?? this.uninstallCommand,
      launchTarget: launchTarget ?? this.launchTarget,
      metadata: metadata ?? this.metadata,
    );
  }
}

List<SystemApp> deduplicateSystemApps(Iterable<SystemApp> apps) {
  final byId = <String, SystemApp>{};
  for (final app in apps) {
    byId.putIfAbsent(app.id, () => app);
  }
  return sortSystemApps(byId.values);
}

class SystemAppSearch {
  static List<SystemApp> filter(Iterable<SystemApp> apps, String query) {
    final normalized = query.trim().toLowerCase();
    if (normalized.isEmpty) return apps.toList();
    final terms = normalized.split(RegExp(r'\s+'));
    return apps.where((app) {
      final haystack = [
        app.name,
        app.publisher ?? '',
        app.version ?? '',
        app.id,
        app.installLocation ?? '',
        app.source.name,
        systemAppSourceLabel(app.source),
      ].join('\n').toLowerCase();
      return terms.every(haystack.contains);
    }).toList();
  }
}

enum SystemAppSortField { name, version, publisher, size, installDate, source }

List<SystemApp> sortSystemApps(
  Iterable<SystemApp> apps, {
  SystemAppSortField field = SystemAppSortField.name,
  bool descending = false,
}) {
  final list = apps.toList();
  int compare(SystemApp a, SystemApp b) {
    final result = switch (field) {
      SystemAppSortField.name => _compareText(a.name, b.name),
      SystemAppSortField.version => compareVersionStrings(a.version, b.version),
      SystemAppSortField.publisher => _compareText(
        a.publisher ?? '',
        b.publisher ?? '',
      ),
      SystemAppSortField.size => (a.sizeBytes ?? -1).compareTo(
        b.sizeBytes ?? -1,
      ),
      SystemAppSortField.installDate => _compareDates(
        a.installDate,
        b.installDate,
      ),
      SystemAppSortField.source => _compareText(
        systemAppSourceLabel(a.source),
        systemAppSourceLabel(b.source),
      ),
    };
    if (result != 0) return result;
    final byName = _compareText(a.name, b.name);
    if (byName != 0) return byName;
    return a.id.compareTo(b.id);
  }

  list.sort((a, b) => descending ? -compare(a, b) : compare(a, b));
  return list;
}

int _compareText(String a, String b) {
  final result = a.toLowerCase().compareTo(b.toLowerCase());
  return result != 0 ? result : a.compareTo(b);
}

int _compareDates(DateTime? a, DateTime? b) {
  if (a == null && b == null) return 0;
  if (a == null) return -1;
  if (b == null) return 1;
  return a.compareTo(b);
}

List<String> _versionTokens(String value) =>
    value.split(RegExp(r'[^A-Za-z0-9]+')).where((t) => t.isNotEmpty).toList();

String _stripLeadingV(String value) =>
    RegExp(r'^[vV](?=\d)').hasMatch(value) ? value.substring(1) : value;

int compareVersionStrings(String? a, String? b) {
  final left = _stripLeadingV((a ?? '').trim());
  final right = _stripLeadingV((b ?? '').trim());
  if (left == right) return 0;
  if (left.isEmpty) return -1;
  if (right.isEmpty) return 1;
  final la = _versionTokens(left);
  final lb = _versionTokens(right);
  final length = la.length > lb.length ? la.length : lb.length;
  for (var i = 0; i < length; i++) {
    final x = i < la.length ? la[i] : '0';
    final y = i < lb.length ? lb[i] : '0';
    final xn = int.tryParse(x);
    final yn = int.tryParse(y);
    int comparison;
    if (xn != null && yn != null) {
      comparison = xn.compareTo(yn);
    } else if (xn != null && yn == null) {
      comparison = 1;
    } else if (xn == null && yn != null) {
      comparison = -1;
    } else {
      comparison = x.toLowerCase().compareTo(y.toLowerCase());
    }
    if (comparison != 0) return comparison < 0 ? -1 : 1;
  }
  return 0;
}

bool isNewerVersion(String? candidate, String? current) =>
    compareVersionStrings(candidate, current) > 0;

class DesktopAppLink {
  final String trackedAppId;
  final String systemAppId;
  final String? platform;

  const DesktopAppLink({
    required this.trackedAppId,
    required this.systemAppId,
    this.platform,
  });

  Map<String, Object?> toJson() => {
    'trackedAppId': trackedAppId,
    'systemAppId': systemAppId,
    if (platform != null) 'platform': platform,
  };

  factory DesktopAppLink.fromJson(Map<String, Object?> json) {
    final tracked = json['trackedAppId'];
    final system = json['systemAppId'];
    if (tracked is! String || tracked.trim().isEmpty) {
      throw const AppManagerException(
        code: AppManagerErrorCode.invalidInput,
        message: 'Invalid desktop app link: trackedAppId is required.',
      );
    }
    if (system is! String || system.trim().isEmpty) {
      throw const AppManagerException(
        code: AppManagerErrorCode.invalidInput,
        message: 'Invalid desktop app link: systemAppId is required.',
      );
    }
    final platform = json['platform'];
    return DesktopAppLink(
      trackedAppId: tracked,
      systemAppId: system,
      platform: platform is String && platform.isNotEmpty ? platform : null,
    );
  }
}

enum LinkedVersionState {
  noSystemApp,
  unknown,
  equal,
  systemNewer,
  trackedNewer,
}

class LinkedVersionComparison {
  final String trackedAppId;
  final String? trackedVersion;
  final SystemApp? systemApp;
  final LinkedVersionState state;

  const LinkedVersionComparison({
    required this.trackedAppId,
    required this.trackedVersion,
    required this.systemApp,
    required this.state,
  });

  bool get hasSystemCopy => systemApp != null;

  bool get systemHasNewerVersion => state == LinkedVersionState.systemNewer;
}

class TrackedAppLinkService {
  final Map<String, DesktopAppLink> _links = {};

  TrackedAppLinkService([Iterable<DesktopAppLink> initial = const []]) {
    for (final link in initial) {
      _links[link.trackedAppId] = link;
    }
  }

  List<DesktopAppLink> get links => List.unmodifiable(_links.values);

  DesktopAppLink link(
    String trackedAppId,
    String systemAppId, {
    String? platform,
  }) {
    validateNonEmptyText(trackedAppId, 'tracked app ID');
    validateNonEmptyText(systemAppId, 'system app ID');
    String? trimmedPlatform;
    if (platform != null && platform.trim().isNotEmpty) {
      trimmedPlatform = validateNonEmptyText(platform, 'platform').trim();
    }
    final entry = DesktopAppLink(
      trackedAppId: trackedAppId.trim(),
      systemAppId: systemAppId.trim(),
      platform: trimmedPlatform,
    );
    _links[trackedAppId] = entry;
    return entry;
  }

  bool unlink(String trackedAppId) => _links.remove(trackedAppId) != null;

  DesktopAppLink? linkForTracked(String trackedAppId) => _links[trackedAppId];

  LinkedVersionComparison compareOne(
    String trackedAppId,
    String? trackedVersion,
    Iterable<SystemApp> systemApps,
  ) {
    final entry = _links[trackedAppId];
    if (entry == null) {
      return LinkedVersionComparison(
        trackedAppId: trackedAppId,
        trackedVersion: trackedVersion,
        systemApp: null,
        state: LinkedVersionState.noSystemApp,
      );
    }
    SystemApp? match;
    for (final app in systemApps) {
      if (app.id == entry.systemAppId) {
        match = app;
        break;
      }
    }
    if (match == null) {
      return LinkedVersionComparison(
        trackedAppId: trackedAppId,
        trackedVersion: trackedVersion,
        systemApp: null,
        state: LinkedVersionState.noSystemApp,
      );
    }
    final tracked = trackedVersion?.trim() ?? '';
    final system = match.version?.trim() ?? '';
    if (tracked.isEmpty || system.isEmpty) {
      return LinkedVersionComparison(
        trackedAppId: trackedAppId,
        trackedVersion: trackedVersion,
        systemApp: match,
        state: LinkedVersionState.unknown,
      );
    }
    final compared = compareVersionStrings(tracked, system);
    final state = compared == 0
        ? LinkedVersionState.equal
        : compared < 0
        ? LinkedVersionState.systemNewer
        : LinkedVersionState.trackedNewer;
    return LinkedVersionComparison(
      trackedAppId: trackedAppId,
      trackedVersion: trackedVersion,
      systemApp: match,
      state: state,
    );
  }

  List<LinkedVersionComparison> compareAll(
    Map<String, String?> trackedVersions,
    Iterable<SystemApp> systemApps,
  ) {
    final apps = systemApps.toList();
    return [
      for (final entry in _links.values)
        if (trackedVersions.containsKey(entry.trackedAppId))
          compareOne(
            entry.trackedAppId,
            trackedVersions[entry.trackedAppId],
            apps,
          ),
    ];
  }

  Map<String, Object?> toJson() => {
    'version': 1,
    'links': [for (final link in _links.values) link.toJson()],
  };

  factory TrackedAppLinkService.fromJson(Map<String, Object?> json) {
    final rawLinks = json['links'];
    if (rawLinks is! List) {
      throw const AppManagerException(
        code: AppManagerErrorCode.invalidInput,
        message: 'Invalid desktop app link file: links must be a list.',
      );
    }
    final parsed = <DesktopAppLink>[];
    for (final raw in rawLinks) {
      if (raw is! Map) continue;
      parsed.add(DesktopAppLink.fromJson(Map<String, Object?>.from(raw)));
    }
    return TrackedAppLinkService(parsed);
  }

  Future<void> saveToFile(File file) async {
    await file.parent.create(recursive: true);
    await file.writeAsString(jsonEncode(toJson()));
  }

  Future<void> loadFromFile(File file) async {
    if (!await file.exists()) return;
    final decoded = jsonDecode(await file.readAsString());
    if (decoded is! Map) {
      throw const AppManagerException(
        code: AppManagerErrorCode.invalidInput,
        message: 'Invalid desktop app link file.',
      );
    }
    final loaded = TrackedAppLinkService.fromJson(
      Map<String, Object?>.from(decoded),
    );
    _links
      ..clear()
      ..addAll(loaded._links);
  }
}

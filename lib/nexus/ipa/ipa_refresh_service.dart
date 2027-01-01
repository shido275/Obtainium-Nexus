import 'dart:convert';
import 'dart:io';

import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/ipa/ipa_desktop_helper.dart';

class IpaRefreshException implements Exception {
  final String message;

  const IpaRefreshException(this.message);

  @override
  String toString() => 'IpaRefreshException: $message';
}

class IpaInstallRecord {
  final String udid;
  final String bundleIdentifier;
  final String? displayName;
  final String ipaPath;
  final DateTime installedAt;
  final bool usedSigning;
  final String? certificatePath;
  final String? provisioningProfilePath;

  const IpaInstallRecord({
    required this.udid,
    required this.bundleIdentifier,
    this.displayName,
    required this.ipaPath,
    required this.installedAt,
    required this.usedSigning,
    this.certificatePath,
    this.provisioningProfilePath,
  });

  factory IpaInstallRecord.validated({
    required String udid,
    required String bundleIdentifier,
    String? displayName,
    required String ipaPath,
    required DateTime installedAt,
    required bool usedSigning,
    String? certificatePath,
    String? provisioningProfilePath,
  }) {
    final validUdid = _validateUdid(udid);
    final validBundleId = _validateBundleId(bundleIdentifier);
    final validIpaPath = _validatePath(ipaPath, 'IPA');
    final cert = _optionalPath(certificatePath, 'certificate');
    final profile = _optionalPath(
      provisioningProfilePath,
      'provisioning profile',
    );
    if (usedSigning && (cert == null || profile == null)) {
      throw const IpaRefreshException(
        'Signing installs need certificate and provisioning profile paths',
      );
    }
    final name = displayName?.trim();
    return IpaInstallRecord(
      udid: validUdid,
      bundleIdentifier: validBundleId,
      displayName: name == null || name.isEmpty ? null : name,
      ipaPath: validIpaPath,
      installedAt: installedAt.toUtc(),
      usedSigning: usedSigning,
      certificatePath: cert,
      provisioningProfilePath: profile,
    );
  }

  String get key => '$udid|$bundleIdentifier';

  IpaInstallRecord copyWith({DateTime? installedAt}) =>
      IpaInstallRecord.validated(
        udid: udid,
        bundleIdentifier: bundleIdentifier,
        displayName: displayName,
        ipaPath: ipaPath,
        installedAt: installedAt ?? this.installedAt,
        usedSigning: usedSigning,
        certificatePath: certificatePath,
        provisioningProfilePath: provisioningProfilePath,
      );

  Map<String, Object?> toJson() => {
    'udid': udid,
    'bundleIdentifier': bundleIdentifier,
    if (displayName != null) 'displayName': displayName,
    'ipaPath': ipaPath,
    'installedAt': installedAt.toUtc().toIso8601String(),
    'usedSigning': usedSigning,
    if (certificatePath != null) 'certificatePath': certificatePath,
    if (provisioningProfilePath != null)
      'provisioningProfilePath': provisioningProfilePath,
  };

  factory IpaInstallRecord.fromJson(Map<String, Object?> json) {
    final udid = json['udid'];
    final bundleId = json['bundleIdentifier'];
    final ipaPath = json['ipaPath'];
    final installedAt = json['installedAt'];
    final usedSigning = json['usedSigning'];
    if (udid is! String ||
        bundleId is! String ||
        ipaPath is! String ||
        installedAt is! String ||
        usedSigning is! bool) {
      throw const IpaRefreshException(
        'Invalid IPA install record: required fields are missing',
      );
    }
    final parsedAt = DateTime.tryParse(installedAt);
    if (parsedAt == null) {
      throw const IpaRefreshException(
        'Invalid IPA install record: installedAt is not a date',
      );
    }
    final displayName = json['displayName'];
    final certificatePath = json['certificatePath'];
    final profilePath = json['provisioningProfilePath'];
    if ((displayName != null && displayName is! String) ||
        (certificatePath != null && certificatePath is! String) ||
        (profilePath != null && profilePath is! String)) {
      throw const IpaRefreshException(
        'Invalid IPA install record: field type is wrong',
      );
    }
    return IpaInstallRecord.validated(
      udid: udid,
      bundleIdentifier: bundleId,
      displayName: displayName as String?,
      ipaPath: ipaPath,
      installedAt: parsedAt,
      usedSigning: usedSigning,
      certificatePath: certificatePath as String?,
      provisioningProfilePath: profilePath as String?,
    );
  }

  static String _validateUdid(String value) {
    try {
      return IpaDesktopHelper.validateUdid(value);
    } on IpaHelperException catch (e) {
      throw IpaRefreshException(e.message);
    }
  }

  static String _validateBundleId(String value) {
    try {
      return IpaDesktopHelper.validateBundleId(value);
    } on IpaHelperException catch (e) {
      throw IpaRefreshException(e.message);
    }
  }

  static String _validatePath(String value, String label) {
    final trimmed = value.trim();
    if (trimmed.isEmpty || trimmed.contains('\x00')) {
      throw IpaRefreshException('Invalid $label path');
    }
    return trimmed;
  }

  static String? _optionalPath(String? value, String label) {
    if (value == null) return null;
    if (value.trim().isEmpty) return null;
    return _validatePath(value, label);
  }
}

class IpaRefreshStore {
  IpaRefreshStore(this.directory, {this.fileName = 'nexus_ipa_refresh.json'});

  final Directory directory;
  final String fileName;
  List<IpaInstallRecord>? _records;
  bool _loaded = false;

  File get _file => File('${directory.path}${Platform.pathSeparator}$fileName');

  Future<void> load({bool force = false}) async {
    if (_loaded && !force) return;
    final file = _file;
    if (!await file.exists()) {
      _records = [];
      _loaded = true;
      return;
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) {
        throw const IpaRefreshException('Store root must be an object');
      }
      final rawInstalls = decoded['installs'];
      if (rawInstalls is! List) {
        throw const IpaRefreshException('Store installs must be a list');
      }
      final parsed = <String, IpaInstallRecord>{};
      for (final raw in rawInstalls) {
        if (raw is! Map) {
          throw const IpaRefreshException('Store entry must be an object');
        }
        final record = IpaInstallRecord.fromJson(
          Map<String, Object?>.from(raw),
        );
        parsed[record.key] = record;
      }
      _records = parsed.values.toList();
    } on IpaRefreshException catch (e) {
      AppLogger.warn('Ignoring invalid IPA refresh store: ${e.message}');
      _records = [];
    } catch (e) {
      AppLogger.warn('Could not read IPA refresh store: $e');
      _records = [];
    }
    _loaded = true;
  }

  Future<List<IpaInstallRecord>> all() async {
    await load();
    return List.unmodifiable(_records!);
  }

  Future<void> upsert(IpaInstallRecord record) => upsertAll([record]);

  Future<void> upsertAll(Iterable<IpaInstallRecord> records) async {
    await load();
    final merged = <String, IpaInstallRecord>{
      for (final existing in _records!) existing.key: existing,
    };
    var changed = false;
    for (final record in records) {
      merged[record.key] = record;
      changed = true;
    }
    if (!changed) return;
    _records = merged.values.toList();
    await save();
  }

  Future<bool> remove(String udid, String bundleIdentifier) async {
    await load();
    final key = '$udid|$bundleIdentifier';
    final before = _records!.length;
    _records!.removeWhere((record) => record.key == key);
    if (_records!.length == before) return false;
    await save();
    return true;
  }

  Future<void> clear() async {
    await load();
    if (_records!.isEmpty) return;
    _records = [];
    await save();
  }

  Future<void> save() async {
    await directory.create(recursive: true);
    final file = _file;
    final temp = File('${file.path}.tmp');
    final payload = jsonEncode({
      'version': 1,
      'installs': [
        for (final record in _records ?? const <IpaInstallRecord>[])
          record.toJson(),
      ],
    });
    await temp.writeAsString(payload, flush: true);
    if (await file.exists()) await file.delete();
    await temp.rename(file.path);
  }
}

class IpaRefreshResult {
  final List<String> refreshedBundleIds;
  final Map<String, String> failures;

  const IpaRefreshResult({
    required this.refreshedBundleIds,
    required this.failures,
  });

  int get refreshedCount => refreshedBundleIds.length;

  bool get hasFailures => failures.isNotEmpty;
}

class IpaRefreshService {
  IpaRefreshService({
    required this.helper,
    required this.store,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final IpaDesktopHelper helper;
  final IpaRefreshStore store;
  final DateTime Function() _clock;
  bool _running = false;

  Future<void> recordInstall({
    required String udid,
    required String bundleIdentifier,
    String? displayName,
    required String ipaPath,
    required bool usedSigning,
    String? certificatePath,
    String? provisioningProfilePath,
    DateTime? installedAt,
  }) async {
    final record = IpaInstallRecord.validated(
      udid: udid,
      bundleIdentifier: bundleIdentifier,
      displayName: displayName,
      ipaPath: ipaPath,
      installedAt: installedAt ?? _clock(),
      usedSigning: usedSigning,
      certificatePath: certificatePath,
      provisioningProfilePath: provisioningProfilePath,
    );
    await store.upsert(record);
  }

  Future<List<IpaInstallRecord>> dueRecords({
    String? udid,
    DateTime? now,
  }) async {
    final validUdid = udid == null ? null : _validateUdid(udid);
    final at = now ?? _clock();
    final records = await store.all();
    return records
        .where((record) => validUdid == null || record.udid == validUdid)
        .where(
          (record) => IpaRefreshPolicy.needsRefresh(
            installedAt: record.installedAt,
            now: at,
          ),
        )
        .toList();
  }

  Future<IpaRefreshResult> refreshDue({
    required String udid,
    required bool userConfirmed,
    IpaSigningCredentials? signing,
    DateTime? now,
  }) async {
    if (!userConfirmed) {
      throw const IpaRefreshException(
        'User consent is required before refreshing apps',
      );
    }
    final validUdid = _validateUdid(udid);
    if (_running) {
      throw const IpaRefreshException('An IPA refresh is already running');
    }
    _running = true;
    try {
      final at = (now ?? _clock()).toUtc();
      final records = await store.all();
      final due = records
          .where((record) => record.udid == validUdid)
          .where(
            (record) => IpaRefreshPolicy.needsRefresh(
              installedAt: record.installedAt,
              now: at,
            ),
          )
          .toList();
      final refreshed = <String>[];
      final failures = <String, String>{};
      final updates = <IpaInstallRecord>[];
      for (final record in due) {
        if (record.usedSigning && signing == null) {
          failures[record.bundleIdentifier] =
              'Signing credentials are required for this app';
          continue;
        }
        try {
          await helper.installIpa(
            udid: validUdid,
            ipaPath: record.ipaPath,
            userConfirmed: true,
            signing: record.usedSigning ? signing : null,
          );
          updates.add(record.copyWith(installedAt: at));
          refreshed.add(record.bundleIdentifier);
        } catch (e) {
          AppLogger.warn(
            'IPA refresh failed for ${record.bundleIdentifier}: $e',
          );
          failures[record.bundleIdentifier] = e.toString();
        }
      }
      if (updates.isNotEmpty) await store.upsertAll(updates);
      return IpaRefreshResult(
        refreshedBundleIds: List.unmodifiable(refreshed),
        failures: Map.unmodifiable(failures),
      );
    } finally {
      _running = false;
    }
  }

  static String _validateUdid(String value) {
    try {
      return IpaDesktopHelper.validateUdid(value);
    } on IpaHelperException catch (e) {
      throw IpaRefreshException(e.message);
    }
  }
}

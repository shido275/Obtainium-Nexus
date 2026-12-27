import 'dart:io';
import 'dart:typed_data';

import 'package:archive/archive.dart';
import 'package:obtainium/nexus/ipa/ipa_models.dart';
import 'package:obtainium/nexus/ipa/plist.dart';

class IpaVersionException implements Exception {
  final String message;
  final String code;

  const IpaVersionException(this.message, {this.code = 'INVALID_IPA'});

  @override
  String toString() => 'IpaVersionException($code): $message';
}

class IpaInfo {
  final String bundleIdentifier;
  final String versionName;
  final String buildNumber;
  final String? minimumOsVersion;
  final String? displayName;
  final List<int> deviceFamilies;

  const IpaInfo({
    required this.bundleIdentifier,
    required this.versionName,
    required this.buildNumber,
    this.minimumOsVersion,
    this.displayName,
    this.deviceFamilies = const [],
  });

  bool supportsIosVersion(String deviceVersion) =>
      isIosVersionSupported(minimumOsVersion, deviceVersion);

  factory IpaInfo.fromPlist(Map<String, dynamic> plist) {
    final bundleId = _stringValue(plist['CFBundleIdentifier'])?.trim() ?? '';
    if (bundleId.isEmpty) {
      throw const IpaVersionException(
        'Info.plist has no CFBundleIdentifier',
        code: 'MALFORMED_PLIST',
      );
    }
    final shortVersion = _stringValue(
      plist['CFBundleShortVersionString'],
    )?.trim();
    final buildVersion = _stringValue(plist['CFBundleVersion'])?.trim();
    final versionName = (shortVersion != null && shortVersion.isNotEmpty)
        ? shortVersion
        : buildVersion;
    if (versionName == null || versionName.isEmpty) {
      throw const IpaVersionException(
        'Info.plist has no version (CFBundleShortVersionString or CFBundleVersion)',
        code: 'MALFORMED_PLIST',
      );
    }
    final buildNumber = (buildVersion != null && buildVersion.isNotEmpty)
        ? buildVersion
        : versionName;
    final minimumOs = _stringValue(plist['MinimumOSVersion'])?.trim();
    final displayName =
        _stringValue(plist['CFBundleDisplayName'])?.trim() ??
        _stringValue(plist['CFBundleName'])?.trim();
    final families = <int>[];
    final rawFamilies = plist['UIDeviceFamily'];
    if (rawFamilies is List) {
      for (final entry in rawFamilies) {
        if (entry is int) {
          families.add(entry);
        } else if (entry is num && entry == entry.roundToDouble()) {
          families.add(entry.toInt());
        }
      }
    }
    return IpaInfo(
      bundleIdentifier: bundleId,
      versionName: versionName,
      buildNumber: buildNumber,
      minimumOsVersion: (minimumOs != null && minimumOs.isNotEmpty)
          ? minimumOs
          : null,
      displayName: (displayName != null && displayName.isNotEmpty)
          ? displayName
          : null,
      deviceFamilies: families,
    );
  }

  static String? _stringValue(dynamic value) {
    if (value is String) return value;
    if (value is num) return value.toString();
    return null;
  }
}

List<int> _versionParts(String version) {
  final cleaned = version.trim().replaceFirst(RegExp(r'^[vV]'), '');
  final main = cleaned.split(RegExp(r'[-+ ]')).first;
  return main.split('.').map((part) {
    final match = RegExp(r'^\d+').firstMatch(part);
    if (match == null) return 0;
    return int.tryParse(match.group(0)!) ?? 0;
  }).toList();
}

int compareIosVersions(String a, String b) {
  final partsA = _versionParts(a);
  final partsB = _versionParts(b);
  final length = partsA.length > partsB.length ? partsA.length : partsB.length;
  for (var i = 0; i < length; i++) {
    final valueA = i < partsA.length ? partsA[i] : 0;
    final valueB = i < partsB.length ? partsB[i] : 0;
    if (valueA != valueB) return valueA.compareTo(valueB);
  }
  return 0;
}

bool isIosVersionSupported(String? minOsVersion, String deviceVersion) {
  final min = minOsVersion?.trim() ?? '';
  if (min.isEmpty) return true;
  return compareIosVersions(min, deviceVersion) <= 0;
}

List<IpaRelease> filterIpaReleasesForIosVersion(
  Iterable<IpaRelease> releases,
  String deviceVersion,
) {
  return releases
      .where(
        (release) => isIosVersionSupported(release.minOsVersion, deviceVersion),
      )
      .toList();
}

class IpaVersionService {
  const IpaVersionService({
    this.maxIpaBytes = 512 * 1024 * 1024,
    this.maxPlistBytes = 4 * 1024 * 1024,
  });

  final int maxIpaBytes;
  final int maxPlistBytes;

  IpaInfo readInfoFromBytes(Uint8List bytes) {
    if (bytes.isEmpty) {
      throw const IpaVersionException('IPA file is empty', code: 'EMPTY_IPA');
    }
    if (bytes.length > maxIpaBytes) {
      throw const IpaVersionException(
        'IPA file is too large',
        code: 'IPA_TOO_LARGE',
      );
    }
    final Archive archive;
    try {
      archive = ZipDecoder().decodeBytes(bytes, verify: false);
    } catch (e) {
      throw IpaVersionException(
        'Invalid IPA archive: $e',
        code: 'MALFORMED_ARCHIVE',
      );
    }
    if (archive.files.isEmpty) {
      throw const IpaVersionException(
        'Invalid IPA archive: archive has no entries',
        code: 'MALFORMED_ARCHIVE',
      );
    }
    ArchiveFile? plistFile;
    for (final file in archive.files) {
      if (!file.isFile) continue;
      final name = file.name.replaceAll('\\', '/');
      if (_isInfoPlistPath(name)) {
        if (plistFile != null) {
          throw const IpaVersionException(
            'IPA contains more than one app Info.plist',
            code: 'AMBIGUOUS_IPA',
          );
        }
        plistFile = file;
      }
    }
    if (plistFile == null) {
      throw const IpaVersionException(
        'IPA has no Payload/<App>.app/Info.plist',
        code: 'MISSING_INFO_PLIST',
      );
    }
    if (plistFile.size > maxPlistBytes) {
      throw const IpaVersionException(
        'Info.plist is too large',
        code: 'PLIST_TOO_LARGE',
      );
    }
    final Uint8List plistBytes;
    try {
      plistBytes = plistFile.content;
    } catch (e) {
      throw IpaVersionException(
        'Failed to read Info.plist: $e',
        code: 'MALFORMED_ARCHIVE',
      );
    }
    if (plistBytes.length > maxPlistBytes) {
      throw const IpaVersionException(
        'Info.plist is too large',
        code: 'PLIST_TOO_LARGE',
      );
    }
    final dynamic parsed;
    try {
      parsed = PlistParser.parse(plistBytes);
    } on PlistFormatException catch (e) {
      throw IpaVersionException(
        'Invalid Info.plist: ${e.message}',
        code: 'MALFORMED_PLIST',
      );
    }
    if (parsed is! Map) {
      throw const IpaVersionException(
        'Info.plist is not a dictionary',
        code: 'MALFORMED_PLIST',
      );
    }
    return IpaInfo.fromPlist(
      parsed.map((key, value) => MapEntry(key.toString(), value)),
    );
  }

  IpaInfo readInfoFromFile(String path) {
    if (path.trim().isEmpty) {
      throw const IpaVersionException('IPA file path is empty');
    }
    final file = File(path);
    if (!file.existsSync()) {
      throw IpaVersionException(
        'IPA file not found: $path',
        code: 'FILE_NOT_FOUND',
      );
    }
    final length = file.lengthSync();
    if (length > maxIpaBytes) {
      throw const IpaVersionException(
        'IPA file is too large',
        code: 'IPA_TOO_LARGE',
      );
    }
    final Uint8List bytes;
    try {
      bytes = file.readAsBytesSync();
    } on FileSystemException catch (e) {
      throw IpaVersionException(
        'Failed to read IPA file: ${e.message}',
        code: 'FILE_READ_ERROR',
      );
    }
    return readInfoFromBytes(bytes);
  }

  static bool _isInfoPlistPath(String path) {
    if (path.startsWith('/') || path.contains('..')) return false;
    final segments = path.split('/').where((s) => s.isNotEmpty).toList();
    if (segments.length != 3) return false;
    return segments[0] == 'Payload' &&
        segments[1].endsWith('.app') &&
        segments[1].length > '.app'.length &&
        segments[2] == 'Info.plist';
  }
}

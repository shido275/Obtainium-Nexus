import 'dart:convert';
import 'dart:typed_data';

import 'package:obtainium/nexus/convert/conversion_models.dart';
import 'package:obtainium/nexus/convert/zip_bundle.dart';

class BundleModuleResult {
  final Uint8List baseModuleZip;
  final List<LostPart> lostParts;
  final List<ConversionWarning> warnings;

  const BundleModuleResult({
    required this.baseModuleZip,
    this.lostParts = const [],
    this.warnings = const [],
  });
}

class BundleAssemblyResult {
  final Uint8List baseModuleZip;
  final Uint8List aabBytes;
  final List<LostPart> lostParts;
  final List<ConversionWarning> warnings;

  const BundleAssemblyResult({
    required this.baseModuleZip,
    required this.aabBytes,
    this.lostParts = const [],
    this.warnings = const [],
  });
}

class _ModuleBuild {
  final List<ZipEntryData> entries;
  final List<LostPart> lostParts;
  final List<ConversionWarning> warnings;

  const _ModuleBuild({
    required this.entries,
    required this.lostParts,
    required this.warnings,
  });
}

class ApkToAabBuilder {
  static const String defaultBundletoolVersion = '1.18.3';
  static final RegExp _dexPattern = RegExp(r'^classes\d*\.dex$');
  static const int _maxNestedSetDepth = 2;

  final ZipLimits limits;

  const ApkToAabBuilder({this.limits = const ZipLimits()});

  static Uint8List bundleConfigPb({
    String bundletoolVersion = defaultBundletoolVersion,
  }) {
    final versionBytes = utf8.encode(bundletoolVersion);
    final inner = <int>[0x0a, ..._varint(versionBytes.length), ...versionBytes];
    return Uint8List.fromList(<int>[0x0a, ..._varint(inner.length), ...inner]);
  }

  static List<int> _varint(int value) {
    final bytes = <int>[];
    var remaining = value;
    while (remaining >= 0x80) {
      bytes.add((remaining & 0x7f) | 0x80);
      remaining >>= 7;
    }
    bytes.add(remaining);
    return bytes;
  }

  BundleModuleResult buildBaseModule(Uint8List apkBytes, {ZipLimits? limits}) {
    final effectiveLimits = limits ?? this.limits;
    final decoded = SafeZip.decode(apkBytes, limits: effectiveLimits);
    final module = _buildFromEntries(decoded, 0, effectiveLimits);
    return BundleModuleResult(
      baseModuleZip: SafeZip.encode(module.entries),
      lostParts: List.unmodifiable(module.lostParts),
      warnings: List.unmodifiable(module.warnings),
    );
  }

  BundleAssemblyResult buildAab(
    Uint8List apkBytes, {
    String bundletoolVersion = defaultBundletoolVersion,
    ZipLimits? limits,
  }) {
    final effectiveLimits = limits ?? this.limits;
    final decoded = SafeZip.decode(apkBytes, limits: effectiveLimits);
    final module = _buildFromEntries(decoded, 0, effectiveLimits);
    final baseModuleZip = SafeZip.encode(module.entries);
    final aabEntries = <ZipEntryData>[
      ZipEntryData(
        'BundleConfig.pb',
        bundleConfigPb(bundletoolVersion: bundletoolVersion),
      ),
      for (final entry in module.entries)
        ZipEntryData('base/${entry.name}', entry.bytes),
    ];
    return BundleAssemblyResult(
      baseModuleZip: baseModuleZip,
      aabBytes: SafeZip.encode(aabEntries),
      lostParts: List.unmodifiable(module.lostParts),
      warnings: List.unmodifiable(module.warnings),
    );
  }

  _ModuleBuild _buildFromEntries(
    List<ZipEntryData> entries,
    int depth,
    ZipLimits limits,
  ) {
    if (depth > _maxNestedSetDepth) {
      throw const ConversionException(
        ConversionErrorCode.unsupportedApkSet,
        'APK set is nested too deeply',
      );
    }
    final nestedApks = entries
        .where((e) => e.name.toLowerCase().endsWith('.apk'))
        .toList();
    if (nestedApks.isNotEmpty) {
      return _buildFromApkSet(nestedApks, depth, limits);
    }
    return _buildFromSingleApk(entries);
  }

  _ModuleBuild _buildFromApkSet(
    List<ZipEntryData> nestedApks,
    int depth,
    ZipLimits limits,
  ) {
    final base = _selectBaseApk(nestedApks);
    if (base == null) {
      throw ConversionException(
        ConversionErrorCode.unsupportedApkSet,
        'APK set has no base or universal APK to convert',
        detail: nestedApks.map((e) => e.name).join(', '),
      );
    }
    final splitParts = nestedApks
        .where((e) => !identical(e, base))
        .map((e) => LostPart(LostPartType.splitApk, e.name))
        .toList();
    final innerEntries = SafeZip.decode(base.bytes, limits: limits);
    final inner = _buildFromEntries(innerEntries, depth + 1, limits);
    final warnings = <ConversionWarning>[...inner.warnings];
    if (splitParts.isNotEmpty) {
      warnings.add(
        ConversionWarning(
          ConversionWarningType.splitApksDropped,
          detail: splitParts.map((p) => p.path).join(', '),
        ),
      );
    }
    return _ModuleBuild(
      entries: inner.entries,
      lostParts: [...inner.lostParts, ...splitParts],
      warnings: warnings,
    );
  }

  ZipEntryData? _selectBaseApk(List<ZipEntryData> nestedApks) {
    for (final preferred in const [
      'universal.apk',
      'base.apk',
      'base-master.apk',
    ]) {
      for (final entry in nestedApks) {
        if (_baseName(entry.name).toLowerCase() == preferred) {
          return entry;
        }
      }
    }
    if (nestedApks.length == 1) return nestedApks.single;
    return null;
  }

  _ModuleBuild _buildFromSingleApk(List<ZipEntryData> entries) {
    final byName = <String, ZipEntryData>{
      for (final entry in entries) entry.name: entry,
    };
    if (byName['AndroidManifest.xml'] == null) {
      throw const ConversionException(
        ConversionErrorCode.unsupportedInput,
        'Not an APK: AndroidManifest.xml is missing',
      );
    }
    if (byName['resources.pb'] == null) {
      if (byName.containsKey('resources.arsc')) {
        throw const ConversionException(
          ConversionErrorCode.notProtoApk,
          'APK is not in proto format; convert it with aapt2 first',
        );
      }
      throw const ConversionException(
        ConversionErrorCode.unsupportedInput,
        'Not a valid proto APK: resources.pb is missing',
      );
    }
    final moduleEntries = <ZipEntryData>[];
    final outputNames = <String>{};
    final lostParts = <LostPart>[];
    final warnings = <ConversionWarning>[];

    void addEntry(String name, Uint8List bytes) {
      if (!outputNames.add(name)) {
        throw ConversionException(
          ConversionErrorCode.invalidArchive,
          'APK entries map to the same module entry',
          detail: name,
        );
      }
      moduleEntries.add(ZipEntryData(name, bytes));
    }

    for (final entry in entries) {
      final name = entry.name;
      if (name == 'AndroidManifest.xml') {
        addEntry('manifest/AndroidManifest.xml', entry.bytes);
        continue;
      }
      if (name == 'resources.pb') {
        addEntry('resources.pb', entry.bytes);
        continue;
      }
      if (_isSignatureEntry(name)) {
        lostParts.add(LostPart(LostPartType.signature, name));
        continue;
      }
      if (_dexPattern.hasMatch(name)) {
        addEntry('dex/$name', entry.bytes);
        continue;
      }
      if (name.startsWith('dex/') ||
          name.startsWith('res/') ||
          name.startsWith('assets/') ||
          name.startsWith('lib/') ||
          name.startsWith('root/')) {
        addEntry(name, entry.bytes);
        continue;
      }
      addEntry('root/$name', entry.bytes);
      warnings.add(
        ConversionWarning(
          ConversionWarningType.unknownFilesKeptUnderRoot,
          detail: name,
        ),
      );
    }
    if (lostParts.isNotEmpty) {
      warnings.add(
        ConversionWarning(
          ConversionWarningType.signatureDropped,
          detail: lostParts.map((p) => p.path).join(', '),
        ),
      );
    }
    return _ModuleBuild(
      entries: moduleEntries,
      lostParts: lostParts,
      warnings: warnings,
    );
  }

  static bool _isSignatureEntry(String name) {
    final upper = name.toUpperCase();
    const prefix = 'META-INF/';
    if (!upper.startsWith(prefix)) return false;
    final rest = upper.substring(prefix.length);
    if (rest.contains('/')) return false;
    return rest == 'MANIFEST.MF' ||
        rest.endsWith('.SF') ||
        rest.endsWith('.RSA') ||
        rest.endsWith('.DSA') ||
        rest.endsWith('.EC');
  }

  static String _baseName(String path) {
    final normalized = path.replaceAll('\\', '/');
    final parts = normalized.split('/');
    return parts.isEmpty ? path : parts.last;
  }
}

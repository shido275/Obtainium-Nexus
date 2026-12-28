import 'dart:io';

import 'package:obtainium/models/app.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';

const Map<String, PackageFormat> _extensionFormats = {
  '.apk': PackageFormat.apk,
  '.xapk': PackageFormat.apk,
  '.apkm': PackageFormat.apk,
  '.apks': PackageFormat.apk,
  '.ipa': PackageFormat.ipa,
  '.exe': PackageFormat.exe,
  '.msi': PackageFormat.msi,
  '.msix': PackageFormat.msix,
  '.msixbundle': PackageFormat.msix,
  '.appx': PackageFormat.msix,
  '.appxbundle': PackageFormat.msix,
  '.dmg': PackageFormat.dmg,
  '.pkg': PackageFormat.pkg,
  '.deb': PackageFormat.deb,
  '.rpm': PackageFormat.rpm,
  '.appimage': PackageFormat.appImage,
  '.flatpak': PackageFormat.flatpak,
  '.flatpakref': PackageFormat.flatpak,
};

const Set<PackageFormat> _windowsFormats = {
  PackageFormat.exe,
  PackageFormat.msi,
  PackageFormat.msix,
};

const Set<PackageFormat> _macosFormats = {PackageFormat.dmg, PackageFormat.pkg};

const Set<PackageFormat> _linuxFormats = {
  PackageFormat.deb,
  PackageFormat.rpm,
  PackageFormat.appImage,
  PackageFormat.flatpak,
};

const Set<String> _debianLikeIds = {
  'debian',
  'ubuntu',
  'linuxmint',
  'mint',
  'pop',
  'elementary',
  'zorin',
  'neon',
  'kali',
  'raspbian',
  'devuan',
  'deepin',
  'kubuntu',
  'xubuntu',
  'lubuntu',
};

const Set<String> _rpmLikeIds = {
  'fedora',
  'rhel',
  'centos',
  'rocky',
  'almalinux',
  'ol',
  'oracle',
  'opensuse',
  'opensuse-leap',
  'opensuse-tumbleweed',
  'suse',
  'sles',
  'mageia',
  'amzn',
  'mandriva',
};

List<String>? _cachedLinuxDistroIds;

String? assetExtension(String nameOrUrl) {
  var value = nameOrUrl.trim();
  if (value.isEmpty) return null;
  final uri = Uri.tryParse(value);
  if (uri != null && uri.hasScheme) {
    value = uri.path;
  }
  value = value.split('?').first.split('#').first.toLowerCase();
  for (final extension in _extensionFormats.keys) {
    if (value.endsWith(extension)) return extension;
  }
  return null;
}

PackageFormat? packageFormatForAssetName(String nameOrUrl) {
  final extension = assetExtension(nameOrUrl);
  return extension == null ? null : _extensionFormats[extension];
}

PackageFormat? packageFormatForAsset(MapEntry<String, String> asset) =>
    packageFormatForAssetName(asset.key) ??
    packageFormatForAssetName(asset.value);

String? standalonePackageExtension(String nameOrUrl) {
  final format = packageFormatForAssetName(nameOrUrl);
  if (format == null || format == PackageFormat.apk) return null;
  return assetExtension(nameOrUrl);
}

bool isStandalonePackageName(String nameOrUrl) {
  final format = packageFormatForAssetName(nameOrUrl);
  return format != null && format != PackageFormat.apk;
}

bool isIpaAssetName(String nameOrUrl) =>
    packageFormatForAssetName(nameOrUrl) == PackageFormat.ipa;

bool isDesktopPackageFormatForOs(PackageFormat format, NexusOs os) =>
    switch (os) {
      NexusOs.windows => _windowsFormats.contains(format),
      NexusOs.macos => _macosFormats.contains(format),
      NexusOs.linux => _linuxFormats.contains(format),
      _ => false,
    };

bool isDesktopPackageAssetForOs(String nameOrUrl, NexusOs os) {
  final format = packageFormatForAssetName(nameOrUrl);
  return format != null && isDesktopPackageFormatForOs(format, os);
}

List<String> parseLinuxDistroIds(String osRelease) {
  final ids = <String>{};
  for (final line in osRelease.split(RegExp(r'\r?\n'))) {
    final match = RegExp(r'^\s*(ID|ID_LIKE)\s*=\s*(.*?)\s*$').firstMatch(line);
    if (match == null) continue;
    var value = match.group(2)!.trim();
    if (value.length >= 2 &&
        ((value.startsWith('"') && value.endsWith('"')) ||
            (value.startsWith("'") && value.endsWith("'")))) {
      value = value.substring(1, value.length - 1);
    }
    for (final id in value.split(RegExp(r'\s+'))) {
      final normalized = id.trim().toLowerCase();
      if (normalized.isNotEmpty) ids.add(normalized);
    }
  }
  return ids.toList(growable: false);
}

List<String> currentLinuxDistroIds() {
  if (NexusPlatform.os != NexusOs.linux) return const [];
  return _cachedLinuxDistroIds ??= _readLinuxDistroIds();
}

List<String> _readLinuxDistroIds() {
  for (final path in const ['/etc/os-release', '/usr/lib/os-release']) {
    try {
      final file = File(path);
      if (file.existsSync()) {
        return parseLinuxDistroIds(file.readAsStringSync());
      }
    } catch (_) {
      continue;
    }
  }
  return const [];
}

bool isDebianLikeDistro(Iterable<String> ids) =>
    ids.any((id) => _debianLikeIds.contains(id.toLowerCase()));

bool isRpmLikeDistro(Iterable<String> ids) =>
    ids.any((id) => _rpmLikeIds.contains(id.toLowerCase()));

List<String> hostPackagePreferenceOrder(
  NexusOs os, {
  Iterable<String> linuxDistroIds = const [],
}) => switch (os) {
  NexusOs.windows => const [
    '.msi',
    '.exe',
    '.msix',
    '.msixbundle',
    '.appx',
    '.appxbundle',
  ],
  NexusOs.macos => const ['.dmg', '.pkg'],
  NexusOs.linux =>
    isDebianLikeDistro(linuxDistroIds)
        ? const ['.deb', '.appimage', '.flatpak', '.flatpakref', '.rpm']
        : isRpmLikeDistro(linuxDistroIds)
        ? const ['.rpm', '.appimage', '.flatpak', '.flatpakref', '.deb']
        : const ['.appimage', '.flatpak', '.flatpakref', '.deb', '.rpm'],
  NexusOs.ios => const ['.ipa'],
  NexusOs.android => const [],
};

List<MapEntry<String, String>> selectHostPackageAssets(
  List<MapEntry<String, String>> assets, {
  NexusOs? os,
}) {
  final hostOs = os ?? NexusPlatform.os;
  if (hostOs == NexusOs.android || assets.isEmpty) return assets;
  if (hostOs == NexusOs.ios) {
    final ipaAssets = assets
        .where((asset) => packageFormatForAsset(asset) == PackageFormat.ipa)
        .toList();
    return ipaAssets.isNotEmpty ? ipaAssets : assets;
  }
  final nativeAssets = assets.where((asset) {
    final format = packageFormatForAsset(asset);
    return format != null && isDesktopPackageFormatForOs(format, hostOs);
  }).toList();
  return nativeAssets.isNotEmpty ? nativeAssets : assets;
}

int defaultPreferredPackageIndex(
  List<MapEntry<String, String>> assets, {
  NexusOs? os,
  List<String>? linuxDistroIds,
}) {
  if (assets.isEmpty) return 0;
  final hostOs = os ?? NexusPlatform.os;
  if (hostOs == NexusOs.android) return assets.length - 1;
  final order = hostPackagePreferenceOrder(
    hostOs,
    linuxDistroIds:
        linuxDistroIds ??
        (hostOs == NexusOs.linux ? currentLinuxDistroIds() : const []),
  );
  for (final extension in order) {
    var match = -1;
    for (var i = 0; i < assets.length; i++) {
      final asset = assets[i];
      final extensionFound =
          assetExtension(asset.key) ?? assetExtension(asset.value);
      if (extensionFound == extension) match = i;
    }
    if (match >= 0) return match;
  }
  return assets.length - 1;
}

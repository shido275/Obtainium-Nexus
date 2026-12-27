import 'package:obtainium/models/app.dart';

class IpaAsset {
  final String name;
  final String url;
  final int? sizeBytes;

  const IpaAsset({required this.name, required this.url, this.sizeBytes});
}

class IpaRelease {
  final String version;
  final String? buildNumber;
  final String? minOsVersion;
  final String? downloadUrl;
  final int? sizeBytes;
  final DateTime? date;

  const IpaRelease({
    required this.version,
    this.buildNumber,
    this.minOsVersion,
    this.downloadUrl,
    this.sizeBytes,
    this.date,
  });
}

class IpaAssetException implements Exception {
  final String message;

  const IpaAssetException(this.message);

  @override
  String toString() => 'IpaAssetException: $message';
}

class IpaAssetSelector {
  static bool isIpaName(String value) {
    final uri = Uri.tryParse(value);
    final path = uri != null && uri.hasScheme ? uri.path : value;
    return path.toLowerCase().endsWith('.ipa');
  }

  static bool isIpaUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return false;
    if (uri.scheme != 'https' && uri.scheme != 'http') return false;
    if (uri.host.isEmpty) return false;
    return uri.path.toLowerCase().endsWith('.ipa');
  }

  static List<IpaAsset> select(
    Iterable<MapEntry<String, String>> assets, {
    String? nameFilter,
    bool invertNameFilter = false,
    String? arch,
    String? format = 'ipa',
  }) {
    final normalizedFormat = (format ?? 'ipa').trim().toLowerCase();
    if (normalizedFormat.isNotEmpty && normalizedFormat != 'ipa') {
      return const [];
    }
    RegExp? filter;
    final rawFilter = nameFilter?.trim() ?? '';
    if (rawFilter.isNotEmpty) {
      try {
        filter = RegExp(rawFilter, caseSensitive: false);
      } on FormatException catch (e) {
        throw IpaAssetException('Invalid asset name filter: ${e.message}');
      }
    }
    final archPattern = _archPattern(arch);
    final result = <IpaAsset>[];
    final seen = <String>{};
    for (final asset in assets) {
      final url = asset.value.trim();
      if (!isIpaUrl(url)) continue;
      final rawName = asset.key.trim();
      final fileName = rawName.isEmpty ? _fileNameFromUrl(url) : rawName;
      if (filter != null) {
        final matches = filter.hasMatch(fileName) || filter.hasMatch(url);
        if (invertNameFilter ? matches : !matches) continue;
      }
      if (archPattern != null &&
          !archPattern.hasMatch(fileName) &&
          !archPattern.hasMatch(url)) {
        continue;
      }
      if (!seen.add(url)) continue;
      result.add(IpaAsset(name: fileName, url: url));
    }
    return result;
  }

  static IpaAsset selectSingle(
    Iterable<MapEntry<String, String>> assets, {
    String? nameFilter,
    bool invertNameFilter = false,
    String? arch,
    String? format = 'ipa',
  }) {
    final matches = select(
      assets,
      nameFilter: nameFilter,
      invertNameFilter: invertNameFilter,
      arch: arch,
      format: format,
    );
    if (matches.isEmpty) {
      throw const IpaAssetException('No matching IPA asset was found');
    }
    return matches.last;
  }

  static RegExp? _archPattern(String? arch) {
    final normalized = arch?.trim().toLowerCase() ?? '';
    if (normalized.isEmpty) return null;
    final alternatives = switch (normalized) {
      'arm64' || 'arm64-v8a' => ['arm64', 'aarch64'],
      'arm64e' => ['arm64e'],
      'x86_64' || 'x64' || 'amd64' => ['x86_64', 'x64', 'simulator'],
      'x86' || 'i386' => ['x86', 'i386'],
      _ => [RegExp.escape(normalized)],
    };
    return RegExp(alternatives.join('|'), caseSensitive: false);
  }

  static String _fileNameFromUrl(String url) {
    final uri = Uri.tryParse(url);
    if (uri == null || uri.pathSegments.isEmpty) return url;
    final last = uri.pathSegments.last;
    return last.isEmpty ? url : last;
  }
}

App markAsIpa(App app) => app.copyWith(packageFormat: PackageFormat.ipa);

bool isIpaApp(App app) => app.packageFormat == PackageFormat.ipa;

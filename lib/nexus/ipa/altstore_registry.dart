import 'package:obtainium/nexus/ipa/altstore_source.dart';

const String altStoreSourcesPrefsKey = 'altStoreSources';

class AltStoreRegistry {
  AltStoreRegistry._();

  static final AltStoreRegistry instance = AltStoreRegistry._();

  static const String identifierPrefix = 'AltStoreSource:';

  final List<String> _repoUrls = [];

  List<String> get repoUrls => List.unmodifiable(_repoUrls);

  static String? _tryNormalize(String url) {
    try {
      return normalizeAltStoreRepoUrl(url);
    } catch (_) {
      return null;
    }
  }

  void replaceAll(Iterable<String> urls) {
    _repoUrls.clear();
    for (final url in urls) {
      final normalized = _tryNormalize(url);
      if (normalized != null && !_repoUrls.contains(normalized)) {
        _repoUrls.add(normalized);
      }
    }
  }

  bool add(String url) {
    final normalized = normalizeAltStoreRepoUrl(url);
    if (_repoUrls.contains(normalized)) return false;
    _repoUrls.add(normalized);
    return true;
  }

  bool remove(String url) {
    final normalized = _tryNormalize(url) ?? url.trim();
    return _repoUrls.remove(normalized);
  }

  void clear() => _repoUrls.clear();

  AltStoreSource? sourceForIdentifier(String identifier) {
    if (!identifier.startsWith(identifierPrefix)) return null;
    final repoUrl = identifier.substring(identifierPrefix.length);
    final normalized = _tryNormalize(repoUrl);
    if (normalized == null) return null;
    return AltStoreSource(repoUrl: normalized);
  }

  AltStoreSource? findForUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.host.isEmpty) return null;
    for (final repoUrl in _repoUrls) {
      final normalized = _tryNormalize(url);
      if (normalized == null) continue;
      if (normalized == repoUrl) {
        return AltStoreSource(repoUrl: repoUrl);
      }
      final repoUri = Uri.parse(repoUrl);
      if (repoUri.host != uri.host) continue;
      if (_normalizedPath(repoUri.path) == _normalizedPath(uri.path)) {
        return AltStoreSource(repoUrl: repoUrl);
      }
    }
    return null;
  }

  static String _normalizedPath(String path) {
    var normalized = path;
    while (normalized.endsWith('/') && normalized.length > 1) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }
}

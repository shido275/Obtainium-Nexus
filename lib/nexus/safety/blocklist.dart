import 'dart:convert';
import 'dart:io';

class BlockedSite {
  final String url;
  final String host;
  final String? reason;
  final DateTime blockedAt;

  const BlockedSite({
    required this.url,
    required this.host,
    this.reason,
    required this.blockedAt,
  });

  Map<String, dynamic> toJson() => {
    'url': url,
    'host': host,
    if (reason != null) 'reason': reason,
    'blockedAt': blockedAt.toUtc().toIso8601String(),
  };

  factory BlockedSite.fromJson(Map<String, dynamic> json) => BlockedSite(
    url: json['url']?.toString() ?? '',
    host: json['host']?.toString() ?? '',
    reason: json['reason'] is String ? json['reason'] as String : null,
    blockedAt:
        DateTime.tryParse(json['blockedAt']?.toString() ?? '')?.toUtc() ??
        DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
  );
}

class RemoteBlocklistEntry {
  final String url;
  final String? reason;

  const RemoteBlocklistEntry({required this.url, this.reason});
}

class BlocklistStore {
  BlocklistStore(this.directory, {this.fileName = 'blocklist.json'});

  final Directory directory;
  final String fileName;
  List<BlockedSite>? _entries;
  String? _remoteUrl;
  bool _loaded = false;

  static String normalizeUrl(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null) return url.trim().toLowerCase();
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final port = uri.hasPort ? ':${uri.port}' : '';
    final path = uri.path.isEmpty || uri.path == '/' ? '' : uri.path;
    final query = uri.hasQuery ? '?${uri.query}' : '';
    return '$scheme://$host$port$path$query';
  }

  static String hostOf(String url) =>
      Uri.tryParse(url.trim())?.host.toLowerCase() ?? '';

  File get _file => File('${directory.path}${Platform.pathSeparator}$fileName');

  Future<void> load({bool force = false}) async {
    if (_loaded && !force) return;
    final file = _file;
    if (!await file.exists()) {
      _entries = [];
      _remoteUrl = null;
      _loaded = true;
      return;
    }
    try {
      final decoded = jsonDecode(await file.readAsString());
      final List<dynamic> rawEntries;
      if (decoded is Map && decoded['entries'] is List) {
        rawEntries = decoded['entries'] as List<dynamic>;
        final rawRemote = decoded['remoteUrl'];
        _remoteUrl = rawRemote is String && rawRemote.trim().isNotEmpty
            ? rawRemote.trim()
            : null;
      } else if (decoded is List) {
        rawEntries = decoded;
        _remoteUrl = null;
      } else {
        rawEntries = const [];
        _remoteUrl = null;
      }
      _entries = rawEntries
          .whereType<Map>()
          .map((entry) => BlockedSite.fromJson(entry.cast<String, dynamic>()))
          .where((entry) => entry.url.isNotEmpty)
          .toList();
    } catch (_) {
      _entries = [];
      _remoteUrl = null;
    }
    _loaded = true;
  }

  Future<void> ensureLoaded() => load();

  List<BlockedSite> get entries => List.unmodifiable(_entries ?? const []);

  String? get remoteUrl => _remoteUrl;

  bool isBlocked(String url) {
    final loaded = _entries;
    if (loaded == null || loaded.isEmpty) return false;
    final normalized = normalizeUrl(url);
    final host = hostOf(url);
    for (final entry in loaded) {
      if (entry.url == normalized) return true;
      if (host.isNotEmpty && entry.host == host) return true;
    }
    return false;
  }

  Future<BlockedSite> add(String url, {String? reason, DateTime? now}) async {
    await load();
    final normalized = normalizeUrl(url);
    final entries = _entries!;
    for (final existing in entries) {
      if (existing.url == normalized) return existing;
    }
    final entry = BlockedSite(
      url: normalized,
      host: hostOf(url),
      reason: reason,
      blockedAt: (now ?? DateTime.now()).toUtc(),
    );
    entries.add(entry);
    await save();
    return entry;
  }

  Future<bool> remove(String url) async {
    await load();
    final normalized = normalizeUrl(url);
    final entries = _entries!;
    final before = entries.length;
    entries.removeWhere((entry) => entry.url == normalized);
    if (entries.length == before) return false;
    await save();
    return true;
  }

  Future<int> removeHost(String host) async {
    await load();
    final normalized = host.trim().toLowerCase();
    final entries = _entries!;
    final before = entries.length;
    entries.removeWhere((entry) => entry.host == normalized);
    final removed = before - entries.length;
    if (removed > 0) await save();
    return removed;
  }

  Future<void> clear() async {
    await load();
    _entries!.clear();
    await save();
  }

  Future<int> addAll(
    Iterable<RemoteBlocklistEntry> entries, {
    DateTime? now,
    String? remoteUrl,
  }) async {
    await load();
    final existing = _entries!;
    final seen = {for (final entry in existing) entry.url};
    final blockedAt = (now ?? DateTime.now()).toUtc();
    final normalizedRemote = remoteUrl?.trim();
    var added = 0;
    for (final entry in entries) {
      final trimmed = entry.url.trim();
      if (trimmed.isEmpty || trimmed.contains('\x00')) continue;
      final uri = Uri.tryParse(trimmed);
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        continue;
      }
      final normalized = normalizeUrl(trimmed);
      if (!seen.add(normalized)) continue;
      final reason = entry.reason?.trim();
      existing.add(
        BlockedSite(
          url: normalized,
          host: hostOf(trimmed),
          reason: reason == null || reason.isEmpty ? null : reason,
          blockedAt: blockedAt,
        ),
      );
      added++;
    }
    final remoteChanged =
        normalizedRemote != null &&
        normalizedRemote.isNotEmpty &&
        normalizedRemote != _remoteUrl;
    if (remoteChanged) _remoteUrl = normalizedRemote;
    if (added > 0 || remoteChanged) await save();
    return added;
  }

  Future<void> save() async {
    await directory.create(recursive: true);
    final file = _file;
    final temp = File('${file.path}.tmp');
    final payload = jsonEncode({
      'version': 1,
      if (_remoteUrl != null) 'remoteUrl': _remoteUrl,
      'entries': (_entries ?? const []).map((entry) => entry.toJson()).toList(),
    });
    await temp.writeAsString(payload, flush: true);
    if (await file.exists()) await file.delete();
    await temp.rename(file.path);
  }
}

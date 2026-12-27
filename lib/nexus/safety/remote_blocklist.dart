import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/safety/blocklist.dart';
import 'package:obtainium/nexus/safety/page_fetcher.dart' show safetyUserAgent;

class RemoteBlocklistException implements Exception {
  final String message;

  const RemoteBlocklistException(this.message);

  @override
  String toString() => 'RemoteBlocklistException: $message';
}

class _BlocklistResponse {
  final int statusCode;
  final Uint8List bodyBytes;

  const _BlocklistResponse({required this.statusCode, required this.bodyBytes});
}

class RemoteBlocklistClient {
  RemoteBlocklistClient({
    http.Client? client,
    this.timeout = const Duration(seconds: 20),
    this.maxBytes = 1024 * 1024,
    this.maxEntries = 5000,
    this.maxRedirects = 3,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;
  final Duration timeout;
  final int maxBytes;
  final int maxEntries;
  final int maxRedirects;

  Future<List<RemoteBlocklistEntry>> fetch(String url) async {
    final uri = Uri.tryParse(url.trim());
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw const RemoteBlocklistException('Blocklist URL must use HTTPS');
    }
    final response = await _getFollowingHttpsRedirects(uri);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw RemoteBlocklistException(
        'Blocklist server returned HTTP ${response.statusCode}',
      );
    }
    final String body;
    try {
      body = utf8.decode(response.bodyBytes);
    } on FormatException {
      throw const RemoteBlocklistException('Blocklist is not valid UTF-8');
    }
    return parse(body);
  }

  Future<_BlocklistResponse> _getFollowingHttpsRedirects(Uri uri) async {
    var current = uri;
    for (var redirect = 0; redirect <= maxRedirects; redirect++) {
      final request = http.Request('GET', current)
        ..followRedirects = false
        ..headers['User-Agent'] = safetyUserAgent;
      late http.StreamedResponse streamed;
      try {
        streamed = await _client.send(request).timeout(timeout);
      } on TimeoutException {
        throw const RemoteBlocklistException('Blocklist request timed out');
      } catch (e) {
        throw RemoteBlocklistException('Blocklist request failed: $e');
      }
      if (streamed.statusCode >= 300 && streamed.statusCode < 400) {
        final location = streamed.headers['location'];
        await streamed.stream.drain<void>();
        if (location == null || location.trim().isEmpty) {
          throw RemoteBlocklistException(
            'Blocklist redirect has no location (HTTP ${streamed.statusCode})',
          );
        }
        final next = current.resolve(location.trim());
        if (next.scheme != 'https' || next.host.isEmpty) {
          throw const RemoteBlocklistException(
            'Blocklist redirect must use HTTPS',
          );
        }
        current = next;
        continue;
      }
      final declaredLength = streamed.headers['content-length'];
      if (declaredLength != null) {
        final parsedLength = int.tryParse(declaredLength.trim());
        if (parsedLength != null && parsedLength > maxBytes) {
          await streamed.stream.drain<void>();
          throw RemoteBlocklistException(
            'Blocklist is larger than $maxBytes bytes',
          );
        }
      }
      final builder = BytesBuilder(copy: false);
      try {
        await for (final chunk in streamed.stream.timeout(timeout)) {
          if (builder.length + chunk.length > maxBytes) {
            throw RemoteBlocklistException(
              'Blocklist is larger than $maxBytes bytes',
            );
          }
          builder.add(chunk);
        }
      } on TimeoutException {
        throw const RemoteBlocklistException('Blocklist request timed out');
      } on RemoteBlocklistException {
        rethrow;
      } catch (e) {
        throw RemoteBlocklistException('Blocklist request failed: $e');
      }
      return _BlocklistResponse(
        statusCode: streamed.statusCode,
        bodyBytes: builder.takeBytes(),
      );
    }
    throw const RemoteBlocklistException('Too many blocklist redirects');
  }

  List<RemoteBlocklistEntry> parse(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) {
      throw const RemoteBlocklistException('Blocklist is empty');
    }
    dynamic decoded;
    var isJson = true;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException {
      decoded = null;
      isJson = false;
    }
    if (!isJson) return _parseText(trimmed);
    final List<dynamic> rawEntries;
    if (decoded is Map) {
      final raw = decoded['entries'];
      if (raw is! List) {
        throw const RemoteBlocklistException(
          'Blocklist JSON must contain an entries list',
        );
      }
      rawEntries = raw;
    } else if (decoded is List) {
      rawEntries = decoded;
    } else {
      throw const RemoteBlocklistException(
        'Blocklist JSON must be a list or an object with entries',
      );
    }
    if (rawEntries.length > maxEntries) {
      throw RemoteBlocklistException(
        'Blocklist has more than $maxEntries entries',
      );
    }
    final result = <RemoteBlocklistEntry>[];
    final seen = <String>{};
    for (final raw in rawEntries) {
      final String? url;
      String? reason;
      if (raw is String) {
        url = raw;
      } else if (raw is Map) {
        final rawUrl = raw['url'];
        if (rawUrl is! String) {
          throw const RemoteBlocklistException(
            'Blocklist entry is missing a url string',
          );
        }
        url = rawUrl;
        final rawReason = raw['reason'];
        if (rawReason is String && rawReason.trim().isNotEmpty) {
          final value = rawReason.trim();
          reason = value.length > 300 ? value.substring(0, 300) : value;
        }
      } else {
        throw const RemoteBlocklistException(
          'Blocklist entries must be strings or objects',
        );
      }
      final entry = _validated(url, reason);
      if (entry == null) continue;
      if (seen.add(entry.url)) result.add(entry);
    }
    return result;
  }

  List<RemoteBlocklistEntry> _parseText(String body) {
    final result = <RemoteBlocklistEntry>[];
    final seen = <String>{};
    var count = 0;
    for (final line in body.split(RegExp(r'\r?\n'))) {
      final trimmed = line.trim();
      if (trimmed.isEmpty || trimmed.startsWith('#')) continue;
      count++;
      if (count > maxEntries) {
        throw RemoteBlocklistException(
          'Blocklist has more than $maxEntries entries',
        );
      }
      final entry = _validated(trimmed, null);
      if (entry == null) continue;
      if (seen.add(entry.url)) result.add(entry);
    }
    return result;
  }

  RemoteBlocklistEntry? _validated(String rawUrl, String? reason) {
    final trimmed = rawUrl.trim();
    if (trimmed.isEmpty || trimmed.contains('\x00')) return null;
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      return null;
    }
    return RemoteBlocklistEntry(
      url: BlocklistStore.normalizeUrl(trimmed),
      reason: reason,
    );
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

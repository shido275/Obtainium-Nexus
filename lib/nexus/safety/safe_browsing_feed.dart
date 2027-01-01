import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/safety/site_scanner.dart';

class SafeBrowsingFeedException implements Exception {
  final String message;

  const SafeBrowsingFeedException(this.message);

  @override
  String toString() => 'SafeBrowsingFeedException: $message';
}

class GoogleSafeBrowsingFeed implements SafeBrowsingFeed {
  GoogleSafeBrowsingFeed({
    required String apiKey,
    http.Client? client,
    String baseUrl = 'https://safebrowsing.googleapis.com/v4',
    this.timeout = const Duration(seconds: 15),
  }) : _apiKey = apiKey.trim(),
       _client = client ?? http.Client(),
       _ownsClient = client == null,
       _baseUri = _parseBaseUrl(baseUrl) {
    if (_apiKey.isEmpty) {
      throw ArgumentError.value(apiKey, 'apiKey', 'must not be empty');
    }
  }

  final String _apiKey;
  final http.Client _client;
  final bool _ownsClient;
  final Uri _baseUri;
  final Duration timeout;

  static Uri _parseBaseUrl(String baseUrl) {
    final parsed = Uri.tryParse(baseUrl.trim());
    if (parsed == null ||
        (parsed.scheme != 'https' && parsed.scheme != 'http') ||
        parsed.host.isEmpty) {
      throw ArgumentError.value(baseUrl, 'baseUrl', 'must be an http(s) URL');
    }
    return parsed;
  }

  Uri _lookupUri() {
    final path = _baseUri.path.endsWith('/')
        ? '${_baseUri.path}threatMatches:find'
        : '${_baseUri.path}/threatMatches:find';
    return _baseUri.replace(path: path, queryParameters: {'key': _apiKey});
  }

  @override
  Future<bool> isUnsafe(Uri url) async {
    if ((url.scheme != 'http' && url.scheme != 'https') || url.host.isEmpty) {
      throw const SafeBrowsingFeedException('URL must be http or https');
    }
    final payload = jsonEncode({
      'client': {'clientId': 'obtainium-nexus', 'clientVersion': '1.0.0'},
      'threatInfo': {
        'threatTypes': [
          'MALWARE',
          'SOCIAL_ENGINEERING',
          'UNWANTED_SOFTWARE',
          'POTENTIALLY_HARMFUL_APPLICATION',
        ],
        'platformTypes': ['ANY_PLATFORM'],
        'threatEntryTypes': ['URL'],
        'threatEntries': [
          {'url': url.toString()},
        ],
      },
    });
    late http.Response response;
    try {
      response = await _client
          .post(
            _lookupUri(),
            headers: const {'Content-Type': 'application/json'},
            body: payload,
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const SafeBrowsingFeedException('Safe Browsing request timed out');
    } catch (e) {
      throw SafeBrowsingFeedException('Safe Browsing request failed: $e');
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw SafeBrowsingFeedException(
        'Safe Browsing returned HTTP ${response.statusCode}',
      );
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(response.body);
    } catch (_) {
      throw const SafeBrowsingFeedException(
        'Safe Browsing returned invalid JSON',
      );
    }
    if (decoded is! Map) {
      throw const SafeBrowsingFeedException(
        'Safe Browsing returned an invalid response',
      );
    }
    final matches = decoded['matches'];
    if (matches == null) return false;
    if (matches is! List) {
      throw const SafeBrowsingFeedException(
        'Safe Browsing returned an invalid matches list',
      );
    }
    return matches.isNotEmpty;
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

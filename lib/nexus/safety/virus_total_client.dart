import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/safety/page_fetcher.dart' show safetyUserAgent;
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/virus_total_exceptions.dart';
import 'package:obtainium/nexus/safety/virus_total_rate_limiter.dart';

const int vtPublicApiPerMinute = 4;
const int vtPublicApiPerDay = 500;
const int vtPublicApiSmallUploadMaxBytes = 32 * 1024 * 1024;
const int vtPublicApiLargeUploadMaxBytes = 650 * 1024 * 1024;

class VirusTotalClient {
  VirusTotalClient({
    required String apiKey,
    http.Client? client,
    String baseUrl = 'https://www.virustotal.com/api/v3',
    VirusTotalRateLimiter? rateLimiter,
    this.timeout = const Duration(seconds: 30),
    this.smallUploadLimitBytes = vtPublicApiSmallUploadMaxBytes,
    this.largeUploadLimitBytes = vtPublicApiLargeUploadMaxBytes,
  }) : _apiKey = apiKey.trim(),
       _client = client ?? http.Client(),
       _ownsClient = client == null,
       _baseUri = Uri.parse(
         baseUrl.endsWith('/')
             ? baseUrl.substring(0, baseUrl.length - 1)
             : baseUrl,
       ),
       _rateLimiter = rateLimiter ?? VirusTotalRateLimiter() {
    if (_apiKey.isEmpty) {
      throw ArgumentError.value(apiKey, 'apiKey', 'must not be empty');
    }
  }

  final String _apiKey;
  final http.Client _client;
  final bool _ownsClient;
  final Uri _baseUri;
  final VirusTotalRateLimiter _rateLimiter;
  final Duration timeout;
  final int smallUploadLimitBytes;
  final int largeUploadLimitBytes;

  int get remainingRequestsToday => _rateLimiter.remainingToday;

  Future<VtFileReport> lookupFileHash(String sha256Hex) async {
    final hash = sha256Hex.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(hash)) {
      throw ArgumentError.value(
        sha256Hex,
        'sha256Hex',
        'must be a SHA-256 hex digest',
      );
    }
    final response = await _get(_endpoint('files/$hash'));
    if (response.statusCode == 404) {
      return VtFileReport(
        sha256: hash,
        stats: VtAnalysisStats.empty,
        known: false,
      );
    }
    final json = _decodeJson(response);
    final attributes = _attributes(json);
    final lastAnalysis = attributes['last_analysis_date'];
    return VtFileReport(
      sha256: hash,
      stats: VtAnalysisStats.fromJson(attributes['last_analysis_stats']),
      known: true,
      meaningfulName: attributes['meaningful_name'] is String
          ? attributes['meaningful_name'] as String
          : null,
      lastAnalysisDate: lastAnalysis is int
          ? DateTime.fromMillisecondsSinceEpoch(
              lastAnalysis * 1000,
              isUtc: true,
            )
          : null,
      permalink: attributes['permalink'] is String
          ? attributes['permalink'] as String
          : null,
    );
  }

  Future<VtUrlReport> lookupUrl(String url) async {
    final target = url.trim();
    final id = base64Url.encode(utf8.encode(target)).replaceAll('=', '');
    final response = await _get(_endpoint('urls/$id'));
    if (response.statusCode == 404) {
      return VtUrlReport(
        url: target,
        stats: VtAnalysisStats.empty,
        known: false,
      );
    }
    final json = _decodeJson(response);
    final attributes = _attributes(json);
    return VtUrlReport(
      url: target,
      stats: VtAnalysisStats.fromJson(attributes['last_analysis_stats']),
      known: true,
      permalink: attributes['permalink'] is String
          ? attributes['permalink'] as String
          : null,
    );
  }

  Future<VtDomainReport> lookupDomain(String domain) async {
    final target = domain.trim().toLowerCase();
    final response = await _get(_endpoint('domains/$target'));
    if (response.statusCode == 404) {
      return VtDomainReport(
        domain: target,
        stats: VtAnalysisStats.empty,
        known: false,
      );
    }
    final json = _decodeJson(response);
    final attributes = _attributes(json);
    return VtDomainReport(
      domain: target,
      stats: VtAnalysisStats.fromJson(attributes['last_analysis_stats']),
      known: true,
    );
  }

  Future<VtUploadResult> uploadFile(File file) async {
    final size = await file.length();
    if (size <= 0) {
      throw const VtApiException('Cannot upload an empty file', statusCode: 0);
    }
    if (size > largeUploadLimitBytes) {
      throw VtFileTooLargeException(size, largeUploadLimitBytes);
    }
    final direct = size <= smallUploadLimitBytes;
    final Uri uploadUri;
    if (direct) {
      uploadUri = _endpoint('files');
    } else {
      final uploadUrlResponse = await _get(_endpoint('files/upload_url'));
      if (uploadUrlResponse.statusCode != 200) {
        throw VtApiException(
          'VirusTotal did not return a large-file upload URL',
          statusCode: uploadUrlResponse.statusCode,
        );
      }
      final json = _decodeJson(uploadUrlResponse);
      final raw = json['data'];
      final parsed = raw is String ? Uri.tryParse(raw) : null;
      if (parsed == null || !_isAllowedUploadUri(parsed)) {
        throw VtApiException(
          'VirusTotal returned an unexpected upload URL',
          statusCode: uploadUrlResponse.statusCode,
        );
      }
      uploadUri = parsed;
    }
    final response = await _postFile(uploadUri, file, includeApiKey: direct);
    final json = _decodeJson(response);
    final data = json['data'];
    final analysisId = data is Map && data['id'] is String
        ? data['id'] as String
        : null;
    if (analysisId == null || analysisId.isEmpty) {
      throw VtApiException(
        'VirusTotal did not return an analysis id',
        statusCode: response.statusCode,
      );
    }
    final digest = await _sha256OfFile(file);
    return VtUploadResult(
      analysisId: analysisId,
      sha256: digest,
      sizeBytes: size,
      usedLargeUpload: !direct,
      uploadedAt: DateTime.now().toUtc(),
    );
  }

  Future<http.Response> _get(Uri uri) async {
    _rateLimiter.consume();
    final http.Response response;
    try {
      response = await _client
          .get(
            uri,
            headers: {
              'x-apikey': _apiKey,
              'accept': 'application/json',
              'user-agent': safetyUserAgent,
            },
          )
          .timeout(timeout);
    } on TimeoutException {
      throw const VtNetworkException('VirusTotal request timed out');
    } on VirusTotalException {
      rethrow;
    } catch (e) {
      throw VtNetworkException('VirusTotal request failed: $e');
    }
    _handleErrorStatus(response);
    return response;
  }

  Future<http.Response> _postFile(
    Uri uri,
    File file, {
    required bool includeApiKey,
  }) async {
    _rateLimiter.consume();
    final request = http.MultipartRequest('POST', uri);
    if (includeApiKey) request.headers['x-apikey'] = _apiKey;
    request.headers['accept'] = 'application/json';
    request.headers['user-agent'] = safetyUserAgent;
    try {
      request.files.add(
        await http.MultipartFile.fromPath(
          'file',
          file.path,
          filename: _basename(file.path),
        ),
      );
      final streamed = await _client.send(request).timeout(timeout);
      final response = await http.Response.fromStream(
        streamed,
      ).timeout(timeout);
      _handleErrorStatus(response);
      return response;
    } on VirusTotalException {
      rethrow;
    } on TimeoutException {
      throw const VtNetworkException('VirusTotal upload timed out');
    } catch (e) {
      throw VtNetworkException('VirusTotal upload failed: $e');
    }
  }

  void _handleErrorStatus(http.Response response) {
    final code = response.statusCode;
    if (code >= 200 && code < 300) return;
    if (code == 404) return;
    final message = _errorMessage(response);
    if (code == 401 || code == 403) {
      throw VtAuthException(
        message.isEmpty ? 'VirusTotal rejected the API key' : message,
        statusCode: code,
      );
    }
    if (code == 429) {
      Duration? retryAfter;
      final header = response.headers['retry-after'];
      final seconds = int.tryParse(header?.trim() ?? '');
      if (seconds != null && seconds >= 0) {
        retryAfter = Duration(seconds: seconds);
      }
      throw VtRateLimitException(
        message.isEmpty ? 'VirusTotal rate limit reached' : message,
        retryAfter: retryAfter,
      );
    }
    throw VtApiException(
      message.isEmpty ? 'VirusTotal request failed with HTTP $code' : message,
      statusCode: code,
    );
  }

  String _errorMessage(http.Response response) {
    try {
      final decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is Map) {
        final error = decoded['error'];
        if (error is Map && error['message'] is String) {
          return error['message'] as String;
        }
      }
    } catch (_) {}
    final body = response.body.trim();
    if (body.isEmpty) return '';
    return body.length > 200 ? body.substring(0, 200) : body;
  }

  Map<String, dynamic> _decodeJson(http.Response response) {
    try {
      final decoded = jsonDecode(
        utf8.decode(response.bodyBytes, allowMalformed: true),
      );
      if (decoded is Map) return decoded.cast<String, dynamic>();
    } catch (_) {}
    throw VtApiException(
      'Malformed VirusTotal response',
      statusCode: response.statusCode,
    );
  }

  Map<String, dynamic> _attributes(Map<String, dynamic> json) {
    final data = json['data'];
    if (data is Map) {
      final attributes = data['attributes'];
      if (attributes is Map) return attributes.cast<String, dynamic>();
    }
    return const {};
  }

  Uri _endpoint(String path) {
    final basePath = _baseUri.path.replaceFirst(RegExp(r'/+$'), '');
    return _baseUri.replace(
      path: '$basePath/$path',
      query: null,
      fragment: null,
    );
  }

  bool _isAllowedUploadUri(Uri uri) {
    if (uri.host.isEmpty) return false;
    if (uri.host == _baseUri.host && uri.scheme == _baseUri.scheme) {
      return true;
    }
    if (uri.scheme != 'https') return false;
    return uri.host == 'virustotal.com' ||
        uri.host == 'www.virustotal.com' ||
        uri.host.endsWith('.virustotal.com');
  }

  String _basename(String path) {
    final segments = Uri.file(path).pathSegments.where((s) => s.isNotEmpty);
    return segments.isEmpty ? 'upload.bin' : segments.last;
  }

  Future<String> _sha256OfFile(File file) async {
    final output = _DigestSink();
    final input = sha256.startChunkedConversion(output);
    await for (final chunk in file.openRead()) {
      input.add(chunk);
    }
    input.close();
    final digest = output.value;
    if (digest == null) {
      throw const VtApiException('Could not hash file', statusCode: 0);
    }
    return digest.toString();
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

class _DigestSink implements Sink<Digest> {
  Digest? value;

  @override
  void add(Digest data) {
    value = data;
  }

  @override
  void close() {}
}

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/sources/custom_source_errors.dart';

class CustomSourceSafetyPolicy {
  const CustomSourceSafetyPolicy({
    this.requestTimeout = const Duration(seconds: 15),
    this.maxResponseBytes = 2 * 1024 * 1024,
    this.maxRedirects = 5,
    this.maxRequestSteps = 8,
  });

  final Duration requestTimeout;
  final int maxResponseBytes;
  final int maxRedirects;
  final int maxRequestSteps;

  void validate() {
    if (requestTimeout <= Duration.zero) {
      throw ArgumentError.value(
        requestTimeout,
        'requestTimeout',
        'must be positive',
      );
    }
    if (maxResponseBytes < 1) {
      throw ArgumentError.value(
        maxResponseBytes,
        'maxResponseBytes',
        'must be positive',
      );
    }
    if (maxRedirects < 0) {
      throw ArgumentError.value(maxRedirects, 'maxRedirects', 'must be >= 0');
    }
    if (maxRequestSteps < 1) {
      throw ArgumentError.value(
        maxRequestSteps,
        'maxRequestSteps',
        'must be >= 1',
      );
    }
  }
}

class HostAllowList {
  HostAllowList(Iterable<String> patterns)
    : patterns = List.unmodifiable(
        patterns.map(_normalizePattern).where((p) => p.isNotEmpty),
      );

  static final RegExp _hostnamePattern = RegExp(
    r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*$',
  );

  final List<String> patterns;

  static String _normalizePattern(String raw) =>
      raw.trim().toLowerCase().replaceAll(RegExp(r'\.+$'), '');

  static String _normalizeHost(String raw) {
    var host = raw.trim().toLowerCase();
    if (host.startsWith('[') && host.endsWith(']')) {
      host = host.substring(1, host.length - 1);
    }
    return host.replaceAll(RegExp(r'\.+$'), '');
  }

  static String? validatePattern(String pattern) {
    final normalized = _normalizePattern(pattern);
    if (normalized.isEmpty) return tr('customSourceErrorHostPatternEmpty');
    var candidate = normalized;
    if (candidate.startsWith('*.')) {
      candidate = candidate.substring(2);
    }
    if (candidate.isEmpty || candidate.contains('*')) {
      return tr('customSourceErrorHostPatternWildcard', args: [pattern]);
    }
    if (!_hostnamePattern.hasMatch(candidate)) {
      return tr('customSourceErrorHostPatternInvalid', args: [pattern]);
    }
    return null;
  }

  bool allows(String host) {
    final normalized = _normalizeHost(host);
    if (normalized.isEmpty) return false;
    for (final pattern in patterns) {
      if (pattern.startsWith('*.')) {
        final suffix = pattern.substring(1);
        if (normalized.length > suffix.length && normalized.endsWith(suffix)) {
          return true;
        }
      } else if (normalized == pattern) {
        return true;
      }
    }
    return false;
  }
}

bool isPrivateOrLocalHost(String host) {
  var normalized = host.trim().toLowerCase();
  if (normalized.startsWith('[') && normalized.endsWith(']')) {
    normalized = normalized.substring(1, normalized.length - 1);
  }
  normalized = normalized.replaceAll(RegExp(r'\.+$'), '');
  if (normalized.isEmpty) return true;
  if (normalized == 'localhost' ||
      normalized.endsWith('.localhost') ||
      normalized == 'localhost.localdomain' ||
      normalized.endsWith('.local') ||
      normalized.endsWith('.internal') ||
      normalized.endsWith('.localdomain') ||
      normalized == 'metadata.google.internal') {
    return true;
  }
  final address = InternetAddress.tryParse(normalized);
  if (address != null) {
    final bytes = address.rawAddress;
    if (bytes.length == 4) return _isPrivateIpv4(bytes);
    if (bytes.length == 16) return _isPrivateIpv6(bytes);
  }
  if (RegExp(r'^[0-9.]+$').hasMatch(normalized) ||
      RegExp(r'^0x[0-9a-f]+$').hasMatch(normalized)) {
    return true;
  }
  return false;
}

bool _isPrivateIpv4(List<int> bytes) {
  final a = bytes[0];
  final b = bytes[1];
  if (a == 0 || a == 10 || a == 127) return true;
  if (a == 100 && b >= 64 && b <= 127) return true;
  if (a == 169 && b == 254) return true;
  if (a == 172 && b >= 16 && b <= 31) return true;
  if (a == 192 && b == 168) return true;
  if (a == 192 && b == 0 && bytes[2] == 0) return true;
  if (a >= 224) return true;
  return false;
}

bool _isPrivateIpv6(List<int> bytes) {
  var allZeroPrefix = true;
  for (var i = 0; i < 10; i++) {
    if (bytes[i] != 0) {
      allZeroPrefix = false;
      break;
    }
  }
  if (allZeroPrefix) {
    if (bytes[10] == 0xff && bytes[11] == 0xff) {
      return _isPrivateIpv4(bytes.sublist(12));
    }
    if (bytes[10] == 0 &&
        bytes[11] == 0 &&
        bytes[12] == 0 &&
        bytes[13] == 0 &&
        bytes[14] == 0 &&
        bytes[15] <= 1) {
      return true;
    }
    final compatibleNonZero =
        bytes[10] != 0 ||
        bytes[11] != 0 ||
        bytes[12] != 0 ||
        bytes[13] != 0 ||
        bytes[14] != 0 ||
        bytes[15] != 0;
    if (compatibleNonZero) {
      return _isPrivateIpv4(bytes.sublist(12));
    }
  }
  if ((bytes[0] & 0xfe) == 0xfc) return true;
  if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80) return true;
  if (bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0xc0) return true;
  if (bytes[0] == 0xff) return true;
  return false;
}

class SafeHttpResponse {
  const SafeHttpResponse({
    required this.requestUri,
    required this.finalUri,
    required this.statusCode,
    required this.headers,
    required this.body,
    required this.redirectChain,
  });

  final Uri requestUri;
  final Uri finalUri;
  final int statusCode;
  final Map<String, String> headers;
  final String body;
  final List<Uri> redirectChain;
}

class SafeHttpFetcher {
  SafeHttpFetcher({
    required this.client,
    List<String>? allowedHosts,
    this.allowPrivateHosts = false,
    this.policy = const CustomSourceSafetyPolicy(),
  }) : _allowedHosts = allowedHosts == null
           ? null
           : HostAllowList(allowedHosts) {
    policy.validate();
  }

  final http.Client client;
  final HostAllowList? _allowedHosts;
  final bool allowPrivateHosts;
  final CustomSourceSafetyPolicy policy;

  static const Set<int> _redirectStatuses = {301, 302, 303, 307, 308};

  void validateUri(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    if (scheme != 'http' && scheme != 'https') {
      throw CustomSourceException(
        CustomSourceErrorCodes.invalidScheme,
        tr('customSourceErrorBlockedScheme', args: ['$uri']),
      );
    }
    final host = uri.host;
    if (host.isEmpty) {
      throw CustomSourceException(
        CustomSourceErrorCodes.invalidUrl,
        tr('customSourceErrorUrlNoHost', args: ['$uri']),
      );
    }
    if (!allowPrivateHosts && isPrivateOrLocalHost(host)) {
      throw CustomSourceException(
        CustomSourceErrorCodes.privateHostBlocked,
        tr('customSourceErrorPrivateHostBlocked', args: [host]),
      );
    }
    final allowList = _allowedHosts;
    if (allowList != null && !allowList.allows(host)) {
      throw CustomSourceException(
        CustomSourceErrorCodes.hostNotAllowed,
        tr('customSourceErrorHostNotAllowed', args: [host]),
      );
    }
  }

  Future<SafeHttpResponse> fetch(
    Uri initialUri, {
    String method = 'GET',
    Map<String, String>? headers,
    String? body,
  }) async {
    final normalizedMethod = method.toUpperCase();
    if (normalizedMethod != 'GET' && normalizedMethod != 'POST') {
      throw CustomSourceException(
        CustomSourceErrorCodes.invalidUrl,
        tr('customSourceErrorUnsupportedMethod', args: [method]),
      );
    }
    var currentUri = initialUri;
    var currentMethod = normalizedMethod;
    var currentBody = currentMethod == 'GET' ? null : body;
    final currentHeaders = Map<String, String>.from(headers ?? const {});
    final redirectChain = <Uri>[];
    var redirects = 0;
    while (true) {
      validateUri(currentUri);
      final request = http.Request(currentMethod, currentUri)
        ..followRedirects = false;
      currentHeaders.forEach((key, value) {
        request.headers[key] = value;
      });
      if (currentBody != null) {
        request.body = currentBody;
      }
      http.StreamedResponse streamed;
      try {
        streamed = await client.send(request).timeout(policy.requestTimeout);
      } on TimeoutException {
        throw CustomSourceException(
          CustomSourceErrorCodes.timeout,
          tr(
            'customSourceErrorRequestTimeout',
            args: ['${policy.requestTimeout.inMilliseconds}', '$currentUri'],
          ),
        );
      } on CustomSourceException {
        rethrow;
      } catch (e) {
        throw CustomSourceException(
          CustomSourceErrorCodes.networkError,
          tr('customSourceErrorNetworkFailed', args: ['$currentUri', '$e']),
        );
      }
      final status = streamed.statusCode;
      if (_redirectStatuses.contains(status)) {
        final location = _headerValue(streamed.headers, 'location');
        await _discard(streamed.stream);
        if (location == null || location.trim().isEmpty) {
          throw CustomSourceException(
            CustomSourceErrorCodes.httpError,
            tr('customSourceErrorRedirectNoLocation', args: ['$currentUri']),
          );
        }
        redirects++;
        if (redirects > policy.maxRedirects) {
          throw CustomSourceException(
            CustomSourceErrorCodes.tooManyRedirects,
            tr(
              'customSourceErrorTooManyRedirects',
              args: ['${policy.maxRedirects}', '$initialUri'],
            ),
          );
        }
        final Uri nextUri;
        try {
          nextUri = currentUri.resolve(location.trim());
        } on FormatException {
          throw CustomSourceException(
            CustomSourceErrorCodes.httpError,
            tr('customSourceErrorRedirectBadLocation', args: ['$currentUri']),
          );
        }
        redirectChain.add(nextUri);
        final nextMethod = _redirectMethod(status, currentMethod);
        if (nextMethod != currentMethod) {
          currentMethod = nextMethod;
          currentBody = null;
        }
        currentUri = nextUri;
        continue;
      }
      if (status < 200 || status >= 300) {
        await _discard(streamed.stream);
        throw CustomSourceException(
          CustomSourceErrorCodes.httpError,
          tr('customSourceErrorHttpStatus', args: ['$status', '$currentUri']),
          data: {'statusCode': status},
        );
      }
      final builder = BytesBuilder(copy: false);
      var total = 0;
      try {
        await for (final chunk in streamed.stream.timeout(
          policy.requestTimeout,
        )) {
          total += chunk.length;
          if (total > policy.maxResponseBytes) {
            throw CustomSourceException(
              CustomSourceErrorCodes.responseTooLarge,
              tr(
                'customSourceErrorResponseTooLarge',
                args: ['$currentUri', '${policy.maxResponseBytes}'],
              ),
            );
          }
          builder.add(chunk);
        }
      } on TimeoutException {
        throw CustomSourceException(
          CustomSourceErrorCodes.timeout,
          tr('customSourceErrorReadTimeout', args: ['$currentUri']),
        );
      }
      final bytes = builder.takeBytes();
      final decoded = _decodeBody(
        bytes,
        _headerValue(streamed.headers, 'content-type'),
      );
      return SafeHttpResponse(
        requestUri: initialUri,
        finalUri: currentUri,
        statusCode: status,
        headers: Map.unmodifiable(streamed.headers),
        body: decoded,
        redirectChain: List.unmodifiable(redirectChain),
      );
    }
  }

  static String _redirectMethod(int status, String currentMethod) {
    if (status == 303) return 'GET';
    if ((status == 301 || status == 302) && currentMethod == 'POST') {
      return 'GET';
    }
    return currentMethod;
  }

  static String? _headerValue(Map<String, String> headers, String name) {
    final lower = name.toLowerCase();
    for (final entry in headers.entries) {
      if (entry.key.toLowerCase() == lower) return entry.value;
    }
    return null;
  }

  static Future<void> _discard(Stream<List<int>> stream) async {
    try {
      await stream.drain<void>();
    } catch (_) {
      return;
    }
  }

  static String _decodeBody(Uint8List bytes, String? contentType) {
    String? charset;
    if (contentType != null) {
      final match = RegExp(
        r'charset\s*=\s*"?([^;"\s]+)"?',
        caseSensitive: false,
      ).firstMatch(contentType);
      charset = match?.group(1)?.toLowerCase();
    }
    if (charset == 'iso-8859-1' ||
        charset == 'latin1' ||
        charset == 'latin-1') {
      return latin1.decode(bytes);
    }
    return utf8.decode(bytes, allowMalformed: true);
  }
}

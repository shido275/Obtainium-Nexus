import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:easy_localization/easy_localization.dart';
import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/safety/safety_models.dart';

const String safetyUserAgent = 'ObtainiumNexusLinkScanner/1.0';

enum PageFetchErrorKind {
  invalidUrl,
  unsupportedScheme,
  network,
  timeout,
  tooManyRedirects,
  redirectLoop,
  tooLarge,
  disallowedByRobots,
}

class PageFetchException implements Exception {
  final PageFetchErrorKind kind;
  final String message;
  final int? statusCode;
  final Uri? url;

  const PageFetchException(
    this.kind,
    this.message, {
    this.statusCode,
    this.url,
  });

  @override
  String toString() => 'PageFetchException(${kind.name}): $message';
}

class FetchedPage {
  final Uri requestedUrl;
  final Uri finalUrl;
  final int statusCode;
  final String body;
  final Uint8List bytes;
  final List<RedirectHop> redirects;
  final Map<String, String> headers;

  const FetchedPage({
    required this.requestedUrl,
    required this.finalUrl,
    required this.statusCode,
    required this.body,
    required this.bytes,
    required this.redirects,
    required this.headers,
  });

  bool get isSuccessful => statusCode >= 200 && statusCode < 300;

  String? get contentType => headers['content-type'];

  bool get isHtml {
    final type = contentType?.toLowerCase() ?? '';
    if (type.contains('html') || type.contains('xhtml')) return true;
    if (type.isNotEmpty && !type.contains('xml') && !type.contains('text/')) {
      return false;
    }
    final sample = body.trimLeft().toLowerCase();
    return sample.startsWith('<!doctype html') ||
        sample.startsWith('<html') ||
        sample.contains('<body') ||
        sample.contains('<a ');
  }
}

class PageFetcher {
  PageFetcher({
    http.Client? client,
    this.maxBytes = 2 * 1024 * 1024,
    this.maxRedirects = 8,
    this.timeout = const Duration(seconds: 15),
    this.userAgent = safetyUserAgent,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null;

  final http.Client _client;
  final bool _ownsClient;
  final int maxBytes;
  final int maxRedirects;
  final Duration timeout;
  final String userAgent;

  static const Set<int> _redirectStatuses = {301, 302, 303, 307, 308};

  Future<FetchedPage> fetch(Uri url) async {
    if (url.scheme != 'http' && url.scheme != 'https') {
      throw PageFetchException(
        PageFetchErrorKind.unsupportedScheme,
        tr('safetyErrorOnlyHttp'),
        url: url,
      );
    }
    if (url.host.isEmpty) {
      throw PageFetchException(
        PageFetchErrorKind.invalidUrl,
        tr('safetyErrorNoHost'),
        url: url,
      );
    }
    var current = url;
    final redirects = <RedirectHop>[];
    final visited = <String>{};
    for (var hop = 0; hop <= maxRedirects; hop++) {
      if (!visited.add(current.toString())) {
        throw PageFetchException(
          PageFetchErrorKind.redirectLoop,
          tr('safetyErrorRedirectLoop'),
          url: current,
        );
      }
      final request = http.Request('GET', current)
        ..followRedirects = false
        ..headers.addAll({
          'user-agent': userAgent,
          'accept':
              'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
          'accept-encoding': 'identity',
        });
      final http.StreamedResponse response;
      try {
        response = await _client.send(request).timeout(timeout);
      } on TimeoutException {
        throw PageFetchException(
          PageFetchErrorKind.timeout,
          tr('safetyErrorTimeout'),
          url: current,
        );
      } catch (e) {
        throw PageFetchException(
          PageFetchErrorKind.network,
          tr('safetyErrorUnreachable', args: ['$e']),
          url: current,
        );
      }
      if (_redirectStatuses.contains(response.statusCode)) {
        final location = response.headers['location'];
        await _discard(response);
        if (location == null || location.trim().isEmpty) {
          throw PageFetchException(
            PageFetchErrorKind.network,
            tr('safetyErrorRedirectNoTarget'),
            statusCode: response.statusCode,
            url: current,
          );
        }
        if (hop == maxRedirects) {
          throw PageFetchException(
            PageFetchErrorKind.tooManyRedirects,
            tr('safetyErrorTooManyRedirects'),
            url: current,
          );
        }
        final target = current.resolve(location.trim());
        if (target.scheme != 'http' && target.scheme != 'https') {
          throw PageFetchException(
            PageFetchErrorKind.unsupportedScheme,
            tr('safetyErrorRedirectUnsupported'),
            url: target,
          );
        }
        redirects.add(
          RedirectHop(
            from: current,
            to: target,
            statusCode: response.statusCode,
          ),
        );
        current = target;
        continue;
      }
      final declaredLength = response.contentLength;
      if (declaredLength != null && declaredLength > maxBytes) {
        await _discard(response);
        throw PageFetchException(
          PageFetchErrorKind.tooLarge,
          tr('safetyErrorPageTooLarge'),
          url: current,
        );
      }
      final builder = BytesBuilder(copy: false);
      try {
        await for (final chunk in response.stream.timeout(timeout)) {
          if (builder.length + chunk.length > maxBytes) {
            throw PageFetchException(
              PageFetchErrorKind.tooLarge,
              tr('safetyErrorPageTooLarge'),
              url: current,
            );
          }
          builder.add(chunk);
        }
      } on PageFetchException {
        rethrow;
      } on TimeoutException {
        throw PageFetchException(
          PageFetchErrorKind.timeout,
          tr('safetyErrorReadTimeout'),
          url: current,
        );
      } catch (e) {
        throw PageFetchException(
          PageFetchErrorKind.network,
          tr('safetyErrorReadFailed', args: ['$e']),
          url: current,
        );
      }
      final bytes = builder.takeBytes();
      final headers = <String, String>{};
      response.headers.forEach((key, value) {
        headers[key.toLowerCase()] = value;
      });
      return FetchedPage(
        requestedUrl: url,
        finalUrl: current,
        statusCode: response.statusCode,
        body: utf8.decode(bytes, allowMalformed: true),
        bytes: bytes,
        redirects: redirects,
        headers: headers,
      );
    }
    throw PageFetchException(
      PageFetchErrorKind.tooManyRedirects,
      tr('safetyErrorTooManyRedirects'),
      url: current,
    );
  }

  Future<void> _discard(http.StreamedResponse response) async {
    try {
      await response.stream.listen(null).cancel();
    } catch (_) {}
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

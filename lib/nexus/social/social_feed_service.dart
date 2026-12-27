import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/social/social_feed_models.dart';
import 'package:obtainium/nexus/social/social_feed_parser.dart';

const String socialFeedUserAgent = 'ObtainiumNexus/1.0 (RSS reader)';

class SocialFeedService {
  SocialFeedService({
    http.Client? client,
    DateTime Function()? clock,
    this.timeout = const Duration(seconds: 20),
    this.maxBytes = socialMaxFeedBytes,
    this.maxEntriesPerFeed = socialMaxEntriesPerFeed,
    this.maxRedirects = 5,
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _clock = clock ?? DateTime.now;

  final http.Client _client;
  final bool _ownsClient;
  final DateTime Function() _clock;
  final Duration timeout;
  final int maxBytes;
  final int maxEntriesPerFeed;
  final int maxRedirects;

  Future<SocialFeedFetchResult> fetchSource(SocialFeedSource source) async {
    final normalizedUrl = normalizeSocialFeedUrl(source.url);
    final uri = Uri.parse(normalizedUrl);
    final response = await _download(uri);
    final decoded = _decodeBody(response.bodyBytes);
    final parsed = SocialFeedParser.parse(
      decoded,
      feedUrl: response.finalUrl,
      sourceId: source.id,
      maxEntries: maxEntriesPerFeed,
    );
    return SocialFeedFetchResult(
      source: source,
      feedTitle: parsed.feedTitle,
      entries: parsed.entries,
      fetchedAt: _clock().toUtc(),
    );
  }

  Future<List<SocialFeedFetchResult>> fetchAll(
    Iterable<SocialFeedSource> sources,
  ) {
    final list = sources.toList(growable: false);
    return Future.wait(
      list.map((source) async {
        try {
          return await fetchSource(source);
        } on SocialFeedException catch (e) {
          return SocialFeedFetchResult(
            source: source,
            fetchedAt: _clock().toUtc(),
            error: e,
          );
        } catch (e, stackTrace) {
          AppLogger.warn(
            'Social feed fetch failed for ${source.url}: $e\n$stackTrace',
          );
          return SocialFeedFetchResult(
            source: source,
            fetchedAt: _clock().toUtc(),
            error: SocialFeedException(
              SocialFeedErrorKind.unexpected,
              'Unexpected feed error: $e',
            ),
          );
        }
      }),
    );
  }

  Future<_SocialFeedResponse> _download(Uri uri) async {
    final request = http.Request('GET', uri)
      ..followRedirects = true
      ..maxRedirects = maxRedirects
      ..headers['User-Agent'] = socialFeedUserAgent
      ..headers['Accept'] =
          'application/atom+xml, application/rss+xml, '
          'application/rdf+xml, application/xml;q=0.9, '
          'text/xml;q=0.9, */*;q=0.5';
    http.StreamedResponse response;
    try {
      response = await _client.send(request).timeout(timeout);
    } on TimeoutException {
      throw const SocialFeedException(
        SocialFeedErrorKind.timeout,
        'The feed request timed out',
      );
    } on SocialFeedException {
      rethrow;
    } catch (e) {
      throw SocialFeedException(
        SocialFeedErrorKind.network,
        'Could not reach the feed server: $e',
      );
    }
    if (response.statusCode < 200 || response.statusCode >= 300) {
      await _drain(response);
      throw SocialFeedException(
        SocialFeedErrorKind.httpStatus,
        'The feed server returned HTTP ${response.statusCode}',
        statusCode: response.statusCode,
      );
    }
    final declaredLength = response.headers['content-length'];
    if (declaredLength != null) {
      final length = int.tryParse(declaredLength.trim());
      if (length != null && length > maxBytes) {
        await _drain(response);
        throw SocialFeedException(
          SocialFeedErrorKind.tooLarge,
          'The feed is larger than $maxBytes bytes',
        );
      }
    }
    final builder = BytesBuilder(copy: false);
    try {
      await for (final chunk in response.stream.timeout(timeout)) {
        if (builder.length + chunk.length > maxBytes) {
          throw SocialFeedException(
            SocialFeedErrorKind.tooLarge,
            'The feed is larger than $maxBytes bytes',
          );
        }
        builder.add(chunk);
      }
    } on TimeoutException {
      throw const SocialFeedException(
        SocialFeedErrorKind.timeout,
        'The feed request timed out',
      );
    } on SocialFeedException {
      rethrow;
    } catch (e) {
      throw SocialFeedException(
        SocialFeedErrorKind.network,
        'Could not read the feed response: $e',
      );
    }
    final finalUrl = response.request?.url;
    return _SocialFeedResponse(
      bodyBytes: builder.takeBytes(),
      finalUrl: finalUrl == null || finalUrl.host.isEmpty ? uri : finalUrl,
    );
  }

  Future<void> _drain(http.StreamedResponse response) async {
    try {
      await response.stream.drain<void>();
    } catch (_) {}
  }

  String _decodeBody(Uint8List bytes) {
    if (bytes.isEmpty) return '';
    if (bytes.length >= 2) {
      if (bytes[0] == 0xFF && bytes[1] == 0xFE) {
        return _decodeUtf16(bytes.sublist(2), littleEndian: true);
      }
      if (bytes[0] == 0xFE && bytes[1] == 0xFF) {
        return _decodeUtf16(bytes.sublist(2), littleEndian: false);
      }
    }
    var body = bytes;
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      body = bytes.sublist(3);
    }
    final head = ascii
        .decode(body.take(256).toList(), allowInvalid: true)
        .toLowerCase();
    if (head.contains('iso-8859-1') || head.contains('latin1')) {
      return latin1.decode(body);
    }
    return utf8.decode(body, allowMalformed: true);
  }

  String _decodeUtf16(List<int> bytes, {required bool littleEndian}) {
    final units = <int>[];
    for (var i = 0; i + 1 < bytes.length; i += 2) {
      units.add(
        littleEndian
            ? bytes[i] | (bytes[i + 1] << 8)
            : (bytes[i] << 8) | bytes[i + 1],
      );
    }
    return String.fromCharCodes(units);
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

class _SocialFeedResponse {
  final Uint8List bodyBytes;
  final Uri finalUrl;

  const _SocialFeedResponse({required this.bodyBytes, required this.finalUrl});
}

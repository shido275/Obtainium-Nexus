import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/safety/page_fetcher.dart' show safetyUserAgent;
import 'package:obtainium/nexus/safety/safety_models.dart';

class RdapClient {
  RdapClient({
    http.Client? client,
    this.baseUrl = 'https://rdap.org/domain/',
    DateTime Function()? now,
    this.timeout = const Duration(seconds: 10),
  }) : _client = client ?? http.Client(),
       _ownsClient = client == null,
       _now = now ?? DateTime.now;

  final http.Client _client;
  final bool _ownsClient;
  final String baseUrl;
  final DateTime Function() _now;
  final Duration timeout;

  Future<DomainAgeResult> lookup(String domain) async {
    final normalized = domain.trim().toLowerCase();
    if (normalized.isEmpty) {
      return DomainAgeResult.unavailable(domain, error: 'emptyDomain');
    }
    final base = baseUrl.endsWith('/') ? baseUrl : '$baseUrl/';
    final uri = Uri.tryParse('$base${Uri.encodeComponent(normalized)}');
    if (uri == null) {
      return DomainAgeResult.unavailable(normalized, error: 'invalidUrl');
    }
    try {
      final response = await _client
          .get(
            uri,
            headers: {
              'accept': 'application/rdap+json, application/json',
              'user-agent': safetyUserAgent,
            },
          )
          .timeout(timeout);
      if (response.statusCode == 404) {
        return DomainAgeResult.unavailable(normalized, error: 'notFound');
      }
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return DomainAgeResult.unavailable(
          normalized,
          error: 'http${response.statusCode}',
        );
      }
      final Object? decoded;
      try {
        decoded = jsonDecode(
          utf8.decode(response.bodyBytes, allowMalformed: true),
        );
      } on FormatException {
        return DomainAgeResult.unavailable(normalized, error: 'badPayload');
      }
      if (decoded is! Map) {
        return DomainAgeResult.unavailable(normalized, error: 'badPayload');
      }
      final events = decoded['events'];
      DateTime? registered;
      if (events is List) {
        for (final event in events) {
          if (event is! Map) continue;
          final action = event['eventAction']?.toString().toLowerCase();
          if (action != 'registration') continue;
          final date = DateTime.tryParse(event['eventDate']?.toString() ?? '');
          if (date != null) {
            registered = date.toUtc();
            break;
          }
        }
      }
      if (registered == null) {
        return DomainAgeResult.unavailable(
          normalized,
          error: 'noRegistrationEvent',
        );
      }
      final days = _now().toUtc().difference(registered).inDays;
      return DomainAgeResult(
        domain: normalized,
        registeredAt: registered,
        ageDays: days < 0 ? 0 : days,
        available: true,
      );
    } on TimeoutException {
      return DomainAgeResult.unavailable(normalized, error: 'timeout');
    } catch (e) {
      return DomainAgeResult.unavailable(normalized, error: e.toString());
    }
  }

  void close() {
    if (_ownsClient) _client.close();
  }
}

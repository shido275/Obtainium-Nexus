import 'dart:convert';

import 'package:obtainium/nexus/cloud/cloud_models.dart';

class SupabaseConfig {
  const SupabaseConfig({required this.projectUrl, required this.anonKey});

  static const String buildTimeUrl = String.fromEnvironment(
    'NEXUS_SUPABASE_URL',
  );
  static const String buildTimeAnonKey = String.fromEnvironment(
    'NEXUS_SUPABASE_ANON_KEY',
  );
  static const String anonKeyOnlyWarning =
      'Use the anon (public) key only. Never ship the service role key.';

  final String projectUrl;
  final String anonKey;

  static SupabaseConfig? tryFromBuildTime() {
    if (buildTimeUrl.trim().isEmpty && buildTimeAnonKey.trim().isEmpty) {
      return null;
    }
    return SupabaseConfig.parse(
      projectUrl: buildTimeUrl,
      anonKey: buildTimeAnonKey,
    );
  }

  static SupabaseConfig parse({
    required String projectUrl,
    required String anonKey,
  }) {
    final normalizedUrl = normalizeProjectUrl(projectUrl);
    final key = anonKey.trim();
    validateAnonKey(key);
    return SupabaseConfig(projectUrl: normalizedUrl, anonKey: key);
  }

  static String normalizeProjectUrl(String value) {
    final trimmed = value.trim();
    if (trimmed.isEmpty) {
      throw const CloudConfigException('Supabase project URL is required.');
    }
    final uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw const CloudConfigException('Supabase project URL is not valid.');
    }
    final isHttps = uri.scheme == 'https';
    final isLocalHttp =
        uri.scheme == 'http' &&
        (uri.host == 'localhost' ||
            uri.host == '127.0.0.1' ||
            uri.host == '::1');
    if (!isHttps && !isLocalHttp) {
      throw const CloudConfigException(
        'Supabase project URL must use https (http is allowed only for localhost).',
      );
    }
    if (uri.userInfo.isNotEmpty || uri.hasQuery || uri.hasFragment) {
      throw const CloudConfigException(
        'Supabase project URL must be the project origin only.',
      );
    }
    if (uri.path.isNotEmpty && uri.path != '/') {
      throw const CloudConfigException(
        'Supabase project URL must be the project origin only.',
      );
    }
    return uri.origin;
  }

  static void validateAnonKey(String key) {
    if (key.isEmpty) {
      throw const CloudConfigException('Supabase anon key is required.');
    }
    if (key.startsWith('sb_secret_')) {
      throw const CloudConfigException(anonKeyOnlyWarning);
    }
    if (key.startsWith('sb_publishable_')) {
      if (key.length < 20) {
        throw const CloudConfigException('Supabase anon key is not valid.');
      }
      return;
    }
    final parts = key.split('.');
    if (parts.length != 3 || parts.any((part) => part.isEmpty)) {
      throw const CloudConfigException('Supabase anon key is not a valid JWT.');
    }
    final Map<String, dynamic> payload;
    try {
      final normalized = base64Url.normalize(parts[1]);
      final decoded = utf8.decode(base64Url.decode(normalized));
      final raw = jsonDecode(decoded);
      if (raw is! Map) {
        throw const FormatException('Not a JSON object');
      }
      payload = Map<String, dynamic>.from(raw);
    } catch (_) {
      throw const CloudConfigException('Supabase anon key is not a valid JWT.');
    }
    final role = payload['role'];
    if (role == 'service_role') {
      throw const CloudConfigException(anonKeyOnlyWarning);
    }
    if (role != 'anon') {
      throw const CloudConfigException(
        'Supabase key must be the anon (public) key.',
      );
    }
  }

  String get authUrl => '$projectUrl/auth/v1';

  String get restUrl => '$projectUrl/rest/v1';

  String get functionsUrl => '$projectUrl/functions/v1';

  Map<String, String> headers({String? accessToken, bool json = false}) => {
    'apikey': anonKey,
    'Authorization': 'Bearer ${accessToken ?? anonKey}',
    'Accept': 'application/json',
    if (json) 'Content-Type': 'application/json',
  };
}

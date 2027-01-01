import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/cloud/cloud.dart';

String _b64(Map<String, dynamic> value) =>
    base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

String _jwt({String role = 'anon'}) =>
    '${_b64({'alg': 'HS256', 'typ': 'JWT'})}.${_b64({'role': role, 'iss': 'supabase'})}.c2ln';

void main() {
  group('SupabaseConfig', () {
    test('accepts https origin and anon JWT', () {
      final config = SupabaseConfig.parse(
        projectUrl: ' https://abc.supabase.co/ ',
        anonKey: ' ${_jwt()} ',
      );
      expect(config.projectUrl, 'https://abc.supabase.co');
      expect(config.authUrl, 'https://abc.supabase.co/auth/v1');
      expect(config.restUrl, 'https://abc.supabase.co/rest/v1');
      expect(config.functionsUrl, 'https://abc.supabase.co/functions/v1');
      expect(config.headers(json: true)['apikey'], _jwt());
      expect(config.headers()['Authorization'], 'Bearer ${_jwt()}');
      expect(
        config.headers(accessToken: 'user-token')['Authorization'],
        'Bearer user-token',
      );
      expect(config.headers(json: true)['Content-Type'], 'application/json');
    });

    test('accepts publishable keys', () {
      final config = SupabaseConfig.parse(
        projectUrl: 'https://abc.supabase.co',
        anonKey: 'sb_publishable_1234567890abcdefghij',
      );
      expect(config.anonKey, startsWith('sb_publishable_'));
    });

    test('allows http only for localhost', () {
      expect(
        SupabaseConfig.parse(
          projectUrl: 'http://localhost:54321',
          anonKey: _jwt(),
        ).projectUrl,
        'http://localhost:54321',
      );
      expect(
        SupabaseConfig.parse(
          projectUrl: 'http://127.0.0.1:54321',
          anonKey: _jwt(),
        ).projectUrl,
        'http://127.0.0.1:54321',
      );
      expect(
        () => SupabaseConfig.parse(
          projectUrl: 'http://abc.supabase.co',
          anonKey: _jwt(),
        ),
        throwsA(isA<CloudConfigException>()),
      );
    });

    test('rejects URL with path, query, fragment or credentials', () {
      for (final url in [
        'https://abc.supabase.co/rest',
        'https://abc.supabase.co/?x=1',
        'https://abc.supabase.co/#frag',
        'https://user:pass@abc.supabase.co',
        'not a url',
        '',
      ]) {
        expect(
          () => SupabaseConfig.parse(projectUrl: url, anonKey: _jwt()),
          throwsA(isA<CloudConfigException>()),
          reason: url,
        );
      }
    });

    test('rejects service role and secret keys', () {
      for (final key in [
        _jwt(role: 'service_role'),
        'sb_secret_1234567890abcdefghij',
        _jwt(role: 'authenticated'),
        'not-a-jwt',
        'a.b',
        '',
      ]) {
        expect(
          () => SupabaseConfig.parse(
            projectUrl: 'https://abc.supabase.co',
            anonKey: key,
          ),
          throwsA(isA<CloudConfigException>()),
          reason: key,
        );
      }
    });

    test('service role rejection names the anon-only rule', () {
      expect(
        () => SupabaseConfig.parse(
          projectUrl: 'https://abc.supabase.co',
          anonKey: _jwt(role: 'service_role'),
        ),
        throwsA(
          isA<CloudConfigException>().having(
            (e) => e.message,
            'message',
            SupabaseConfig.anonKeyOnlyWarning,
          ),
        ),
      );
    });

    test('build-time config is absent when defines are unset', () {
      expect(SupabaseConfig.tryFromBuildTime(), isNull);
    });
  });
}

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obtainium/nexus/cloud/cloud.dart';

String _b64(Map<String, dynamic> value) =>
    base64Url.encode(utf8.encode(jsonEncode(value))).replaceAll('=', '');

String _jwt({String role = 'anon'}) =>
    '${_b64({'alg': 'HS256', 'typ': 'JWT'})}.${_b64({'role': role})}.c2ln';

final String _anonKey = _jwt();
final SupabaseConfig _config = SupabaseConfig(
  projectUrl: 'https://abc.supabase.co',
  anonKey: _anonKey,
);
final DateTime _now = DateTime.utc(2026, 12, 26, 12);

Map<String, dynamic> _authBody({String token = 'access-1'}) => {
  'access_token': token,
  'refresh_token': 'refresh-1',
  'expires_in': 3600,
  'token_type': 'bearer',
  'user': {'id': 'user-1', 'email': 'user@example.com'},
};

http.Response _json(Object? body, [int status = 200]) => http.Response(
  body == null ? '' : jsonEncode(body),
  status,
  headers: {'content-type': 'application/json'},
);

void main() {
  group('parseAuthCallback', () {
    test('parses implicit fragment tokens', () {
      final callback = parseAuthCallback(
        Uri.parse(
          'obtainiumnexus://auth-callback#access_token=at&refresh_token=rt&expires_in=3600&token_type=bearer',
        ),
      );
      expect(callback, isNotNull);
      expect(callback!.kind, AuthCallbackKind.tokens);
      expect(callback.accessToken, 'at');
      expect(callback.refreshToken, 'rt');
      expect(callback.expiresInSeconds, 3600);
      expect(callback.hasError, isFalse);
    });

    test('parses query code and token hash and legacy scheme', () {
      final code = parseAuthCallback(
        Uri.parse('obtainiumnexus://auth-callback?code=abc123'),
      )!;
      expect(code.kind, AuthCallbackKind.code);
      expect(code.code, 'abc123');

      final tokenHash = parseAuthCallback(
        Uri.parse('obtainium://auth-callback?token_hash=hash1&type=magiclink'),
      )!;
      expect(tokenHash.kind, AuthCallbackKind.tokenHash);
      expect(tokenHash.tokenHash, 'hash1');
      expect(tokenHash.type, 'magiclink');
    });

    test('parses error callbacks', () {
      final callback = parseAuthCallback(
        Uri.parse(
          'obtainiumnexus://auth-callback?error=access_denied&error_description=Nope',
        ),
      )!;
      expect(callback.kind, AuthCallbackKind.error);
      expect(callback.hasError, isTrue);
      expect(callback.error, 'access_denied');
      expect(callback.errorDescription, 'Nope');
    });

    test('ignores other links and rejects empty callbacks', () {
      expect(
        parseAuthCallback(Uri.parse('obtainiumnexus://app/com.example.app')),
        isNull,
      );
      expect(
        parseAuthCallback(Uri.parse('https://example.com/auth-callback')),
        isNull,
      );
      expect(
        () => parseAuthCallback(Uri.parse('obtainiumnexus://auth-callback')),
        throwsFormatException,
      );
    });
  });

  group('SupabaseAuthClient', () {
    test('sends email OTP with anon headers and redirect', () async {
      late http.Request captured;
      final client = SupabaseAuthClient(
        config: _config,
        clock: () => _now,
        client: MockClient((request) async {
          captured = request;
          return _json(<String, dynamic>{});
        }),
      );
      await client.sendEmailOtp(
        ' user@example.com ',
        redirectTo: 'obtainiumnexus://auth-callback',
      );
      expect(captured.method, 'POST');
      expect(captured.url.path, '/auth/v1/otp');
      expect(
        captured.url.queryParameters['redirect_to'],
        'obtainiumnexus://auth-callback',
      );
      expect(captured.headers['apikey'], _anonKey);
      expect(captured.headers['Authorization'], 'Bearer $_anonKey');
      expect(captured.headers['Content-Type'], 'application/json');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body['email'], 'user@example.com');
      expect(body['create_user'], true);
    });

    test('rejects invalid email before a request', () async {
      var calls = 0;
      final client = SupabaseAuthClient(
        config: _config,
        client: MockClient((request) async {
          calls++;
          return _json(<String, dynamic>{});
        }),
      );
      await expectLater(
        client.sendEmailOtp('not-an-email'),
        throwsA(isA<CloudAuthException>()),
      );
      expect(calls, 0);
    });

    test('verifies email OTP and builds a session', () async {
      late http.Request captured;
      final client = SupabaseAuthClient(
        config: _config,
        clock: () => _now,
        client: MockClient((request) async {
          captured = request;
          return _json(_authBody());
        }),
      );
      final session = await client.verifyEmailOtp(
        email: 'user@example.com',
        token: ' 123456 ',
      );
      expect(captured.url.path, '/auth/v1/verify');
      final body = jsonDecode(captured.body) as Map<String, dynamic>;
      expect(body, {
        'type': 'email',
        'email': 'user@example.com',
        'token': '123456',
      });
      expect(session.accessToken, 'access-1');
      expect(session.refreshToken, 'refresh-1');
      expect(session.userId, 'user-1');
      expect(session.email, 'user@example.com');
      expect(session.expiresAt, _now.add(const Duration(seconds: 3600)));
    });

    test('maps auth errors to CloudAuthException', () async {
      final client = SupabaseAuthClient(
        config: _config,
        client: MockClient(
          (request) async => _json({
            'code': 'over_email_send_rate_limit',
            'message': 'Slow down',
          }, 429),
        ),
      );
      await expectLater(
        client.sendEmailOtp('user@example.com'),
        throwsA(
          isA<CloudAuthException>()
              .having((e) => e.statusCode, 'status', 429)
              .having((e) => e.isRateLimited, 'rateLimited', true)
              .having((e) => e.code, 'code', 'over_email_send_rate_limit')
              .having((e) => e.message, 'message', 'Slow down'),
        ),
      );
    });

    test('refreshes a session', () async {
      late http.Request captured;
      final client = SupabaseAuthClient(
        config: _config,
        clock: () => _now,
        client: MockClient((request) async {
          captured = request;
          return _json(_authBody(token: 'access-2'));
        }),
      );
      final session = await client.refreshSession('refresh-1');
      expect(captured.url.path, '/auth/v1/token');
      expect(captured.url.queryParameters['grant_type'], 'refresh_token');
      expect(jsonDecode(captured.body), {'refresh_token': 'refresh-1'});
      expect(session.accessToken, 'access-2');
    });

    test('signs out all devices and reads user', () async {
      final requests = <http.Request>[];
      final client = SupabaseAuthClient(
        config: _config,
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/auth/v1/logout') return _json(null, 204);
          return _json({'id': 'user-1', 'email': 'user@example.com'});
        }),
      );
      await client.signOutAllDevices('access-1');
      final user = await client.getUser('access-1');
      expect(requests[0].method, 'POST');
      expect(requests[0].url.queryParameters['scope'], 'global');
      expect(requests[0].headers['Authorization'], 'Bearer access-1');
      expect(requests[1].method, 'GET');
      expect(requests[1].url.path, '/auth/v1/user');
      expect(user['id'], 'user-1');
    });

    test('verifies token hash and exchanges PKCE code', () async {
      final requests = <http.Request>[];
      final client = SupabaseAuthClient(
        config: _config,
        clock: () => _now,
        client: MockClient((request) async {
          requests.add(request);
          return _json(_authBody());
        }),
      );
      await client.verifyTokenHash(tokenHash: 'hash-1', type: 'magiclink');
      expect(jsonDecode(requests[0].body), {
        'type': 'magiclink',
        'token_hash': 'hash-1',
      });
      await client.exchangeCodeForSession(
        authCode: 'code-1',
        codeVerifier: 'verifier-1',
      );
      expect(requests[1].url.queryParameters['grant_type'], 'pkce');
      expect(jsonDecode(requests[1].body), {
        'auth_code': 'code-1',
        'code_verifier': 'verifier-1',
      });
    });

    test('rejects sign-in responses without tokens or user', () async {
      final client = SupabaseAuthClient(
        config: _config,
        clock: () => _now,
        client: MockClient(
          (request) async => _json({
            'access_token': 'a',
            'refresh_token': 'r',
            'expires_in': 3600,
          }),
        ),
      );
      await expectLater(
        client.verifyEmailOtp(email: 'user@example.com', token: '123456'),
        throwsA(isA<CloudApiException>()),
      );
    });
  });

  group('CloudAccountService', () {
    test('verifies code, stores session and restores it', () async {
      final store = MemoryCloudSessionStore();
      final service = CloudAccountService(
        config: _config,
        client: MockClient((request) async => _json(_authBody())),
        sessionStore: store,
        clock: () => _now,
      );
      expect(await service.restoreSession(), isNull);
      final session = await service.verifyEmailCode(
        email: 'user@example.com',
        token: '123456',
      );
      expect(service.isSignedIn, isTrue);
      expect(service.session!.accessToken, 'access-1');
      expect((await store.load())!.userId, 'user-1');

      final second = CloudAccountService(
        config: _config,
        client: MockClient(
          (request) async => throw StateError('should not call network'),
        ),
        sessionStore: store,
        clock: () => _now,
      );
      final restored = await second.restoreSession();
      expect(restored!.accessToken, session.accessToken);
    });

    test(
      'refreshes an expired stored session and clears invalid ones',
      () async {
        final expired = CloudSession(
          accessToken: 'old',
          refreshToken: 'refresh-old',
          expiresAt: _now.subtract(const Duration(minutes: 1)),
          userId: 'user-1',
        );
        final refreshed = CloudAccountService(
          config: _config,
          client: MockClient((request) async {
            expect(request.url.queryParameters['grant_type'], 'refresh_token');
            expect(jsonDecode(request.body), {'refresh_token': 'refresh-old'});
            return _json(_authBody(token: 'fresh'));
          }),
          sessionStore: MemoryCloudSessionStore(expired),
          clock: () => _now,
        );
        final restored = await refreshed.restoreSession();
        expect(restored!.accessToken, 'fresh');
        expect((await refreshed.sessionStore.load())!.accessToken, 'fresh');

        final invalid = CloudAccountService(
          config: _config,
          client: MockClient(
            (request) async => _json({'message': 'Invalid refresh token'}, 400),
          ),
          sessionStore: MemoryCloudSessionStore(expired),
          clock: () => _now,
        );
        expect(await invalid.restoreSession(), isNull);
        expect(invalid.isSignedIn, isFalse);
        expect(await invalid.sessionStore.load(), isNull);
      },
    );

    test('completes implicit token callback via getUser', () async {
      final requests = <http.Request>[];
      final store = MemoryCloudSessionStore();
      final service = CloudAccountService(
        config: _config,
        sessionStore: store,
        clock: () => _now,
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/auth/v1/user') {
            return _json({'id': 'user-9', 'email': 'nine@example.com'});
          }
          throw StateError('unexpected ${request.url}');
        }),
      );
      const callback = AuthCallback(
        kind: AuthCallbackKind.tokens,
        accessToken: 'at',
        refreshToken: 'rt',
        expiresInSeconds: 1800,
      );
      final session = await service.completeAuthCallback(callback);
      expect(requests.single.headers['Authorization'], 'Bearer at');
      expect(session.userId, 'user-9');
      expect(session.email, 'nine@example.com');
      expect(session.expiresAt, _now.add(const Duration(seconds: 1800)));
      expect((await store.load())!.accessToken, 'at');
    });

    test('completes token-hash callback and rejects error callbacks', () async {
      final service = CloudAccountService(
        config: _config,
        client: MockClient((request) async {
          expect(request.url.path, '/auth/v1/verify');
          expect(jsonDecode(request.body), {
            'type': 'email',
            'token_hash': 'hash-1',
          });
          return _json(_authBody());
        }),
        clock: () => _now,
      );
      final session = await service.completeAuthCallback(
        const AuthCallback(
          kind: AuthCallbackKind.tokenHash,
          tokenHash: 'hash-1',
          type: 'email',
        ),
      );
      expect(session.accessToken, 'access-1');

      await expectLater(
        service.completeAuthCallback(
          const AuthCallback(
            kind: AuthCallbackKind.error,
            error: 'access_denied',
          ),
        ),
        throwsA(
          isA<CloudAuthException>().having(
            (e) => e.message,
            'message',
            'access_denied',
          ),
        ),
      );
      await expectLater(
        service.completeAuthCallback(
          const AuthCallback(kind: AuthCallbackKind.code, code: 'c'),
        ),
        throwsA(isA<CloudAuthException>()),
      );
    });

    test('signs out all devices and deletes account', () async {
      final requests = <http.Request>[];
      final store = MemoryCloudSessionStore();
      final service = CloudAccountService(
        config: _config,
        sessionStore: store,
        clock: () => _now,
        client: MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/auth/v1/verify') return _json(_authBody());
          if (request.url.path == '/auth/v1/logout') return _json(null, 204);
          if (request.url.path == '/functions/v1/delete-account') {
            return _json({'deleted': true});
          }
          throw StateError('unexpected ${request.url}');
        }),
      );
      await service.verifyEmailCode(email: 'user@example.com', token: '123456');
      await service.signOutAllDevices();
      expect(requests.last.url.path, '/auth/v1/logout');
      expect(service.isSignedIn, isFalse);
      expect(await store.load(), isNull);

      await service.verifyEmailCode(email: 'user@example.com', token: '123456');
      await service.deleteAccount();
      final deleteRequest = requests.last;
      expect(deleteRequest.method, 'POST');
      expect(deleteRequest.url.path, '/functions/v1/delete-account');
      expect(deleteRequest.headers['Authorization'], 'Bearer access-1');
      expect(service.isSignedIn, isFalse);
      expect(await store.load(), isNull);
    });

    test('ensureFreshSession refreshes when expired', () async {
      final service = CloudAccountService(
        config: _config,
        clock: () => _now,
        client: MockClient((request) async {
          if (request.url.path == '/auth/v1/verify') {
            return _json({..._authBody(), 'expires_in': 10});
          }
          return _json(_authBody(token: 'access-new'));
        }),
      );
      await service.verifyEmailCode(email: 'user@example.com', token: '123456');
      final fresh = await service.ensureFreshSession();
      expect(fresh.accessToken, 'access-new');
    });
  });
}

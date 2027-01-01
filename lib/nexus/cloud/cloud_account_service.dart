import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/cloud/cloud_models.dart';
import 'package:obtainium/nexus/cloud/cloud_session_store.dart';
import 'package:obtainium/nexus/cloud/cloud_sync_client.dart';
import 'package:obtainium/nexus/cloud/supabase_auth_client.dart';
import 'package:obtainium/nexus/cloud/supabase_config.dart';

class CloudAccountService {
  CloudAccountService({
    required this.config,
    required http.Client client,
    CloudSessionStore? sessionStore,
    DateTime Function()? clock,
  }) : _auth = SupabaseAuthClient(config: config, client: client, clock: clock),
       _sync = SupabaseSyncClient(config: config, client: client, clock: clock),
       _sessionStore = sessionStore ?? MemoryCloudSessionStore(),
       _clock = clock ?? DateTime.now;

  final SupabaseConfig config;
  final SupabaseAuthClient _auth;
  final SupabaseSyncClient _sync;
  final CloudSessionStore _sessionStore;
  final DateTime Function() _clock;
  CloudSession? _session;

  CloudSession? get session => _session;

  bool get isSignedIn => _session != null;

  CloudSessionStore get sessionStore => _sessionStore;

  SupabaseAuthClient get authClient => _auth;

  SupabaseSyncClient get syncClient => _sync;

  Future<CloudSession?> restoreSession() async {
    final stored = await _sessionStore.load();
    if (stored == null) {
      _session = null;
      return null;
    }
    _session = stored;
    if (!stored.isExpired(_clock().toUtc())) return stored;
    try {
      final refreshed = await _auth.refreshSession(stored.refreshToken);
      await _setSession(refreshed);
      return refreshed;
    } on CloudAuthException {
      _session = null;
      await _sessionStore.clear();
      return null;
    }
  }

  Future<void> requestEmailCode(String email, {String? redirectTo}) =>
      _auth.sendEmailOtp(email, redirectTo: redirectTo);

  Future<CloudSession> verifyEmailCode({
    required String email,
    required String token,
  }) async {
    final session = await _auth.verifyEmailOtp(email: email, token: token);
    await _setSession(session);
    return session;
  }

  Future<CloudSession> completeAuthCallback(
    AuthCallback callback, {
    String? codeVerifier,
  }) async {
    if (callback.hasError) {
      throw CloudAuthException(
        callback.errorDescription ?? callback.error ?? 'Sign-in failed.',
      );
    }
    switch (callback.kind) {
      case AuthCallbackKind.error:
        throw CloudAuthException(callback.error ?? 'Sign-in failed.');
      case AuthCallbackKind.tokens:
        final accessToken = callback.accessToken;
        final refreshToken = callback.refreshToken;
        if (accessToken == null ||
            accessToken.isEmpty ||
            refreshToken == null ||
            refreshToken.isEmpty) {
          throw const CloudAuthException('Sign-in link is incomplete.');
        }
        final user = await _auth.getUser(accessToken);
        final session = CloudSession.fromAuthResponse({
          'access_token': accessToken,
          'refresh_token': refreshToken,
          'expires_in': callback.expiresInSeconds ?? 3600,
          'token_type': callback.tokenType ?? 'bearer',
          'user': user,
        }, now: _clock().toUtc());
        await _setSession(session);
        return session;
      case AuthCallbackKind.tokenHash:
        final session = await _auth.verifyTokenHash(
          tokenHash: callback.tokenHash ?? '',
          type: callback.type ?? 'email',
        );
        await _setSession(session);
        return session;
      case AuthCallbackKind.code:
        if (codeVerifier == null || codeVerifier.isEmpty) {
          throw const CloudAuthException(
            'Sign-in callback needs the PKCE verifier for this device.',
          );
        }
        final session = await _auth.exchangeCodeForSession(
          authCode: callback.code ?? '',
          codeVerifier: codeVerifier,
        );
        await _setSession(session);
        return session;
    }
  }

  Future<CloudSession> ensureFreshSession() async {
    final session = _session;
    if (session == null) {
      throw const CloudAuthException('Not signed in.', statusCode: 401);
    }
    if (!session.isExpired(_clock().toUtc())) return session;
    final refreshed = await _auth.refreshSession(session.refreshToken);
    await _setSession(refreshed);
    return refreshed;
  }

  Future<void> signOutAllDevices() async {
    final session = _session;
    try {
      if (session != null) {
        await _auth.signOutAllDevices(session.accessToken);
      }
    } finally {
      _session = null;
      await _sessionStore.clear();
    }
  }

  Future<void> deleteAccount() async {
    final session = await ensureFreshSession();
    await _sync.deleteAccount(accessToken: session.accessToken);
    _session = null;
    await _sessionStore.clear();
  }

  Future<void> eraseCloudData() async {
    final session = await ensureFreshSession();
    await _sync.eraseCloudData(accessToken: session.accessToken);
  }

  Future<void> _setSession(CloudSession session) async {
    _session = session;
    await _sessionStore.save(session);
  }
}

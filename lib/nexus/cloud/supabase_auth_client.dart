import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/cloud/cloud_http.dart';
import 'package:obtainium/nexus/cloud/cloud_models.dart';
import 'package:obtainium/nexus/cloud/supabase_config.dart';

class CloudSession {
  const CloudSession({
    required this.accessToken,
    required this.refreshToken,
    required this.expiresAt,
    required this.userId,
    this.email,
    this.tokenType = 'bearer',
  });

  final String accessToken;
  final String refreshToken;
  final DateTime expiresAt;
  final String userId;
  final String? email;
  final String tokenType;

  bool isExpired(DateTime now, {Duration skew = const Duration(seconds: 60)}) =>
      !expiresAt.isAfter(now.toUtc().add(skew));

  static CloudSession fromAuthResponse(
    Map<String, dynamic> json, {
    required DateTime now,
    String? fallbackEmail,
  }) {
    final accessToken = json['access_token'];
    final refreshToken = json['refresh_token'];
    if (accessToken is! String || accessToken.isEmpty) {
      throw const CloudApiException(
        'Sign-in response did not include an access token.',
      );
    }
    if (refreshToken is! String || refreshToken.isEmpty) {
      throw const CloudApiException(
        'Sign-in response did not include a refresh token.',
      );
    }
    DateTime expiresAt;
    final expiresAtRaw = json['expires_at'];
    final expiresInRaw = json['expires_in'];
    if (expiresAtRaw is num) {
      expiresAt = DateTime.fromMillisecondsSinceEpoch(
        (expiresAtRaw * 1000).round(),
        isUtc: true,
      );
    } else if (expiresInRaw is num) {
      expiresAt = now.toUtc().add(Duration(seconds: expiresInRaw.round()));
    } else {
      throw const CloudApiException(
        'Sign-in response did not include an expiry.',
      );
    }
    final user = json['user'];
    String? userId;
    String? email;
    if (user is Map) {
      final id = user['id'];
      if (id is String && id.isNotEmpty) userId = id;
      final rawEmail = user['email'];
      if (rawEmail is String && rawEmail.isNotEmpty) email = rawEmail;
    }
    if (userId == null) {
      throw const CloudApiException(
        'Sign-in response did not include a user ID.',
      );
    }
    final tokenType = json['token_type'];
    return CloudSession(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: expiresAt.toUtc(),
      userId: userId,
      email: email ?? fallbackEmail,
      tokenType: tokenType is String && tokenType.isNotEmpty
          ? tokenType
          : 'bearer',
    );
  }

  Map<String, dynamic> toJson() => {
    'access_token': accessToken,
    'refresh_token': refreshToken,
    'expires_at': expiresAt.toUtc().toIso8601String(),
    'user_id': userId,
    'email': email,
    'token_type': tokenType,
  };

  static CloudSession fromJson(Object? raw) {
    if (raw is! Map) {
      throw const CloudApiException('Invalid stored session.');
    }
    final json = Map<String, dynamic>.from(raw);
    final accessToken = json['access_token'];
    final refreshToken = json['refresh_token'];
    final expiresAtRaw = json['expires_at'];
    final userId = json['user_id'];
    if (accessToken is! String ||
        accessToken.isEmpty ||
        refreshToken is! String ||
        refreshToken.isEmpty ||
        expiresAtRaw is! String ||
        userId is! String ||
        userId.isEmpty) {
      throw const CloudApiException('Invalid stored session.');
    }
    final expiresAt = DateTime.tryParse(expiresAtRaw);
    if (expiresAt == null) {
      throw const CloudApiException('Invalid stored session.');
    }
    return CloudSession(
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresAt: expiresAt.toUtc(),
      userId: userId,
      email: json['email'] is String ? json['email'] as String : null,
      tokenType: json['token_type'] is String
          ? json['token_type'] as String
          : 'bearer',
    );
  }
}

enum AuthCallbackKind { tokens, code, tokenHash, error }

class AuthCallback {
  const AuthCallback({
    required this.kind,
    this.accessToken,
    this.refreshToken,
    this.expiresInSeconds,
    this.tokenType,
    this.code,
    this.tokenHash,
    this.type,
    this.error,
    this.errorDescription,
  });

  final AuthCallbackKind kind;
  final String? accessToken;
  final String? refreshToken;
  final int? expiresInSeconds;
  final String? tokenType;
  final String? code;
  final String? tokenHash;
  final String? type;
  final String? error;
  final String? errorDescription;

  bool get hasError =>
      error != null ||
      errorDescription != null ||
      kind == AuthCallbackKind.error;
}

AuthCallback? parseAuthCallback(Uri uri) {
  if ((uri.scheme != 'obtainiumnexus' && uri.scheme != 'obtainium') ||
      uri.host != 'auth-callback') {
    return null;
  }
  final params = <String, String>{};
  params.addAll(uri.queryParameters);
  if (uri.fragment.isNotEmpty) {
    for (final part in uri.fragment.split('&')) {
      if (part.isEmpty) continue;
      final index = part.indexOf('=');
      final key = index < 0 ? part : part.substring(0, index);
      final value = index < 0 ? '' : part.substring(index + 1);
      params[Uri.decodeQueryComponent(key)] = Uri.decodeQueryComponent(value);
    }
  }
  final error = params['error'];
  final errorDescription = params['error_description'];
  if ((error != null && error.isNotEmpty) ||
      (errorDescription != null && errorDescription.isNotEmpty)) {
    return AuthCallback(
      kind: AuthCallbackKind.error,
      error: error,
      errorDescription: errorDescription,
    );
  }
  final accessToken = params['access_token'];
  final refreshToken = params['refresh_token'];
  if (accessToken != null &&
      accessToken.isNotEmpty &&
      refreshToken != null &&
      refreshToken.isNotEmpty) {
    final expiresRaw = params['expires_in'];
    return AuthCallback(
      kind: AuthCallbackKind.tokens,
      accessToken: accessToken,
      refreshToken: refreshToken,
      expiresInSeconds: expiresRaw == null ? null : int.tryParse(expiresRaw),
      tokenType: params['token_type'],
    );
  }
  final code = params['code'];
  if (code != null && code.isNotEmpty) {
    return AuthCallback(kind: AuthCallbackKind.code, code: code);
  }
  final tokenHash = params['token_hash'];
  if (tokenHash != null && tokenHash.isNotEmpty) {
    return AuthCallback(
      kind: AuthCallbackKind.tokenHash,
      tokenHash: tokenHash,
      type: params['type'],
    );
  }
  throw const FormatException('Auth callback has no sign-in parameters.');
}

class SupabaseAuthClient {
  SupabaseAuthClient({
    required this.config,
    required http.Client client,
    DateTime Function()? clock,
  }) : _http = CloudHttp(client),
       _clock = clock ?? DateTime.now;

  static final RegExp _emailPattern = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$');

  final SupabaseConfig config;
  final CloudHttp _http;
  final DateTime Function() _clock;

  Future<dynamic> _sendAuth({
    required String method,
    required Uri url,
    required Map<String, String> headers,
    Object? body,
    Set<int> expectedStatus = const {200},
  }) async {
    try {
      return await _http.send(
        method: method,
        url: url,
        headers: headers,
        body: body,
        expectedStatus: expectedStatus,
      );
    } on CloudApiException catch (error) {
      final status = error.statusCode;
      if (status == 400 ||
          status == 401 ||
          status == 403 ||
          status == 422 ||
          status == 429) {
        throw CloudAuthException(
          error.message,
          statusCode: status,
          code: error.code,
        );
      }
      rethrow;
    }
  }

  Future<void> sendEmailOtp(String email, {String? redirectTo}) async {
    final normalized = email.trim();
    if (!_emailPattern.hasMatch(normalized)) {
      throw const CloudAuthException('Enter a valid email address.');
    }
    final base = Uri.parse('${config.authUrl}/otp');
    final uri = redirectTo != null && redirectTo.isNotEmpty
        ? base.replace(queryParameters: {'redirect_to': redirectTo})
        : base;
    await _sendAuth(
      method: 'POST',
      url: uri,
      headers: config.headers(json: true),
      body: {'email': normalized, 'create_user': true},
      expectedStatus: const {200},
    );
  }

  Future<CloudSession> verifyEmailOtp({
    required String email,
    required String token,
  }) async {
    final normalized = email.trim();
    final code = token.trim();
    if (!_emailPattern.hasMatch(normalized)) {
      throw const CloudAuthException('Enter a valid email address.');
    }
    if (code.isEmpty) {
      throw const CloudAuthException('Enter the code from your email.');
    }
    final decoded = await _sendAuth(
      method: 'POST',
      url: Uri.parse('${config.authUrl}/verify'),
      headers: config.headers(json: true),
      body: {'type': 'email', 'email': normalized, 'token': code},
    );
    return _sessionFromDecoded(decoded, fallbackEmail: normalized);
  }

  Future<CloudSession> verifyTokenHash({
    required String tokenHash,
    String type = 'email',
  }) async {
    final hash = tokenHash.trim();
    if (hash.isEmpty) {
      throw const CloudAuthException('Sign-in link is missing its token.');
    }
    final decoded = await _sendAuth(
      method: 'POST',
      url: Uri.parse('${config.authUrl}/verify'),
      headers: config.headers(json: true),
      body: {'type': type, 'token_hash': hash},
    );
    return _sessionFromDecoded(decoded);
  }

  Future<CloudSession> exchangeCodeForSession({
    required String authCode,
    required String codeVerifier,
  }) async {
    if (authCode.trim().isEmpty || codeVerifier.trim().isEmpty) {
      throw const CloudAuthException('Sign-in callback is incomplete.');
    }
    final decoded = await _sendAuth(
      method: 'POST',
      url: Uri.parse(
        '${config.authUrl}/token',
      ).replace(queryParameters: {'grant_type': 'pkce'}),
      headers: config.headers(json: true),
      body: {'auth_code': authCode.trim(), 'code_verifier': codeVerifier},
    );
    return _sessionFromDecoded(decoded);
  }

  Future<CloudSession> refreshSession(String refreshToken) async {
    if (refreshToken.trim().isEmpty) {
      throw const CloudAuthException('Session cannot be refreshed.');
    }
    final decoded = await _sendAuth(
      method: 'POST',
      url: Uri.parse(
        '${config.authUrl}/token',
      ).replace(queryParameters: {'grant_type': 'refresh_token'}),
      headers: config.headers(json: true),
      body: {'refresh_token': refreshToken},
    );
    return _sessionFromDecoded(decoded);
  }

  Future<void> signOutAllDevices(String accessToken) async {
    if (accessToken.trim().isEmpty) {
      throw const CloudAuthException('Not signed in.', statusCode: 401);
    }
    await _sendAuth(
      method: 'POST',
      url: Uri.parse(
        '${config.authUrl}/logout',
      ).replace(queryParameters: {'scope': 'global'}),
      headers: config.headers(accessToken: accessToken, json: true),
      expectedStatus: const {200, 204},
    );
  }

  Future<Map<String, dynamic>> getUser(String accessToken) async {
    if (accessToken.trim().isEmpty) {
      throw const CloudAuthException('Not signed in.', statusCode: 401);
    }
    final decoded = await _sendAuth(
      method: 'GET',
      url: Uri.parse('${config.authUrl}/user'),
      headers: config.headers(accessToken: accessToken),
    );
    if (decoded is! Map) {
      throw const CloudApiException('Invalid user response from server.');
    }
    return Map<String, dynamic>.from(decoded);
  }

  CloudSession _sessionFromDecoded(dynamic decoded, {String? fallbackEmail}) {
    if (decoded is! Map) {
      throw const CloudApiException('Invalid sign-in response from server.');
    }
    return CloudSession.fromAuthResponse(
      Map<String, dynamic>.from(decoded),
      now: _clock().toUtc(),
      fallbackEmail: fallbackEmail,
    );
  }
}

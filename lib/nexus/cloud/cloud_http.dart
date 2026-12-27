import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/cloud/cloud_models.dart';

class CloudHttp {
  CloudHttp(this.client, {this.timeout = const Duration(seconds: 30)});

  final http.Client client;
  final Duration timeout;

  Future<dynamic> send({
    required String method,
    required Uri url,
    required Map<String, String> headers,
    Object? body,
    Set<int> expectedStatus = const {200, 201, 204},
  }) async {
    final request = http.Request(method, url)..headers.addAll(headers);
    if (body != null) request.body = jsonEncode(body);
    late http.Response response;
    try {
      final streamed = await client.send(request).timeout(timeout);
      response = await http.Response.fromStream(streamed).timeout(timeout);
    } on TimeoutException {
      throw const CloudApiException('Request timed out.');
    } on http.ClientException catch (error) {
      throw CloudApiException('Network error: ${error.message}');
    }
    final decoded = _tryDecode(response.body);
    if (!expectedStatus.contains(response.statusCode)) {
      throw _errorFrom(response.statusCode, decoded);
    }
    return decoded;
  }

  dynamic _tryDecode(String body) {
    final trimmed = body.trim();
    if (trimmed.isEmpty) return null;
    try {
      return jsonDecode(trimmed);
    } catch (_) {
      return trimmed;
    }
  }

  CloudApiException _errorFrom(int statusCode, dynamic decoded) {
    String? message;
    String? code;
    if (decoded is Map) {
      for (final key in const [
        'message',
        'error_description',
        'msg',
        'error',
        'details',
      ]) {
        final value = decoded[key];
        if (value is String && value.trim().isNotEmpty) {
          message = value.trim();
          break;
        }
      }
      final rawCode =
          decoded['code'] ?? decoded['error_code'] ?? decoded['error'];
      if (rawCode is String && rawCode.isNotEmpty) code = rawCode;
    } else if (decoded is String && decoded.isNotEmpty) {
      message = decoded;
    }
    return CloudApiException(
      message ?? 'Request failed with HTTP $statusCode.',
      statusCode: statusCode,
      code: code,
    );
  }
}

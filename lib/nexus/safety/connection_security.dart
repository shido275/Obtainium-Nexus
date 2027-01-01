import 'dart:async';
import 'dart:io';

import 'package:obtainium/nexus/safety/safety_models.dart';

abstract class ConnectionSecurityProbe {
  Future<ConnectionSecurity> check(Uri url);
}

class DartConnectionSecurityProbe implements ConnectionSecurityProbe {
  DartConnectionSecurityProbe({this.timeout = const Duration(seconds: 10)});

  final Duration timeout;

  @override
  Future<ConnectionSecurity> check(Uri url) async {
    if (url.scheme != 'https') return ConnectionSecurity.insecure;
    try {
      final socket = await SecureSocket.connect(
        url.host,
        url.hasPort ? url.port : 443,
        timeout: timeout,
        onBadCertificate: (_) => false,
      );
      final certificate = socket.peerCertificate;
      socket.destroy();
      return ConnectionSecurity(
        https: true,
        certificateValid: true,
        issuer: certificate?.issuer,
      );
    } on TimeoutException {
      return const ConnectionSecurity(
        https: true,
        certificateValid: false,
        error: 'timeout',
      );
    } catch (e) {
      return ConnectionSecurity(
        https: true,
        certificateValid: false,
        error: e.toString(),
      );
    }
  }
}

class StaticConnectionSecurityProbe implements ConnectionSecurityProbe {
  StaticConnectionSecurityProbe(this.result);

  final ConnectionSecurity result;

  @override
  Future<ConnectionSecurity> check(Uri url) async => result;
}

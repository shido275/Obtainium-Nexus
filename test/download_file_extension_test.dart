import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/providers/apps_provider.dart';

void main() {
  test('downloadFile keeps the host package extension from the URL', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final body = List<int>.generate(64, (i) => i);
    server.listen((request) async {
      try {
        request.response.contentLength = body.length;
        request.response.add(body);
        await request.response.close();
      } catch (_) {}
    });
    final dir = await Directory.systemTemp.createTemp('host_package_download');
    try {
      final file = await downloadFile('app-hash', false, null, dir.path, {
        'url': 'http://127.0.0.1:${server.port}/files/app.exe',
      });
      expect(file.path, endsWith('.exe'));
      expect(await file.readAsBytes(), body);
    } finally {
      await server.close(force: true);
      await dir.delete(recursive: true);
    }
  });
}

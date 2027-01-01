import 'dart:convert';
import 'dart:io';
import 'dart:ui' show Locale;

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/safety/installer_classifier.dart';
import 'package:obtainium/nexus/safety/quarantine.dart';

void main() {
  final translations =
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(translations),
    );
  });

  late HttpServer server;
  late Directory quarantineDir;
  late String base;

  Future<void> Function(HttpRequest request)? route;

  setUp(() async {
    quarantineDir = await Directory.systemTemp.createTemp('nexus_quarantine_');
    route = null;
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    base = 'http://127.0.0.1:${server.port}';
    server.listen((request) async {
      try {
        final custom = route;
        if (custom != null) {
          await custom(request);
          return;
        }
        switch (request.uri.path) {
          case '/files/tool-1.0.exe':
            final bytes = utf8.encode('installer-bytes');
            request.response.statusCode = 200;
            request.response.add(bytes);
            await request.response.close();
          case '/redirect':
            request.response.statusCode = 302;
            request.response.headers.set('location', '/files/tool-1.0.exe');
            await request.response.close();
          case '/missing':
            request.response.statusCode = 404;
            await request.response.close();
          case '/empty':
            request.response.statusCode = 200;
            await request.response.close();
          case '/large':
            request.response.statusCode = 200;
            request.response.write('x' * 100);
            await request.response.close();
          case '/stream-large':
            request.response.statusCode = 200;
            request.response.bufferOutput = false;
            for (var i = 0; i < 10; i++) {
              request.response.add(List.filled(10, 65));
              await request.response.flush();
            }
            await request.response.close();
          default:
            request.response.statusCode = 404;
            await request.response.close();
        }
      } catch (_) {}
    });
  });

  tearDown(() async {
    await server.close(force: true);
    if (await quarantineDir.exists()) {
      await quarantineDir.delete(recursive: true);
    }
  });

  QuarantineService service({int maxBytes = 1024 * 1024}) =>
      QuarantineService(directory: quarantineDir, maxBytes: maxBytes);

  test(
    'downloads a candidate into quarantine with hash and progress',
    () async {
      final candidate = classifyInstallerUrl('$base/files/tool-1.0.exe')!;
      final progress = <int>[];
      final downloaded = await service().download(
        candidate,
        onProgress: (received, total) => progress.add(received),
      );
      final bytes = utf8.encode('installer-bytes');
      expect(downloaded.fileName, 'tool-1.0.exe');
      expect(downloaded.sizeBytes, bytes.length);
      expect(downloaded.sha256, sha256.convert(bytes).toString());
      expect(downloaded.sourceUrl, '$base/files/tool-1.0.exe');
      expect(File(downloaded.path).existsSync(), isTrue);
      expect(File(downloaded.path).readAsBytesSync(), bytes);
      expect(downloaded.path, startsWith(quarantineDir.path));
      expect(progress, isNotEmpty);
      expect(progress.last, bytes.length);
      expect(
        await service().sha256File(File(downloaded.path)),
        downloaded.sha256,
      );
      final files = await service().listFiles();
      expect(files.map((f) => f.path), [downloaded.path]);
    },
  );

  test('follows redirects when downloading', () async {
    final downloaded = await service().downloadUrl(
      '$base/redirect',
      fileName: 'tool-1.0.exe',
    );
    expect(downloaded.fileName, 'tool-1.0.exe');
    expect(File(downloaded.path).readAsStringSync(), 'installer-bytes');
  });

  test(
    'rejects invalid urls, HTTP errors, empty files and leftovers',
    () async {
      final svc = service();
      await expectLater(
        svc.downloadUrl('ftp://example.com/file.exe'),
        throwsA(
          isA<QuarantineException>().having(
            (e) => e.kind,
            'kind',
            QuarantineErrorKind.invalidUrl,
          ),
        ),
      );
      await expectLater(
        svc.downloadUrl('$base/missing'),
        throwsA(
          isA<QuarantineException>()
              .having((e) => e.kind, 'kind', QuarantineErrorKind.httpStatus)
              .having((e) => e.statusCode, 'statusCode', 404),
        ),
      );
      await expectLater(
        svc.downloadUrl('$base/empty'),
        throwsA(
          isA<QuarantineException>().having(
            (e) => e.kind,
            'kind',
            QuarantineErrorKind.emptyFile,
          ),
        ),
      );
      expect(await svc.listFiles(), isEmpty);
      final all = await quarantineDir.list().toList();
      expect(all.where((e) => e.path.contains('.part-')), isEmpty);
    },
  );

  test('enforces the size limit for declared and streamed bodies', () async {
    final svc = service(maxBytes: 10);
    await expectLater(
      svc.downloadUrl('$base/large'),
      throwsA(
        isA<QuarantineException>().having(
          (e) => e.kind,
          'kind',
          QuarantineErrorKind.tooLarge,
        ),
      ),
    );
    await expectLater(
      svc.downloadUrl('$base/stream-large'),
      throwsA(
        isA<QuarantineException>().having(
          (e) => e.kind,
          'kind',
          QuarantineErrorKind.tooLarge,
        ),
      ),
    );
    expect(await svc.listFiles(), isEmpty);
  });

  test('maps network failures to typed errors', () async {
    final tempServer = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final port = tempServer.port;
    await tempServer.close(force: true);
    await expectLater(
      service().downloadUrl('http://127.0.0.1:$port/file.exe'),
      throwsA(
        isA<QuarantineException>().having(
          (e) => e.kind,
          'kind',
          QuarantineErrorKind.network,
        ),
      ),
    );
  });

  test('sanitizes file names and avoids collisions', () async {
    final first = await service().downloadUrl(
      '$base/files/tool-1.0.exe',
      fileName: '../../evil.exe',
    );
    expect(first.fileName, 'evil.exe');
    expect(
      File(first.path).parent.resolveSymbolicLinksSync(),
      quarantineDir.resolveSymbolicLinksSync(),
    );
    expect(
      File(
        '${quarantineDir.parent.path}${Platform.pathSeparator}evil.exe',
      ).existsSync(),
      isFalse,
    );
    final second = await service().downloadUrl(
      '$base/files/tool-1.0.exe',
      fileName: 'evil.exe',
    );
    expect(second.fileName, 'evil (1).exe');
    expect(second.path, isNot(first.path));
    final third = await service().downloadUrl(
      '$base/files/tool-1.0.exe',
      fileName: '..\\..\\..',
    );
    expect(third.fileName, isNotEmpty);
    expect(third.path, startsWith(quarantineDir.path));
  });

  test('releases files only from quarantine and handles conflicts', () async {
    final destination = await Directory.systemTemp.createTemp('nexus_release_');
    addTearDown(() async {
      if (await destination.exists()) await destination.delete(recursive: true);
    });
    final svc = service();
    final first = await svc.downloadUrl('$base/files/tool-1.0.exe');
    final released = await svc.release(first, destination);
    expect(
      released.path,
      '${destination.path}${Platform.pathSeparator}tool-1.0.exe',
    );
    expect(released.readAsStringSync(), 'installer-bytes');
    expect(File(first.path).existsSync(), isFalse);
    await expectLater(
      svc.release(first, destination),
      throwsA(
        isA<QuarantineException>().having(
          (e) => e.kind,
          'kind',
          QuarantineErrorKind.releaseFailed,
        ),
      ),
    );

    final second = await svc.downloadUrl('$base/files/tool-1.0.exe');
    await File(released.path).writeAsString('replaced');
    final secondCopy = QuarantinedFile(
      path: second.path,
      fileName: 'tool-1.0.exe',
      sha256: second.sha256,
      sizeBytes: second.sizeBytes,
      sourceUrl: second.sourceUrl,
      downloadedAt: second.downloadedAt,
    );
    final kept = await svc.release(secondCopy, destination);
    expect(
      kept.path,
      '${destination.path}${Platform.pathSeparator}tool-1.0 (1).exe',
    );
    expect(kept.readAsStringSync(), 'installer-bytes');
    expect(released.readAsStringSync(), 'replaced');
    final third = await svc.downloadUrl('$base/files/tool-1.0.exe');
    final thirdCopy = QuarantinedFile(
      path: third.path,
      fileName: 'tool-1.0.exe',
      sha256: third.sha256,
      sizeBytes: third.sizeBytes,
      sourceUrl: third.sourceUrl,
      downloadedAt: third.downloadedAt,
    );
    final overwritten = await svc.release(
      thirdCopy,
      destination,
      overwrite: true,
    );
    expect(overwritten.path, released.path);
    expect(overwritten.readAsStringSync(), 'installer-bytes');
  });

  test(
    'deletes quarantine files and refuses paths outside quarantine',
    () async {
      final svc = service();
      final downloaded = await svc.downloadUrl('$base/files/tool-1.0.exe');
      expect(await svc.delete(downloaded), isTrue);
      expect(File(downloaded.path).existsSync(), isFalse);
      expect(await svc.delete(downloaded), isFalse);
      final outsideDir = await Directory.systemTemp.createTemp(
        'nexus_outside_',
      );
      addTearDown(() async {
        if (await outsideDir.exists()) await outsideDir.delete(recursive: true);
      });
      final outsideFile = File(
        '${outsideDir.path}${Platform.pathSeparator}precious.exe',
      );
      await outsideFile.writeAsString('keep me');
      final outside = QuarantinedFile(
        path: outsideFile.path,
        fileName: 'precious.exe',
        sha256: 'x',
        sizeBytes: 7,
        sourceUrl: 'https://example.com/precious.exe',
        downloadedAt: DateTime.utc(2026, 12, 26),
      );
      await expectLater(
        svc.delete(outside),
        throwsA(
          isA<QuarantineException>().having(
            (e) => e.kind,
            'kind',
            QuarantineErrorKind.notInQuarantine,
          ),
        ),
      );
      await expectLater(
        svc.release(outside, quarantineDir),
        throwsA(
          isA<QuarantineException>().having(
            (e) => e.kind,
            'kind',
            QuarantineErrorKind.notInQuarantine,
          ),
        ),
      );
      expect(outsideFile.readAsStringSync(), 'keep me');
    },
  );

  test('listFiles ignores partial downloads', () async {
    final partial = File(
      '${quarantineDir.path}${Platform.pathSeparator}.part-123',
    );
    await partial.writeAsString('partial');
    expect(await service().listFiles(), isEmpty);
  });
}

import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/downloads/downloads.dart';

Uint8List patternBytes(int length, {int seed = 7}) {
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = (i * 31 + seed) % 251;
  }
  return bytes;
}

Future<HttpServer> bindServer(
  FutureOr<void> Function(HttpRequest request) handler,
) async {
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen((request) async {
    try {
      await handler(request);
    } catch (_) {
      try {
        await request.response.close();
      } catch (_) {}
    }
  });
  return server;
}

String serverUrl(HttpServer server, String path) =>
    'http://127.0.0.1:${server.port}$path';

Future<void> sendBytes(
  HttpResponse response,
  List<int> bytes, {
  int status = 200,
  Map<String, String> headers = const {},
}) async {
  response.statusCode = status;
  headers.forEach(response.headers.set);
  response.contentLength = bytes.length;
  response.add(bytes);
  await response.close();
}

Future<void> serveRange(
  HttpRequest request,
  List<int> body, {
  bool ignoreRange = false,
}) async {
  final rangeHeader = request.headers.value('range');
  if (ignoreRange || rangeHeader == null) {
    await sendBytes(request.response, body, headers: {'etag': '"full"'});
    return;
  }
  final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(rangeHeader);
  if (match == null) {
    await sendBytes(request.response, const [], status: 400);
    return;
  }
  final start = int.parse(match.group(1)!);
  final rawEnd = match.group(2)!;
  var end = rawEnd.isEmpty ? body.length - 1 : int.parse(rawEnd);
  if (start >= body.length || start > end) {
    request.response.statusCode = 416;
    request.response.headers.set('content-range', 'bytes */${body.length}');
    await request.response.close();
    return;
  }
  end = min(end, body.length - 1);
  final slice = body.sublist(start, end + 1);
  request.response.statusCode = 206;
  request.response.headers.set('etag', '"full"');
  request.response.headers.set(
    'content-range',
    'bytes $start-$end/${body.length}',
  );
  request.response.contentLength = slice.length;
  request.response.add(slice);
  await request.response.close();
}

DownloadEngine makeEngine({
  DownloadStore? store,
  String? directory,
  DownloadEngineConfig config = const DownloadEngineConfig(
    maxConcurrent: 1,
    defaultSegments: 1,
    segmentMinSizeBytes: 1024,
    maxRetries: 0,
    retryBaseDelay: Duration(milliseconds: 5),
    progressEmitInterval: Duration.zero,
    progressPersistInterval: Duration(milliseconds: 10),
  ),
  Future<void> Function(Duration)? delay,
  DateTime Function()? clock,
}) {
  return DownloadEngine(
    store: store ?? MemoryDownloadStore(),
    defaultDirectory: directory,
    config: config,
    delay: delay,
    clock: clock,
  );
}

void main() {
  group('DownloadEngine single-stream', () {
    test('downloads with headers, checksum and history', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_single_');
      final body = patternBytes(4096);
      String? seenToken;
      String? seenAcceptEncoding;
      final server = await bindServer((request) async {
        seenToken = request.headers.value('x-token');
        seenAcceptEncoding = request.headers.value('accept-encoding');
        await sendBytes(request.response, body, headers: {'etag': '"v1"'});
      });
      final engine = makeEngine(directory: temp.path);
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.initialize();
      final sha = sha256.convert(body).toString();
      await engine.enqueue(
        DownloadRequest(
          url: serverUrl(server, '/files/app.bin'),
          headers: const {'X-Token': 'secret'},
          sha256: 'sha256:$sha',
          maxSegments: 1,
        ),
        id: 'one',
      );
      final done = await engine.waitForTerminal('one');
      expect(done.status, DownloadStatus.completed);
      expect(done.checksumVerified, isTrue);
      expect(done.receivedBytes, body.length);
      expect(done.totalBytes, body.length);
      expect(done.attempts, 1);
      expect(done.error, isNull);
      expect(done.destinationPath, endsWith('app.bin'));
      expect(await File(done.destinationPath!).readAsBytes(), body);
      expect(seenToken, 'secret');
      expect(seenAcceptEncoding, 'identity');
      expect(engine.history, hasLength(1));
      expect(engine.history.single.status, DownloadStatus.completed);
      expect(engine.history.single.checksumVerified, isTrue);
      expect(engine.history.single.filePath, done.destinationPath);
      expect(engine.activeTasks, isEmpty);
    });

    test('fails on checksum mismatch and cleans up parts', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_sha_');
      final body = patternBytes(2048);
      final server = await bindServer((request) async {
        await sendBytes(request.response, body);
      });
      final engine = makeEngine(directory: temp.path);
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.initialize();
      final wrongHash = sha256.convert(patternBytes(2048, seed: 99)).toString();
      await engine.enqueue(
        DownloadRequest(
          url: serverUrl(server, '/bad.bin'),
          sha256: wrongHash,
          maxSegments: 1,
        ),
        id: 'bad',
      );
      final done = await engine.waitForTerminal('bad');
      expect(done.status, DownloadStatus.failed);
      expect(done.checksumVerified, isFalse);
      expect(done.error, contains('Checksum mismatch'));
      expect(done.segments, isEmpty);
      expect(done.receivedBytes, 0);
      expect(await File('${temp.path}/bad.bin').exists(), isFalse);
      final leftovers = temp
          .listSync()
          .where((entity) => entity.path.contains('.nexuspart'))
          .toList();
      expect(leftovers, isEmpty);
      expect(engine.history, hasLength(1));
      expect(engine.history.single.status, DownloadStatus.failed);
      expect(engine.history.single.error, contains('Checksum mismatch'));
    });

    test('handles file name conflicts and overwrite', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_names_');
      final firstBody = patternBytes(1024, seed: 1);
      final secondBody = patternBytes(2048, seed: 2);
      var body = firstBody;
      final server = await bindServer((request) async {
        await sendBytes(request.response, body);
      });
      final engine = makeEngine(directory: temp.path);
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await File('${temp.path}/file.bin').writeAsString('old-content');
      await engine.enqueue(
        DownloadRequest(
          url: serverUrl(server, '/file.bin'),
          fileName: 'file.bin',
          maxSegments: 1,
        ),
        id: 'first',
      );
      final first = await engine.waitForTerminal('first');
      expect(first.status, DownloadStatus.completed);
      expect(first.destinationPath, '${temp.path}/file (1).bin');
      expect(await File('${temp.path}/file.bin').readAsString(), 'old-content');
      expect(await File(first.destinationPath!).readAsBytes(), firstBody);

      body = secondBody;
      await engine.enqueue(
        DownloadRequest(
          url: serverUrl(server, '/file.bin'),
          fileName: 'file (1).bin',
          overwriteExisting: true,
          maxSegments: 1,
        ),
        id: 'second',
      );
      final second = await engine.waitForTerminal('second');
      expect(second.status, DownloadStatus.completed);
      expect(second.destinationPath, '${temp.path}/file (1).bin');
      expect(await File(second.destinationPath!).readAsBytes(), secondBody);
      expect(await File('${temp.path}/file.bin').readAsString(), 'old-content');
    });

    test('sanitizes unsafe file names and derives names from urls', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_sanitize_');
      final body = patternBytes(512);
      final server = await bindServer((request) async {
        await sendBytes(request.response, body);
      });
      final engine = makeEngine(directory: temp.path);
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(
          url: serverUrl(server, '/ignored'),
          fileName: '../evil name?.bin',
          maxSegments: 1,
        ),
        id: 'unsafe',
      );
      final done = await engine.waitForTerminal('unsafe');
      expect(done.status, DownloadStatus.completed);
      expect(done.destinationPath, '${temp.path}/_evil name_.bin');
      expect(await File(done.destinationPath!).readAsBytes(), body);
      await engine.enqueue(
        DownloadRequest(
          url: serverUrl(server, '/downloads/release%20notes.txt'),
          maxSegments: 1,
        ),
        id: 'derived',
      );
      final derived = await engine.waitForTerminal('derived');
      expect(derived.status, DownloadStatus.completed);
      expect(derived.destinationPath, '${temp.path}/release notes.txt');
      expect(sanitizeDownloadFileName('..'), 'download');
      expect(sanitizeDownloadFileName('  '), 'download');
      expect(
        sanitizeDownloadFileName('a/b\\c:d*e?f"g<h>i|j'),
        'a_b_c_d_e_f_g_h_i_j',
      );
      expect(fileNameFromUrl('https://example.com/'), 'download');
      expect(fileNameFromUrl('https://example.com/a/b.zip'), 'b.zip');
      expect(fileNameFromUrl('not a url'), 'download');
    });

    test('follows redirects', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_redirect_');
      final body = patternBytes(1500);
      final seen = <String>[];
      final server = await bindServer((request) async {
        seen.add(request.uri.path);
        if (request.uri.path == '/redirect') {
          request.response.statusCode = 302;
          request.response.headers.set('location', '/final');
          await request.response.close();
          return;
        }
        await sendBytes(request.response, body);
      });
      final engine = makeEngine(directory: temp.path);
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(url: serverUrl(server, '/redirect'), maxSegments: 1),
        id: 'redirect',
      );
      final done = await engine.waitForTerminal('redirect');
      expect(done.status, DownloadStatus.completed);
      expect(await File(done.destinationPath!).readAsBytes(), body);
      expect(seen, ['/redirect', '/final']);
    });

    test('downloads through an HTTP proxy', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_proxy_');
      final body = patternBytes(900);
      Uri? proxiedUri;
      final server = await bindServer((request) async {
        proxiedUri = request.uri;
        await sendBytes(request.response, body);
      });
      final engine = makeEngine(directory: temp.path);
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(
          url: 'http://proxy-target.invalid/file.zip',
          proxy: '127.0.0.1:${server.port}',
          maxSegments: 1,
        ),
        id: 'proxied',
      );
      final done = await engine.waitForTerminal('proxied');
      expect(done.status, DownloadStatus.completed);
      expect(await File(done.destinationPath!).readAsBytes(), body);
      expect(proxiedUri?.host, 'proxy-target.invalid');
      expect(proxiedUri?.path, '/file.zip');
      expect(proxySettingFor('127.0.0.1:8080'), 'PROXY 127.0.0.1:8080');
      expect(
        proxySettingFor('http://proxy.local:3128'),
        'PROXY proxy.local:3128',
      );
      expect(proxySettingFor(''), isNull);
      expect(
        () => proxySettingFor('https://proxy.local:3128'),
        throwsFormatException,
      );
      expect(() => proxySettingFor('proxy.local'), throwsFormatException);
    });

    test('limits download speed', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_speed_');
      final body = patternBytes(8192);
      final server = await bindServer((request) async {
        await sendBytes(request.response, body);
      });
      final engine = makeEngine(directory: temp.path);
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      final stopwatch = Stopwatch()..start();
      await engine.enqueue(
        DownloadRequest(
          url: serverUrl(server, '/slow.bin'),
          speedLimitBytesPerSecond: 16384,
          maxSegments: 1,
        ),
        id: 'throttled',
      );
      final done = await engine.waitForTerminal('throttled');
      stopwatch.stop();
      expect(done.status, DownloadStatus.completed);
      expect(await File(done.destinationPath!).readAsBytes(), body);
      expect(stopwatch.elapsedMilliseconds, greaterThanOrEqualTo(300));
    });

    test('validates requests and checksum helpers', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_validate_');
      final engine = makeEngine(directory: temp.path);
      addTearDown(() async {
        await engine.dispose();
        await temp.delete(recursive: true);
      });
      await expectLater(
        engine.enqueue(
          const DownloadRequest(url: 'ftp://example.com/a.zip', maxSegments: 1),
        ),
        throwsFormatException,
      );
      await expectLater(
        engine.enqueue(
          const DownloadRequest(
            url: 'https://example.com/a.zip',
            maxSegments: 0,
          ),
        ),
        throwsArgumentError,
      );
      await expectLater(
        engine.enqueue(
          const DownloadRequest(
            url: 'https://example.com/a.zip',
            sha256: 'not-a-hash',
          ),
        ),
        throwsFormatException,
      );
      await expectLater(
        engine.enqueue(
          const DownloadRequest(
            url: 'https://example.com/a.zip',
            maxRetries: -1,
          ),
        ),
        throwsArgumentError,
      );
      await expectLater(
        engine.enqueue(
          const DownloadRequest(
            url: 'https://example.com/a.zip',
            speedLimitBytesPerSecond: 0,
          ),
        ),
        throwsArgumentError,
      );
      final noDirEngine = makeEngine(directory: null);
      addTearDown(noDirEngine.dispose);
      await expectLater(
        noDirEngine.enqueue(
          const DownloadRequest(url: 'https://example.com/a.zip'),
        ),
        throwsArgumentError,
      );
      expect(normalizeSha256('sha256:${'A' * 64}'), 'a' * 64);
      expect(normalizeSha256(null), isNull);
      expect(normalizeSha256('  '), isNull);
      expect(() => normalizeSha256('xyz'), throwsFormatException);
      expect(DownloadPriority.fromName('high'), DownloadPriority.high);
      expect(DownloadPriority.fromName('nope'), DownloadPriority.normal);
    });
  });

  group('DownloadEngine segmented', () {
    test('uses multiple range connections when supported', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_segments_');
      final body = patternBytes(8192);
      final requests = <String?>[];
      final server = await bindServer((request) async {
        requests.add(request.headers.value('range'));
        await serveRange(request, body);
      });
      final engine = makeEngine(
        directory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 4,
          segmentMinSizeBytes: 1024,
          maxRetries: 0,
          progressEmitInterval: Duration.zero,
          progressPersistInterval: Duration(milliseconds: 10),
        ),
      );
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(
          url: serverUrl(server, '/segmented.bin'),
          maxSegments: 4,
          sha256: sha256.convert(body).toString(),
        ),
        id: 'segmented',
      );
      final done = await engine.waitForTerminal('segmented');
      expect(done.status, DownloadStatus.completed);
      expect(done.checksumVerified, isTrue);
      expect(done.totalBytes, 8192);
      expect(done.segments, hasLength(4));
      expect(done.segments.every((segment) => segment.isComplete), isTrue);
      expect(await File(done.destinationPath!).readAsBytes(), body);
      expect(requests, hasLength(5));
      expect(requests.first, 'bytes=0-');
      expect(requests.skip(1).toList()..sort(), [
        'bytes=0-2047',
        'bytes=2048-4095',
        'bytes=4096-6143',
        'bytes=6144-8191',
      ]);
    });

    test(
      'falls back to a single stream when the server ignores Range',
      () async {
        final temp = await Directory.systemTemp.createTemp(
          'nexus_dl_fallback_',
        );
        final body = patternBytes(8192);
        var requestCount = 0;
        final server = await bindServer((request) async {
          requestCount++;
          await serveRange(request, body, ignoreRange: true);
        });
        final engine = makeEngine(
          directory: temp.path,
          config: const DownloadEngineConfig(
            maxConcurrent: 1,
            defaultSegments: 4,
            segmentMinSizeBytes: 1024,
            maxRetries: 0,
            progressEmitInterval: Duration.zero,
            progressPersistInterval: Duration(milliseconds: 10),
          ),
        );
        addTearDown(() async {
          await engine.dispose();
          await server.close(force: true);
          await temp.delete(recursive: true);
        });
        await engine.enqueue(
          DownloadRequest(
            url: serverUrl(server, '/fallback.bin'),
            maxSegments: 4,
          ),
          id: 'fallback',
        );
        final done = await engine.waitForTerminal('fallback');
        expect(done.status, DownloadStatus.completed);
        expect(done.segments, hasLength(1));
        expect(done.totalBytes, 8192);
        expect(await File(done.destinationPath!).readAsBytes(), body);
        expect(requestCount, 1);
      },
    );

    test('falls back to a single stream for small files', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_small_');
      final body = patternBytes(600);
      final server = await bindServer((request) async {
        await serveRange(request, body);
      });
      final engine = makeEngine(
        directory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 4,
          segmentMinSizeBytes: 1024,
          maxRetries: 0,
        ),
      );
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(url: serverUrl(server, '/small.bin'), maxSegments: 4),
        id: 'small',
      );
      final done = await engine.waitForTerminal('small');
      expect(done.status, DownloadStatus.completed);
      expect(done.segments, hasLength(1));
      expect(await File(done.destinationPath!).readAsBytes(), body);
    });
  });
}

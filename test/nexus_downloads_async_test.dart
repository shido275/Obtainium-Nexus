import 'dart:async';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/downloads/downloads.dart';

Uint8List patternBytes(int length, {int seed = 13}) {
  final bytes = Uint8List(length);
  for (var i = 0; i < length; i++) {
    bytes[i] = (i * 17 + seed) % 251;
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

Future<void> serveRange(HttpRequest request, List<int> body) async {
  final rangeHeader = request.headers.value('range');
  final response = request.response;
  if (rangeHeader == null) {
    await sendBytes(response, body, headers: {'etag': '"v1"'});
    return;
  }
  final match = RegExp(r'bytes=(\d+)-(\d*)').firstMatch(rangeHeader);
  if (match == null) {
    await sendBytes(response, const [], status: 400);
    return;
  }
  final start = int.parse(match.group(1)!);
  final rawEnd = match.group(2)!;
  var end = rawEnd.isEmpty ? body.length - 1 : int.parse(rawEnd);
  if (start >= body.length || start > end) {
    response.statusCode = 416;
    response.headers.set('content-range', 'bytes */${body.length}');
    await response.close();
    return;
  }
  end = min(end, body.length - 1);
  final slice = body.sublist(start, end + 1);
  response.statusCode = 206;
  response.headers.set('etag', '"v1"');
  response.headers.set('content-range', 'bytes $start-$end/${body.length}');
  response.contentLength = slice.length;
  response.add(slice);
  await response.close();
}

Future<void> waitForCondition(
  bool Function() condition, {
  Duration timeout = const Duration(seconds: 10),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) {
      throw TimeoutException('Condition was not met in time');
    }
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

void main() {
  group('DownloadEngine retries', () {
    test('retries retryable statuses with exponential backoff', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_retry_');
      final body = patternBytes(2048);
      final delays = <Duration>[];
      var requests = 0;
      final server = await bindServer((request) async {
        requests++;
        if (requests <= 2) {
          await sendBytes(request.response, const [], status: 500);
          return;
        }
        await sendBytes(request.response, body);
      });
      final engine = DownloadEngine(
        store: MemoryDownloadStore(),
        defaultDirectory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 1,
          maxRetries: 3,
          retryBaseDelay: Duration(milliseconds: 10),
          retryMaxDelay: Duration(seconds: 1),
        ),
        delay: (duration) async {
          delays.add(duration);
        },
      );
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(url: serverUrl(server, '/retry.bin'), maxSegments: 1),
        id: 'retry',
      );
      final done = await engine.waitForTerminal('retry');
      expect(done.status, DownloadStatus.completed);
      expect(done.attempts, 3);
      expect(requests, 3);
      expect(delays, [
        const Duration(milliseconds: 10),
        const Duration(milliseconds: 20),
      ]);
      expect(await File(done.destinationPath!).readAsBytes(), body);
      expect(engine.history, hasLength(1));
      expect(engine.history.single.status, DownloadStatus.completed);
    });

    test('does not retry non-retryable HTTP errors', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_404_');
      var requests = 0;
      final server = await bindServer((request) async {
        requests++;
        await sendBytes(request.response, const [], status: 404);
      });
      final engine = DownloadEngine(
        store: MemoryDownloadStore(),
        defaultDirectory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 1,
          maxRetries: 3,
          retryBaseDelay: Duration(milliseconds: 10),
        ),
        delay: (_) async {},
      );
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(url: serverUrl(server, '/missing.bin'), maxSegments: 1),
        id: 'missing',
      );
      final done = await engine.waitForTerminal('missing');
      expect(done.status, DownloadStatus.failed);
      expect(done.attempts, 1);
      expect(done.error, contains('404'));
      expect(requests, 1);
      expect(engine.history.single.status, DownloadStatus.failed);
    });

    test('stops after exhausting retries', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_exhaust_');
      var requests = 0;
      final delays = <Duration>[];
      final server = await bindServer((request) async {
        requests++;
        await sendBytes(request.response, const [], status: 503);
      });
      final engine = DownloadEngine(
        store: MemoryDownloadStore(),
        defaultDirectory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 1,
          maxRetries: 1,
          retryBaseDelay: Duration(milliseconds: 15),
        ),
        delay: (duration) async {
          delays.add(duration);
        },
      );
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(url: serverUrl(server, '/down.bin'), maxSegments: 1),
        id: 'down',
      );
      final done = await engine.waitForTerminal('down');
      expect(done.status, DownloadStatus.failed);
      expect(done.attempts, 2);
      expect(requests, 2);
      expect(delays, [const Duration(milliseconds: 15)]);
      expect(done.error, contains('503'));
    });

    test('honors Retry-After for retryable errors', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_after_');
      final body = patternBytes(512);
      final delays = <Duration>[];
      var requests = 0;
      final server = await bindServer((request) async {
        requests++;
        if (requests == 1) {
          await sendBytes(
            request.response,
            const [],
            status: 429,
            headers: {'retry-after': '2'},
          );
          return;
        }
        await sendBytes(request.response, body);
      });
      final engine = DownloadEngine(
        store: MemoryDownloadStore(),
        defaultDirectory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 1,
          maxRetries: 2,
          retryBaseDelay: Duration(milliseconds: 10),
        ),
        delay: (duration) async {
          delays.add(duration);
        },
      );
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(url: serverUrl(server, '/after.bin'), maxSegments: 1),
        id: 'after',
      );
      final done = await engine.waitForTerminal('after');
      expect(done.status, DownloadStatus.completed);
      expect(delays, [const Duration(seconds: 2)]);
      expect(await File(done.destinationPath!).readAsBytes(), body);
    });

    test('retries after a dropped connection', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_drop_');
      final body = patternBytes(1024);
      var requests = 0;
      final server = await bindServer((request) async {
        requests++;
        if (requests == 1) {
          final socket = await request.response.detachSocket(
            writeHeaders: false,
          );
          socket.destroy();
          return;
        }
        await sendBytes(request.response, body);
      });
      final engine = DownloadEngine(
        store: MemoryDownloadStore(),
        defaultDirectory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 1,
          maxRetries: 1,
          retryBaseDelay: Duration(milliseconds: 5),
        ),
        delay: (_) async {},
      );
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(url: serverUrl(server, '/drop.bin'), maxSegments: 1),
        id: 'drop',
      );
      final done = await engine.waitForTerminal('drop');
      expect(done.status, DownloadStatus.completed);
      expect(done.attempts, 2);
      expect(await File(done.destinationPath!).readAsBytes(), body);
      expect(engine.history, hasLength(1));
    });
  });

  group('DownloadEngine pause and restart', () {
    test('pauses mid-download and resumes after engine restart', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_pause_');
      final stateDir = await Directory('${temp.path}/state').create();
      final body = patternBytes(32768);
      final release = Completer<void>();
      final firstChunkSent = Completer<void>();
      final rangeRequests = <String>[];
      var heldFirstRequest = false;
      final server = await bindServer((request) async {
        final range = request.headers.value('range');
        if (range == null && !heldFirstRequest) {
          heldFirstRequest = true;
          final response = request.response;
          response.statusCode = 200;
          response.headers.set('etag', '"v1"');
          response.contentLength = body.length;
          response.bufferOutput = false;
          response.add(body.sublist(0, 8192));
          await response.flush();
          if (!firstChunkSent.isCompleted) firstChunkSent.complete();
          await release.future;
          response.add(body.sublist(8192));
          await response.close();
          return;
        }
        if (range != null) rangeRequests.add(range);
        await serveRange(request, body);
      });
      final storeFile = '${stateDir.path}/downloads.json';
      final store = JsonFileDownloadStore(storeFile);
      final engine = DownloadEngine(
        store: store,
        defaultDirectory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 1,
          maxRetries: 0,
          progressEmitInterval: Duration.zero,
          progressPersistInterval: Duration(milliseconds: 5),
        ),
      );
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(url: serverUrl(server, '/resume.bin'), maxSegments: 1),
        id: 'resume',
      );
      await firstChunkSent.future;
      await waitForCondition(
        () => (engine.taskById('resume')?.receivedBytes ?? 0) >= 8192,
      );
      final before = engine.taskById('resume')!;
      expect(before.receivedBytes, lessThan(body.length));
      await engine.pause('resume');
      final paused = engine.taskById('resume')!;
      expect(paused.status, DownloadStatus.paused);
      expect(paused.receivedBytes, greaterThan(0));
      expect(paused.receivedBytes, lessThan(body.length));
      await engine.dispose();
      release.complete();

      final stored = await store.load();
      expect(stored.tasks, hasLength(1));
      expect(stored.tasks.single.status, DownloadStatus.paused);

      final engine2 = DownloadEngine(
        store: store,
        defaultDirectory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 1,
          maxRetries: 0,
          progressEmitInterval: Duration.zero,
          progressPersistInterval: Duration(milliseconds: 5),
        ),
      );
      addTearDown(engine2.dispose);
      await engine2.initialize();
      expect(engine2.taskById('resume')!.status, DownloadStatus.paused);
      await engine2.resume('resume');
      final done = await engine2.waitForTerminal('resume');
      expect(done.status, DownloadStatus.completed);
      expect(done.totalBytes, body.length);
      expect(await File(done.destinationPath!).readAsBytes(), body);
      expect(rangeRequests, isNotEmpty);
      expect(rangeRequests.first, startsWith('bytes=${paused.receivedBytes}-'));
    });

    test(
      'resumes an interrupted download automatically after restart',
      () async {
        final temp = await Directory.systemTemp.createTemp('nexus_dl_restart_');
        final stateDir = await Directory('${temp.path}/state').create();
        final body = patternBytes(32768);
        final release = Completer<void>();
        final firstChunkSent = Completer<void>();
        final rangeRequests = <String>[];
        var heldFirstRequest = false;
        final server = await bindServer((request) async {
          final range = request.headers.value('range');
          if (range == null && !heldFirstRequest) {
            heldFirstRequest = true;
            final response = request.response;
            response.statusCode = 200;
            response.headers.set('etag', '"v1"');
            response.contentLength = body.length;
            response.bufferOutput = false;
            response.add(body.sublist(0, 4096));
            await response.flush();
            if (!firstChunkSent.isCompleted) firstChunkSent.complete();
            await release.future;
            response.add(body.sublist(4096));
            await response.close();
            return;
          }
          if (range != null) rangeRequests.add(range);
          await serveRange(request, body);
        });
        final store = JsonFileDownloadStore('${stateDir.path}/downloads.json');
        final engine = DownloadEngine(
          store: store,
          defaultDirectory: temp.path,
          config: const DownloadEngineConfig(
            maxConcurrent: 1,
            defaultSegments: 1,
            maxRetries: 0,
            progressEmitInterval: Duration.zero,
            progressPersistInterval: Duration(milliseconds: 5),
          ),
        );
        addTearDown(() async {
          if (!release.isCompleted) release.complete();
          await engine.dispose();
          await server.close(force: true);
          await temp.delete(recursive: true);
        });
        await engine.enqueue(
          DownloadRequest(
            url: serverUrl(server, '/interrupt.bin'),
            maxSegments: 1,
          ),
          id: 'interrupt',
        );
        await firstChunkSent.future;
        await waitForCondition(
          () => (engine.taskById('interrupt')?.receivedBytes ?? 0) >= 4096,
        );
        await engine.dispose();
        release.complete();

        final stored = await store.load();
        expect(stored.tasks.single.status, DownloadStatus.queued);
        expect(stored.tasks.single.receivedBytes, greaterThanOrEqualTo(4096));

        final engine2 = DownloadEngine(
          store: store,
          defaultDirectory: temp.path,
          config: const DownloadEngineConfig(
            maxConcurrent: 1,
            defaultSegments: 1,
            maxRetries: 0,
            progressEmitInterval: Duration.zero,
            progressPersistInterval: Duration(milliseconds: 5),
          ),
        );
        addTearDown(engine2.dispose);
        await engine2.initialize();
        final done = await engine2.waitForTerminal('interrupt');
        expect(done.status, DownloadStatus.completed);
        expect(await File(done.destinationPath!).readAsBytes(), body);
        expect(rangeRequests, isNotEmpty);
      },
    );
  });

  group('DownloadEngine queue and lifecycle', () {
    test(
      'runs queued downloads by priority with a concurrency limit',
      () async {
        final temp = await Directory.systemTemp.createTemp(
          'nexus_dl_priority_',
        );
        final order = <String>[];
        final server = await bindServer((request) async {
          order.add(request.uri.path);
          await Future<void>.delayed(const Duration(milliseconds: 30));
          await sendBytes(request.response, [1, 2, 3]);
        });
        final engine = DownloadEngine(
          store: MemoryDownloadStore(),
          defaultDirectory: temp.path,
          config: const DownloadEngineConfig(
            maxConcurrent: 1,
            defaultSegments: 1,
            maxRetries: 0,
            autoStart: false,
          ),
        );
        addTearDown(() async {
          await engine.dispose();
          await server.close(force: true);
          await temp.delete(recursive: true);
        });
        await engine.initialize();
        await engine.enqueue(
          DownloadRequest(
            url: serverUrl(server, '/low1'),
            maxSegments: 1,
            priority: DownloadPriority.low,
          ),
          id: 'low1',
        );
        await engine.enqueue(
          DownloadRequest(
            url: serverUrl(server, '/low2'),
            maxSegments: 1,
            priority: DownloadPriority.low,
          ),
          id: 'low2',
        );
        await engine.enqueue(
          DownloadRequest(
            url: serverUrl(server, '/high'),
            maxSegments: 1,
            priority: DownloadPriority.high,
          ),
          id: 'high',
        );
        expect(engine.taskById('high')!.status, DownloadStatus.queued);
        expect(order, isEmpty);
        engine.start();
        await engine.waitUntilIdle();
        expect(order, ['/high', '/low1', '/low2']);
        expect(
          engine.tasks.every((task) => task.status == DownloadStatus.completed),
          isTrue,
        );
      },
    );

    test('respects the concurrency limit', () async {
      final temp = await Directory.systemTemp.createTemp(
        'nexus_dl_concurrent_',
      );
      var inFlight = 0;
      var maxInFlight = 0;
      var requests = 0;
      final server = await bindServer((request) async {
        requests++;
        inFlight++;
        if (inFlight > maxInFlight) maxInFlight = inFlight;
        await Future<void>.delayed(const Duration(milliseconds: 80));
        inFlight--;
        await sendBytes(request.response, [7, 8, 9]);
      });
      final engine = DownloadEngine(
        store: MemoryDownloadStore(),
        defaultDirectory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 2,
          defaultSegments: 1,
          maxRetries: 0,
          autoStart: false,
        ),
      );
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.initialize();
      for (var i = 0; i < 4; i++) {
        await engine.enqueue(
          DownloadRequest(url: serverUrl(server, '/c$i'), maxSegments: 1),
          id: 'c$i',
        );
      }
      engine.start();
      await engine.waitUntilIdle();
      expect(requests, 4);
      expect(maxInFlight, 2);
      expect(engine.history, hasLength(4));
    });

    test('holds scheduled downloads until the window opens', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_schedule_');
      var now = DateTime(2026, 6, 1, 12, 0);
      var requests = 0;
      final body = patternBytes(256);
      final server = await bindServer((request) async {
        requests++;
        await sendBytes(request.response, body);
      });
      final engine = DownloadEngine(
        store: MemoryDownloadStore(),
        defaultDirectory: temp.path,
        config: DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 1,
          maxRetries: 0,
          schedule: DownloadSchedule(
            enabled: true,
            window: TimeWindow(ClockTime(22, 0), ClockTime(6, 0)),
          ),
        ),
        clock: () => now,
      );
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(url: serverUrl(server, '/night.bin'), maxSegments: 1),
        id: 'night',
      );
      expect(engine.taskById('night')!.status, DownloadStatus.scheduled);
      await Future<void>.delayed(const Duration(milliseconds: 30));
      expect(requests, 0);
      await engine.applySchedule();
      expect(engine.taskById('night')!.status, DownloadStatus.scheduled);
      now = DateTime(2026, 6, 1, 22, 30);
      await engine.applySchedule();
      final done = await engine.waitForTerminal('night');
      expect(done.status, DownloadStatus.completed);
      expect(requests, 1);
      expect(await File(done.destinationPath!).readAsBytes(), body);
    });

    test('cancels, retries, removes and clears downloads', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_lifecycle_');
      final retryBody = patternBytes(1024, seed: 3);
      final slowBody = patternBytes(16384, seed: 4);
      var failRetry = true;
      final slowGate = Completer<void>();
      var heldSlow = false;
      final server = await bindServer((request) async {
        if (request.uri.path == '/retry.bin') {
          if (failRetry) {
            await sendBytes(request.response, const [], status: 404);
          } else {
            await sendBytes(request.response, retryBody);
          }
          return;
        }
        if (request.uri.path == '/slow.bin') {
          if (!heldSlow) {
            heldSlow = true;
            final response = request.response;
            response.statusCode = 200;
            response.contentLength = slowBody.length;
            response.bufferOutput = false;
            response.add(slowBody.sublist(0, 4096));
            await response.flush();
            await slowGate.future;
            response.add(slowBody.sublist(4096));
            await response.close();
            return;
          }
          await sendBytes(request.response, patternBytes(2048, seed: 5));
          return;
        }
        await sendBytes(request.response, const [], status: 404);
      });
      final engine = DownloadEngine(
        store: MemoryDownloadStore(),
        defaultDirectory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 1,
          maxRetries: 0,
          progressEmitInterval: Duration.zero,
          progressPersistInterval: Duration(milliseconds: 5),
        ),
      );
      addTearDown(() async {
        if (!slowGate.isCompleted) slowGate.complete();
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(url: serverUrl(server, '/retry.bin'), maxSegments: 1),
        id: 'retry',
      );
      final failed = await engine.waitForTerminal('retry');
      expect(failed.status, DownloadStatus.failed);
      expect(failed.error, contains('404'));
      failRetry = false;
      await engine.retry('retry');
      final completed = await engine.waitForTerminal('retry');
      expect(completed.status, DownloadStatus.completed);
      expect(completed.error, isNull);
      expect(await File(completed.destinationPath!).readAsBytes(), retryBody);
      expect(engine.history.map((e) => e.status), [
        DownloadStatus.failed,
        DownloadStatus.completed,
      ]);

      await engine.enqueue(
        DownloadRequest(url: serverUrl(server, '/slow.bin'), maxSegments: 1),
        id: 'slow',
      );
      await waitForCondition(
        () => (engine.taskById('slow')?.receivedBytes ?? 0) >= 4096,
      );
      await engine.cancel('slow');
      final canceled = engine.taskById('slow')!;
      expect(canceled.status, DownloadStatus.canceled);
      expect(canceled.receivedBytes, greaterThanOrEqualTo(4096));
      final partLeftovers = temp
          .listSync()
          .where((entity) => entity.path.contains('.nexuspart'))
          .toList();
      expect(partLeftovers, isEmpty);
      expect(engine.history.last.status, DownloadStatus.canceled);

      slowGate.complete();
      await engine.retry('slow');
      final retriedSlow = await engine.waitForTerminal('slow');
      expect(retriedSlow.status, DownloadStatus.completed);
      expect(
        await File(retriedSlow.destinationPath!).readAsBytes(),
        patternBytes(2048, seed: 5),
      );

      final removed = <String>[];
      final subscription = engine.removedTaskIds.listen(removed.add);
      await engine.remove('retry');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      expect(engine.taskById('retry'), isNull);
      expect(removed, contains('retry'));
      await subscription.cancel();

      await engine.clearFinished();
      expect(engine.tasks, isEmpty);
      expect(engine.history, isNotEmpty);
      await engine.clearHistory();
      expect(engine.history, isEmpty);
      await engine.waitUntilIdle();
    });

    test('persists completed tasks across engine instances', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_persist_');
      final storeFile = '${temp.path}/state/downloads.json';
      final store = JsonFileDownloadStore(storeFile);
      final body = patternBytes(300);
      final server = await bindServer((request) async {
        await sendBytes(request.response, body);
      });
      final engine = DownloadEngine(
        store: store,
        defaultDirectory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 1,
          maxRetries: 0,
        ),
      );
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      await engine.enqueue(
        DownloadRequest(url: serverUrl(server, '/done.bin'), maxSegments: 1),
        id: 'done',
      );
      final done = await engine.waitForTerminal('done');
      expect(done.status, DownloadStatus.completed);
      await engine.flush();
      await engine.dispose();
      final engine2 = DownloadEngine(
        store: store,
        defaultDirectory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 1,
          maxRetries: 0,
        ),
      );
      addTearDown(engine2.dispose);
      await engine2.initialize();
      expect(engine2.taskById('done')?.status, DownloadStatus.completed);
      expect(engine2.taskById('done')?.destinationPath, done.destinationPath);
      expect(engine2.history, hasLength(1));
      expect(engine2.history.single.status, DownloadStatus.completed);
    });

    test('emits updates for progress and completion', () async {
      final temp = await Directory.systemTemp.createTemp('nexus_dl_events_');
      final body = patternBytes(2000);
      final server = await bindServer((request) async {
        await sendBytes(request.response, body);
      });
      final engine = DownloadEngine(
        store: MemoryDownloadStore(),
        defaultDirectory: temp.path,
        config: const DownloadEngineConfig(
          maxConcurrent: 1,
          defaultSegments: 1,
          maxRetries: 0,
          progressEmitInterval: Duration.zero,
        ),
      );
      addTearDown(() async {
        await engine.dispose();
        await server.close(force: true);
        await temp.delete(recursive: true);
      });
      final statuses = <DownloadStatus>[];
      final subscription = engine.updates.listen((task) {
        statuses.add(task.status);
      });
      await engine.enqueue(
        DownloadRequest(url: serverUrl(server, '/events.bin'), maxSegments: 1),
        id: 'events',
      );
      await engine.waitForTerminal('events');
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await subscription.cancel();
      expect(statuses, contains(DownloadStatus.queued));
      expect(statuses, contains(DownloadStatus.running));
      expect(statuses.last, DownloadStatus.completed);
    });
  });
}

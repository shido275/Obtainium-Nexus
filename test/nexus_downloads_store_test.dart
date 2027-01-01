import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/downloads/download_models.dart';
import 'package:obtainium/nexus/downloads/download_store.dart';

DownloadTask buildTask({String id = 'task-1'}) {
  final now = DateTime.utc(2026, 5, 1, 12, 0);
  return DownloadTask(
    id: id,
    request: const DownloadRequest(
      url: 'https://example.com/file.zip',
      fileName: 'file.zip',
      headers: {'X-Test': 'yes'},
      priority: DownloadPriority.high,
      destinationDirectory: '/tmp/downloads',
    ),
    status: DownloadStatus.paused,
    sequence: 3,
    createdAt: now,
    updatedAt: now,
    destinationPath: '/tmp/downloads/file.zip',
    receivedBytes: 42,
    totalBytes: 100,
    etag: '"abc"',
    lastModified: 'Mon, 01 Jan 2026 00:00:00 GMT',
    segments: const [
      DownloadSegmentProgress(index: 0, start: 0, end: 49, received: 42),
      DownloadSegmentProgress(index: 1, start: 50, end: 99, received: 0),
    ],
    attempts: 2,
    error: 'interrupted',
    speedBytesPerSecond: 123.5,
  );
}

void main() {
  group('DownloadTask JSON', () {
    test('round-trips all fields', () {
      final task = buildTask();
      final restored = DownloadTask.fromJson(task.toJson());
      expect(restored.id, task.id);
      expect(restored.status, DownloadStatus.paused);
      expect(restored.request.url, 'https://example.com/file.zip');
      expect(restored.request.headers, {'X-Test': 'yes'});
      expect(restored.request.priority, DownloadPriority.high);
      expect(restored.destinationPath, '/tmp/downloads/file.zip');
      expect(restored.receivedBytes, 42);
      expect(restored.totalBytes, 100);
      expect(restored.etag, '"abc"');
      expect(restored.lastModified, task.lastModified);
      expect(restored.segments, hasLength(2));
      expect(restored.segments[0].received, 42);
      expect(restored.segments[1].length, 50);
      expect(restored.attempts, 2);
      expect(restored.error, 'interrupted');
      expect(
        restored.createdAt.microsecondsSinceEpoch,
        task.createdAt.microsecondsSinceEpoch,
      );
    });

    test('copyWith clears nullable fields explicitly', () {
      final task = buildTask();
      final cleared = task.copyWith(
        error: null,
        totalBytes: null,
        destinationPath: null,
        speedBytesPerSecond: null,
        completedAt: DateTime.utc(2026, 5, 2),
      );
      expect(cleared.error, isNull);
      expect(cleared.totalBytes, isNull);
      expect(cleared.destinationPath, isNull);
      expect(cleared.speedBytesPerSecond, isNull);
      expect(cleared.completedAt, isNotNull);
      final kept = task.copyWith(status: DownloadStatus.running);
      expect(kept.error, 'interrupted');
      expect(kept.totalBytes, 100);
    });

    test('progress fraction handles unknown and out-of-range totals', () {
      final task = buildTask();
      expect(task.progressFraction, closeTo(0.42, 1e-9));
      expect(task.copyWith(totalBytes: null).progressFraction, isNull);
      expect(task.copyWith(totalBytes: 0).progressFraction, isNull);
      expect(task.copyWith(receivedBytes: 200).progressFraction, 1.0);
      expect(task.copyWith(receivedBytes: -5).progressFraction, 0.0);
      expect(
        task.copyWith(status: DownloadStatus.completed).isTerminal,
        isTrue,
      );
      expect(task.isActive, isFalse);
    });

    test('history entries map from tasks and round-trip', () {
      final task = buildTask().copyWith(
        status: DownloadStatus.completed,
        error: null,
        completedAt: DateTime.utc(2026, 5, 1, 12, 5),
        checksumVerified: true,
      );
      final entry = DownloadHistoryEntry.fromTask(
        task,
        DateTime.utc(2026, 5, 1, 12, 5),
      );
      expect(entry.taskId, 'task-1');
      expect(entry.fileName, 'file.zip');
      expect(entry.status, DownloadStatus.completed);
      expect(entry.filePath, '/tmp/downloads/file.zip');
      expect(entry.totalBytes, 100);
      expect(entry.checksumVerified, isTrue);
      final restored = DownloadHistoryEntry.fromJson(entry.toJson());
      expect(restored.taskId, entry.taskId);
      expect(restored.url, entry.url);
      expect(restored.fileName, entry.fileName);
      expect(restored.status, entry.status);
      expect(restored.totalBytes, 100);
      expect(restored.checksumVerified, isTrue);
    });
  });

  group('JsonFileDownloadStore', () {
    late Directory tempDir;

    setUp(() async {
      tempDir = await Directory.systemTemp.createTemp('nexus_downloads_store_');
    });

    tearDown(() async {
      if (await tempDir.exists()) await tempDir.delete(recursive: true);
    });

    test('returns an empty snapshot when the file is missing', () async {
      final store = JsonFileDownloadStore('${tempDir.path}/downloads.json');
      final snapshot = await store.load();
      expect(snapshot.tasks, isEmpty);
      expect(snapshot.history, isEmpty);
    });

    test('saves and loads tasks and history atomically', () async {
      final path = '${tempDir.path}/nested/downloads.json';
      final store = JsonFileDownloadStore(path);
      final task = buildTask();
      final entry = DownloadHistoryEntry(
        taskId: task.id,
        url: task.request.url,
        fileName: 'file.zip',
        status: DownloadStatus.paused,
        completedAt: DateTime.utc(2026, 5, 1),
      );
      await store.save(DownloadSnapshot(tasks: [task], history: [entry]));
      expect(await File(path).exists(), isTrue);
      final loaded = await store.load();
      expect(loaded.tasks, hasLength(1));
      expect(loaded.tasks.single.id, 'task-1');
      expect(loaded.tasks.single.segments, hasLength(2));
      expect(loaded.history, hasLength(1));
      expect(loaded.history.single.fileName, 'file.zip');
      final leftovers = tempDir
          .listSync(recursive: true)
          .where((e) => e.path.contains('.tmp-'))
          .toList();
      expect(leftovers, isEmpty);
      await store.save(DownloadSnapshot(tasks: [task], history: const []));
      final reloaded = await store.load();
      expect(reloaded.history, isEmpty);
    });

    test('recovers from corrupt JSON', () async {
      final path = '${tempDir.path}/downloads.json';
      await File(path).writeAsString('{not valid json');
      final store = JsonFileDownloadStore(path);
      final snapshot = await store.load();
      expect(snapshot.tasks, isEmpty);
      expect(snapshot.history, isEmpty);
    });

    test('memory store keeps separate copies', () async {
      final store = MemoryDownloadStore();
      final task = buildTask();
      await store.save(DownloadSnapshot(tasks: [task], history: const []));
      final loaded = await store.load();
      expect(loaded.tasks.single.id, task.id);
      expect(jsonDecode(jsonEncode(loaded.toJson())), isA<Map>());
      await store.save(const DownloadSnapshot());
      expect((await store.load()).tasks, isEmpty);
    });
  });
}

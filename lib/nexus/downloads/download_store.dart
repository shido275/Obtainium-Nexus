import 'dart:convert';
import 'dart:io';

import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/downloads/download_models.dart';

class DownloadSnapshot {
  const DownloadSnapshot({this.tasks = const [], this.history = const []});

  final List<DownloadTask> tasks;
  final List<DownloadHistoryEntry> history;

  Map<String, dynamic> toJson() => {
    'schemaVersion': 1,
    'tasks': tasks.map((t) => t.toJson()).toList(),
    'history': history.map((h) => h.toJson()).toList(),
  };

  factory DownloadSnapshot.fromJson(Map<String, dynamic> json) {
    final rawTasks = json['tasks'];
    final rawHistory = json['history'];
    return DownloadSnapshot(
      tasks: rawTasks is List
          ? rawTasks
                .whereType<Map>()
                .map((e) => DownloadTask.fromJson(Map<String, dynamic>.from(e)))
                .toList()
          : const [],
      history: rawHistory is List
          ? rawHistory
                .whereType<Map>()
                .map(
                  (e) => DownloadHistoryEntry.fromJson(
                    Map<String, dynamic>.from(e),
                  ),
                )
                .toList()
          : const [],
    );
  }
}

abstract class DownloadStore {
  Future<DownloadSnapshot> load();

  Future<void> save(DownloadSnapshot snapshot);
}

class MemoryDownloadStore implements DownloadStore {
  DownloadSnapshot _snapshot = const DownloadSnapshot();

  @override
  Future<DownloadSnapshot> load() async => _snapshot;

  @override
  Future<void> save(DownloadSnapshot snapshot) async {
    _snapshot = DownloadSnapshot(
      tasks: List<DownloadTask>.from(snapshot.tasks),
      history: List<DownloadHistoryEntry>.from(snapshot.history),
    );
  }
}

class JsonFileDownloadStore implements DownloadStore {
  JsonFileDownloadStore(this.filePath);

  final String filePath;

  File get file => File(filePath);

  @override
  Future<DownloadSnapshot> load() async {
    final source = file;
    if (!await source.exists()) return const DownloadSnapshot();
    try {
      final decoded = jsonDecode(await source.readAsString());
      if (decoded is! Map) return const DownloadSnapshot();
      return DownloadSnapshot.fromJson(Map<String, dynamic>.from(decoded));
    } catch (e, stack) {
      AppLogger.warn(
        'Could not read download store',
        error: e,
        stackTrace: stack,
      );
      return const DownloadSnapshot();
    }
  }

  @override
  Future<void> save(DownloadSnapshot snapshot) async {
    final target = file;
    final directory = target.parent;
    await directory.create(recursive: true);
    final temp = File(
      '${target.path}.tmp-${DateTime.now().microsecondsSinceEpoch}',
    );
    try {
      await temp.writeAsString(jsonEncode(snapshot.toJson()), flush: true);
      if (await target.exists()) await target.delete();
      await temp.rename(target.path);
    } catch (e) {
      if (await temp.exists()) {
        try {
          await temp.delete();
        } catch (_) {}
      }
      rethrow;
    }
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/cloud/supabase_auth_client.dart';

abstract class CloudSessionStore {
  Future<CloudSession?> load();

  Future<void> save(CloudSession session);

  Future<void> clear();
}

class MemoryCloudSessionStore implements CloudSessionStore {
  MemoryCloudSessionStore([this._session]);

  CloudSession? _session;

  @override
  Future<CloudSession?> load() async => _session;

  @override
  Future<void> save(CloudSession session) async {
    _session = session;
  }

  @override
  Future<void> clear() async {
    _session = null;
  }
}

class FileCloudSessionStore implements CloudSessionStore {
  FileCloudSessionStore(this.file);

  factory FileCloudSessionStore.inDirectory(Directory directory) =>
      FileCloudSessionStore(
        File(
          '${directory.path}${Platform.pathSeparator}nexus_cloud_session.json',
        ),
      );

  static const String format = 'obtainium-nexus-cloud-session';
  static const int schemaVersion = 1;

  final File file;

  @override
  Future<CloudSession?> load() async {
    if (!await file.exists()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) {
        throw const FormatException('Invalid session file');
      }
      final json = Map<String, dynamic>.from(decoded);
      if (json['format'] != format || json['schemaVersion'] != schemaVersion) {
        throw const FormatException('Unsupported session file');
      }
      return CloudSession.fromJson(json['session']);
    } catch (error) {
      AppLogger.warn('Ignoring unreadable cloud session file: $error');
      return null;
    }
  }

  @override
  Future<void> save(CloudSession session) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'format': format,
        'schemaVersion': schemaVersion,
        'session': session.toJson(),
      }),
      flush: true,
    );
    if (await file.exists()) await file.delete();
    await temp.rename(file.path);
  }

  @override
  Future<void> clear() async {
    if (await file.exists()) await file.delete();
  }
}

import 'dart:convert';
import 'dart:io';

import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/cloud/cloud_models.dart';

class CloudAccountConfig {
  const CloudAccountConfig({required this.projectUrl, required this.anonKey});

  final String projectUrl;
  final String anonKey;
}

abstract class CloudConfigStore {
  Future<CloudAccountConfig?> load();
  Future<void> save(CloudAccountConfig config);
  Future<void> clear();
}

class MemoryCloudConfigStore implements CloudConfigStore {
  MemoryCloudConfigStore([this._config]);

  CloudAccountConfig? _config;

  @override
  Future<CloudAccountConfig?> load() async => _config;

  @override
  Future<void> save(CloudAccountConfig config) async {
    _config = config;
  }

  @override
  Future<void> clear() async {
    _config = null;
  }
}

class FileCloudConfigStore implements CloudConfigStore {
  FileCloudConfigStore(this.file);

  factory FileCloudConfigStore.inDirectory(Directory directory) =>
      FileCloudConfigStore(
        File(
          '${directory.path}${Platform.pathSeparator}nexus_cloud_config.json',
        ),
      );

  static const String format = 'obtainium-nexus-cloud-config';
  static const int schemaVersion = 1;

  final File file;

  @override
  Future<CloudAccountConfig?> load() async {
    if (!await file.exists()) return null;
    try {
      final decoded = jsonDecode(await file.readAsString());
      if (decoded is! Map) {
        throw const FormatException('Invalid cloud config file');
      }
      final json = Map<String, dynamic>.from(decoded);
      if (json['format'] != format || json['schemaVersion'] != schemaVersion) {
        throw const FormatException('Unsupported cloud config file');
      }
      final projectUrl = json['projectUrl'];
      final anonKey = json['anonKey'];
      if (projectUrl is! String || anonKey is! String) {
        throw const FormatException('Invalid cloud config file');
      }
      return CloudAccountConfig(projectUrl: projectUrl, anonKey: anonKey);
    } catch (error) {
      AppLogger.warn('Ignoring unreadable cloud config file: $error');
      return null;
    }
  }

  @override
  Future<void> save(CloudAccountConfig config) async {
    await file.parent.create(recursive: true);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(
      jsonEncode({
        'format': format,
        'schemaVersion': schemaVersion,
        'projectUrl': config.projectUrl,
        'anonKey': config.anonKey,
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

String? communityConfigAppUrl(CommunityConfig config) {
  final url = config.config['url'];
  if (url is! String) return null;
  final trimmed = url.trim();
  return trimmed.isEmpty ? null : trimmed;
}

String? communityConfigAuthor(CommunityConfig config) {
  final author = config.config['author'];
  if (author is String && author.trim().isNotEmpty) return author.trim();
  final createdBy = config.createdBy;
  if (createdBy != null && createdBy.trim().isNotEmpty) {
    return createdBy.trim();
  }
  return null;
}

Map<String, dynamic> communityConfigAppPayload(CommunityConfig config) {
  final source = config.config;
  final rawId = source['id'];
  final rawAuthor = source['author'];
  final rawName = source['name'];
  final rawIndex = source['preferredApkIndex'];
  final rawAdditional = source['additionalSettings'];
  String encodedAdditional;
  if (rawAdditional is String) {
    encodedAdditional = rawAdditional;
  } else if (rawAdditional is Map) {
    encodedAdditional = jsonEncode(rawAdditional);
  } else {
    encodedAdditional = jsonEncode(<String, dynamic>{});
  }
  final payload = <String, dynamic>{
    'id': rawId is String && rawId.trim().isNotEmpty ? rawId.trim() : config.id,
    'url': communityConfigAppUrl(config) ?? '',
    'author': rawAuthor is String ? rawAuthor : '',
    'name': rawName is String && rawName.trim().isNotEmpty
        ? rawName.trim()
        : config.name,
    'preferredApkIndex': rawIndex is int ? rawIndex : 0,
    'additionalSettings': encodedAdditional,
  };
  final overrideSource = source['overrideSource'];
  if (overrideSource is String && overrideSource.trim().isNotEmpty) {
    payload['overrideSource'] = overrideSource.trim();
  }
  return payload;
}

String? buildCommunityConfigLink(CommunityConfig config) {
  if (communityConfigAppUrl(config) == null) return null;
  final payload = communityConfigAppPayload(config);
  return 'obtainiumnexus://app/${Uri.encodeComponent(jsonEncode(payload))}';
}

List<String> communityConfigCategories(CommunityConfig config) {
  final result = <String>[];
  final raw = config.config['categories'];
  if (raw is List) {
    for (final item in raw) {
      final text = item.toString().trim();
      if (text.isNotEmpty && !result.contains(text)) result.add(text);
    }
  }
  for (final tag in config.tags) {
    final text = tag.trim();
    if (text.isNotEmpty && !result.contains(text)) result.add(text);
  }
  return result;
}

String? communityConfigNotes(CommunityConfig config) {
  final raw = config.config['notes'];
  if (raw is String && raw.trim().isNotEmpty) return raw.trim();
  final description = config.description.trim();
  return description.isEmpty ? null : description;
}

String? communityConfigSourceLabel(CommunityConfig config) {
  final override = config.config['overrideSource'];
  if (override is String && override.trim().isNotEmpty) {
    return override.trim();
  }
  final url = communityConfigAppUrl(config);
  if (url == null) return null;
  final host = Uri.tryParse(url)?.host ?? '';
  return host.isEmpty ? null : host;
}

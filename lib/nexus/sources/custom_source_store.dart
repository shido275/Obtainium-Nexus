import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:http/http.dart' as http;
import 'package:obtainium/nexus/sources/custom_source_definition.dart';
import 'package:obtainium/nexus/sources/custom_source_errors.dart';
import 'package:obtainium/nexus/sources/custom_source_json.dart';
import 'package:obtainium/nexus/sources/custom_source_safety.dart';

typedef CustomSourceJsonDownloader = Future<String> Function(Uri uri);

const CustomSourceSafetyPolicy defaultCustomSourceImportPolicy =
    CustomSourceSafetyPolicy(
      requestTimeout: Duration(seconds: 15),
      maxResponseBytes: 512 * 1024,
      maxRedirects: 3,
    );

class StoredCustomSource {
  const StoredCustomSource({
    required this.definition,
    this.enabled = true,
    this.createdAt,
    this.updatedAt,
  });

  factory StoredCustomSource.fromJson(Object? raw, {String path = ''}) {
    final reader = JsonReader(raw, path);
    reader.allowKeys(const {'enabled', 'definition', 'createdAt', 'updatedAt'});
    final enabled = reader.optionalBool('enabled', defaultValue: true);
    if (!reader.containsKey('definition')) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMissingField'),
        path: reader.childPath('definition'),
      );
    }
    final definition = CustomSourceDefinition.fromJson(
      reader.requireMap('definition'),
    );
    DateTime? parseTime(String key) {
      final value = reader.optionalString(key, maxLength: 64);
      if (value == null) return null;
      final parsed = DateTime.tryParse(value);
      if (parsed == null) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorInvalidTimestamp', args: [value]),
          path: reader.childPath(key),
        );
      }
      return parsed.toUtc();
    }

    return StoredCustomSource(
      definition: definition,
      enabled: enabled,
      createdAt: parseTime('createdAt'),
      updatedAt: parseTime('updatedAt'),
    );
  }

  final CustomSourceDefinition definition;
  final bool enabled;
  final DateTime? createdAt;
  final DateTime? updatedAt;

  StoredCustomSource copyWith({
    CustomSourceDefinition? definition,
    bool? enabled,
    Object? createdAt = _storeSentinel,
    Object? updatedAt = _storeSentinel,
  }) => StoredCustomSource(
    definition: definition ?? this.definition,
    enabled: enabled ?? this.enabled,
    createdAt: identical(createdAt, _storeSentinel)
        ? this.createdAt
        : createdAt as DateTime?,
    updatedAt: identical(updatedAt, _storeSentinel)
        ? this.updatedAt
        : updatedAt as DateTime?,
  );

  Map<String, dynamic> toJson() => {
    'enabled': enabled,
    'definition': definition.toJson(),
    if (createdAt != null) 'createdAt': createdAt!.toUtc().toIso8601String(),
    if (updatedAt != null) 'updatedAt': updatedAt!.toUtc().toIso8601String(),
  };
}

const Object _storeSentinel = Object();

class CustomSourceImportLink {
  const CustomSourceImportLink._({this.data, this.url});

  static const String defaultScheme = 'obtainiumnexus';
  static const List<String> supportedSchemes = [defaultScheme, 'obtainium'];

  final String? data;
  final String? url;

  static CustomSourceImportLink parse(String raw) {
    final trimmed = raw.trim();
    Uri uri;
    try {
      uri = Uri.parse(trimmed);
    } on FormatException catch (e) {
      throw FormatException(
        tr('customSourceErrorInvalidLink', args: [e.message]),
      );
    }
    if (!supportedSchemes.contains(uri.scheme.toLowerCase())) {
      throw FormatException(
        tr('customSourceErrorInvalidLinkScheme', args: [uri.scheme]),
      );
    }
    final target = uri.host.isNotEmpty
        ? uri.host.toLowerCase()
        : (uri.pathSegments.isNotEmpty
              ? uri.pathSegments.first.toLowerCase()
              : '');
    if (target != 'custom-source' && target != 'customsource') {
      throw FormatException(
        tr('customSourceErrorInvalidLinkTarget', args: [target]),
      );
    }
    final data = uri.queryParameters['data'];
    final url = uri.queryParameters['url'];
    final hasData = data != null && data.isNotEmpty;
    final hasUrl = url != null && url.isNotEmpty;
    if (!hasData && !hasUrl) {
      throw FormatException(tr('customSourceErrorLinkMissingParameter'));
    }
    return CustomSourceImportLink._(
      data: hasData ? data : null,
      url: hasUrl ? url : null,
    );
  }

  String? decodeDataString() {
    final raw = data;
    if (raw == null) return null;
    try {
      final normalized = base64Url.normalize(raw);
      return utf8.decode(base64Url.decode(normalized));
    } on FormatException catch (e) {
      throw FormatException(
        tr('customSourceErrorInvalidLinkData', args: [e.message]),
      );
    }
  }

  static String linkForDefinition(CustomSourceDefinition definition) {
    final payload = base64Url.encode(
      utf8.encode(jsonEncode(definition.toJson())),
    );
    return '$defaultScheme://custom-source?data=${Uri.encodeQueryComponent(payload)}';
  }

  static String linkForUrl(String url) =>
      '$defaultScheme://custom-source?url=${Uri.encodeQueryComponent(url)}';
}

class CustomSourceStore {
  CustomSourceStore({
    required Directory directory,
    String fileName = 'custom_sources.json',
    DateTime Function()? clock,
  }) : _directory = directory,
       _file = File('${directory.path}${Platform.pathSeparator}$fileName'),
       _clock = clock ?? DateTime.now;

  CustomSourceStore.memory({DateTime Function()? clock})
    : _directory = null,
      _file = null,
      _clock = clock ?? DateTime.now;

  static const int storeSchemaVersion = 1;
  static const String exportKind = 'obtainium-nexus-custom-sources';
  static const int maxStoredSources = 500;

  final Directory? _directory;
  final File? _file;
  final DateTime Function() _clock;

  final List<StoredCustomSource> _sources = [];
  bool _loaded = false;
  bool _syncCustomSources = false;
  Future<void> _queue = Future.value();

  String get filePath => _file?.path ?? '';

  bool get syncCustomSources => _syncCustomSources;

  DateTime _now() => _clock().toUtc();

  Future<T> _synchronized<T>(Future<T> Function() action) {
    final completer = Completer<T>();
    _queue = _queue.then((_) async {
      try {
        completer.complete(await action());
      } catch (e, stackTrace) {
        completer.completeError(e, stackTrace);
      }
    });
    return completer.future;
  }

  Future<void> _ensureLoaded() async {
    if (_loaded) return;
    final file = _file;
    if (file == null) {
      _loaded = true;
      return;
    }
    if (!await file.exists()) {
      _loaded = true;
      return;
    }
    String content;
    try {
      content = await file.readAsString();
    } catch (e) {
      throw CustomSourceStoreException(
        tr('customSourceErrorStoreReadFailed', args: [file.path, '$e']),
      );
    }
    Object? decoded;
    try {
      decoded = jsonDecode(content);
    } on FormatException catch (e) {
      throw CustomSourceStoreException(
        tr('customSourceErrorStoreInvalidJson', args: [e.message]),
      );
    }
    try {
      final reader = JsonReader(decoded, 'store');
      reader.allowKeys(const {'schemaVersion', 'syncCustomSources', 'sources'});
      if (reader.containsKey('schemaVersion')) {
        final rawSchema = reader.raw('schemaVersion');
        if (rawSchema is! int) {
          throw CustomSourceDefinitionException(
            tr(
              'customSourceErrorExpectedInteger',
              args: [JsonReader.describe(rawSchema)],
            ),
            path: 'store.schemaVersion',
          );
        }
        if (rawSchema != storeSchemaVersion) {
          throw CustomSourceDefinitionException(
            tr(
              'customSourceErrorStoreUnsupportedSchema',
              args: ['$rawSchema', '$storeSchemaVersion'],
            ),
            path: 'store.schemaVersion',
          );
        }
      }
      final sync = reader.optionalBool('syncCustomSources');
      final rawSources = reader.optionalList(
        'sources',
        maxLength: maxStoredSources,
      );
      final parsed = <StoredCustomSource>[];
      final ids = <String>{};
      for (var i = 0; i < rawSources.length; i++) {
        final stored = StoredCustomSource.fromJson(
          rawSources[i],
          path: 'store.sources[$i]',
        );
        if (!ids.add(stored.definition.id)) {
          throw CustomSourceDefinitionException(
            tr('customSourceErrorDuplicateId', args: [stored.definition.id]),
            path: 'store.sources[$i].definition.id',
          );
        }
        parsed.add(stored);
      }
      _sources
        ..clear()
        ..addAll(parsed);
      _syncCustomSources = sync;
      _loaded = true;
    } on CustomSourceDefinitionException catch (e) {
      throw CustomSourceStoreException(
        tr(
          'customSourceErrorStoreInvalid',
          args: [_file?.path ?? '', e.message],
        ),
      );
    }
  }

  Future<void> _persist() async {
    final directory = _directory;
    final file = _file;
    if (directory == null || file == null) return;
    await directory.create(recursive: true);
    final payload = <String, dynamic>{
      'schemaVersion': storeSchemaVersion,
      'syncCustomSources': _syncCustomSources,
      'sources': _sources.map((source) => source.toJson()).toList(),
    };
    final content = const JsonEncoder.withIndent('  ').convert(payload);
    final temp = File('${file.path}.tmp');
    await temp.writeAsString(content, flush: true);
    if (await file.exists()) {
      await file.delete();
    }
    await temp.rename(file.path);
  }

  Future<List<StoredCustomSource>> list() => _synchronized(() async {
    await _ensureLoaded();
    return List.unmodifiable(_sources);
  });

  Future<StoredCustomSource?> get(String id) => _synchronized(() async {
    await _ensureLoaded();
    for (final source in _sources) {
      if (source.definition.id == id) return source;
    }
    return null;
  });

  Future<StoredCustomSource> add(CustomSourceDefinition definition) =>
      _synchronized(() async {
        await _ensureLoaded();
        if (_sources.any((s) => s.definition.id == definition.id)) {
          throw CustomSourceStoreException(
            tr('customSourceErrorAlreadyExists', args: [definition.id]),
          );
        }
        if (_sources.length >= maxStoredSources) {
          throw CustomSourceStoreException(tr('customSourceErrorStoreFull'));
        }
        final now = _now();
        final stored = StoredCustomSource(
          definition: definition,
          enabled: true,
          createdAt: now,
          updatedAt: now,
        );
        _sources.add(stored);
        await _persist();
        return stored;
      });

  Future<StoredCustomSource> update(CustomSourceDefinition definition) =>
      _synchronized(() async {
        await _ensureLoaded();
        final index = _sources.indexWhere(
          (s) => s.definition.id == definition.id,
        );
        if (index < 0) {
          throw CustomSourceStoreException(
            tr('customSourceErrorNotFound', args: [definition.id]),
          );
        }
        final updated = _sources[index].copyWith(
          definition: definition,
          updatedAt: _now(),
        );
        _sources[index] = updated;
        await _persist();
        return updated;
      });

  Future<StoredCustomSource> setEnabled(String id, bool enabled) =>
      _synchronized(() async {
        await _ensureLoaded();
        final index = _sources.indexWhere((s) => s.definition.id == id);
        if (index < 0) {
          throw CustomSourceStoreException(
            tr('customSourceErrorNotFound', args: [id]),
          );
        }
        final updated = _sources[index].copyWith(
          enabled: enabled,
          updatedAt: _now(),
        );
        _sources[index] = updated;
        await _persist();
        return updated;
      });

  Future<void> delete(String id) => _synchronized(() async {
    await _ensureLoaded();
    final index = _sources.indexWhere((s) => s.definition.id == id);
    if (index < 0) {
      throw CustomSourceStoreException(
        tr('customSourceErrorNotFound', args: [id]),
      );
    }
    _sources.removeAt(index);
    await _persist();
  });

  Future<StoredCustomSource> clone(
    String id, {
    String? newId,
    String? newName,
  }) => _synchronized(() async {
    await _ensureLoaded();
    final existing = _sources.where((s) => s.definition.id == id).firstOrNull;
    if (existing == null) {
      throw CustomSourceStoreException(
        tr('customSourceErrorNotFound', args: [id]),
      );
    }
    final definition = existing.definition;
    final String cloneId;
    if (newId != null) {
      if (_sources.any((s) => s.definition.id == newId)) {
        throw CustomSourceStoreException(
          tr('customSourceErrorAlreadyExists', args: [newId]),
        );
      }
      cloneId = newId;
    } else {
      var candidate = _fitId(definition.id, '-copy');
      var counter = 2;
      while (_sources.any((s) => s.definition.id == candidate)) {
        candidate = _fitId(definition.id, '-copy-$counter');
        counter++;
      }
      cloneId = candidate;
    }
    final cloneName = _truncateName(
      newName ?? tr('customSourceErrorCopyName', args: [definition.name]),
    );
    final cloneDefinition = definition.copyWith(id: cloneId, name: cloneName);
    final now = _now();
    final stored = StoredCustomSource(
      definition: cloneDefinition,
      enabled: false,
      createdAt: now,
      updatedAt: now,
    );
    _sources.add(stored);
    await _persist();
    return stored;
  });

  static String _fitId(String base, String suffix) {
    const maxLength = 64;
    final allowedBase = maxLength - suffix.length;
    final trimmed = base.length > allowedBase
        ? base.substring(0, allowedBase)
        : base;
    return '$trimmed$suffix';
  }

  static String _truncateName(String name) =>
      name.length > 128 ? name.substring(0, 128) : name;

  Future<bool> setSyncCustomSources(bool enabled) => _synchronized(() async {
    await _ensureLoaded();
    if (_syncCustomSources != enabled) {
      _syncCustomSources = enabled;
      await _persist();
    }
    return _syncCustomSources;
  });

  Future<List<StoredCustomSource>> importJson(
    String jsonText, {
    bool overwriteExisting = false,
  }) => _synchronized(() async {
    await _ensureLoaded();
    final definitions = _decodeImportDefinitions(jsonText);
    return _applyDefinitions(definitions, overwriteExisting: overwriteExisting);
  });

  Future<List<StoredCustomSource>> importFile(
    String path, {
    bool overwriteExisting = false,
  }) async {
    String content;
    try {
      content = await File(path).readAsString();
    } catch (e) {
      throw CustomSourceStoreException(
        tr('customSourceErrorFileReadFailed', args: [path, '$e']),
      );
    }
    return importJson(content, overwriteExisting: overwriteExisting);
  }

  Future<List<StoredCustomSource>> importFromUrl(
    String url, {
    http.Client? client,
    CustomSourceJsonDownloader? downloader,
    bool overwriteExisting = false,
    CustomSourceSafetyPolicy policy = defaultCustomSourceImportPolicy,
  }) async {
    final trimmed = url.trim();
    final parsed = Uri.tryParse(trimmed);
    if (parsed != null &&
        CustomSourceImportLink.supportedSchemes.contains(
          parsed.scheme.toLowerCase(),
        )) {
      return importFromDeepLink(
        trimmed,
        client: client,
        downloader: downloader,
        overwriteExisting: overwriteExisting,
        policy: policy,
      );
    }
    final uri = _parseImportUri(trimmed);
    final content = await _downloadJson(
      uri,
      client: client,
      downloader: downloader,
      policy: policy,
    );
    return importJson(content, overwriteExisting: overwriteExisting);
  }

  Future<List<StoredCustomSource>> importFromDeepLink(
    String link, {
    http.Client? client,
    CustomSourceJsonDownloader? downloader,
    bool overwriteExisting = false,
    CustomSourceSafetyPolicy policy = defaultCustomSourceImportPolicy,
  }) async {
    final parsed = CustomSourceImportLink.parse(link);
    String? content = parsed.decodeDataString();
    if (content == null) {
      final url = parsed.url!;
      final uri = _parseImportUri(url);
      content = await _downloadJson(
        uri,
        client: client,
        downloader: downloader,
        policy: policy,
      );
    }
    return importJson(content, overwriteExisting: overwriteExisting);
  }

  static Uri _parseImportUri(String url) {
    final uri = Uri.tryParse(url.trim());
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw CustomSourceStoreException(
        tr('customSourceErrorInvalidSourceUrl', args: [url]),
      );
    }
    return _normalizeRawContentUri(uri);
  }

  static Uri _normalizeRawContentUri(Uri uri) {
    final host = uri.host.toLowerCase();
    final segments = uri.pathSegments;
    if (host == 'github.com' &&
        segments.length >= 5 &&
        (segments[2] == 'blob' || segments[2] == 'raw')) {
      return uri.replace(
        scheme: 'https',
        host: 'raw.githubusercontent.com',
        pathSegments: [segments[0], segments[1], ...segments.sublist(3)],
      );
    }
    if (host == 'gist.github.com' && segments.length == 2) {
      return uri.replace(scheme: 'https', pathSegments: [...segments, 'raw']);
    }
    if (host == 'gitlab.com') {
      final dash = segments.indexOf('-');
      if (dash >= 0 &&
          dash + 2 < segments.length &&
          segments[dash + 1] == 'blob') {
        return uri.replace(
          scheme: 'https',
          pathSegments: [
            ...segments.sublist(0, dash + 1),
            'raw',
            ...segments.sublist(dash + 2),
          ],
        );
      }
    }
    if (host == 'bitbucket.org' &&
        segments.length >= 4 &&
        segments[2] == 'src') {
      return uri.replace(
        scheme: 'https',
        pathSegments: [segments[0], segments[1], 'raw', ...segments.sublist(3)],
      );
    }
    return uri;
  }

  static Future<String> _downloadJson(
    Uri uri, {
    http.Client? client,
    CustomSourceJsonDownloader? downloader,
    required CustomSourceSafetyPolicy policy,
  }) async {
    if (downloader != null) return downloader(uri);
    final ownClient = client == null;
    final httpClient = client ?? http.Client();
    try {
      final fetcher = SafeHttpFetcher(
        client: httpClient,
        allowedHosts: null,
        allowPrivateHosts: false,
        policy: policy,
      );
      final response = await fetcher.fetch(uri);
      return response.body;
    } finally {
      if (ownClient) httpClient.close();
    }
  }

  List<CustomSourceDefinition> _decodeImportDefinitions(String jsonText) {
    if (JsonReader.looksLikeHtml(jsonText)) {
      throw CustomSourceStoreException(tr('customSourceErrorImportHtml'));
    }
    final text = JsonReader.normalizeText(jsonText);
    Object? decoded;
    try {
      decoded = jsonDecode(text);
    } on FormatException catch (e) {
      final location = JsonReader.errorLocation(e, text);
      throw CustomSourceStoreException(
        location == null
            ? tr('customSourceErrorImportInvalidJson', args: [e.message])
            : tr(
                'customSourceErrorImportInvalidJsonAt',
                args: [e.message, '${location.line}', '${location.column}'],
              ),
      );
    }
    try {
      if (decoded is List) {
        if (decoded.isEmpty) {
          throw CustomSourceStoreException(tr('customSourceErrorImportEmpty'));
        }
        if (decoded.length > 200) {
          throw CustomSourceStoreException(
            tr('customSourceErrorImportTooMany'),
          );
        }
        final definitions = <CustomSourceDefinition>[];
        for (var i = 0; i < decoded.length; i++) {
          definitions.add(
            CustomSourceDefinition.fromJson(
              JsonReader(decoded[i], 'sources[$i]').map,
            ),
          );
        }
        _ensureUniqueIds(definitions);
        return definitions;
      }
      if (decoded is Map) {
        final map = JsonReader(decoded, '').map;
        if (map.containsKey('sources')) {
          final reader = JsonReader(map, '');
          reader.allowKeys(const {
            'kind',
            'schemaVersion',
            'exportedAt',
            'sources',
          });
          if (map.containsKey('kind') && map['kind'] != exportKind) {
            throw CustomSourceStoreException(
              tr('customSourceErrorImportWrongKind', args: ['${map['kind']}']),
            );
          }
          if (map.containsKey('schemaVersion')) {
            final rawSchema = map['schemaVersion'];
            if (rawSchema is! int || rawSchema != 1) {
              throw CustomSourceStoreException(
                tr(
                  'customSourceErrorImportUnsupportedSchema',
                  args: [JsonReader.describe(rawSchema)],
                ),
              );
            }
          }
          final rawSources = reader.optionalList('sources', maxLength: 200);
          if (rawSources.isEmpty) {
            throw CustomSourceStoreException(
              tr('customSourceErrorImportEmpty'),
            );
          }
          final definitions = <CustomSourceDefinition>[];
          for (var i = 0; i < rawSources.length; i++) {
            definitions.add(
              CustomSourceDefinition.fromJson(
                JsonReader(rawSources[i], 'sources[$i]').map,
              ),
            );
          }
          _ensureUniqueIds(definitions);
          return definitions;
        }
        return [CustomSourceDefinition.fromJson(map)];
      }
      throw CustomSourceStoreException(
        tr('customSourceErrorImportUnexpectedShape'),
      );
    } on CustomSourceDefinitionException catch (e) {
      throw CustomSourceStoreException(
        tr('customSourceErrorInvalidDefinitionDetail', args: [e.message]),
      );
    }
  }

  static void _ensureUniqueIds(List<CustomSourceDefinition> definitions) {
    final ids = <String>{};
    for (final definition in definitions) {
      if (!ids.add(definition.id)) {
        throw CustomSourceStoreException(
          tr('customSourceErrorDuplicateIdImport', args: [definition.id]),
        );
      }
    }
  }

  Future<List<StoredCustomSource>> _applyDefinitions(
    List<CustomSourceDefinition> definitions, {
    required bool overwriteExisting,
  }) async {
    if (_sources.length + definitions.length > maxStoredSources) {
      throw CustomSourceStoreException(
        tr('customSourceErrorStoreWouldOverflow'),
      );
    }
    if (!overwriteExisting) {
      for (final definition in definitions) {
        if (_sources.any((s) => s.definition.id == definition.id)) {
          throw CustomSourceStoreException(
            tr('customSourceErrorAlreadyExists', args: [definition.id]),
          );
        }
      }
    }
    final now = _now();
    final results = <StoredCustomSource>[];
    for (final definition in definitions) {
      final index = _sources.indexWhere(
        (s) => s.definition.id == definition.id,
      );
      if (index >= 0) {
        final updated = _sources[index].copyWith(
          definition: definition,
          updatedAt: now,
        );
        _sources[index] = updated;
        results.add(updated);
      } else {
        final stored = StoredCustomSource(
          definition: definition,
          enabled: true,
          createdAt: now,
          updatedAt: now,
        );
        _sources.add(stored);
        results.add(stored);
      }
    }
    if (definitions.isNotEmpty) await _persist();
    return results;
  }

  Future<String> exportJson({String? id, bool pretty = true}) => _synchronized(
    () async {
      await _ensureLoaded();
      Object? payload;
      if (id != null) {
        final stored = _sources.where((s) => s.definition.id == id).firstOrNull;
        if (stored == null) {
          throw CustomSourceStoreException(
            tr('customSourceErrorNotFound', args: [id]),
          );
        }
        payload = stored.definition.toJson();
      } else {
        payload = <String, dynamic>{
          'kind': exportKind,
          'schemaVersion': 1,
          'exportedAt': _now().toIso8601String(),
          'sources': _sources.map((s) => s.definition.toJson()).toList(),
        };
      }
      return pretty
          ? const JsonEncoder.withIndent('  ').convert(payload)
          : jsonEncode(payload);
    },
  );

  Future<void> exportToFile(String path, {String? id}) async {
    final content = await exportJson(id: id);
    await File(path).writeAsString(content, flush: true);
  }

  Future<List<Map<String, dynamic>>> exportField({
    bool includeDisabled = true,
  }) => _synchronized(() async {
    await _ensureLoaded();
    return _sources
        .where((s) => includeDisabled || s.enabled)
        .map((s) => s.definition.toJson())
        .toList();
  });

  Future<void> importExportField(
    Object? field, {
    bool overwriteExisting = false,
  }) async {
    if (field == null) return;
    if (field is! List) {
      throw CustomSourceStoreException(tr('customSourceErrorExportFieldList'));
    }
    if (field.isEmpty) return;
    await _synchronized(() async {
      await _ensureLoaded();
      final definitions = <CustomSourceDefinition>[];
      try {
        for (var i = 0; i < field.length; i++) {
          definitions.add(
            CustomSourceDefinition.fromJson(
              JsonReader(field[i], 'customSources[$i]').map,
            ),
          );
        }
      } on CustomSourceDefinitionException catch (e) {
        throw CustomSourceStoreException(
          tr('customSourceErrorInvalidDefinitionDetail', args: [e.message]),
        );
      }
      _ensureUniqueIds(definitions);
      await _applyDefinitions(
        definitions,
        overwriteExisting: overwriteExisting,
      );
    });
  }

  Future<List<Map<String, dynamic>>> definitionsForSync() =>
      _synchronized(() async {
        await _ensureLoaded();
        if (!_syncCustomSources) return const [];
        return _sources
            .where((s) => s.enabled)
            .map((s) => s.definition.toJson())
            .toList();
      });
}

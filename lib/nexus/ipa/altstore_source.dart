import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:http/http.dart' as http;
import 'package:obtainium/app_sources/app_source.dart';
import 'package:obtainium/components/generated_form_model.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/nexus/ipa/ipa_version_service.dart';

class AltStoreFormatException implements Exception {
  final String message;

  const AltStoreFormatException(this.message);

  @override
  String toString() => 'AltStoreFormatException: $message';
}

String normalizeAltStoreRepoUrl(String input) {
  var value = input.trim();
  if (value.isEmpty) {
    throw const AltStoreFormatException('AltStore source URL is empty');
  }
  const schemePrefixes = [
    'altstore://source/',
    'sidestore://source/',
    'feather://source/',
  ];
  final lower = value.toLowerCase();
  for (final prefix in schemePrefixes) {
    if (lower.startsWith(prefix)) {
      final remainder = value.substring(prefix.length);
      try {
        value = Uri.decodeComponent(remainder);
      } on ArgumentError {
        value = remainder;
      }
      break;
    }
  }
  final uri = Uri.tryParse(value);
  if (uri == null ||
      (uri.scheme != 'https' && uri.scheme != 'http') ||
      uri.host.isEmpty) {
    throw const AltStoreFormatException(
      'AltStore source URL must be an http or https URL',
    );
  }
  return uri.removeFragment().toString();
}

String _requiredString(dynamic value, String path) {
  if (value is String && value.trim().isNotEmpty) return value.trim();
  throw AltStoreFormatException('$path must be a non-empty string');
}

String? _optionalString(dynamic value) {
  if (value is String && value.trim().isNotEmpty) return value.trim();
  return null;
}

Uri? _resolveOptionalUrl(dynamic value, Uri baseUri, String path) {
  final raw = _optionalString(value);
  if (raw == null) return null;
  final uri = Uri.tryParse(raw);
  if (uri == null) {
    throw AltStoreFormatException('$path is not a valid URL: $raw');
  }
  final resolved = uri.hasScheme ? uri : baseUri.resolveUri(uri);
  if ((resolved.scheme != 'https' && resolved.scheme != 'http') ||
      resolved.host.isEmpty) {
    throw AltStoreFormatException('$path must be an http or https URL');
  }
  return resolved;
}

class AltStoreVersion {
  final String version;
  final DateTime? date;
  final String? localizedDescription;
  final String downloadUrl;
  final int? size;
  final String? minOsVersion;
  final bool isBeta;

  const AltStoreVersion({
    required this.version,
    this.date,
    this.localizedDescription,
    required this.downloadUrl,
    this.size,
    this.minOsVersion,
    this.isBeta = false,
  });

  factory AltStoreVersion.fromJson(
    dynamic json, {
    required Uri baseUri,
    required String path,
    bool isBeta = false,
  }) {
    if (json is! Map) {
      throw AltStoreFormatException('$path must be an object');
    }
    final version = _requiredString(json['version'], '$path.version');
    final downloadRaw = _requiredString(
      json['downloadURL'],
      '$path.downloadURL',
    );
    final parsed = Uri.tryParse(downloadRaw);
    if (parsed == null) {
      throw AltStoreFormatException(
        '$path.downloadURL is not a valid URL: $downloadRaw',
      );
    }
    final resolved = parsed.hasScheme ? parsed : baseUri.resolveUri(parsed);
    if ((resolved.scheme != 'https' && resolved.scheme != 'http') ||
        resolved.host.isEmpty) {
      throw AltStoreFormatException(
        '$path.downloadURL must be an http or https URL',
      );
    }
    DateTime? date;
    final dateRaw = json['date'];
    if (dateRaw != null) {
      if (dateRaw is! String) {
        throw AltStoreFormatException('$path.date must be an ISO-8601 string');
      }
      date = DateTime.tryParse(dateRaw.trim());
      if (date == null) {
        throw AltStoreFormatException(
          '$path.date is not a valid date: $dateRaw',
        );
      }
    }
    int? size;
    final sizeRaw = json['size'];
    if (sizeRaw != null) {
      if (sizeRaw is int) {
        size = sizeRaw;
      } else if (sizeRaw is num && sizeRaw == sizeRaw.roundToDouble()) {
        size = sizeRaw.toInt();
      } else {
        throw AltStoreFormatException('$path.size must be an integer');
      }
      if (size < 0) {
        throw AltStoreFormatException('$path.size must not be negative');
      }
    }
    final minOs = _optionalString(json['minOSVersion']);
    return AltStoreVersion(
      version: version,
      date: date,
      localizedDescription: _optionalString(json['localizedDescription']),
      downloadUrl: resolved.toString(),
      size: size,
      minOsVersion: minOs,
      isBeta: isBeta,
    );
  }
}

class AltStoreApp {
  final String name;
  final String bundleIdentifier;
  final String? developerName;
  final String? localizedDescription;
  final String? iconUrl;
  final List<AltStoreVersion> versions;
  final List<AltStoreVersion> betaVersions;

  const AltStoreApp({
    required this.name,
    required this.bundleIdentifier,
    this.developerName,
    this.localizedDescription,
    this.iconUrl,
    required this.versions,
    this.betaVersions = const [],
  });

  factory AltStoreApp.fromJson(
    dynamic json, {
    required Uri baseUri,
    required String path,
  }) {
    if (json is! Map) {
      throw AltStoreFormatException('$path must be an object');
    }
    final name = _requiredString(json['name'], '$path.name');
    final bundleId = _requiredString(
      json['bundleIdentifier'],
      '$path.bundleIdentifier',
    );
    if (!_bundleIdPattern.hasMatch(bundleId)) {
      throw AltStoreFormatException(
        '$path.bundleIdentifier is not a valid bundle identifier: $bundleId',
      );
    }
    final versionsRaw = json['versions'];
    if (versionsRaw is! List || versionsRaw.isEmpty) {
      throw AltStoreFormatException('$path.versions must be a non-empty list');
    }
    final versions = <AltStoreVersion>[];
    for (var i = 0; i < versionsRaw.length; i++) {
      versions.add(
        AltStoreVersion.fromJson(
          versionsRaw[i],
          baseUri: baseUri,
          path: '$path.versions[$i]',
        ),
      );
    }
    final betaVersions = <AltStoreVersion>[];
    final betaRaw = json['betaVersions'];
    if (betaRaw != null) {
      if (betaRaw is! List) {
        throw AltStoreFormatException('$path.betaVersions must be a list');
      }
      for (var i = 0; i < betaRaw.length; i++) {
        betaVersions.add(
          AltStoreVersion.fromJson(
            betaRaw[i],
            baseUri: baseUri,
            path: '$path.betaVersions[$i]',
            isBeta: true,
          ),
        );
      }
    }
    return AltStoreApp(
      name: name,
      bundleIdentifier: bundleId,
      developerName: _optionalString(json['developerName']),
      localizedDescription: _optionalString(json['localizedDescription']),
      iconUrl: _resolveOptionalUrl(
        json['iconURL'],
        baseUri,
        '$path.iconURL',
      )?.toString(),
      versions: versions,
      betaVersions: betaVersions,
    );
  }

  static final RegExp _bundleIdPattern = RegExp(
    r'^[A-Za-z0-9][A-Za-z0-9-]*(\.[A-Za-z0-9][A-Za-z0-9-]*)+$',
  );
}

class AltStoreRepo {
  final String name;
  final String identifier;
  final String? subtitle;
  final String? description;
  final String? iconUrl;
  final String? headerUrl;
  final String? website;
  final List<String> featuredApps;
  final List<AltStoreApp> apps;

  const AltStoreRepo({
    required this.name,
    required this.identifier,
    this.subtitle,
    this.description,
    this.iconUrl,
    this.headerUrl,
    this.website,
    this.featuredApps = const [],
    required this.apps,
  });
}

class AltStoreRepoParser {
  static AltStoreRepo parse(String source, {Uri? baseUri}) {
    final dynamic decoded;
    try {
      decoded = jsonDecode(source);
    } on FormatException catch (e) {
      throw AltStoreFormatException(
        'AltStore source is not valid JSON: ${e.message}',
      );
    }
    if (decoded is! Map) {
      throw const AltStoreFormatException(
        'AltStore source root must be a JSON object',
      );
    }
    final name = _requiredString(decoded['name'], 'name');
    final identifier = _requiredString(decoded['identifier'], 'identifier');
    final appsRaw = decoded['apps'];
    if (appsRaw is! List) {
      throw const AltStoreFormatException('apps must be a list');
    }
    final resolvedBase = baseUri ?? Uri();
    final apps = <AltStoreApp>[];
    for (var i = 0; i < appsRaw.length; i++) {
      apps.add(
        AltStoreApp.fromJson(
          appsRaw[i],
          baseUri: resolvedBase,
          path: 'apps[$i]',
        ),
      );
    }
    final featured = <String>[];
    final featuredRaw = decoded['featuredApps'];
    if (featuredRaw is List) {
      for (final entry in featuredRaw) {
        if (entry is String && entry.trim().isNotEmpty) {
          featured.add(entry.trim());
        }
      }
    }
    return AltStoreRepo(
      name: name,
      identifier: identifier,
      subtitle: _optionalString(decoded['subtitle']),
      description: _optionalString(decoded['description']),
      iconUrl: _resolveOptionalUrl(
        decoded['iconURL'],
        resolvedBase,
        'iconURL',
      )?.toString(),
      headerUrl: _resolveOptionalUrl(
        decoded['headerURL'],
        resolvedBase,
        'headerURL',
      )?.toString(),
      website: _resolveOptionalUrl(
        decoded['website'],
        resolvedBase,
        'website',
      )?.toString(),
      featuredApps: featured,
      apps: apps,
    );
  }
}

class AltStoreSource extends AppSource {
  AltStoreSource({
    required String repoUrl,
    this.repo,
    this.client,
    this.maxResponseBytes = 5 * 1024 * 1024,
  }) : repoUrl = normalizeAltStoreRepoUrl(repoUrl) {
    final uri = Uri.parse(this.repoUrl);
    hosts = [uri.host];
    name = repo?.name ?? 'AltStore';
    neverAutoSelect = true;
    suppressStandardVersionExtraction = true;
    versionDetectionDisallowed = true;
  }

  final String repoUrl;
  final AltStoreRepo? repo;
  final http.Client? client;
  final int maxResponseBytes;

  @override
  String get sourceIdentifier => 'AltStoreSource:$repoUrl';

  @override
  List<List<GeneratedFormItem>>
  get additionalSourceAppSpecificSettingFormItems => [
    [
      GeneratedFormTextField(
        'appIdOrName',
        label: tr('appIdOrName'),
        hint: tr('reposHaveMultipleApps'),
        required: false,
      ),
    ],
    [
      GeneratedFormTextField(
        'maxIosVersion',
        label: tr('altStoreMaxIosVersion'),
        hint: '16.0',
        required: false,
      ),
    ],
    [
      GeneratedFormSwitch(
        'includeAltStoreBetas',
        label: tr('altStoreIncludeBetas'),
      ),
    ],
  ];

  @override
  String sourceSpecificStandardizeURL(String url, {bool forSelection = false}) {
    final uri = Uri.tryParse(url);
    final repoUri = Uri.parse(repoUrl);
    if (uri == null ||
        (uri.scheme != 'https' && uri.scheme != 'http') ||
        uri.host != repoUri.host) {
      throw InvalidURLError(name);
    }
    if (forSelection &&
        _normalizedPath(uri.path) != _normalizedPath(repoUri.path)) {
      throw InvalidURLError(name);
    }
    return uri.removeFragment().toString();
  }

  static String _normalizedPath(String path) {
    var normalized = path;
    while (normalized.endsWith('/') && normalized.length > 1) {
      normalized = normalized.substring(0, normalized.length - 1);
    }
    return normalized;
  }

  @override
  Future<APKDetails> getLatestAPKDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    try {
      final loadedRepo = repo ?? await _fetchRepo(standardUrl);
      final selector = (additionalSettings['appIdOrName'] ?? '')
          .toString()
          .trim();
      final app = _findApp(loadedRepo, selector);
      final maxIos = (additionalSettings['maxIosVersion'] ?? '')
          .toString()
          .trim();
      final includeBetas = additionalSettings['includeAltStoreBetas'] == true;
      final candidates = <AltStoreVersion>[
        ...app.versions,
        if (includeBetas) ...app.betaVersions,
      ];
      final eligible = candidates
          .where(
            (version) =>
                maxIos.isEmpty ||
                version.minOsVersion == null ||
                compareIosVersions(version.minOsVersion!, maxIos) <= 0,
          )
          .toList();
      if (eligible.isEmpty) {
        throw ObtainiumError(
          tr('ipaAltStoreErrorNoCompatibleVersion', args: [app.name, maxIos]),
        );
      }
      final selected = _selectLatestVersion(eligible);
      final downloadUri = Uri.parse(selected.downloadUrl);
      final fileName =
          downloadUri.pathSegments.isNotEmpty &&
              downloadUri.pathSegments.last.isNotEmpty
          ? downloadUri.pathSegments.last
          : '${app.bundleIdentifier}.ipa';
      return APKDetails(
        selected.version,
        [MapEntry(fileName, selected.downloadUrl)],
        AppNames(app.developerName ?? loadedRepo.name, app.name),
        releaseDate: selected.date,
        changeLog: selected.localizedDescription,
        appId: app.bundleIdentifier,
        apkSizeBytes: selected.size,
      );
    } on ObtainiumError {
      rethrow;
    } on AltStoreFormatException catch (e) {
      throw ObtainiumError(
        tr('ipaAltStoreErrorInvalidSource', args: [e.message]),
      );
    } on TimeoutException {
      throw ObtainiumError(tr('ipaAltStoreErrorTimeout'));
    } catch (e, stack) {
      rethrowOrWrapError(e, sourceName: name, stack: stack);
    }
  }

  Future<AltStoreRepo> _fetchRepo(String url) async {
    final uri = Uri.tryParse(url);
    if (uri == null || (uri.scheme != 'https' && uri.scheme != 'http')) {
      throw InvalidURLError(name);
    }
    final httpClient = client ?? http.Client();
    final ownsClient = client == null;
    try {
      final response = await httpClient
          .get(
            uri,
            headers: const {
              'Accept': 'application/json',
              'User-Agent': 'ObtainiumNexus',
            },
          )
          .timeout(const Duration(seconds: 30));
      if (response.statusCode != 200) {
        throw HTTPStatusError(
          response.statusCode,
          tr('ipaAltStoreErrorHttpStatus', args: ['${response.statusCode}']),
        );
      }
      if (response.bodyBytes.length > maxResponseBytes) {
        throw ObtainiumError(
          tr(
            'ipaAltStoreErrorTooLarge',
            args: ['${response.bodyBytes.length}'],
          ),
        );
      }
      return AltStoreRepoParser.parse(
        utf8.decode(response.bodyBytes, allowMalformed: true),
        baseUri: uri,
      );
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  AltStoreApp _findApp(AltStoreRepo repo, String selector) {
    if (selector.isEmpty) {
      if (repo.apps.isEmpty) {
        throw ObtainiumError(tr('ipaAltStoreErrorNoApps'));
      }
      if (repo.apps.length == 1) return repo.apps.first;
      throw ObtainiumError(
        tr('ipaAltStoreErrorMultipleApps', args: ['${repo.apps.length}']),
      );
    }
    final lower = selector.toLowerCase();
    for (final app in repo.apps) {
      if (app.bundleIdentifier.toLowerCase() == lower) return app;
    }
    for (final app in repo.apps) {
      if (app.name.toLowerCase() == lower) return app;
    }
    final matches = repo.apps
        .where(
          (app) =>
              app.name.toLowerCase().contains(lower) ||
              app.bundleIdentifier.toLowerCase().contains(lower),
        )
        .toList();
    if (matches.length == 1) return matches.first;
    if (matches.length > 1) {
      throw ObtainiumError(
        tr('ipaAltStoreErrorAmbiguousApp', args: [selector]),
      );
    }
    throw ObtainiumError(tr('ipaAltStoreErrorAppNotFound', args: [selector]));
  }

  AltStoreVersion _selectLatestVersion(List<AltStoreVersion> versions) {
    var best = versions.first;
    for (final candidate in versions.skip(1)) {
      final bestDate = best.date;
      final candidateDate = candidate.date;
      var comparison = 0;
      if (bestDate != null && candidateDate != null) {
        comparison = candidateDate.compareTo(bestDate);
      } else if (bestDate == null && candidateDate != null) {
        comparison = 1;
      } else if (bestDate != null && candidateDate == null) {
        comparison = -1;
      }
      if (comparison > 0) {
        best = candidate;
        continue;
      }
      if (comparison == 0 &&
          compareIosVersions(candidate.version, best.version) >= 0) {
        best = candidate;
      }
    }
    return best;
  }

  @override
  App postProcessApp(App app) => app.copyWith(packageFormat: PackageFormat.ipa);
}

import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html_parser;
import 'package:http/http.dart' as http;
import 'package:obtainium/app_sources/app_source.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/nexus/sources/custom_source_definition.dart';
import 'package:obtainium/nexus/sources/custom_source_errors.dart';
import 'package:obtainium/nexus/sources/custom_source_extractors.dart';
import 'package:obtainium/nexus/sources/custom_source_safety.dart';
import 'package:obtainium/nexus/sources/custom_source_templates.dart';

class CustomSource extends AppSource {
  CustomSource(
    this.definition, {
    this.client,
    this.policy = const CustomSourceSafetyPolicy(),
    this.allowPrivateHostsOverride = false,
  }) {
    name = definition.name;
    final baseHosts = <String>[];
    var hasWildcard = false;
    for (final pattern in definition.hosts) {
      if (pattern.startsWith('*.')) {
        hasWildcard = true;
        final base = pattern.substring(2);
        if (!baseHosts.contains(base)) baseHosts.add(base);
      } else if (!baseHosts.contains(pattern)) {
        baseHosts.add(pattern);
      }
    }
    hosts = baseHosts;
    allowSubDomains = hasWildcard;
    excludeCommonSettingKeys = const [
      'versionExtractionRegEx',
      'matchGroupToUse',
      'versionExtractWholePage',
      'versionSource',
    ];
    suppressStandardVersionExtraction = true;
    allowIncludeZips = false;
    allowIncludeTarballs = false;
  }

  static const String identifierPrefix = 'CustomSource:';
  static final CustomAssetFilter _defaultAssetFilter = CustomAssetFilter(
    format: 'apk',
  );

  final CustomSourceDefinition definition;
  final http.Client? client;
  final CustomSourceSafetyPolicy policy;
  final bool allowPrivateHostsOverride;

  @override
  String get sourceIdentifier => '$identifierPrefix${definition.id}';

  @override
  Future<String?> getSourceNote() async {
    final notes = definition.notes;
    return notes != null && notes.isNotEmpty ? notes : null;
  }

  @override
  String sourceSpecificStandardizeURL(String url, {bool forSelection = false}) {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      throw InvalidURLError(name)..url = url;
    }
    final matches = definition.urlPatterns.any(
      (pattern) => RegExp(pattern, caseSensitive: false).hasMatch(trimmed),
    );
    if (!matches) {
      throw InvalidURLError(name)..url = url;
    }
    return trimmed;
  }

  @override
  Future<APKDetails> getLatestAPKDetails(
    String standardUrl,
    Map<String, dynamic> additionalSettings,
  ) async {
    policy.validate();
    final injectedClient = client;
    final ownClient = injectedClient == null;
    final httpClient = injectedClient ?? http.Client();
    try {
      if (definition.requestSteps.length > policy.maxRequestSteps) {
        throw CustomSourceException(
          CustomSourceErrorCodes.httpError,
          tr(
            'customSourceErrorTooManyRequestSteps',
            args: [
              definition.id,
              '${definition.requestSteps.length}',
              '${policy.maxRequestSteps}',
            ],
          ),
        );
      }
      final parsedUrl = Uri.tryParse(standardUrl);
      if (parsedUrl == null ||
          (parsedUrl.scheme != 'http' && parsedUrl.scheme != 'https') ||
          parsedUrl.host.isEmpty) {
        throw CustomSourceException(
          CustomSourceErrorCodes.invalidUrl,
          tr('customSourceErrorInvalidUrl', args: [standardUrl]),
        );
      }
      final allowPrivate =
          allowPrivateHostsOverride || definition.allowPrivateHosts;
      final allowList = HostAllowList(definition.hosts);
      final fetcher = SafeHttpFetcher(
        client: httpClient,
        allowedHosts: definition.hosts,
        allowPrivateHosts: allowPrivate,
        policy: policy,
      );
      final variables = <String, List<dynamic>>{};
      final templateValues = <String, String>{'url': standardUrl};
      SafeHttpResponse? lastResponse;
      for (var i = 0; i < definition.requestSteps.length; i++) {
        final step = definition.requestSteps[i];
        final rendered = CustomTemplate.render(
          step.urlTemplate,
          templateValues,
        ).trim();
        final Uri target;
        try {
          target = (lastResponse?.finalUri ?? parsedUrl).resolve(rendered);
        } on FormatException catch (e) {
          throw CustomSourceException(
            CustomSourceErrorCodes.invalidUrl,
            tr(
              'customSourceErrorStepInvalidUrl',
              args: ['${i + 1}', rendered, e.message],
            ),
          );
        }
        final response = await fetcher.fetch(
          target,
          method: step.method,
          headers: step.headers.isEmpty ? null : step.headers,
          body: step.body,
        );
        lastResponse = response;
        for (final extractor in step.extractors) {
          final values = extractor.extract(
            response.body,
            sourceUrl: response.finalUri.toString(),
          );
          variables[extractor.name] = values;
          final first = firstNonEmptyString(values);
          if (first != null) templateValues[extractor.name] = first;
        }
      }
      final response = lastResponse;
      if (response == null) {
        throw CustomSourceException(
          CustomSourceErrorCodes.httpError,
          tr('customSourceErrorNoRequestSteps', args: [definition.id]),
        );
      }
      final version = _resolveVersion(standardUrl, variables);
      final assets = _resolveAssets(
        response,
        variables,
        templateValues,
        standardUrl,
        allowList,
        allowPrivate,
      );
      if (assets.isEmpty && additionalSettings['trackOnly'] != true) {
        throw NoAPKError();
      }
      final names = _resolveNames(variables);
      final releaseDate = _parseReleaseDate(
        firstNonEmptyString(variables['releaseDate'] ?? const []),
      );
      final changeLog = firstNonEmptyString(variables['changeLog'] ?? const []);
      final releaseUrl =
          firstNonEmptyString(variables['releaseUrl'] ?? const []) ??
          response.finalUri.toString();
      final entries = assets
          .map((asset) => MapEntry(asset.name, asset.url))
          .toList();
      return APKDetails(
        version,
        entries,
        names,
        releaseDate: releaseDate,
        changeLog: changeLog,
        releaseUrl: releaseUrl,
        allAssetUrls: entries,
      );
    } on ObtainiumError {
      rethrow;
    } catch (e) {
      throw CustomSourceException(
        CustomSourceErrorCodes.unexpected,
        tr('customSourceErrorRuntimeFailed', args: [definition.id, '$e']),
      );
    } finally {
      if (ownClient) httpClient.close();
    }
  }

  String _resolveVersion(
    String standardUrl,
    Map<String, List<dynamic>> variables,
  ) {
    final rule = definition.versionRule;
    String? raw;
    if (rule.from == CustomVersionRuleSource.variable) {
      final variable = rule.variable ?? '';
      final values = variable == 'url'
          ? <dynamic>[standardUrl]
          : (variables[variable] ?? const []);
      raw = firstNonEmptyString(values);
      if (raw == null) {
        throw CustomSourceException(
          CustomSourceErrorCodes.versionFailed,
          tr('customSourceErrorVersionVariableEmpty', args: [variable]),
        );
      }
    } else {
      raw = standardUrl;
    }
    var result = raw.trim();
    final regex = rule.regex;
    if (regex != null) {
      final match = RegExp(regex).firstMatch(result);
      if (match == null) {
        throw CustomSourceException(
          CustomSourceErrorCodes.versionFailed,
          tr('customSourceErrorVersionRegexNoMatch', args: [regex, result]),
        );
      }
      if (rule.group > match.groupCount) {
        throw CustomSourceException(
          CustomSourceErrorCodes.versionFailed,
          tr(
            'customSourceErrorVersionGroupOutOfRange',
            args: ['${rule.group}', regex],
          ),
        );
      }
      result = (match.group(rule.group) ?? '').trim();
    }
    if (result.isEmpty) {
      throw CustomSourceException(
        CustomSourceErrorCodes.versionFailed,
        tr('customSourceErrorEmptyVersion'),
      );
    }
    return result;
  }

  AppNames _resolveNames(Map<String, List<dynamic>> variables) {
    final appName = firstNonEmptyString(variables['appName'] ?? const []);
    final author = firstNonEmptyString(variables['appAuthor'] ?? const []);
    final resolvedAuthor =
        author ??
        (definition.author.isNotEmpty ? definition.author : definition.name);
    return AppNames(resolvedAuthor, appName ?? definition.name);
  }

  DateTime? _parseReleaseDate(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    return DateTime.tryParse(raw);
  }

  List<CustomAssetCandidate> _resolveAssets(
    SafeHttpResponse response,
    Map<String, List<dynamic>> variables,
    Map<String, String> templateValues,
    String standardUrl,
    HostAllowList allowList,
    bool allowPrivate,
  ) {
    final extraction = definition.assetExtraction;
    final filters = definition.assetFilters.isEmpty
        ? <CustomAssetFilter>[_defaultAssetFilter]
        : definition.assetFilters;
    final candidates = <CustomAssetCandidate>[];
    final seen = <String>{};
    void addCandidate(String? rawUrl, String? rawName) {
      if (rawUrl == null) return;
      final trimmed = rawUrl.trim();
      if (trimmed.isEmpty) return;
      Uri parsed;
      try {
        parsed = Uri.parse(trimmed);
        if (!parsed.hasScheme) {
          parsed = response.finalUri.resolveUri(parsed);
        }
      } on FormatException {
        return;
      }
      if (parsed.scheme != 'http' && parsed.scheme != 'https') return;
      if (parsed.host.isEmpty) return;
      if (!allowPrivate && isPrivateOrLocalHost(parsed.host)) return;
      if (!allowList.allows(parsed.host)) return;
      final url = parsed.toString();
      if (!seen.add(url)) return;
      final name = rawName != null && rawName.trim().isNotEmpty
          ? rawName.trim()
          : _basename(url);
      candidates.add(CustomAssetCandidate(url: url, name: name));
    }

    if (extraction != null && extraction.variables.isNotEmpty) {
      for (final variable in extraction.variables) {
        final values = variable == 'url'
            ? <dynamic>[standardUrl]
            : (variables[variable] ?? const []);
        for (final value in values) {
          if (value is Map) {
            final rawUrl = mapFieldLookup(value, extraction.urlField, const [
              'url',
              'downloadUrl',
              'download_url',
              'browser_download_url',
              'href',
              'link',
            ]);
            if (rawUrl == null) continue;
            final rawName = mapFieldLookup(value, extraction.nameField, const [
              'name',
              'fileName',
              'filename',
              'file',
            ]);
            var url = rawUrl;
            String? name = rawName;
            final urlTemplate = extraction.urlTemplate;
            if (urlTemplate != null) {
              final context = Map<String, String>.from(templateValues)
                ..['url'] = standardUrl
                ..['value'] = rawUrl
                ..['assetName'] = rawName ?? _basename(rawUrl);
              url = CustomTemplate.render(urlTemplate, context);
              name ??= _basename(url);
            }
            addCandidate(url, name);
          } else if (value is String) {
            final rawValue = value.trim();
            if (rawValue.isEmpty) continue;
            var url = rawValue;
            String? name;
            final urlTemplate = extraction.urlTemplate;
            if (urlTemplate != null) {
              final context = Map<String, String>.from(templateValues)
                ..['url'] = standardUrl
                ..['value'] = rawValue
                ..['assetName'] = _basename(rawValue);
              url = CustomTemplate.render(urlTemplate, context);
              name = _basename(url);
            }
            addCandidate(url, name);
          }
        }
      }
    } else {
      for (final url in _scanAssetUrls(response)) {
        addCandidate(url, null);
      }
    }
    return candidates
        .where(
          (candidate) => filters.any((filter) => filter.matches(candidate)),
        )
        .toList();
  }

  List<String> _scanAssetUrls(SafeHttpResponse response) {
    final body = response.body;
    final urls = <String>[];
    final seen = <String>{};
    void consider(String candidate) {
      final trimmed = candidate.trim();
      if (trimmed.isEmpty) return;
      final lower = trimmed.toLowerCase();
      if (lower.startsWith('javascript:') ||
          lower.startsWith('mailto:') ||
          lower.startsWith('data:') ||
          lower.startsWith('#')) {
        return;
      }
      Uri? uri;
      try {
        uri = Uri.parse(trimmed);
        if (!uri.hasScheme) {
          uri = response.finalUri.resolveUri(uri);
        }
      } on FormatException {
        return;
      }
      if (uri.scheme != 'http' && uri.scheme != 'https') return;
      final url = uri.toString();
      if (seen.add(url)) urls.add(url);
    }

    final trimmedBody = body.trim();
    if (trimmedBody.startsWith('{') || trimmedBody.startsWith('[')) {
      final decoded = _tryDecodeJson(trimmedBody);
      if (decoded != null) {
        final strings = <String>[];
        void collect(Object? node) {
          if (node is String) {
            strings.add(node);
          } else if (node is List) {
            for (final item in node) {
              collect(item);
            }
          } else if (node is Map) {
            for (final value in node.values) {
              collect(value);
            }
          }
        }

        collect(decoded);
        for (final value in strings) {
          final trimmed = value.trim();
          if (trimmed.contains('://') ||
              trimmed.startsWith('/') ||
              trimmed.startsWith('./')) {
            consider(trimmed);
          }
        }
      }
    }
    dom.Document? document;
    try {
      document = html_parser.parse(body);
    } catch (_) {
      document = null;
    }
    if (document != null) {
      for (final element in document.querySelectorAll(
        'a[href], [src], [data-url], [data-href]',
      )) {
        for (final attribute in const [
          'href',
          'src',
          'data-url',
          'data-href',
        ]) {
          final value = element.attributes[attribute];
          if (value != null && value.trim().isNotEmpty) consider(value);
        }
      }
    }
    for (final match in RegExp(
      r'''https?://[^\s"'<>\\]+''',
      caseSensitive: false,
    ).allMatches(body)) {
      consider(_trimUrlPunctuation(match.group(0)!));
    }
    return urls;
  }

  static Object? _tryDecodeJson(String body) {
    try {
      return jsonDecode(body);
    } on FormatException {
      return null;
    }
  }

  static String _trimUrlPunctuation(String url) {
    var result = url;
    while (true) {
      result = result.replaceFirst(RegExp(r'[.,;:!?]+$'), '');
      if (result.endsWith(')') &&
          '('.allMatches(result).length < ')'.allMatches(result).length) {
        result = result.substring(0, result.length - 1);
        continue;
      }
      return result;
    }
  }

  static String _basename(String url) {
    final uri = Uri.tryParse(url);
    if (uri != null) {
      for (var i = uri.pathSegments.length - 1; i >= 0; i--) {
        final segment = uri.pathSegments[i];
        if (segment.isEmpty) continue;
        try {
          return Uri.decodeComponent(segment);
        } catch (_) {
          return segment;
        }
      }
    }
    final parts = url.split('/').where((e) => e.isNotEmpty).toList();
    return parts.isNotEmpty ? parts.last : url;
  }
}

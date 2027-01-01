import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:obtainium/nexus/sources/custom_source_errors.dart';
import 'package:obtainium/nexus/sources/custom_source_extractors.dart';
import 'package:obtainium/nexus/sources/custom_source_json.dart';
import 'package:obtainium/nexus/sources/custom_source_templates.dart';

const Object _sentinel = Object();

class CustomSourceDefinition {
  const CustomSourceDefinition._({
    required this.schemaVersion,
    required this.id,
    required this.name,
    required this.author,
    required this.version,
    required this.urlPatterns,
    required this.hosts,
    required this.allowPrivateHosts,
    required this.icon,
    required this.notes,
    required this.requestSteps,
    required this.versionRule,
    required this.assetExtraction,
    required this.assetFilters,
  });

  factory CustomSourceDefinition.fromJson(Map<String, dynamic> json) {
    final reader = JsonReader(json, '');
    reader.allowKeys(const {
      'schemaVersion',
      'id',
      'name',
      'author',
      'version',
      'urlPatterns',
      'hosts',
      'allowPrivateHosts',
      'icon',
      'notes',
      'requestSteps',
      'versionRule',
      'assetExtraction',
      'assetFilters',
    });
    var schemaVersion = currentSchemaVersion;
    if (reader.containsKey('schemaVersion')) {
      final rawSchema = reader.raw('schemaVersion');
      if (rawSchema is! int) {
        throw CustomSourceDefinitionException(
          tr(
            'customSourceErrorExpectedInteger',
            args: [JsonReader.describe(rawSchema)],
          ),
          path: 'schemaVersion',
        );
      }
      if (rawSchema != currentSchemaVersion) {
        throw CustomSourceDefinitionException(
          tr(
            'customSourceErrorUnsupportedSchema',
            args: ['$rawSchema', '$currentSchemaVersion'],
          ),
          path: 'schemaVersion',
        );
      }
      schemaVersion = rawSchema;
    }
    final id = reader.requireString('id', maxLength: 64);
    if (!RegExp(r'^[a-z0-9][a-z0-9._-]*$').hasMatch(id)) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorInvalidId'),
        path: 'id',
      );
    }
    final name = reader.requireString('name', maxLength: 128);
    final author =
        reader.optionalString('author', maxLength: 128, allowEmpty: true) ?? '';
    final version = reader.requireInt('version', min: 1, max: 1000000);
    if (!reader.containsKey('urlPatterns')) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMissingField'),
        path: 'urlPatterns',
      );
    }
    final rawPatterns = reader.optionalList(
      'urlPatterns',
      maxLength: maxUrlPatterns,
    );
    if (rawPatterns.isEmpty) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorNeedUrlPattern'),
        path: 'urlPatterns',
      );
    }
    final urlPatterns = <String>[];
    for (var i = 0; i < rawPatterns.length; i++) {
      final patternPath = 'urlPatterns[$i]';
      final pattern = JsonReader.stringValue(
        rawPatterns[i],
        patternPath,
        maxLength: maxRegexLength,
      );
      try {
        RegExp(pattern);
      } catch (e) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorInvalidRegex', args: ['$e']),
          path: patternPath,
        );
      }
      urlPatterns.add(pattern);
    }
    if (!reader.containsKey('hosts')) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMissingField'),
        path: 'hosts',
      );
    }
    final rawHosts = reader.optionalList('hosts', maxLength: maxHosts);
    if (rawHosts.isEmpty) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorNeedHost'),
        path: 'hosts',
      );
    }
    final hosts = <String>[];
    final seenHosts = <String>{};
    for (var i = 0; i < rawHosts.length; i++) {
      final hostPath = 'hosts[$i]';
      final rawHost = JsonReader.stringValue(
        rawHosts[i],
        hostPath,
        maxLength: 253,
      );
      final host = normalizeHostPattern(rawHost);
      final hostError = hostPatternError(host);
      if (hostError != null) {
        throw CustomSourceDefinitionException(hostError, path: hostPath);
      }
      if (!seenHosts.add(host)) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorDuplicateHost', args: [host]),
          path: hostPath,
        );
      }
      hosts.add(host);
    }
    final allowPrivateHosts = reader.optionalBool('allowPrivateHosts');
    final iconRaw = reader.optionalString(
      'icon',
      maxLength: 1024,
      allowEmpty: true,
    );
    final icon = iconRaw == null || iconRaw.isEmpty ? null : iconRaw;
    final notesRaw = reader.optionalString(
      'notes',
      maxLength: 4000,
      allowEmpty: true,
    );
    final notes = notesRaw == null || notesRaw.isEmpty ? null : notesRaw;
    if (!reader.containsKey('requestSteps')) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMissingField'),
        path: 'requestSteps',
      );
    }
    final rawSteps = reader.optionalList(
      'requestSteps',
      maxLength: maxRequestSteps,
    );
    if (rawSteps.isEmpty) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorNeedRequestStep'),
        path: 'requestSteps',
      );
    }
    final requestSteps = <CustomRequestStep>[];
    final extractorNames = <String>{};
    final priorVariables = <String>{'url'};
    for (var i = 0; i < rawSteps.length; i++) {
      final stepPath = 'requestSteps[$i]';
      final step = CustomRequestStep.fromJson(rawSteps[i], path: stepPath);
      _validateTemplateVariables(
        step.urlTemplate,
        priorVariables,
        '$stepPath.urlTemplate',
      );
      for (var j = 0; j < step.extractors.length; j++) {
        final extractorName = step.extractors[j].name;
        if (!extractorNames.add(extractorName)) {
          throw CustomSourceDefinitionException(
            tr(
              'customSourceErrorDuplicateExtractorStep',
              args: [extractorName],
            ),
            path: '$stepPath.extractors[$j].name',
          );
        }
      }
      requestSteps.add(step);
      priorVariables.addAll(step.extractors.map((e) => e.name));
    }
    if (!reader.containsKey('versionRule')) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMissingField'),
        path: 'versionRule',
      );
    }
    final versionRule = CustomVersionRule.fromJson(
      reader.raw('versionRule'),
      path: 'versionRule',
    );
    if (versionRule.from == CustomVersionRuleSource.variable) {
      final variable = versionRule.variable!;
      if (!extractorNames.contains(variable)) {
        throw CustomSourceDefinitionException(
          tr(
            'customSourceErrorUnknownVariable',
            args: [variable, _describeNames(extractorNames)],
          ),
          path: 'versionRule.variable',
        );
      }
    }
    final rawExtraction = reader.optionalMap('assetExtraction');
    CustomAssetExtraction? assetExtraction;
    if (rawExtraction != null) {
      assetExtraction = CustomAssetExtraction.fromJson(
        rawExtraction,
        path: 'assetExtraction',
      );
      for (var i = 0; i < assetExtraction.variables.length; i++) {
        final variable = assetExtraction.variables[i];
        if (variable != 'url' && !extractorNames.contains(variable)) {
          throw CustomSourceDefinitionException(
            tr(
              'customSourceErrorUnknownVariable',
              args: [variable, _describeNames(extractorNames)],
            ),
            path: 'assetExtraction.variables[$i]',
          );
        }
      }
      final urlTemplate = assetExtraction.urlTemplate;
      if (urlTemplate != null) {
        final allowed = <String>{
          'url',
          'value',
          'assetName',
          ...extractorNames,
        };
        _validateTemplateVariables(
          urlTemplate,
          allowed,
          'assetExtraction.urlTemplate',
        );
      }
    }
    final rawFilters = reader.optionalList(
      'assetFilters',
      maxLength: maxAssetFilters,
    );
    final assetFilters = <CustomAssetFilter>[];
    for (var i = 0; i < rawFilters.length; i++) {
      assetFilters.add(
        CustomAssetFilter.fromJson(rawFilters[i], path: 'assetFilters[$i]'),
      );
    }
    return CustomSourceDefinition._(
      schemaVersion: schemaVersion,
      id: id,
      name: name,
      author: author,
      version: version,
      urlPatterns: List.unmodifiable(urlPatterns),
      hosts: List.unmodifiable(hosts),
      allowPrivateHosts: allowPrivateHosts,
      icon: icon,
      notes: notes,
      requestSteps: List.unmodifiable(requestSteps),
      versionRule: versionRule,
      assetExtraction: assetExtraction,
      assetFilters: List.unmodifiable(assetFilters),
    );
  }

  factory CustomSourceDefinition({
    int schemaVersion = currentSchemaVersion,
    required String id,
    required String name,
    String author = '',
    int version = 1,
    required List<String> urlPatterns,
    required List<String> hosts,
    bool allowPrivateHosts = false,
    String? icon,
    String? notes,
    required List<CustomRequestStep> requestSteps,
    required CustomVersionRule versionRule,
    CustomAssetExtraction? assetExtraction,
    List<CustomAssetFilter> assetFilters = const [],
  }) => CustomSourceDefinition.fromJson({
    'schemaVersion': schemaVersion,
    'id': id,
    'name': name,
    'author': author,
    'version': version,
    'urlPatterns': urlPatterns,
    'hosts': hosts,
    if (allowPrivateHosts) 'allowPrivateHosts': true,
    'icon': ?icon,
    'notes': ?notes,
    'requestSteps': requestSteps.map((e) => e.toJson()).toList(),
    'versionRule': versionRule.toJson(),
    'assetExtraction': ?assetExtraction?.toJson(),
    if (assetFilters.isNotEmpty)
      'assetFilters': assetFilters.map((e) => e.toJson()).toList(),
  });

  static const int currentSchemaVersion = 1;
  static const int maxRequestSteps = 8;
  static const int maxUrlPatterns = 32;
  static const int maxHosts = 64;
  static const int maxAssetFilters = 16;
  static const int maxRegexLength = 1024;

  final int schemaVersion;
  final String id;
  final String name;
  final String author;
  final int version;
  final List<String> urlPatterns;
  final List<String> hosts;
  final bool allowPrivateHosts;
  final String? icon;
  final String? notes;
  final List<CustomRequestStep> requestSteps;
  final CustomVersionRule versionRule;
  final CustomAssetExtraction? assetExtraction;
  final List<CustomAssetFilter> assetFilters;

  static String _describeNames(Set<String> names) => names.isEmpty
      ? tr('customSourceErrorNoNames')
      : (names.toList()..sort()).join(', ');

  static void _validateTemplateVariables(
    String template,
    Set<String> allowed,
    String path,
  ) {
    final List<String> referenced;
    try {
      referenced = CustomTemplate.validateSyntax(template);
    } on FormatException catch (e) {
      throw CustomSourceDefinitionException(e.message, path: path);
    }
    for (final variable in referenced) {
      if (!allowed.contains(variable)) {
        throw CustomSourceDefinitionException(
          tr(
            'customSourceErrorTemplateUnknownVariable',
            args: ['{$variable}', (allowed.toList()..sort()).join(', ')],
          ),
          path: path,
        );
      }
    }
  }

  static String normalizeHostPattern(String raw) =>
      raw.trim().toLowerCase().replaceAll(RegExp(r'\.+$'), '');

  static String? hostPatternError(String host) {
    if (host.isEmpty) return tr('customSourceErrorHostEmpty');
    if (host.length > 253) return tr('customSourceErrorHostTooLong');
    var candidate = host;
    if (candidate.startsWith('*.')) {
      candidate = candidate.substring(2);
    }
    if (candidate.isEmpty || candidate.contains('*')) {
      return tr('customSourceErrorHostWildcard', args: [host]);
    }
    if (!RegExp(
      r'^[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?(\.[a-z0-9]([a-z0-9-]{0,61}[a-z0-9])?)*$',
    ).hasMatch(candidate)) {
      return tr('customSourceErrorHostInvalid', args: [host]);
    }
    return null;
  }

  Map<String, dynamic> toJson() => {
    'schemaVersion': schemaVersion,
    'id': id,
    'name': name,
    if (author.isNotEmpty) 'author': author,
    'version': version,
    'urlPatterns': urlPatterns,
    'hosts': hosts,
    if (allowPrivateHosts) 'allowPrivateHosts': true,
    'icon': ?icon,
    'notes': ?notes,
    'requestSteps': requestSteps.map((e) => e.toJson()).toList(),
    'versionRule': versionRule.toJson(),
    'assetExtraction': ?assetExtraction?.toJson(),
    if (assetFilters.isNotEmpty)
      'assetFilters': assetFilters.map((e) => e.toJson()).toList(),
  };

  String encode({bool pretty = false}) => pretty
      ? const JsonEncoder.withIndent('  ').convert(toJson())
      : jsonEncode(toJson());

  static CustomSourceDefinition decode(String source) {
    if (JsonReader.looksLikeHtml(source)) {
      throw CustomSourceDefinitionException(tr('customSourceErrorImportHtml'));
    }
    final dynamic decoded;
    try {
      decoded = jsonDecode(JsonReader.normalizeText(source));
    } on FormatException catch (e) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorInvalidJson', args: [e.message]),
      );
    }
    if (decoded is! Map) {
      throw CustomSourceDefinitionException(
        tr(
          'customSourceErrorExpectedObject',
          args: [JsonReader.describe(decoded)],
        ),
      );
    }
    return CustomSourceDefinition.fromJson(Map<String, dynamic>.from(decoded));
  }

  CustomSourceDefinition copyWith({
    String? id,
    String? name,
    String? author,
    int? version,
    List<String>? urlPatterns,
    List<String>? hosts,
    bool? allowPrivateHosts,
    Object? icon = _sentinel,
    Object? notes = _sentinel,
    List<CustomRequestStep>? requestSteps,
    CustomVersionRule? versionRule,
    Object? assetExtraction = _sentinel,
    List<CustomAssetFilter>? assetFilters,
  }) {
    final json = toJson();
    if (id != null) json['id'] = id;
    if (name != null) json['name'] = name;
    if (author != null) json['author'] = author;
    if (version != null) json['version'] = version;
    if (urlPatterns != null) json['urlPatterns'] = urlPatterns;
    if (hosts != null) json['hosts'] = hosts;
    if (allowPrivateHosts != null) {
      json['allowPrivateHosts'] = allowPrivateHosts;
    }
    if (!identical(icon, _sentinel)) {
      if (icon == null) {
        json.remove('icon');
      } else {
        json['icon'] = icon;
      }
    }
    if (!identical(notes, _sentinel)) {
      if (notes == null) {
        json.remove('notes');
      } else {
        json['notes'] = notes;
      }
    }
    if (requestSteps != null) {
      json['requestSteps'] = requestSteps.map((e) => e.toJson()).toList();
    }
    if (versionRule != null) json['versionRule'] = versionRule.toJson();
    if (!identical(assetExtraction, _sentinel)) {
      if (assetExtraction == null) {
        json.remove('assetExtraction');
      } else {
        json['assetExtraction'] = (assetExtraction as CustomAssetExtraction)
            .toJson();
      }
    }
    if (assetFilters != null) {
      json['assetFilters'] = assetFilters.map((e) => e.toJson()).toList();
    }
    if (json['assetFilters'] is List &&
        (json['assetFilters'] as List).isEmpty) {
      json.remove('assetFilters');
    }
    return CustomSourceDefinition.fromJson(json);
  }
}

class CustomRequestStep {
  const CustomRequestStep._({
    required this.method,
    required this.urlTemplate,
    required this.headers,
    required this.body,
    required this.extractors,
  });

  factory CustomRequestStep.fromJson(Object? raw, {String path = ''}) {
    final reader = JsonReader(raw, path);
    reader.allowKeys(const {
      'method',
      'urlTemplate',
      'headers',
      'body',
      'extractors',
    });
    final method = reader.requireString('method', maxLength: 16).toUpperCase();
    if (method != 'GET' && method != 'POST') {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorUnsupportedMethod', args: [method]),
        path: reader.childPath('method'),
      );
    }
    final urlTemplate = reader.requireString('urlTemplate', maxLength: 2048);
    try {
      CustomTemplate.validateSyntax(urlTemplate);
    } on FormatException catch (e) {
      throw CustomSourceDefinitionException(
        e.message,
        path: reader.childPath('urlTemplate'),
      );
    }
    final headers = <String, String>{};
    if (reader.containsKey('headers') && reader.raw('headers') != null) {
      final headersPath = reader.childPath('headers');
      final rawHeaders = reader.raw('headers');
      if (rawHeaders is! Map) {
        throw CustomSourceDefinitionException(
          tr(
            'customSourceErrorExpectedObject',
            args: [JsonReader.describe(rawHeaders)],
          ),
          path: headersPath,
        );
      }
      if (rawHeaders.length > 32) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorMaxHeaders'),
          path: headersPath,
        );
      }
      final seenLower = <String>{};
      for (final entry in rawHeaders.entries) {
        final key = entry.key;
        if (key is! String) {
          throw CustomSourceDefinitionException(
            tr('customSourceErrorHeaderKeys'),
            path: headersPath,
          );
        }
        final headerPath = '$headersPath.$key';
        if (!RegExp(r"^[A-Za-z0-9!#$%&'*+.^_`|~-]+$").hasMatch(key)) {
          throw CustomSourceDefinitionException(
            tr('customSourceErrorInvalidHeaderName', args: [key]),
            path: headerPath,
          );
        }
        final lower = key.toLowerCase();
        if (lower == 'host' ||
            lower == 'content-length' ||
            lower == 'transfer-encoding') {
          throw CustomSourceDefinitionException(
            tr('customSourceErrorForbiddenHeader', args: [key]),
            path: headerPath,
          );
        }
        if (!seenLower.add(lower)) {
          throw CustomSourceDefinitionException(
            tr('customSourceErrorDuplicateHeader', args: [key]),
            path: headerPath,
          );
        }
        final value = JsonReader.stringValue(
          entry.value,
          headerPath,
          maxLength: 2048,
          trim: false,
          allowEmpty: true,
        );
        if (value.contains('\r') || value.contains('\n')) {
          throw CustomSourceDefinitionException(
            tr('customSourceErrorHeaderLineBreaks'),
            path: headerPath,
          );
        }
        headers[key] = value;
      }
    }
    final body = reader.optionalString(
      'body',
      maxLength: 65536,
      trim: false,
      allowEmpty: true,
    );
    if (body != null && method != 'POST') {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorBodyOnlyPost'),
        path: reader.childPath('body'),
      );
    }
    final rawExtractors = reader.optionalList('extractors', maxLength: 32);
    final extractors = <CustomExtractor>[];
    final names = <String>{};
    for (var i = 0; i < rawExtractors.length; i++) {
      final extractor = CustomExtractor.fromJson(
        rawExtractors[i],
        path: '${reader.childPath('extractors')}[$i]',
      );
      if (!names.add(extractor.name)) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorDuplicateExtractor', args: [extractor.name]),
          path: '${reader.childPath('extractors')}[$i].name',
        );
      }
      extractors.add(extractor);
    }
    return CustomRequestStep._(
      method: method,
      urlTemplate: urlTemplate,
      headers: Map.unmodifiable(headers),
      body: body,
      extractors: List.unmodifiable(extractors),
    );
  }

  factory CustomRequestStep({
    required String method,
    required String urlTemplate,
    Map<String, String> headers = const {},
    String? body,
    List<CustomExtractor> extractors = const [],
  }) => CustomRequestStep.fromJson({
    'method': method,
    'urlTemplate': urlTemplate,
    if (headers.isNotEmpty) 'headers': headers,
    'body': ?body,
    if (extractors.isNotEmpty)
      'extractors': extractors.map((e) => e.toJson()).toList(),
  });

  final String method;
  final String urlTemplate;
  final Map<String, String> headers;
  final String? body;
  final List<CustomExtractor> extractors;

  Map<String, dynamic> toJson() => {
    'method': method,
    'urlTemplate': urlTemplate,
    if (headers.isNotEmpty) 'headers': headers,
    'body': ?body,
    if (extractors.isNotEmpty)
      'extractors': extractors.map((e) => e.toJson()).toList(),
  };
}

enum CustomVersionRuleSource {
  variable,
  url;

  static CustomVersionRuleSource parse(String raw, {required String path}) {
    switch (raw) {
      case 'variable':
        return CustomVersionRuleSource.variable;
      case 'url':
        return CustomVersionRuleSource.url;
      default:
        throw CustomSourceDefinitionException(
          tr('customSourceErrorUnsupportedVersionRule', args: [raw]),
          path: path,
        );
    }
  }
}

class CustomVersionRule {
  const CustomVersionRule._({
    required this.from,
    required this.variable,
    required this.regex,
    required this.group,
  });

  factory CustomVersionRule.fromJson(Object? raw, {String path = ''}) {
    final reader = JsonReader(raw, path);
    reader.allowKeys(const {'from', 'variable', 'regex', 'group'});
    final fromRaw = reader.containsKey('from')
        ? reader.requireString('from', maxLength: 16)
        : 'variable';
    final from = CustomVersionRuleSource.parse(
      fromRaw,
      path: reader.childPath('from'),
    );
    final variable = reader.optionalString('variable', maxLength: 64);
    if (from == CustomVersionRuleSource.variable && variable == null) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMissingField'),
        path: reader.childPath('variable'),
      );
    }
    if (from == CustomVersionRuleSource.url && variable != null) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorVariableOnlyFromVariable'),
        path: reader.childPath('variable'),
      );
    }
    final regex = reader.optionalString(
      'regex',
      maxLength: CustomSourceDefinition.maxRegexLength,
      trim: false,
      allowEmpty: true,
    );
    if (regex != null && regex.isEmpty) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorNotEmpty'),
        path: reader.childPath('regex'),
      );
    }
    if (regex != null) {
      try {
        RegExp(regex);
      } catch (e) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorInvalidRegex', args: ['$e']),
          path: reader.childPath('regex'),
        );
      }
    }
    final group = reader.optionalInt('group', min: 0, max: 99);
    if (group != null && regex == null) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorGroupRequiresRegex'),
        path: reader.childPath('group'),
      );
    }
    if (from == CustomVersionRuleSource.url && regex == null) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorRegexRequiredForUrl'),
        path: reader.childPath('regex'),
      );
    }
    return CustomVersionRule._(
      from: from,
      variable: variable,
      regex: regex,
      group: group ?? 0,
    );
  }

  factory CustomVersionRule({
    CustomVersionRuleSource from = CustomVersionRuleSource.variable,
    String? variable,
    String? regex,
    int group = 0,
  }) => CustomVersionRule.fromJson({
    'from': from.name,
    'variable': ?variable,
    'regex': ?regex,
    if (regex != null) 'group': group,
  });

  final CustomVersionRuleSource from;
  final String? variable;
  final String? regex;
  final int group;

  Map<String, dynamic> toJson() => {
    'from': from.name,
    'variable': ?variable,
    'regex': ?regex,
    if (regex != null) 'group': group,
  };
}

class CustomAssetExtraction {
  const CustomAssetExtraction._({
    required this.variables,
    required this.urlField,
    required this.nameField,
    required this.urlTemplate,
  });

  factory CustomAssetExtraction.fromJson(Object? raw, {String path = ''}) {
    final reader = JsonReader(raw, path);
    reader.allowKeys(const {
      'variables',
      'urlField',
      'nameField',
      'urlTemplate',
    });
    final rawVariables = reader.optionalList('variables', maxLength: 16);
    final variables = <String>[];
    final seen = <String>{};
    for (var i = 0; i < rawVariables.length; i++) {
      final variablePath = '${reader.childPath('variables')}[$i]';
      final variable = JsonReader.stringValue(
        rawVariables[i],
        variablePath,
        maxLength: 64,
      );
      if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_.-]*$').hasMatch(variable)) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorInvalidVariableName', args: [variable]),
          path: variablePath,
        );
      }
      if (!seen.add(variable)) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorDuplicateAssetVariable', args: [variable]),
          path: variablePath,
        );
      }
      variables.add(variable);
    }
    final urlField = reader.optionalString('urlField', maxLength: 64);
    final nameField = reader.optionalString('nameField', maxLength: 64);
    final urlTemplate = reader.optionalString('urlTemplate', maxLength: 2048);
    if (urlTemplate != null) {
      try {
        CustomTemplate.validateSyntax(urlTemplate);
      } on FormatException catch (e) {
        throw CustomSourceDefinitionException(
          e.message,
          path: reader.childPath('urlTemplate'),
        );
      }
    }
    return CustomAssetExtraction._(
      variables: List.unmodifiable(variables),
      urlField: urlField,
      nameField: nameField,
      urlTemplate: urlTemplate,
    );
  }

  factory CustomAssetExtraction({
    List<String> variables = const [],
    String? urlField,
    String? nameField,
    String? urlTemplate,
  }) => CustomAssetExtraction.fromJson({
    if (variables.isNotEmpty) 'variables': variables,
    'urlField': ?urlField,
    'nameField': ?nameField,
    'urlTemplate': ?urlTemplate,
  });

  final List<String> variables;
  final String? urlField;
  final String? nameField;
  final String? urlTemplate;

  Map<String, dynamic> toJson() => {
    if (variables.isNotEmpty) 'variables': variables,
    'urlField': ?urlField,
    'nameField': ?nameField,
    'urlTemplate': ?urlTemplate,
  };
}

class CustomAssetCandidate {
  const CustomAssetCandidate({required this.url, required this.name});

  final String url;
  final String name;
}

class CustomAssetFilter {
  const CustomAssetFilter._({
    required this.nameRegEx,
    required this.invertNameRegEx,
    required this.arch,
    required this.format,
  });

  static const List<String> supportedFormats = [
    'apk',
    'xapk',
    'apkm',
    'apks',
    'ipa',
    'exe',
    'msi',
    'msix',
    'dmg',
    'pkg',
    'deb',
    'rpm',
    'appimage',
    'flatpak',
    'zip',
    'any',
  ];

  static const List<String> supportedArchs = [
    'arm64-v8a',
    'aarch64',
    'arm64',
    'armeabi-v7a',
    'armv7',
    'armeabi',
    'x86_64',
    'x64',
    'x86',
    'universal',
  ];

  static const Map<String, List<String>> _archAliasGroups = {
    'arm64-v8a': ['arm64-v8a', 'aarch64', 'arm64', 'v8a'],
    'aarch64': ['arm64-v8a', 'aarch64', 'arm64', 'v8a'],
    'arm64': ['arm64-v8a', 'aarch64', 'arm64', 'v8a'],
    'armeabi-v7a': ['armeabi-v7a', 'armv7', 'armeabi', 'v7a'],
    'armv7': ['armeabi-v7a', 'armv7', 'armeabi', 'v7a'],
    'armeabi': ['armeabi-v7a', 'armv7', 'armeabi', 'v7a'],
    'x86_64': ['x86_64', 'x64', 'amd64'],
    'x64': ['x86_64', 'x64', 'amd64'],
    'x86': ['x86'],
    'universal': ['universal'],
  };

  factory CustomAssetFilter.fromJson(Object? raw, {String path = ''}) {
    final reader = JsonReader(raw, path);
    reader.allowKeys(const {'nameRegEx', 'invertNameRegEx', 'arch', 'format'});
    final nameRegEx = reader.optionalString(
      'nameRegEx',
      maxLength: CustomSourceDefinition.maxRegexLength,
      trim: false,
      allowEmpty: true,
    );
    if (nameRegEx != null) {
      if (nameRegEx.isEmpty) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorNotEmpty'),
          path: reader.childPath('nameRegEx'),
        );
      }
      try {
        RegExp(nameRegEx);
      } catch (e) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorInvalidRegex', args: ['$e']),
          path: reader.childPath('nameRegEx'),
        );
      }
    }
    final invertNameRegEx = reader.optionalBool('invertNameRegEx');
    if (invertNameRegEx && nameRegEx == null) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorInvertRequiresNameRegex'),
        path: reader.childPath('invertNameRegEx'),
      );
    }
    final rawArch = reader.optionalList('arch', maxLength: 16);
    final arch = <String>[];
    final seenArch = <String>{};
    for (var i = 0; i < rawArch.length; i++) {
      final archPath = '${reader.childPath('arch')}[$i]';
      final value = JsonReader.stringValue(
        rawArch[i],
        archPath,
        maxLength: 32,
      ).toLowerCase();
      if (!supportedArchs.contains(value)) {
        throw CustomSourceDefinitionException(
          tr(
            'customSourceErrorUnsupportedArch',
            args: [value, supportedArchs.join(', ')],
          ),
          path: archPath,
        );
      }
      if (!seenArch.add(value)) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorDuplicateArch', args: [value]),
          path: archPath,
        );
      }
      arch.add(value);
    }
    var format = 'apk';
    if (reader.containsKey('format') && reader.raw('format') != null) {
      format = reader.requireString('format', maxLength: 16).toLowerCase();
      if (!supportedFormats.contains(format)) {
        throw CustomSourceDefinitionException(
          tr(
            'customSourceErrorUnsupportedFormat',
            args: [format, supportedFormats.join(', ')],
          ),
          path: reader.childPath('format'),
        );
      }
    }
    return CustomAssetFilter._(
      nameRegEx: nameRegEx,
      invertNameRegEx: invertNameRegEx,
      arch: List.unmodifiable(arch),
      format: format,
    );
  }

  factory CustomAssetFilter({
    String? nameRegEx,
    bool invertNameRegEx = false,
    List<String> arch = const [],
    String format = 'apk',
  }) => CustomAssetFilter.fromJson({
    'nameRegEx': ?nameRegEx,
    if (invertNameRegEx) 'invertNameRegEx': true,
    if (arch.isNotEmpty) 'arch': arch,
    'format': format,
  });

  final String? nameRegEx;
  final bool invertNameRegEx;
  final List<String> arch;
  final String format;

  Map<String, dynamic> toJson() => {
    'nameRegEx': ?nameRegEx,
    if (invertNameRegEx) 'invertNameRegEx': true,
    if (arch.isNotEmpty) 'arch': arch,
    'format': format,
  };

  bool matches(CustomAssetCandidate candidate) {
    if (!_matchesFormat(candidate.url)) return false;
    final pattern = nameRegEx;
    if (pattern != null) {
      final matched = RegExp(pattern).hasMatch(candidate.name);
      if (invertNameRegEx ? matched : !matched) return false;
    }
    if (arch.isNotEmpty && !_matchesAnyArch(candidate)) return false;
    return true;
  }

  bool _matchesFormat(String url) {
    if (format == 'any') return true;
    final path = Uri.tryParse(url)?.path.toLowerCase() ?? url.toLowerCase();
    switch (format) {
      case 'apk':
        return const ['.apk', '.xapk', '.apkm', '.apks'].any(path.endsWith);
      case 'xapk':
        return path.endsWith('.xapk');
      case 'apkm':
        return path.endsWith('.apkm');
      case 'apks':
        return path.endsWith('.apks');
      case 'ipa':
        return path.endsWith('.ipa');
      case 'exe':
        return path.endsWith('.exe');
      case 'msi':
        return path.endsWith('.msi');
      case 'msix':
        return const [
          '.msix',
          '.msixbundle',
          '.appx',
          '.appxbundle',
        ].any(path.endsWith);
      case 'dmg':
        return path.endsWith('.dmg');
      case 'pkg':
        return path.endsWith('.pkg');
      case 'deb':
        return path.endsWith('.deb');
      case 'rpm':
        return path.endsWith('.rpm');
      case 'appimage':
        return path.endsWith('.appimage');
      case 'flatpak':
        return path.endsWith('.flatpak') || path.endsWith('.flatpakref');
      case 'zip':
        return path.endsWith('.zip');
      default:
        return false;
    }
  }

  static final RegExp _universalPattern = RegExp(
    r'(^|[^a-z0-9])universal([^a-z0-9]|$)',
    caseSensitive: false,
  );

  bool _matchesAnyArch(CustomAssetCandidate candidate) {
    final text = '${candidate.name} ${candidate.url}'.toLowerCase();
    if (_universalPattern.hasMatch(text)) return true;
    for (final requested in arch) {
      final aliases = _archAliasGroups[requested] ?? [requested];
      for (final alias in aliases) {
        final tail = alias == 'x86' ? '(?![-_]?64|[a-z0-9])' : '([^a-z0-9]|\$)';
        final pattern = RegExp(
          '(^|[^a-z0-9])${RegExp.escape(alias)}$tail',
          caseSensitive: false,
        );
        if (pattern.hasMatch(text)) return true;
      }
    }
    return false;
  }
}

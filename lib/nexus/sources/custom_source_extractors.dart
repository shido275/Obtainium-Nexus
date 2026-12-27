import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:obtainium/nexus/sources/custom_source_errors.dart';
import 'package:obtainium/nexus/sources/custom_source_json.dart';

enum CustomExtractorType {
  jsonPath,
  regex,
  cssSelector;

  static CustomExtractorType parse(String raw, {required String path}) {
    for (final value in values) {
      if (value.name == raw) return value;
    }
    throw CustomSourceDefinitionException(
      tr('customSourceErrorUnsupportedExtractor', args: [raw]),
      path: path,
    );
  }
}

class CustomExtractor {
  CustomExtractor._({
    required this.name,
    required this.type,
    required this.expression,
    required this.group,
    required this.multiple,
    required this.attribute,
  });

  factory CustomExtractor.fromJson(Object? raw, {String path = ''}) {
    final reader = JsonReader(raw, path);
    reader.allowKeys(const {
      'name',
      'type',
      'expression',
      'group',
      'multiple',
      'attribute',
    });
    final namePath = reader.childPath('name');
    final name = reader.requireString('name', maxLength: 64);
    if (!RegExp(r'^[A-Za-z_][A-Za-z0-9_.-]*$').hasMatch(name)) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorExtractorName'),
        path: namePath,
      );
    }
    if (reservedVariableNames.contains(name)) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorReservedExtractorName', args: [name]),
        path: namePath,
      );
    }
    final type = CustomExtractorType.parse(
      reader.requireString('type', maxLength: 32),
      path: reader.childPath('type'),
    );
    final expression = reader.requireString(
      'expression',
      maxLength: 1024,
      trim: type != CustomExtractorType.regex,
    );
    final group = reader.optionalInt('group', min: 0, max: 99);
    final multiple = reader.optionalBool('multiple');
    final attribute = reader.optionalString('attribute', maxLength: 64);
    if (group != null && type != CustomExtractorType.regex) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorGroupOnlyRegex'),
        path: reader.childPath('group'),
      );
    }
    if (attribute != null) {
      if (type != CustomExtractorType.cssSelector) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorAttributeOnlyCss'),
          path: reader.childPath('attribute'),
        );
      }
      if (!RegExp(r'^[A-Za-z_:][-A-Za-z0-9_:.]*$').hasMatch(attribute)) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorInvalidAttribute', args: [attribute]),
          path: reader.childPath('attribute'),
        );
      }
    }
    switch (type) {
      case CustomExtractorType.regex:
        try {
          RegExp(expression);
        } catch (e) {
          throw CustomSourceDefinitionException(
            tr('customSourceErrorInvalidRegex', args: ['$e']),
            path: reader.childPath('expression'),
          );
        }
      case CustomExtractorType.jsonPath:
        try {
          JsonPathQuery.parse(expression);
        } on FormatException catch (e) {
          throw CustomSourceDefinitionException(
            e.message,
            path: reader.childPath('expression'),
          );
        }
      case CustomExtractorType.cssSelector:
        try {
          html_parser
              .parse('<div></div>')
              .querySelectorAll(expression)
              .toList();
        } catch (e) {
          throw CustomSourceDefinitionException(
            tr('customSourceErrorInvalidCss', args: ['$e']),
            path: reader.childPath('expression'),
          );
        }
    }
    return CustomExtractor._(
      name: name,
      type: type,
      expression: expression,
      group: group ?? 0,
      multiple: multiple,
      attribute: attribute?.toLowerCase(),
    );
  }

  factory CustomExtractor({
    required String name,
    required CustomExtractorType type,
    required String expression,
    int group = 0,
    bool multiple = false,
    String? attribute,
  }) => CustomExtractor.fromJson({
    'name': name,
    'type': type.name,
    'expression': expression,
    if (type == CustomExtractorType.regex && group != 0) 'group': group,
    if (multiple) 'multiple': true,
    'attribute': ?attribute,
  });

  static const Set<String> reservedVariableNames = {
    'url',
    'value',
    'assetName',
  };

  final String name;
  final CustomExtractorType type;
  final String expression;
  final int group;
  final bool multiple;
  final String? attribute;

  Map<String, dynamic> toJson() => {
    'name': name,
    'type': type.name,
    'expression': expression,
    if (type == CustomExtractorType.regex) 'group': group,
    'multiple': multiple,
    'attribute': ?attribute,
  };

  List<dynamic> extract(String body, {required String sourceUrl}) {
    switch (type) {
      case CustomExtractorType.jsonPath:
        final dynamic decoded;
        try {
          decoded = jsonDecode(body);
        } on FormatException catch (e) {
          throw CustomSourceException(
            CustomSourceErrorCodes.extractionFailed,
            tr(
              'customSourceErrorExtractorJsonFailed',
              args: [name, sourceUrl, e.message],
            ),
          );
        }
        final matches = JsonPathQuery.parse(expression).query(decoded);
        if (matches.isEmpty) return const [];
        return multiple ? matches : [matches.first];
      case CustomExtractorType.regex:
        final matches = RegExp(expression).allMatches(body).toList();
        if (matches.isEmpty) return const [];
        final selected = multiple ? matches : [matches.first];
        final results = <dynamic>[];
        for (final match in selected) {
          if (group > match.groupCount) {
            throw CustomSourceException(
              CustomSourceErrorCodes.extractionFailed,
              tr(
                'customSourceErrorRegexGroupOutOfRange',
                args: [name, '$group', '${match.groupCount}'],
              ),
            );
          }
          final value = match.group(group);
          if (value != null && value.isNotEmpty) results.add(value);
        }
        return results;
      case CustomExtractorType.cssSelector:
        final document = html_parser.parse(body);
        final elements = document.querySelectorAll(expression);
        if (elements.isEmpty) return const [];
        final selected = multiple ? elements : elements.take(1);
        final results = <dynamic>[];
        for (final element in selected) {
          final attr = attribute;
          if (attr != null) {
            final value = element.attributes[attr];
            if (value != null && value.trim().isNotEmpty) {
              results.add(value.trim());
            }
          } else {
            final text = element.text.trim();
            if (text.isNotEmpty) results.add(text);
          }
        }
        return results;
    }
  }
}

class JsonPathQuery {
  JsonPathQuery._(this.source, this._tokens);

  final String source;
  final List<_JsonPathToken> _tokens;

  static final RegExp _identifierPattern = RegExp(r'[A-Za-z_][A-Za-z0-9_-]*');

  static JsonPathQuery parse(String path) {
    final source = path.trim();
    if (source.isEmpty) {
      throw FormatException(tr('customSourceErrorJsonPathEmpty'));
    }
    var index = 0;
    final startsWithRoot = source.startsWith(r'$');
    if (startsWithRoot) {
      index = 1;
    }
    final tokens = <_JsonPathToken>[];
    var atRoot = !startsWithRoot;
    while (index < source.length) {
      final char = source[index];
      if (char == '.') {
        if (index + 1 >= source.length) {
          throw FormatException(
            tr('customSourceErrorJsonPathEndsDot', args: [path]),
          );
        }
        if (source[index + 1] == '.') {
          index += 2;
          if (index >= source.length) {
            throw FormatException(
              tr('customSourceErrorJsonPathEndsDotDot', args: [path]),
            );
          }
          if (source[index] == '*') {
            tokens.add(const _JsonPathRecursiveWildcard());
            index++;
            atRoot = false;
            continue;
          }
          final match = _identifierPattern.matchAsPrefix(source, index);
          if (match == null) {
            throw FormatException(
              tr(
                'customSourceErrorJsonPathInvalidRecursive',
                args: [path, '$index'],
              ),
            );
          }
          tokens.add(_JsonPathRecursiveKey(match.group(0)!));
          index = match.end;
          atRoot = false;
          continue;
        }
        if (source[index + 1] == '*') {
          tokens.add(const _JsonPathWildcard());
          index += 2;
          atRoot = false;
          continue;
        }
        final match = _identifierPattern.matchAsPrefix(source, index + 1);
        if (match == null) {
          throw FormatException(
            tr(
              'customSourceErrorJsonPathInvalidField',
              args: [path, '${index + 1}'],
            ),
          );
        }
        tokens.add(_JsonPathKey(match.group(0)!));
        index = match.end;
        atRoot = false;
      } else if (char == '[') {
        final end = source.indexOf(']', index + 1);
        if (end < 0) {
          throw FormatException(
            tr('customSourceErrorJsonPathUnclosedBracket', args: [path]),
          );
        }
        final content = source.substring(index + 1, end).trim();
        if (content.isEmpty) {
          throw FormatException(
            tr('customSourceErrorJsonPathEmptyBracket', args: [path]),
          );
        }
        if (content == '*') {
          tokens.add(const _JsonPathWildcard());
        } else if (content.startsWith("'") || content.startsWith('"')) {
          tokens.add(_JsonPathKey(_parseQuotedKey(content, path)));
        } else {
          final parsedIndex = int.tryParse(content);
          if (parsedIndex == null || parsedIndex < 0) {
            throw FormatException(
              tr(
                'customSourceErrorJsonPathInvalidIndex',
                args: [path, content],
              ),
            );
          }
          tokens.add(_JsonPathIndex(parsedIndex));
        }
        index = end + 1;
        atRoot = false;
      } else if (atRoot) {
        final match = _identifierPattern.matchAsPrefix(source, index);
        if (match == null) {
          throw FormatException(
            tr('customSourceErrorJsonPathInvalidField', args: [path, '$index']),
          );
        }
        tokens.add(_JsonPathKey(match.group(0)!));
        index = match.end;
        atRoot = false;
      } else {
        throw FormatException(
          tr(
            'customSourceErrorJsonPathUnexpectedChar',
            args: [path, char, '$index'],
          ),
        );
      }
    }
    return JsonPathQuery._(source, List.unmodifiable(tokens));
  }

  static String _parseQuotedKey(String content, String path) {
    final quote = content[0];
    if (content.length < 2 || !content.endsWith(quote)) {
      throw FormatException(
        tr('customSourceErrorJsonPathUnclosedKey', args: [path]),
      );
    }
    final buffer = StringBuffer();
    var index = 1;
    while (index < content.length - 1) {
      final char = content[index];
      if (char == r'\') {
        index++;
        if (index >= content.length - 1) {
          throw FormatException(
            tr('customSourceErrorJsonPathTrailingEscape', args: [path]),
          );
        }
        buffer.write(content[index]);
      } else if (char == quote) {
        throw FormatException(
          tr('customSourceErrorJsonPathUnexpectedQuote', args: [path]),
        );
      } else {
        buffer.write(char);
      }
      index++;
    }
    return buffer.toString();
  }

  List<dynamic> query(Object? root) {
    var current = <dynamic>[root];
    for (final token in _tokens) {
      final next = <dynamic>[];
      switch (token) {
        case _JsonPathKey(:final key):
          for (final node in current) {
            if (node is Map && node.containsKey(key)) {
              next.add(node[key]);
            }
          }
        case _JsonPathIndex(:final index):
          for (final node in current) {
            if (node is List && index < node.length) {
              next.add(node[index]);
            }
          }
        case _JsonPathWildcard():
          for (final node in current) {
            if (node is List) {
              next.addAll(node);
            } else if (node is Map) {
              next.addAll(node.values);
            }
          }
        case _JsonPathRecursiveKey(:final key):
          for (final node in current) {
            _collectRecursiveKey(node, key, next);
          }
        case _JsonPathRecursiveWildcard():
          for (final node in current) {
            _collectRecursiveWildcard(node, next);
          }
      }
      current = next;
    }
    return current;
  }

  static void _collectRecursiveKey(
    Object? node,
    String key,
    List<dynamic> out,
  ) {
    if (node is Map) {
      if (node.containsKey(key)) out.add(node[key]);
      for (final value in node.values) {
        _collectRecursiveKey(value, key, out);
      }
    } else if (node is List) {
      for (final item in node) {
        _collectRecursiveKey(item, key, out);
      }
    }
  }

  static void _collectRecursiveWildcard(Object? node, List<dynamic> out) {
    if (node is Map) {
      for (final value in node.values) {
        out.add(value);
        _collectRecursiveWildcard(value, out);
      }
    } else if (node is List) {
      for (final item in node) {
        out.add(item);
        _collectRecursiveWildcard(item, out);
      }
    }
  }
}

sealed class _JsonPathToken {
  const _JsonPathToken();
}

class _JsonPathKey extends _JsonPathToken {
  const _JsonPathKey(this.key);
  final String key;
}

class _JsonPathIndex extends _JsonPathToken {
  const _JsonPathIndex(this.index);
  final int index;
}

class _JsonPathWildcard extends _JsonPathToken {
  const _JsonPathWildcard();
}

class _JsonPathRecursiveKey extends _JsonPathToken {
  const _JsonPathRecursiveKey(this.key);
  final String key;
}

class _JsonPathRecursiveWildcard extends _JsonPathToken {
  const _JsonPathRecursiveWildcard();
}

String? firstNonEmptyString(Iterable<dynamic> values) {
  for (final value in values) {
    if (value is String) {
      final trimmed = value.trim();
      if (trimmed.isNotEmpty) return trimmed;
    } else if (value is num || value is bool) {
      return value.toString();
    }
  }
  return null;
}

String? mapFieldLookup(
  Map<dynamic, dynamic> map,
  String? field,
  List<String> fallbacks,
) {
  if (field != null) {
    final value = map[field];
    return value is String && value.trim().isNotEmpty ? value.trim() : null;
  }
  for (final key in fallbacks) {
    final value = map[key];
    if (value is String && value.trim().isNotEmpty) return value.trim();
  }
  return null;
}

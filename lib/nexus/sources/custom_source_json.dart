import 'package:easy_localization/easy_localization.dart';
import 'package:obtainium/nexus/sources/custom_source_errors.dart';

class JsonReader {
  JsonReader(Object? raw, this.path) : map = _asObject(raw, path);

  final String path;
  final Map<String, dynamic> map;

  static String normalizeText(String text) {
    var result = text.trim();
    while (result.startsWith('\uFEFF')) {
      result = result.substring(1).trimLeft();
    }
    return result;
  }

  static bool looksLikeHtml(String text) => normalizeText(text).startsWith('<');

  static ({int line, int column})? errorLocation(
    FormatException error,
    String text,
  ) {
    final offset = error.offset;
    if (offset == null || offset < 0) return null;
    final normalized = normalizeText(text);
    final position = offset > normalized.length ? normalized.length : offset;
    final before = normalized.substring(0, position);
    final line = '\n'.allMatches(before).length + 1;
    final lastNewline = before.lastIndexOf('\n');
    return (line: line, column: position - (lastNewline + 1) + 1);
  }

  static Map<String, dynamic> _asObject(Object? raw, String path) {
    if (raw is! Map) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorExpectedObject', args: [describe(raw)]),
        path: path,
      );
    }
    final result = <String, dynamic>{};
    for (final entry in raw.entries) {
      if (entry.key is! String) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorObjectKeys'),
          path: path,
        );
      }
      result[entry.key as String] = entry.value;
    }
    return result;
  }

  static String describe(Object? value) {
    if (value == null) return tr('customSourceErrorValueNull');
    if (value is String) return tr('customSourceErrorValueString');
    if (value is bool) return tr('customSourceErrorValueBoolean');
    if (value is int) return tr('customSourceErrorValueInteger');
    if (value is num) return tr('customSourceErrorValueNumber');
    if (value is List) return tr('customSourceErrorValueList');
    if (value is Map) return tr('customSourceErrorValueObject');
    return value.runtimeType.toString();
  }

  String childPath(String key) => path.isEmpty ? key : '$path.$key';

  void allowKeys(Set<String> allowed) {
    for (final key in map.keys) {
      if (!allowed.contains(key)) {
        throw CustomSourceDefinitionException(
          tr(
            'customSourceErrorUnknownField',
            args: [key, (allowed.toList()..sort()).join(', ')],
          ),
          path: path,
        );
      }
    }
  }

  bool containsKey(String key) => map.containsKey(key);

  Object? raw(String key) => map[key];

  String requireString(
    String key, {
    int maxLength = 512,
    bool trim = true,
    bool allowEmpty = false,
  }) {
    final value = map[key];
    return stringValue(
      value,
      childPath(key),
      maxLength: maxLength,
      trim: trim,
      allowEmpty: allowEmpty,
      missing: !map.containsKey(key),
    );
  }

  String? optionalString(
    String key, {
    int maxLength = 512,
    bool trim = true,
    bool allowEmpty = false,
  }) {
    if (!map.containsKey(key) || map[key] == null) return null;
    return stringValue(
      map[key],
      childPath(key),
      maxLength: maxLength,
      trim: trim,
      allowEmpty: allowEmpty,
    );
  }

  static String stringValue(
    Object? value,
    String path, {
    int maxLength = 512,
    bool trim = true,
    bool allowEmpty = false,
    bool missing = false,
  }) {
    if (missing) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMissingField'),
        path: path,
      );
    }
    if (value is! String) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorExpectedString', args: [describe(value)]),
        path: path,
      );
    }
    final normalized = trim ? value.trim() : value;
    if (!allowEmpty && normalized.trim().isEmpty) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorNotEmpty'),
        path: path,
      );
    }
    if (normalized.length > maxLength) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMaxLength', args: ['$maxLength']),
        path: path,
      );
    }
    return normalized;
  }

  int requireInt(String key, {int? min, int? max}) {
    final value = map[key];
    if (value == null && !map.containsKey(key)) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMissingField'),
        path: childPath(key),
      );
    }
    if (value is! int) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorExpectedInteger', args: [describe(value)]),
        path: childPath(key),
      );
    }
    if (min != null && value < min) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMinValue', args: ['$min']),
        path: childPath(key),
      );
    }
    if (max != null && value > max) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMaxValue', args: ['$max']),
        path: childPath(key),
      );
    }
    return value;
  }

  int? optionalInt(String key, {int? min, int? max}) {
    if (!map.containsKey(key) || map[key] == null) return null;
    return requireInt(key, min: min, max: max);
  }

  bool optionalBool(String key, {bool defaultValue = false}) {
    if (!map.containsKey(key) || map[key] == null) return defaultValue;
    final value = map[key];
    if (value is! bool) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorExpectedBoolean', args: [describe(value)]),
        path: childPath(key),
      );
    }
    return value;
  }

  List<dynamic> optionalList(String key, {int maxLength = 1000}) {
    if (!map.containsKey(key) || map[key] == null) return const [];
    final value = map[key];
    if (value is! List) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorExpectedList', args: [describe(value)]),
        path: childPath(key),
      );
    }
    if (value.length > maxLength) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMaxEntries', args: ['$maxLength']),
        path: childPath(key),
      );
    }
    return value;
  }

  Map<String, dynamic> requireMap(String key) {
    if (!map.containsKey(key) || map[key] == null) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMissingField'),
        path: childPath(key),
      );
    }
    return JsonReader(map[key], childPath(key)).map;
  }

  Map<String, dynamic>? optionalMap(String key) {
    if (!map.containsKey(key) || map[key] == null) return null;
    final value = map[key];
    if (value is! Map) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorExpectedObject', args: [describe(value)]),
        path: childPath(key),
      );
    }
    return JsonReader(value, childPath(key)).map;
  }
}

import 'package:easy_localization/easy_localization.dart';
import 'package:obtainium/nexus/sources/custom_source_errors.dart';

class CustomTemplate {
  static const Set<String> allowedFilters = {'urlEncode'};

  static final RegExp _namePattern = RegExp(r'^[A-Za-z0-9_.-]+$');

  static List<String> validateSyntax(String template) {
    final names = <String>[];
    var index = 0;
    while (index < template.length) {
      final char = template[index];
      if (char == '{') {
        if (index + 1 < template.length && template[index + 1] == '{') {
          index += 2;
          continue;
        }
        final end = template.indexOf('}', index + 1);
        if (end < 0) {
          throw FormatException(tr('customSourceErrorTemplateUnclosed'));
        }
        final body = template.substring(index + 1, end);
        if (body.isEmpty) {
          throw FormatException(
            tr('customSourceErrorTemplateEmptyPlaceholder'),
          );
        }
        final parts = body.split('|');
        if (parts.length > 2) {
          throw FormatException(
            tr(
              'customSourceErrorTemplateInvalidPlaceholder',
              args: ['{$body}'],
            ),
          );
        }
        final name = parts[0].trim();
        if (!_namePattern.hasMatch(name)) {
          throw FormatException(
            tr('customSourceErrorTemplateInvalidVariable', args: ['{$body}']),
          );
        }
        if (parts.length == 2) {
          final filter = parts[1].trim();
          if (!allowedFilters.contains(filter)) {
            throw FormatException(
              tr('customSourceErrorTemplateUnknownFilter', args: [filter]),
            );
          }
        }
        names.add(name);
        index = end + 1;
      } else if (char == '}') {
        if (index + 1 < template.length && template[index + 1] == '}') {
          index += 2;
          continue;
        }
        throw FormatException(tr('customSourceErrorTemplateUnmatched'));
      } else {
        index++;
      }
    }
    return names;
  }

  static String render(String template, Map<String, String> values) {
    final buffer = StringBuffer();
    var index = 0;
    while (index < template.length) {
      final char = template[index];
      if (char == '{') {
        if (index + 1 < template.length && template[index + 1] == '{') {
          buffer.write('{');
          index += 2;
          continue;
        }
        final end = template.indexOf('}', index + 1);
        if (end < 0) {
          throw CustomSourceException(
            CustomSourceErrorCodes.templateSyntax,
            tr('customSourceErrorTemplateUnclosedIn', args: [template]),
          );
        }
        final body = template.substring(index + 1, end);
        final parts = body.split('|');
        final name = parts[0].trim();
        final value = values[name];
        if (value == null) {
          throw CustomSourceException(
            CustomSourceErrorCodes.templateVariable,
            tr(
              'customSourceErrorTemplateVariableNoValue',
              args: ['{$name}', template],
            ),
          );
        }
        if (parts.length == 2) {
          final filter = parts[1].trim();
          if (filter == 'urlEncode') {
            buffer.write(Uri.encodeComponent(value));
          } else {
            throw CustomSourceException(
              CustomSourceErrorCodes.templateSyntax,
              tr(
                'customSourceErrorTemplateUnknownFilterIn',
                args: [filter, template],
              ),
            );
          }
        } else {
          buffer.write(value);
        }
        index = end + 1;
      } else if (char == '}') {
        if (index + 1 < template.length && template[index + 1] == '}') {
          buffer.write('}');
          index += 2;
          continue;
        }
        throw CustomSourceException(
          CustomSourceErrorCodes.templateSyntax,
          tr('customSourceErrorTemplateUnmatchedIn', args: [template]),
        );
      } else {
        buffer.write(char);
        index++;
      }
    }
    return buffer.toString();
  }
}

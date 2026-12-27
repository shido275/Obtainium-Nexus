import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/sources/custom_source_errors.dart';
import 'package:obtainium/nexus/sources/custom_source_extractors.dart';
import 'package:obtainium/nexus/sources/custom_source_templates.dart';

void main() {
  group('JsonPathQuery', () {
    final document = jsonDecode('''
    {
      "name": "Example",
      "release": {"tag": "v1.2.3", "assets": [
        {"name": "a.apk", "url": "https://example.com/a.apk"},
        {"name": "b.apk", "url": "https://example.com/b.apk"}
      ]},
      "items": [{"id": 1}, {"id": 2}],
      "weird-key": {"inner.dot": "value"},
      "nested": {"deeper": {"tag": "v9"}}
    }
    ''');

    test('selects fields, nested fields, indexes and wildcards', () {
      expect(JsonPathQuery.parse(r'$.name').query(document), ['Example']);
      expect(JsonPathQuery.parse(r'$.release.tag').query(document), ['v1.2.3']);
      expect(JsonPathQuery.parse(r'$.release.assets[*].name').query(document), [
        'a.apk',
        'b.apk',
      ]);
      expect(JsonPathQuery.parse(r'$.release.assets[1].url').query(document), [
        'https://example.com/b.apk',
      ]);
      expect(JsonPathQuery.parse(r'$.items[*].id').query(document), [1, 2]);
      expect(JsonPathQuery.parse(r'$.items[5].id').query(document), isEmpty);
      expect(JsonPathQuery.parse(r'$.missing').query(document), isEmpty);
    });

    test('supports bracket keys, wildcards and recursive descent', () {
      expect(
        JsonPathQuery.parse(r"$['weird-key']['inner.dot']").query(document),
        ['value'],
      );
      expect(
        JsonPathQuery.parse(r'$["weird-key"]["inner.dot"]').query(document),
        ['value'],
      );
      expect(JsonPathQuery.parse(r'$.weird-key').query(document), [
        {'inner.dot': 'value'},
      ]);
      final rootWildcard = JsonPathQuery.parse(r'$.*').query(document);
      expect(rootWildcard, contains('Example'));
      expect(JsonPathQuery.parse(r'$..tag').query(document), ['v1.2.3', 'v9']);
      final deep = JsonPathQuery.parse(r'$..*').query(document);
      expect(deep, contains('v1.2.3'));
      expect(deep, contains('Example'));
      expect(JsonPathQuery.parse('name').query(document), ['Example']);
      expect(JsonPathQuery.parse(r'$').query({'a': 1}), [
        {'a': 1},
      ]);
    });

    test('rejects malformed paths', () {
      for (final path in [
        '',
        r'$..',
        r'$.',
        r'$[',
        r'$[]',
        r'$[-1]',
        r'$[abc]',
        r'$.a..',
        r'$a',
        r'$[0]x',
        r"$['unclosed]",
      ]) {
        expect(
          () => JsonPathQuery.parse(path),
          throwsA(isA<FormatException>()),
          reason: path,
        );
      }
    });
  });

  group('CustomExtractor', () {
    test('runs jsonPath extractors with single and multiple results', () {
      final single = CustomExtractor(
        name: 'version',
        type: CustomExtractorType.jsonPath,
        expression: r'$.tag',
      );
      expect(single.extract('{"tag":"1.0.0"}', sourceUrl: 'https://x'), [
        '1.0.0',
      ]);
      final multiple = CustomExtractor(
        name: 'assets',
        type: CustomExtractorType.jsonPath,
        expression: r'$.assets[*]',
        multiple: true,
      );
      expect(
        multiple.extract(
          '{"assets":[{"url":"https://x/a.apk"},{"url":"https://x/b.apk"}]}',
          sourceUrl: 'https://x',
        ),
        hasLength(2),
      );
      final empty = CustomExtractor(
        name: 'missing',
        type: CustomExtractorType.jsonPath,
        expression: r'$.nope',
      );
      expect(empty.extract('{"tag":"1"}', sourceUrl: 'https://x'), isEmpty);
      expect(
        () => single.extract('not json', sourceUrl: 'https://x'),
        throwsA(
          isA<CustomSourceException>().having(
            (e) => e.errorCode,
            'errorCode',
            CustomSourceErrorCodes.extractionFailed,
          ),
        ),
      );
    });

    test('runs regex extractors with groups, multiple and errors', () {
      final extractor = CustomExtractor(
        name: 'links',
        type: CustomExtractorType.regex,
        expression: r'href="([^"]+\.apk)"',
        group: 1,
        multiple: true,
      );
      expect(
        extractor.extract(
          '<a href="a.apk">a</a><a href="b.apk">b</a>',
          sourceUrl: 'https://x',
        ),
        ['a.apk', 'b.apk'],
      );
      final first = CustomExtractor(
        name: 'version',
        type: CustomExtractorType.regex,
        expression: r'v([0-9.]+)',
        group: 1,
      );
      expect(first.extract('v1.2 then v2.0', sourceUrl: 'https://x'), ['1.2']);
      expect(first.extract('nothing', sourceUrl: 'https://x'), isEmpty);
      final badGroup = CustomExtractor(
        name: 'version',
        type: CustomExtractorType.regex,
        expression: r'v([0-9.]+)',
        group: 2,
      );
      expect(
        () => badGroup.extract('v1.2', sourceUrl: 'https://x'),
        throwsA(
          isA<CustomSourceException>().having(
            (e) => e.errorCode,
            'errorCode',
            CustomSourceErrorCodes.extractionFailed,
          ),
        ),
      );
    });

    test('runs css selector extractors with text and attributes', () {
      final text = CustomExtractor(
        name: 'version',
        type: CustomExtractorType.cssSelector,
        expression: '.version',
      );
      expect(
        text.extract(
          '<html><span class="version"> 2.0.1 </span><span class="version">2.0.2</span></html>',
          sourceUrl: 'https://x',
        ),
        ['2.0.1'],
      );
      final attrs = CustomExtractor(
        name: 'links',
        type: CustomExtractorType.cssSelector,
        expression: 'a.dl',
        attribute: 'HREF',
        multiple: true,
      );
      expect(
        attrs.extract(
          '<a class="dl" href="/a.apk">A</a><a class="dl">none</a><a class="dl" href="/b.apk">B</a>',
          sourceUrl: 'https://x',
        ),
        ['/a.apk', '/b.apk'],
      );
      final missingAttr = CustomExtractor(
        name: 'link',
        type: CustomExtractorType.cssSelector,
        expression: 'a.dl',
        attribute: 'href',
      );
      expect(
        missingAttr.extract('<a class="dl">A</a>', sourceUrl: 'https://x'),
        isEmpty,
      );
      final missingSelector = CustomExtractor(
        name: 'link',
        type: CustomExtractorType.cssSelector,
        expression: 'a.none',
      );
      expect(
        missingSelector.extract('<a href="/a">A</a>', sourceUrl: 'https://x'),
        isEmpty,
      );
    });

    test('validates extractor definitions', () {
      expect(
        () => CustomExtractor.fromJson({
          'name': '1bad',
          'type': 'regex',
          'expression': 'x',
        }),
        throwsA(isA<CustomSourceDefinitionException>()),
      );
      expect(
        () => CustomExtractor.fromJson({
          'name': 'url',
          'type': 'regex',
          'expression': 'x',
        }),
        throwsA(isA<CustomSourceDefinitionException>()),
      );
      expect(
        () => CustomExtractor.fromJson({
          'name': 'x',
          'type': 'regex',
          'expression': 'x',
          'group': -1,
        }),
        throwsA(isA<CustomSourceDefinitionException>()),
      );
      expect(
        () => CustomExtractor.fromJson({
          'name': 'x',
          'type': 'cssSelector',
          'expression': 'a',
          'attribute': 'bad attribute',
        }),
        throwsA(isA<CustomSourceDefinitionException>()),
      );
      expect(
        () => CustomExtractor.fromJson({
          'name': 'x',
          'type': 'regex',
          'expression': 'x',
          'unknown': true,
        }),
        throwsA(isA<CustomSourceDefinitionException>()),
      );
    });
  });

  group('CustomTemplate', () {
    test('renders variables, escapes and urlEncode filter', () {
      expect(
        CustomTemplate.render(
          'https://example.com/{path}?q={query|urlEncode}&lit={{ok}}',
          {'path': 'apps', 'query': 'a b&c'},
        ),
        'https://example.com/apps?q=a%20b%26c&lit={ok}',
      );
    });

    test('reports syntax errors and missing variables', () {
      for (final template in [
        '{',
        '}',
        '{}',
        '{a|b|c}',
        '{a|unknown}',
        'x{y}z}',
      ]) {
        expect(
          () => CustomTemplate.validateSyntax(template),
          throwsA(isA<FormatException>()),
          reason: template,
        );
      }
      expect(
        () => CustomTemplate.render('{missing}', const {}),
        throwsA(
          isA<CustomSourceException>().having(
            (e) => e.errorCode,
            'errorCode',
            CustomSourceErrorCodes.templateVariable,
          ),
        ),
      );
      expect(CustomTemplate.validateSyntax('https://x/{a}/{b|urlEncode}'), [
        'a',
        'b',
      ]);
    });

    test('firstNonEmptyString picks the first usable value', () {
      expect(
        firstNonEmptyString([null, '', '  ', ' value ', 'other']),
        'value',
      );
      expect(firstNonEmptyString([42, 'x']), '42');
      expect(firstNonEmptyString([{}, [], null]), isNull);
    });
  });
}

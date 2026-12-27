import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:obtainium/nexus/social/social_feed_controller.dart';
import 'package:obtainium/nexus/social/social_feed_models.dart';
import 'package:obtainium/nexus/social/social_feed_parser.dart';
import 'package:obtainium/nexus/social/social_feed_service.dart';
import 'package:obtainium/nexus/social/social_feed_store.dart';

const String atomFeed = r'''<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>Release notes from Obtainium</title>
  <entry>
    <id>gh-2</id>
    <updated>2026-01-02T10:00:00Z</updated>
    <link rel="self" href="https://github.com/ImranR98/Obtainium/releases/tag/v1.2.0"/>
    <link rel="alternate" type="text/html" href="https://github.com/ImranR98/Obtainium/releases/tag/v1.2.0"/>
    <title>v1.2.0</title>
    <content type="html">&lt;p&gt;Fix &lt;b&gt;bugs&lt;/b&gt; &amp;amp; more&lt;/p&gt;</content>
    <author><name>ImranR98</name></author>
  </entry>
  <entry>
    <id>gh-1</id>
    <published>2026-01-01T09:30:00Z</published>
    <link href="/ImranR98/Obtainium/releases/tag/v1.1.0"/>
    <title type="html">v1.1.0 &amp;amp; fixes</title>
    <summary>Short summary</summary>
  </entry>
  <entry><title>No link</title></entry>
</feed>''';

const String rssFeed = r'''<?xml version="1.0"?>
<rss version="2.0" xmlns:dc="http://purl.org/dc/elements/1.1/" xmlns:content="http://purl.org/rss/1.0/modules/content/">
  <channel>
    <title>Example News</title>
    <item>
      <title><![CDATA[First <em>post</em>]]></title>
      <link>https://example.com/posts/1</link>
      <guid isPermaLink="false">post-1</guid>
      <description><![CDATA[<p>Hello <strong>world</strong></p>]]></description>
      <dc:creator>Jane Doe</dc:creator>
      <pubDate>Wed, 02 Oct 2002 13:00:00 +0200</pubDate>
    </item>
    <item>
      <title>Second &amp; post</title>
      <link>https://example.com/posts/2</link>
      <guid>https://example.com/posts/2</guid>
      <description>Plain &lt;b&gt;bold&lt;/b&gt; text</description>
      <author>john@example.com (John)</author>
      <pubDate>Tue, 01 Oct 2002 08:00:00 EST</pubDate>
    </item>
    <item>
      <title>Only guid link</title>
      <guid>https://example.com/posts/3</guid>
      <pubDate>not a date</pubDate>
    </item>
    <item>
      <title>No link at all</title>
      <guid isPermaLink="false">no-link</guid>
    </item>
  </channel>
</rss>''';

const String rdfFeed = r'''<?xml version="1.0"?>
<rdf:RDF xmlns:rdf="http://www.w3.org/1999/02/22-rdf-syntax-ns#" xmlns="http://purl.org/rss/1.0/" xmlns:dc="http://purl.org/dc/elements/1.1/">
  <channel rdf:about="https://example.org/">
    <title>RDF Feed</title>
    <link>https://example.org/</link>
    <description>RDF description</description>
  </channel>
  <item rdf:about="https://example.org/a">
    <title>RDF Item</title>
    <link>https://example.org/a</link>
    <dc:date>2026-03-04T05:06:07Z</dc:date>
    <dc:creator>RDF Author</dc:creator>
    <description>RDF &lt;i&gt;summary&lt;/i&gt;</description>
  </item>
</rdf:RDF>''';

const String customFeed = r'''<?xml version="1.0"?>
<rss version="2.0">
  <channel>
    <title>Example News</title>
    <item>
      <guid>custom-1</guid>
      <title>Custom post</title>
      <link>https://example.com/custom/1</link>
      <description>A custom post</description>
      <pubDate>Mon, 05 Jan 2026 12:00:00 GMT</pubDate>
    </item>
  </channel>
</rss>''';

const String untitledFeed =
    r'''<rss version="2.0"><channel><item><title>Post</title><link>https://example.net/post</link></item></channel></rss>''';

DateTime _fixedNow() => DateTime.utc(2026, 5, 6, 7, 8, 9);

http.Response _xmlResponse(String body) => http.Response(
  body,
  200,
  headers: {'content-type': 'application/xml; charset=utf-8'},
);

MockClient _mockFeeds(
  Map<String, http.Response Function()> routes, {
  List<Uri>? calls,
}) {
  return MockClient((request) async {
    calls?.add(request.url);
    final handler = routes[request.url.toString()];
    if (handler == null) return http.Response('not found', 404);
    return handler();
  });
}

void main() {
  group('parseFeedDate', () {
    test('parses ISO dates and HTTP dates', () {
      expect(
        parseFeedDate('2026-01-02T10:00:00+02:00'),
        DateTime.utc(2026, 1, 2, 8),
      );
      expect(
        parseFeedDate('Wed, 02 Oct 2002 13:00:00 GMT'),
        DateTime.utc(2002, 10, 2, 13),
      );
    });

    test('parses RFC 822 numeric offsets and named zones', () {
      expect(
        parseFeedDate('Wed, 02 Oct 2002 13:00:00 +0200'),
        DateTime.utc(2002, 10, 2, 11),
      );
      expect(
        parseFeedDate('Wed, 02 Oct 2002 13:00:00 +0530'),
        DateTime.utc(2002, 10, 2, 7, 30),
      );
      expect(
        parseFeedDate('Wed, 02 Oct 2002 13:00:00 -0400'),
        DateTime.utc(2002, 10, 2, 17),
      );
      expect(
        parseFeedDate('Tue, 01 Oct 2002 08:00:00 EST'),
        DateTime.utc(2002, 10, 1, 13),
      );
      expect(
        parseFeedDate('Tue, 01 Oct 2002 08:00:00 PST'),
        DateTime.utc(2002, 10, 1, 16),
      );
      expect(
        parseFeedDate('Tue, 01 Oct 2002 08:00:00 UTC'),
        DateTime.utc(2002, 10, 1, 8),
      );
      expect(
        parseFeedDate('02 Oct 02 13:00:00 +0000'),
        DateTime.utc(2002, 10, 2, 13),
      );
    });

    test('returns null for unsupported or invalid dates', () {
      expect(parseFeedDate(null), isNull);
      expect(parseFeedDate(''), isNull);
      expect(parseFeedDate('not a date'), isNull);
      expect(parseFeedDate('32 Jan 2026 10:00:00 GMT'), isNull);
      expect(parseFeedDate('30 Feb 2026 10:00:00 GMT'), isNull);
      expect(parseFeedDate('01 Jan 2026 10:00:00 XYZ'), isNull);
    });
  });

  group('SocialFeedParser', () {
    test('parses Atom with HTML cleanup, relative links and authors', () {
      final parsed = SocialFeedParser.parse(
        atomFeed,
        feedUrl: Uri.parse(
          'https://github.com/ImranR98/Obtainium/releases.atom',
        ),
        sourceId: 'default-github',
      );
      expect(parsed.feedTitle, 'Release notes from Obtainium');
      expect(parsed.entries, hasLength(2));
      final first = parsed.entries[0];
      expect(first.id, 'gh-2');
      expect(first.sourceId, 'default-github');
      expect(first.title, 'v1.2.0');
      expect(
        first.link,
        'https://github.com/ImranR98/Obtainium/releases/tag/v1.2.0',
      );
      expect(first.summary, 'Fix bugs & more');
      expect(first.author, 'ImranR98');
      expect(first.publishedAt, DateTime.utc(2026, 1, 2, 10));
      final second = parsed.entries[1];
      expect(second.title, 'v1.1.0 & fixes');
      expect(
        second.link,
        'https://github.com/ImranR98/Obtainium/releases/tag/v1.1.0',
      );
      expect(second.summary, 'Short summary');
      expect(second.author, isNull);
      expect(second.publishedAt, DateTime.utc(2026, 1, 1, 9, 30));
    });

    test('parses RSS 2.0 with CDATA, namespaces and dates', () {
      final parsed = SocialFeedParser.parse(
        rssFeed,
        feedUrl: Uri.parse('https://example.com/feed.xml'),
        sourceId: 'custom-1',
      );
      expect(parsed.feedTitle, 'Example News');
      expect(parsed.entries, hasLength(3));
      final first = parsed.entries[0];
      expect(first.id, 'post-1');
      expect(first.title, 'First post');
      expect(first.link, 'https://example.com/posts/1');
      expect(first.summary, 'Hello world');
      expect(first.author, 'Jane Doe');
      expect(first.publishedAt, DateTime.utc(2002, 10, 2, 11));
      final second = parsed.entries[1];
      expect(second.id, 'https://example.com/posts/2');
      expect(second.title, 'Second & post');
      expect(second.summary, 'Plain bold text');
      expect(second.author, 'john@example.com (John)');
      expect(second.publishedAt, DateTime.utc(2002, 10, 1, 13));
      final third = parsed.entries[2];
      expect(third.link, 'https://example.com/posts/3');
      expect(third.publishedAt, isNull);
    });

    test('parses RDF feeds', () {
      final parsed = SocialFeedParser.parse(
        rdfFeed,
        feedUrl: Uri.parse('https://example.org/feed.rdf'),
        sourceId: 'custom-1',
      );
      expect(parsed.feedTitle, 'RDF Feed');
      expect(parsed.entries, hasLength(1));
      final entry = parsed.entries.single;
      expect(entry.title, 'RDF Item');
      expect(entry.link, 'https://example.org/a');
      expect(entry.summary, 'RDF summary');
      expect(entry.author, 'RDF Author');
      expect(entry.publishedAt, DateTime.utc(2026, 3, 4, 5, 6, 7));
    });

    test('enforces entry limits and makes duplicate ids unique', () {
      final parsed = SocialFeedParser.parse(
        atomFeed,
        feedUrl: Uri.parse(
          'https://github.com/ImranR98/Obtainium/releases.atom',
        ),
        sourceId: 's',
        maxEntries: 1,
      );
      expect(parsed.entries, hasLength(1));
      const duplicateIds = '''<rss version="2.0"><channel>
        <item><guid>same</guid><title>One</title><link>https://example.com/1</link></item>
        <item><guid>same</guid><title>Two</title><link>https://example.com/2</link></item>
      </channel></rss>''';
      final deduped = SocialFeedParser.parse(
        duplicateIds,
        feedUrl: Uri.parse('https://example.com/feed.xml'),
        sourceId: 's',
      );
      expect(deduped.entries.map((entry) => entry.id), ['same', 'same-2']);
    });

    test('handles empty valid feeds and truncates long fields', () {
      const emptyAtom =
          '''<feed xmlns="http://www.w3.org/2005/Atom"><title>Empty</title></feed>''';
      final empty = SocialFeedParser.parse(
        emptyAtom,
        feedUrl: Uri.parse('https://example.com/atom'),
        sourceId: 's',
      );
      expect(empty.feedTitle, 'Empty');
      expect(empty.entries, isEmpty);
      final truncated = SocialFeedParser.parse(
        rssFeed,
        feedUrl: Uri.parse('https://example.com/feed.xml'),
        sourceId: 's',
        maxSummary: 10,
      );
      expect(truncated.entries.first.summary!.runes.length, 10);
      expect(truncated.entries.first.summary!.endsWith('…'), isTrue);
    });

    test('rejects empty, malformed and unsupported documents', () {
      final url = Uri.parse('https://example.com/feed');
      expect(
        () => SocialFeedParser.parse('', feedUrl: url, sourceId: 's'),
        throwsA(
          isA<SocialFeedException>().having(
            (e) => e.kind,
            'kind',
            SocialFeedErrorKind.empty,
          ),
        ),
      );
      expect(
        () => SocialFeedParser.parse(
          '<feed><entry>',
          feedUrl: url,
          sourceId: 's',
        ),
        throwsA(
          isA<SocialFeedException>().having(
            (e) => e.kind,
            'kind',
            SocialFeedErrorKind.invalidFormat,
          ),
        ),
      );
      expect(
        () => SocialFeedParser.parse(
          '<html><body>hi</body></html>',
          feedUrl: url,
          sourceId: 's',
        ),
        throwsA(
          isA<SocialFeedException>().having(
            (e) => e.kind,
            'kind',
            SocialFeedErrorKind.invalidFormat,
          ),
        ),
      );
      expect(
        () => SocialFeedParser.parse(
          '<rss version="2.0"></rss>',
          feedUrl: url,
          sourceId: 's',
        ),
        throwsA(
          isA<SocialFeedException>().having(
            (e) => e.kind,
            'kind',
            SocialFeedErrorKind.invalidFormat,
          ),
        ),
      );
    });
  });

  group('URL and text helpers', () {
    test('normalizes valid feed URLs', () {
      expect(
        normalizeSocialFeedUrl('  HTTPS://EXAMPLE.com/Feed.xml#frag  '),
        'https://example.com/Feed.xml',
      );
      expect(
        normalizeSocialFeedUrl('http://example.com:8080/rss?x=1'),
        'http://example.com:8080/rss?x=1',
      );
    });

    test('rejects invalid feed URLs', () {
      for (final value in [
        '',
        'not a url',
        'ftp://example.com/feed',
        'file:///etc/passwd',
        'https:///feed.xml',
        'https://example.com/feed file.xml',
        'https://user:pass@example.com/feed',
      ]) {
        expect(
          () => normalizeSocialFeedUrl(value),
          throwsA(
            isA<SocialFeedException>().having(
              (e) => e.kind,
              'kind',
              SocialFeedErrorKind.invalidUrl,
            ),
          ),
          reason: value,
        );
      }
    });

    test('truncates text without splitting runes', () {
      expect(truncateSocialText('short', 10), 'short');
      expect(truncateSocialText('😀😀😀', 2), '😀…');
      expect(truncateSocialText('abcdef', 4), 'abc…');
    });
  });

  group('SocialFeedService', () {
    test('fetches and parses a feed with request headers', () async {
      final calls = <Uri>[];
      final requests = <http.Request>[];
      final client = MockClient((request) async {
        calls.add(request.url);
        requests.add(request);
        return _xmlResponse(atomFeed);
      });
      final service = SocialFeedService(client: client, clock: _fixedNow);
      addTearDown(service.close);
      const source = SocialFeedSource(
        id: 'default-github',
        title: '',
        url: socialDefaultGitHubFeedUrl,
        kind: SocialFeedKind.github,
        isDefault: true,
      );
      final result = await service.fetchSource(source);
      expect(calls, [Uri.parse(socialDefaultGitHubFeedUrl)]);
      expect(requests.single.headers['User-Agent'], socialFeedUserAgent);
      expect(
        requests.single.headers['Accept'],
        contains('application/atom+xml'),
      );
      expect(result.ok, isTrue);
      expect(result.feedTitle, 'Release notes from Obtainium');
      expect(result.entries, hasLength(2));
      expect(result.fetchedAt, _fixedNow());
    });

    test('decodes latin1 and UTF-8 BOM responses', () async {
      const latin1Body =
          '<?xml version="1.0" encoding="ISO-8859-1"?>'
          '<rss version="2.0"><channel><title>Caf\xE9</title>'
          '<item><title>Cr\xE8me</title>'
          '<link>https://example.com/1</link></item></channel></rss>';
      final client = MockClient((request) async {
        if (request.url.path == '/latin1') {
          return http.Response.bytes(
            latin1.encode(latin1Body),
            200,
            headers: {'content-type': 'application/rss+xml'},
          );
        }
        return http.Response.bytes(
          [0xEF, 0xBB, 0xBF, ...utf8.encode(atomFeed)],
          200,
          headers: {'content-type': 'application/atom+xml'},
        );
      });
      final service = SocialFeedService(client: client);
      addTearDown(service.close);
      final latin = await service.fetchSource(
        const SocialFeedSource(
          id: 'latin',
          title: 'Latin',
          url: 'https://example.com/latin1',
          kind: SocialFeedKind.custom,
        ),
      );
      expect(latin.feedTitle, 'Café');
      expect(latin.entries.single.title, 'Crème');
      final bom = await service.fetchSource(
        const SocialFeedSource(
          id: 'bom',
          title: 'BOM',
          url: 'https://example.com/bom',
          kind: SocialFeedKind.custom,
        ),
      );
      expect(bom.feedTitle, 'Release notes from Obtainium');
    });

    test('maps timeouts, network failures and HTTP errors', () async {
      final timeoutService = SocialFeedService(
        client: MockClient((request) async {
          await Future<void>.delayed(const Duration(milliseconds: 200));
          return _xmlResponse(atomFeed);
        }),
        timeout: const Duration(milliseconds: 20),
      );
      addTearDown(timeoutService.close);
      const source = SocialFeedSource(
        id: 's',
        title: 'Feed',
        url: 'https://example.com/feed',
        kind: SocialFeedKind.custom,
      );
      await expectLater(
        timeoutService.fetchSource(source),
        throwsA(
          isA<SocialFeedException>().having(
            (e) => e.kind,
            'kind',
            SocialFeedErrorKind.timeout,
          ),
        ),
      );
      final networkService = SocialFeedService(
        client: MockClient((request) async {
          throw http.ClientException('offline');
        }),
      );
      addTearDown(networkService.close);
      await expectLater(
        networkService.fetchSource(source),
        throwsA(
          isA<SocialFeedException>().having(
            (e) => e.kind,
            'kind',
            SocialFeedErrorKind.network,
          ),
        ),
      );
      final httpService = SocialFeedService(
        client: MockClient((request) async => http.Response('nope', 503)),
      );
      addTearDown(httpService.close);
      await expectLater(
        httpService.fetchSource(source),
        throwsA(
          isA<SocialFeedException>()
              .having((e) => e.kind, 'kind', SocialFeedErrorKind.httpStatus)
              .having((e) => e.statusCode, 'statusCode', 503),
        ),
      );
    });

    test('enforces the response size cap and maps bad payloads', () async {
      final sizeService = SocialFeedService(
        client: MockClient((request) async => _xmlResponse(atomFeed)),
        maxBytes: 50,
      );
      addTearDown(sizeService.close);
      const source = SocialFeedSource(
        id: 's',
        title: 'Feed',
        url: 'https://example.com/feed',
        kind: SocialFeedKind.custom,
      );
      await expectLater(
        sizeService.fetchSource(source),
        throwsA(
          isA<SocialFeedException>().having(
            (e) => e.kind,
            'kind',
            SocialFeedErrorKind.tooLarge,
          ),
        ),
      );
      final invalidService = SocialFeedService(
        client: MockClient(
          (request) async => http.Response('<html></html>', 200),
        ),
      );
      addTearDown(invalidService.close);
      await expectLater(
        invalidService.fetchSource(source),
        throwsA(
          isA<SocialFeedException>().having(
            (e) => e.kind,
            'kind',
            SocialFeedErrorKind.invalidFormat,
          ),
        ),
      );
      final emptyService = SocialFeedService(
        client: MockClient((request) async => http.Response('', 200)),
      );
      addTearDown(emptyService.close);
      await expectLater(
        emptyService.fetchSource(source),
        throwsA(
          isA<SocialFeedException>().having(
            (e) => e.kind,
            'kind',
            SocialFeedErrorKind.empty,
          ),
        ),
      );
    });

    test('fetchAll isolates failures per feed', () async {
      final calls = <Uri>[];
      final client = _mockFeeds({
        'https://example.com/good.xml': () => _xmlResponse(atomFeed),
        'https://example.com/bad.xml': () => http.Response('fail', 500),
      }, calls: calls);
      final service = SocialFeedService(client: client, clock: _fixedNow);
      addTearDown(service.close);
      const sources = [
        SocialFeedSource(
          id: 'good',
          title: 'Good',
          url: 'https://example.com/good.xml',
          kind: SocialFeedKind.custom,
        ),
        SocialFeedSource(
          id: 'bad',
          title: 'Bad',
          url: 'https://example.com/bad.xml',
          kind: SocialFeedKind.custom,
        ),
      ];
      final results = await service.fetchAll(sources);
      expect(calls, hasLength(2));
      expect(results, hasLength(2));
      final good = results.firstWhere((result) => result.source.id == 'good');
      final bad = results.firstWhere((result) => result.source.id == 'bad');
      expect(good.ok, isTrue);
      expect(good.entries, hasLength(2));
      expect(bad.ok, isFalse);
      expect(bad.error!.kind, SocialFeedErrorKind.httpStatus);
      expect(bad.error!.statusCode, 500);
    });
  });

  group('SocialFeedStore and models', () {
    late Directory temp;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('nexus_social_store_');
    });

    tearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    test('missing file loads default feeds and empty entries', () async {
      final state = await SocialFeedStore(temp).load();
      expect(state.sources.map((source) => source.id), [
        socialDefaultGitHubFeedId,
        socialDefaultGitLabFeedId,
      ]);
      expect(state.sources.every((source) => source.isDefault), isTrue);
      expect(state.entries, isEmpty);
      expect(state.lastUpdated, isNull);
    });

    test('saves and reloads feeds, entries and timestamp', () async {
      final store = SocialFeedStore(temp);
      const custom = SocialFeedSource(
        id: 'custom-1',
        title: 'My Feed',
        url: 'https://example.com/feed.xml',
        kind: SocialFeedKind.custom,
      );
      final state = SocialFeedState(
        sources: [...defaultSocialFeedSources(), custom],
        entries: const [
          SocialFeedEntry(
            id: 'entry-1',
            sourceId: 'custom-1',
            title: 'Post',
            link: 'https://example.com/post-1',
            summary: 'Summary',
            author: 'Author',
          ),
        ],
        lastUpdated: DateTime.utc(2026, 1, 2, 3, 4, 5),
      );
      await store.save(state);
      final loaded = await SocialFeedStore(temp).load();
      expect(loaded.sources, hasLength(3));
      expect(loaded.sources.last.title, 'My Feed');
      expect(loaded.entries, hasLength(1));
      expect(loaded.entries.single.title, 'Post');
      expect(loaded.entries.single.summary, 'Summary');
      expect(loaded.entries.single.author, 'Author');
      expect(loaded.lastUpdated, DateTime.utc(2026, 1, 2, 3, 4, 5));
    });

    test('corrupt files fall back to defaults', () async {
      final file = File(
        '${temp.path}${Platform.pathSeparator}nexus_social_feeds.json',
      );
      await file.writeAsString('not json');
      final corrupt = await SocialFeedStore(temp).load();
      expect(corrupt.sources, hasLength(2));
      await file.writeAsString('{"version":1,"feeds":"bad"}');
      final wrongShape = await SocialFeedStore(temp).load();
      expect(wrongShape.sources, hasLength(2));
    });

    test('persists an intentionally empty feed list', () async {
      final store = SocialFeedStore(temp);
      await store.save(
        const SocialFeedState(sources: [], entries: [], lastUpdated: null),
      );
      final loaded = await SocialFeedStore(temp).load();
      expect(loaded.sources, isEmpty);
      expect(loaded.entries, isEmpty);
    });

    test('drops invalid or duplicate stored entries', () {
      final state = SocialFeedState.fromJson({
        'version': 1,
        'feeds': [
          {
            'id': 'custom-1',
            'title': 'My Feed',
            'url': 'https://example.com/feed.xml',
            'kind': 'custom',
            'isDefault': false,
          },
          {
            'id': 'custom-2',
            'title': 'Duplicate URL',
            'url': 'https://example.com/feed.xml',
            'kind': 'custom',
            'isDefault': false,
          },
          {
            'id': 'bad-url',
            'title': 'Bad URL',
            'url': 'ftp://example.com/feed',
            'kind': 'custom',
            'isDefault': false,
          },
          {
            'id': 'no-title',
            'title': '',
            'url': 'https://example.org/feed.xml',
            'kind': 'custom',
            'isDefault': false,
          },
        ],
        'entries': [
          {
            'id': 'ok',
            'sourceId': 'custom-1',
            'title': 'Good entry',
            'link': 'https://example.com/post',
          },
          {
            'id': 'ok',
            'sourceId': 'custom-1',
            'title': 'Duplicate entry',
            'link': 'https://example.com/post-2',
          },
          {
            'id': 'unknown',
            'sourceId': 'missing',
            'title': 'Unknown feed',
            'link': 'https://example.com/post-3',
          },
          {
            'id': 'bad-link',
            'sourceId': 'custom-1',
            'title': 'Bad link',
            'link': 'javascript:alert(1)',
          },
        ],
      });
      expect(state.sources.map((source) => source.id), ['custom-1']);
      expect(state.entries.map((entry) => entry.id), ['ok']);
    });

    test('sorts dated entries newest first and undated entries last', () {
      final entries = [
        const SocialFeedEntry(
          id: 'undated',
          sourceId: 's',
          title: 'Undated',
          link: 'https://example.com/3',
        ),
        SocialFeedEntry(
          id: 'old',
          sourceId: 's',
          title: 'Old',
          link: 'https://example.com/1',
          publishedAt: DateTime.utc(2025),
        ),
        SocialFeedEntry(
          id: 'new',
          sourceId: 's',
          title: 'New',
          link: 'https://example.com/2',
          publishedAt: DateTime.utc(2026),
        ),
      ];
      final sorted = sortAndLimitSocialFeedEntries(entries);
      expect(sorted.map((entry) => entry.id), ['new', 'old', 'undated']);
    });
  });

  group('SocialFeedController', () {
    late Directory temp;
    late SocialFeedStore store;

    setUp(() {
      temp = Directory.systemTemp.createTempSync('nexus_social_controller_');
      store = SocialFeedStore(temp);
    });

    tearDown(() {
      if (temp.existsSync()) temp.deleteSync(recursive: true);
    });

    test(
      'initializes defaults, fetches both feeds and sorts entries',
      () async {
        final calls = <Uri>[];
        final service = SocialFeedService(
          client: _mockFeeds({
            socialDefaultGitHubFeedUrl: () => _xmlResponse(atomFeed),
            socialDefaultGitLabFeedUrl: () => _xmlResponse(rssFeed),
          }, calls: calls),
          clock: _fixedNow,
        );
        addTearDown(service.close);
        final controller = SocialFeedController(
          store: store,
          service: service,
          clock: _fixedNow,
        );
        addTearDown(controller.dispose);
        await controller.initialize();
        expect(calls.toSet(), {
          Uri.parse(socialDefaultGitHubFeedUrl),
          Uri.parse(socialDefaultGitLabFeedUrl),
        });
        expect(controller.sources, hasLength(2));
        expect(controller.errors, isEmpty);
        expect(controller.entries, hasLength(5));
        expect(controller.entries.map((entry) => entry.sourceId), [
          'default-github',
          'default-github',
          'default-gitlab',
          'default-gitlab',
          'default-gitlab',
        ]);
        expect(controller.lastUpdated, _fixedNow());
        final reloaded = await store.load();
        expect(reloaded.entries, hasLength(5));
        expect(reloaded.lastUpdated, _fixedNow());
      },
    );

    test('isolates failures and keeps cached entries on refresh', () async {
      var now = DateTime.utc(2026, 5, 6, 7);
      var gitHubFails = false;
      var allFail = false;
      final service = SocialFeedService(
        client: _mockFeeds({
          socialDefaultGitHubFeedUrl: () => gitHubFails || allFail
              ? http.Response('server error', 500)
              : _xmlResponse(atomFeed),
          socialDefaultGitLabFeedUrl: () => allFail
              ? http.Response('server error', 500)
              : _xmlResponse(rssFeed),
        }),
        clock: () => now,
      );
      addTearDown(service.close);
      final controller = SocialFeedController(
        store: store,
        service: service,
        clock: () => now,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(controller.entries, hasLength(5));

      gitHubFails = true;
      now = DateTime.utc(2026, 5, 6, 8);
      await controller.refresh();
      expect(controller.errors.keys, ['default-github']);
      expect(
        controller.errors['default-github']!.kind,
        SocialFeedErrorKind.httpStatus,
      );
      expect(controller.entries, hasLength(5));
      expect(
        controller.entries.where((entry) => entry.sourceId == 'default-github'),
        hasLength(2),
      );
      expect(controller.lastUpdated, now);

      allFail = true;
      now = DateTime.utc(2026, 5, 6, 9);
      await controller.refresh();
      expect(controller.errors, hasLength(2));
      expect(controller.entries, hasLength(5));
      expect(controller.lastUpdated, DateTime.utc(2026, 5, 6, 8));

      gitHubFails = false;
      allFail = false;
      now = DateTime.utc(2026, 5, 6, 10);
      await controller.refresh();
      expect(controller.errors, isEmpty);
      expect(controller.lastUpdated, now);
    });

    test('loads cached entries when offline after restart', () async {
      final goodService = SocialFeedService(
        client: _mockFeeds({
          socialDefaultGitHubFeedUrl: () => _xmlResponse(atomFeed),
          socialDefaultGitLabFeedUrl: () => _xmlResponse(rssFeed),
        }),
        clock: _fixedNow,
      );
      addTearDown(goodService.close);
      final first = SocialFeedController(
        store: store,
        service: goodService,
        clock: _fixedNow,
      );
      await first.initialize();
      first.dispose();

      final offlineService = SocialFeedService(
        client: _mockFeeds({
          socialDefaultGitHubFeedUrl: () => http.Response('fail', 503),
          socialDefaultGitLabFeedUrl: () => http.Response('fail', 503),
        }),
        clock: _fixedNow,
      );
      addTearDown(offlineService.close);
      final second = SocialFeedController(
        store: store,
        service: offlineService,
        clock: _fixedNow,
      );
      addTearDown(second.dispose);
      await second.initialize();
      expect(second.sources, hasLength(2));
      expect(second.entries, hasLength(5));
      expect(second.errors, hasLength(2));
      expect(second.lastUpdated, _fixedNow());
    });

    test('adds, deduplicates and removes custom feeds', () async {
      final calls = <Uri>[];
      final service = SocialFeedService(
        client: _mockFeeds({
          socialDefaultGitHubFeedUrl: () => _xmlResponse(atomFeed),
          socialDefaultGitLabFeedUrl: () => _xmlResponse(rssFeed),
          'https://example.com/custom.xml': () => _xmlResponse(customFeed),
          'https://example.com/custom.xml?fresh=1': () =>
              _xmlResponse(customFeed),
          'https://example.org/untitled.xml': () => _xmlResponse(untitledFeed),
        }, calls: calls),
        clock: _fixedNow,
      );
      addTearDown(service.close);
      final controller = SocialFeedController(
        store: store,
        service: service,
        clock: _fixedNow,
      );
      addTearDown(controller.dispose);
      await controller.initialize();

      await expectLater(
        controller.addFeed(url: 'ftp://example.com/feed'),
        throwsA(
          isA<SocialFeedException>().having(
            (e) => e.kind,
            'kind',
            SocialFeedErrorKind.invalidUrl,
          ),
        ),
      );

      final added = await controller.addFeed(
        url: ' HTTPS://EXAMPLE.com/custom.xml#frag ',
      );
      expect(added.title, 'Example News');
      expect(added.url, 'https://example.com/custom.xml');
      expect(added.kind, SocialFeedKind.custom);
      expect(added.isDefault, isFalse);
      expect(controller.sources, hasLength(3));
      expect(controller.entries, hasLength(6));
      expect(
        controller.entries.any(
          (entry) => entry.sourceId == added.id && entry.title == 'Custom post',
        ),
        isTrue,
      );
      expect(calls.where((uri) => uri.path == '/custom.xml'), hasLength(1));

      await expectLater(
        controller.addFeed(url: 'https://example.com/custom.xml#other'),
        throwsA(
          isA<SocialFeedException>().having(
            (e) => e.kind,
            'kind',
            SocialFeedErrorKind.duplicate,
          ),
        ),
      );
      expect(calls.where((uri) => uri.path == '/custom.xml'), hasLength(1));

      final named = await controller.addFeed(
        url: 'https://example.org/untitled.xml',
        title: '  My Named Feed  ',
      );
      expect(named.title, 'My Named Feed');
      final fresh = await controller.addFeed(
        url: 'https://example.com/custom.xml?fresh=1',
      );
      expect(fresh.title, 'Example News');
      expect(fresh.url, 'https://example.com/custom.xml?fresh=1');
      expect(fresh.kind, SocialFeedKind.custom);
      expect(controller.sources, hasLength(5));

      final persisted = await store.load();
      expect(
        persisted.sources.map((source) => source.url),
        contains(added.url),
      );

      await controller.removeFeed(added.id);
      expect(controller.sources, hasLength(4));
      expect(
        controller.entries.any((entry) => entry.sourceId == added.id),
        isFalse,
      );
      await controller.removeFeed('missing-id');
      expect(controller.sources, hasLength(4));
    });

    test('fails add without saving when the feed is unreachable', () async {
      final service = SocialFeedService(
        client: _mockFeeds({
          socialDefaultGitHubFeedUrl: () => _xmlResponse(atomFeed),
          socialDefaultGitLabFeedUrl: () => _xmlResponse(rssFeed),
          'https://example.com/broken.xml': () => http.Response('bad', 502),
        }),
        clock: _fixedNow,
      );
      addTearDown(service.close);
      final controller = SocialFeedController(
        store: store,
        service: service,
        clock: _fixedNow,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await expectLater(
        controller.addFeed(url: 'https://example.com/broken.xml'),
        throwsA(
          isA<SocialFeedException>()
              .having((e) => e.kind, 'kind', SocialFeedErrorKind.httpStatus)
              .having((e) => e.statusCode, 'statusCode', 502),
        ),
      );
      expect(controller.sources, hasLength(2));
      expect((await store.load()).sources, hasLength(2));
    });

    test('restores removed default feeds and avoids URL duplicates', () async {
      final calls = <Uri>[];
      final service = SocialFeedService(
        client: _mockFeeds({
          socialDefaultGitHubFeedUrl: () => _xmlResponse(atomFeed),
          socialDefaultGitLabFeedUrl: () => _xmlResponse(rssFeed),
        }, calls: calls),
        clock: _fixedNow,
      );
      addTearDown(service.close);
      final controller = SocialFeedController(
        store: store,
        service: service,
        clock: _fixedNow,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.removeFeed(socialDefaultGitHubFeedId);
      await controller.removeFeed(socialDefaultGitLabFeedId);
      expect(controller.sources, isEmpty);
      expect(controller.entries, isEmpty);

      final restored = await controller.restoreDefaultFeeds();
      expect(restored, 2);
      expect(controller.sources.map((source) => source.id), [
        socialDefaultGitHubFeedId,
        socialDefaultGitLabFeedId,
      ]);
      expect(controller.entries, hasLength(5));
      expect(await controller.restoreDefaultFeeds(), 0);

      await controller.removeFeed(socialDefaultGitHubFeedId);
      final custom = await controller.addFeed(
        url: socialDefaultGitHubFeedUrl,
        title: 'Custom GitHub feed',
      );
      expect(custom.isDefault, isFalse);
      final restoredAgain = await controller.restoreDefaultFeeds();
      expect(restoredAgain, 0);
      expect(
        controller.sources.where(
          (source) => source.url == socialDefaultGitHubFeedUrl,
        ),
        hasLength(1),
      );
    });

    test('refreshes with a custom feed title fallback to the host', () async {
      final service = SocialFeedService(
        client: _mockFeeds({
          socialDefaultGitHubFeedUrl: () => _xmlResponse(atomFeed),
          socialDefaultGitLabFeedUrl: () => _xmlResponse(rssFeed),
          'https://example.org/untitled.xml': () => _xmlResponse(untitledFeed),
        }),
        clock: _fixedNow,
      );
      addTearDown(service.close);
      final controller = SocialFeedController(
        store: store,
        service: service,
        clock: _fixedNow,
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      final source = await controller.addFeed(
        url: 'https://example.org/untitled.xml',
      );
      expect(source.title, 'example.org');
      expect(source.kind, SocialFeedKind.custom);
      expect(
        controller.entries.any((entry) => entry.sourceId == source.id),
        isTrue,
      );
    });
  });
}

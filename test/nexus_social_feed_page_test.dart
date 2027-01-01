import 'dart:convert';
import 'dart:io';

// ignore: implementation_imports
import 'package:easy_localization/src/localization.dart';
// ignore: implementation_imports
import 'package:easy_localization/src/translations.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/nexus/social/social_feed_models.dart';
import 'package:obtainium/nexus/social/social_feed_page.dart';
import 'package:obtainium/nexus/social/social_feed_parser.dart';
import 'package:obtainium/nexus/social/social_feed_service.dart';
import 'package:obtainium/nexus/social/social_feed_store.dart';

const String _atomFeed = r'''<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>Obtainium releases</title>
  <entry>
    <id>gh-2</id>
    <updated>2026-01-02T10:00:00Z</updated>
    <link rel="alternate" href="https://github.com/ImranR98/Obtainium/releases/tag/v2.0.0"/>
    <title>Obtainium v2.0.0</title>
    <summary>Newest release</summary>
    <author><name>ImranR98</name></author>
  </entry>
  <entry>
    <id>gh-1</id>
    <updated>2026-01-01T10:00:00Z</updated>
    <link rel="alternate" href="https://github.com/ImranR98/Obtainium/releases/tag/v1.9.0"/>
    <title>Obtainium v1.9.0</title>
  </entry>
</feed>''';

const String _gitLabFeed = r'''<?xml version="1.0" encoding="UTF-8"?>
<feed xmlns="http://www.w3.org/2005/Atom">
  <title>GitLab tags</title>
  <entry>
    <id>gl-1</id>
    <updated>2025-01-01T09:00:00Z</updated>
    <link rel="alternate" href="https://gitlab.com/gitlab-org/gitlab/-/releases/v18.0"/>
    <title>GitLab 18.0</title>
    <content type="html">&lt;p&gt;GitLab release notes&lt;/p&gt;</content>
  </entry>
</feed>''';

const String _customFeed = r'''<?xml version="1.0"?>
<rss version="2.0">
  <channel>
    <title>Example News</title>
    <item>
      <guid>custom-1</guid>
      <title>Custom story</title>
      <link>https://example.com/story/1</link>
      <description>A custom post</description>
      <pubDate>Sat, 03 Jan 2026 08:00:00 GMT</pubDate>
    </item>
  </channel>
</rss>''';

DateTime _fixedNow() => DateTime.utc(2026, 5, 6, 7, 8, 9);

class _MemorySocialFeedStore extends SocialFeedStore {
  _MemorySocialFeedStore() : super(Directory.systemTemp);

  SocialFeedState state = SocialFeedState.defaults();

  @override
  Future<SocialFeedState> load() async => state;

  @override
  Future<void> save(SocialFeedState next) async {
    state = next;
  }
}

typedef _FeedHandler =
    Future<SocialFeedFetchResult> Function(SocialFeedSource source);

class _FakeSocialFeedService extends SocialFeedService {
  _FakeSocialFeedService(this.handler) : super(clock: _fixedNow);

  final _FeedHandler handler;

  @override
  Future<SocialFeedFetchResult> fetchSource(SocialFeedSource source) {
    return handler(source);
  }

  @override
  Future<List<SocialFeedFetchResult>> fetchAll(
    Iterable<SocialFeedSource> sources,
  ) async {
    final results = <SocialFeedFetchResult>[];
    for (final source in sources) {
      try {
        results.add(await handler(source));
      } on SocialFeedException catch (e) {
        results.add(
          SocialFeedFetchResult(
            source: source,
            fetchedAt: _fixedNow(),
            error: e,
          ),
        );
      }
    }
    return results;
  }
}

SocialFeedFetchResult _resultFor(SocialFeedSource source, String body) {
  final parsed = SocialFeedParser.parse(
    body,
    feedUrl: Uri.parse(source.url),
    sourceId: source.id,
  );
  return SocialFeedFetchResult(
    source: source,
    feedTitle: parsed.feedTitle,
    entries: parsed.entries,
    fetchedAt: _fixedNow(),
  );
}

void main() {
  final translations =
      jsonDecode(File('assets/translations/en.json').readAsStringSync())
          as Map<String, dynamic>;

  setUpAll(() {
    Localization.load(
      const Locale('en'),
      translations: Translations(translations),
    );
  });

  Future<void> pumpPage(
    WidgetTester tester, {
    required SocialFeedStore store,
    required SocialFeedService service,
    SocialOpenUrl? openUrl,
    VoidCallback? onBack,
  }) async {
    tester.view.physicalSize = const Size(1000, 3600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: SocialFeedPage(
          store: store,
          service: service,
          clock: _fixedNow,
          openUrl: openUrl ?? (url) async => true,
          onBack: onBack,
        ),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('shows default feeds, latest posts and opens a post', (
    tester,
  ) async {
    final store = _MemorySocialFeedStore();
    final calls = <Uri>[];
    final service = _FakeSocialFeedService((source) async {
      calls.add(Uri.parse(source.url));
      if (source.url == socialDefaultGitHubFeedUrl) {
        return _resultFor(source, _atomFeed);
      }
      if (source.url == socialDefaultGitLabFeedUrl) {
        return _resultFor(source, _gitLabFeed);
      }
      throw const SocialFeedException(
        SocialFeedErrorKind.httpStatus,
        'not found',
        statusCode: 404,
      );
    });
    final opened = <Uri>[];
    await pumpPage(
      tester,
      store: store,
      service: service,
      openUrl: (url) async {
        opened.add(url);
        return true;
      },
    );

    expect(calls.toSet(), {
      Uri.parse(socialDefaultGitHubFeedUrl),
      Uri.parse(socialDefaultGitLabFeedUrl),
    });
    expect(find.text('GitHub latest releases'), findsWidgets);
    expect(find.text('GitLab latest releases'), findsWidgets);
    expect(find.text('Obtainium v2.0.0'), findsOneWidget);
    expect(find.text('Obtainium v1.9.0'), findsOneWidget);
    expect(find.text('GitLab 18.0'), findsOneWidget);
    expect(find.textContaining('Last updated:'), findsOneWidget);
    expect(find.byKey(const ValueKey('socialErrorBanner')), findsNothing);

    final newest = tester.getTopLeft(find.text('Obtainium v2.0.0')).dy;
    final older = tester.getTopLeft(find.text('Obtainium v1.9.0')).dy;
    final gitLab = tester.getTopLeft(find.text('GitLab 18.0')).dy;
    expect(newest, lessThan(older));
    expect(older, lessThan(gitLab));

    final openButton = find.byKey(
      const ValueKey('socialOpen-default-github-gh-2'),
    );
    await tester.ensureVisible(openButton);
    await tester.tap(openButton);
    await tester.pump();
    expect(opened, [
      Uri.parse('https://github.com/ImranR98/Obtainium/releases/tag/v2.0.0'),
    ]);
  });

  testWidgets('adds a custom RSS feed and rejects invalid or duplicate URLs', (
    tester,
  ) async {
    final store = _MemorySocialFeedStore();
    final calls = <Uri>[];
    final service = _FakeSocialFeedService((source) async {
      calls.add(Uri.parse(source.url));
      if (source.url == socialDefaultGitHubFeedUrl) {
        return _resultFor(source, _atomFeed);
      }
      if (source.url == socialDefaultGitLabFeedUrl) {
        return _resultFor(source, _gitLabFeed);
      }
      if (source.url == 'https://example.com/custom.xml') {
        return _resultFor(source, _customFeed);
      }
      throw const SocialFeedException(
        SocialFeedErrorKind.httpStatus,
        'not found',
        statusCode: 404,
      );
    });
    await pumpPage(tester, store: store, service: service);

    await tester.tap(find.byKey(const ValueKey('socialAddFeedButton')));
    await tester.pumpAndSettle();
    expect(find.text('Add RSS feed'), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('socialFeedUrlField')),
      'ftp://example.com/feed',
    );
    await tester.tap(find.byKey(const ValueKey('socialAddFeedSubmit')));
    await tester.pump();
    expect(find.text('Enter a valid http or https feed URL.'), findsOneWidget);
    expect(find.byKey(const ValueKey('socialFeedUrlField')), findsOneWidget);

    await tester.enterText(
      find.byKey(const ValueKey('socialFeedUrlField')),
      ' https://EXAMPLE.com/custom.xml#frag ',
    );
    await tester.tap(find.byKey(const ValueKey('socialAddFeedSubmit')));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('socialFeedUrlField')), findsNothing);
    expect(find.text('Example News'), findsWidgets);
    expect(find.text('Custom story'), findsOneWidget);
    expect(calls.where((uri) => uri.path == '/custom.xml'), hasLength(1));
    final saved = await store.load();
    expect(
      saved.sources.any(
        (source) =>
            source.url == 'https://example.com/custom.xml' &&
            source.title == 'Example News',
      ),
      isTrue,
    );

    await tester.tap(find.byKey(const ValueKey('socialAddFeedButton')));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const ValueKey('socialFeedUrlField')),
      'HTTPS://GITHUB.COM/ImranR98/Obtainium/releases.atom',
    );
    await tester.tap(find.byKey(const ValueKey('socialAddFeedSubmit')));
    await tester.pump();
    expect(find.text('This feed is already in the list.'), findsOneWidget);
    expect(find.byKey(const ValueKey('socialFeedUrlField')), findsOneWidget);
    expect(
      calls.where((uri) => uri == Uri.parse(socialDefaultGitHubFeedUrl)),
      hasLength(1),
    );

    await tester.tap(find.text('Cancel'));
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('socialFeedUrlField')), findsNothing);
  });

  testWidgets('isolates feed errors, refreshes and reports open failures', (
    tester,
  ) async {
    final store = _MemorySocialFeedStore();
    var gitHubFails = true;
    final calls = <Uri>[];
    final service = _FakeSocialFeedService((source) async {
      calls.add(Uri.parse(source.url));
      if (source.url == socialDefaultGitHubFeedUrl) {
        if (gitHubFails) {
          throw const SocialFeedException(
            SocialFeedErrorKind.httpStatus,
            'server error',
            statusCode: 500,
          );
        }
        return _resultFor(source, _atomFeed);
      }
      if (source.url == socialDefaultGitLabFeedUrl) {
        return _resultFor(source, _gitLabFeed);
      }
      throw const SocialFeedException(
        SocialFeedErrorKind.httpStatus,
        'not found',
        statusCode: 404,
      );
    });
    await pumpPage(
      tester,
      store: store,
      service: service,
      openUrl: (url) async => false,
    );

    expect(find.byKey(const ValueKey('socialErrorBanner')), findsOneWidget);
    expect(
      find.textContaining('The feed server returned HTTP 500.'),
      findsOneWidget,
    );
    expect(find.text('GitLab 18.0'), findsOneWidget);
    expect(find.text('Obtainium v2.0.0'), findsNothing);

    gitHubFails = false;
    await tester.tap(find.byKey(const ValueKey('socialRefreshButton')));
    await tester.pumpAndSettle();
    expect(
      calls.where((uri) => uri == Uri.parse(socialDefaultGitHubFeedUrl)),
      hasLength(2),
    );
    expect(find.byKey(const ValueKey('socialErrorBanner')), findsNothing);
    expect(find.text('Obtainium v2.0.0'), findsOneWidget);

    final openButton = find.byKey(
      const ValueKey('socialOpen-default-gitlab-gl-1'),
    );
    await tester.ensureVisible(openButton);
    await tester.tap(openButton);
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(find.text('Could not open the link.'), findsOneWidget);
  });

  testWidgets('removes feeds, shows the empty state and restores defaults', (
    tester,
  ) async {
    final store = _MemorySocialFeedStore();
    final service = _FakeSocialFeedService((source) async {
      if (source.url == socialDefaultGitHubFeedUrl) {
        return _resultFor(source, _atomFeed);
      }
      if (source.url == socialDefaultGitLabFeedUrl) {
        return _resultFor(source, _gitLabFeed);
      }
      throw const SocialFeedException(
        SocialFeedErrorKind.httpStatus,
        'not found',
        statusCode: 404,
      );
    });
    await pumpPage(tester, store: store, service: service);

    await tester.tap(
      find.byKey(const ValueKey('socialRemoveFeed-default-github')),
    );
    await tester.pumpAndSettle();
    expect(find.text('Remove feed?'), findsOneWidget);
    await tester.tap(find.byKey(const ValueKey('socialRemoveFeedConfirm')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('socialFeed-default-github')),
      findsNothing,
    );
    expect(find.text('Obtainium v2.0.0'), findsNothing);
    expect(
      find.byKey(const ValueKey('socialRestoreDefaultsButton')),
      findsOneWidget,
    );

    await tester.tap(
      find.byKey(const ValueKey('socialRemoveFeed-default-gitlab')),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const ValueKey('socialRemoveFeedConfirm')));
    await tester.pumpAndSettle();
    expect(
      find.text('No feeds yet. Add a feed URL or restore the default feeds.'),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('socialRestoreDefaultsButton')));
    await tester.pumpAndSettle();
    expect(
      find.byKey(const ValueKey('socialFeed-default-github')),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('socialFeed-default-gitlab')),
      findsOneWidget,
    );
    expect(find.text('Obtainium v2.0.0'), findsOneWidget);
    expect(find.text('GitLab 18.0'), findsOneWidget);
    expect(
      find.byKey(const ValueKey('socialRestoreDefaultsButton')),
      findsNothing,
    );
    final saved = await store.load();
    expect(saved.sources, hasLength(2));
    expect(saved.sources.every((source) => source.isDefault), isTrue);
  });

  testWidgets('opens from a direct route and returns to the previous page', (
    tester,
  ) async {
    final store = _MemorySocialFeedStore();
    final service = _FakeSocialFeedService((source) async {
      if (source.url == socialDefaultGitHubFeedUrl) {
        return _resultFor(source, _atomFeed);
      }
      if (source.url == socialDefaultGitLabFeedUrl) {
        return _resultFor(source, _gitLabFeed);
      }
      throw const SocialFeedException(
        SocialFeedErrorKind.httpStatus,
        'not found',
        statusCode: 404,
      );
    });
    tester.view.physicalSize = const Size(1000, 3600);
    tester.view.devicePixelRatio = 1.0;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: FilledButton(
                key: const ValueKey('openSocialFeed'),
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => SocialFeedPage(
                      store: store,
                      service: service,
                      clock: _fixedNow,
                      openUrl: (url) async => true,
                    ),
                  ),
                ),
                child: const Text('Open social feed'),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.byKey(const ValueKey('openSocialFeed')));
    await tester.pumpAndSettle();
    expect(find.text('Obtainium v2.0.0'), findsOneWidget);
    expect(find.byKey(const ValueKey('socialRefreshButton')), findsOneWidget);
    await tester.pageBack();
    await tester.pumpAndSettle();
    expect(find.byKey(const ValueKey('openSocialFeed')), findsOneWidget);
  });

  testWidgets('uses the supplied back action when hosted by the home page', (
    tester,
  ) async {
    final store = _MemorySocialFeedStore();
    final service = _FakeSocialFeedService((source) async {
      if (source.url == socialDefaultGitHubFeedUrl) {
        return _resultFor(source, _atomFeed);
      }
      if (source.url == socialDefaultGitLabFeedUrl) {
        return _resultFor(source, _gitLabFeed);
      }
      throw const SocialFeedException(
        SocialFeedErrorKind.httpStatus,
        'not found',
        statusCode: 404,
      );
    });
    var backTaps = 0;
    await pumpPage(
      tester,
      store: store,
      service: service,
      onBack: () => backTaps++,
    );

    final backButton = find.byType(BackButton);
    expect(backButton, findsOneWidget);
    await tester.tap(backButton);
    await tester.pump();
    expect(backTaps, 1);
  });

  testWidgets('restores defaults from an intentionally empty saved list', (
    tester,
  ) async {
    final store = _MemorySocialFeedStore();
    await store.save(
      const SocialFeedState(sources: [], entries: [], lastUpdated: null),
    );
    final calls = <Uri>[];
    final service = _FakeSocialFeedService((source) async {
      calls.add(Uri.parse(source.url));
      if (source.url == socialDefaultGitHubFeedUrl) {
        return _resultFor(source, _atomFeed);
      }
      if (source.url == socialDefaultGitLabFeedUrl) {
        return _resultFor(source, _gitLabFeed);
      }
      throw const SocialFeedException(
        SocialFeedErrorKind.httpStatus,
        'not found',
        statusCode: 404,
      );
    });
    await pumpPage(tester, store: store, service: service);

    expect(calls, isEmpty);
    expect(
      find.text('No feeds yet. Add a feed URL or restore the default feeds.'),
      findsOneWidget,
    );
    expect(
      find.byKey(const ValueKey('socialRestoreDefaultsButton')),
      findsOneWidget,
    );

    await tester.tap(find.byKey(const ValueKey('socialRestoreDefaultsButton')));
    await tester.pumpAndSettle();
    expect(find.text('Obtainium v2.0.0'), findsOneWidget);
    expect(find.text('GitLab 18.0'), findsOneWidget);
    expect(calls.toSet(), {
      Uri.parse(socialDefaultGitHubFeedUrl),
      Uri.parse(socialDefaultGitLabFeedUrl),
    });
  });
}

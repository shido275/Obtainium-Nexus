const String socialDefaultGitHubFeedId = 'default-github';
const String socialDefaultGitLabFeedId = 'default-gitlab';
const String socialDefaultGitHubFeedUrl =
    'https://github.com/ImranR98/Obtainium/releases.atom';
const String socialDefaultGitLabFeedUrl =
    'https://gitlab.com/gitlab-org/gitlab/-/tags?format=atom';
const int socialMaxFeeds = 50;
const int socialMaxFeedBytes = 2 * 1024 * 1024;
const int socialMaxEntriesPerFeed = 30;
const int socialMaxCombinedEntries = 200;
const int socialMaxFeedTitleLength = 160;
const int socialMaxEntryTitleLength = 300;
const int socialMaxSummaryLength = 600;
const int socialMaxAuthorLength = 120;

enum SocialFeedKind { github, gitlab, custom }

enum SocialFeedErrorKind {
  invalidUrl,
  duplicate,
  tooManyFeeds,
  timeout,
  network,
  httpStatus,
  tooLarge,
  invalidFormat,
  empty,
  unexpected,
}

class SocialFeedException implements Exception {
  final SocialFeedErrorKind kind;
  final String message;
  final int? statusCode;

  const SocialFeedException(this.kind, this.message, {this.statusCode});

  @override
  String toString() => message;
}

String normalizeSocialFeedUrl(String raw) {
  final trimmed = raw.trim();
  if (trimmed.isEmpty || trimmed.contains(RegExp(r'[\s\x00-\x1F\x7F]'))) {
    throw const SocialFeedException(
      SocialFeedErrorKind.invalidUrl,
      'Enter a valid http or https feed URL',
    );
  }
  final uri = Uri.tryParse(trimmed);
  if (uri == null ||
      uri.host.isEmpty ||
      (uri.scheme != 'http' && uri.scheme != 'https') ||
      uri.userInfo.isNotEmpty) {
    throw const SocialFeedException(
      SocialFeedErrorKind.invalidUrl,
      'Enter a valid http or https feed URL',
    );
  }
  return uri
      .replace(scheme: uri.scheme.toLowerCase(), host: uri.host.toLowerCase())
      .removeFragment()
      .toString();
}

SocialFeedKind socialFeedKindForUrl(String url) {
  final host = Uri.tryParse(url)?.host.toLowerCase() ?? '';
  if (host == 'github.com' || host.endsWith('.github.com')) {
    return SocialFeedKind.github;
  }
  if (host == 'gitlab.com' || host.contains('gitlab')) {
    return SocialFeedKind.gitlab;
  }
  return SocialFeedKind.custom;
}

String truncateSocialText(String value, int maxChars) {
  final runes = value.runes.toList();
  if (maxChars <= 0) return '';
  if (runes.length <= maxChars) return value;
  if (maxChars == 1) return '…';
  return '${String.fromCharCodes(runes.take(maxChars - 1))}…';
}

class SocialFeedSource {
  final String id;
  final String title;
  final String url;
  final SocialFeedKind kind;
  final bool isDefault;

  const SocialFeedSource({
    required this.id,
    required this.title,
    required this.url,
    required this.kind,
    this.isDefault = false,
  });

  Map<String, Object?> toJson() => {
    'id': id,
    'title': title,
    'url': url,
    'kind': kind.name,
    'isDefault': isDefault,
  };

  factory SocialFeedSource.fromJson(Map<String, dynamic> json) {
    final rawId = json['id'];
    final rawUrl = json['url'];
    final rawTitle = json['title'];
    final rawKind = json['kind'];
    final rawDefault = json['isDefault'];
    if (rawId is! String ||
        rawId.trim().isEmpty ||
        rawUrl is! String ||
        rawTitle is! String) {
      throw const FormatException('Invalid social feed source');
    }
    final id = rawId.trim();
    final title = truncateSocialText(rawTitle.trim(), socialMaxFeedTitleLength);
    final isDefault = rawDefault == true;
    if (!isDefault && title.isEmpty) {
      throw const FormatException('Custom feed needs a title');
    }
    String url;
    try {
      url = normalizeSocialFeedUrl(rawUrl);
    } on SocialFeedException {
      throw const FormatException('Invalid social feed URL');
    }
    SocialFeedKind kind;
    if (rawKind is String) {
      kind = SocialFeedKind.values.firstWhere(
        (value) => value.name == rawKind,
        orElse: () => socialFeedKindForUrl(url),
      );
    } else {
      kind = socialFeedKindForUrl(url);
    }
    return SocialFeedSource(
      id: id,
      title: title,
      url: url,
      kind: kind,
      isDefault: isDefault,
    );
  }
}

List<SocialFeedSource> defaultSocialFeedSources() => const [
  SocialFeedSource(
    id: socialDefaultGitHubFeedId,
    title: '',
    url: socialDefaultGitHubFeedUrl,
    kind: SocialFeedKind.github,
    isDefault: true,
  ),
  SocialFeedSource(
    id: socialDefaultGitLabFeedId,
    title: '',
    url: socialDefaultGitLabFeedUrl,
    kind: SocialFeedKind.gitlab,
    isDefault: true,
  ),
];

class SocialFeedEntry {
  final String id;
  final String sourceId;
  final String title;
  final String link;
  final String? summary;
  final String? author;
  final DateTime? publishedAt;

  const SocialFeedEntry({
    required this.id,
    required this.sourceId,
    required this.title,
    required this.link,
    this.summary,
    this.author,
    this.publishedAt,
  });

  String get uniqueKey => '$sourceId\u0000$id';

  Map<String, Object?> toJson() => {
    'id': id,
    'sourceId': sourceId,
    'title': title,
    'link': link,
    if (summary != null) 'summary': summary,
    if (author != null) 'author': author,
    if (publishedAt != null)
      'publishedAt': publishedAt!.toUtc().toIso8601String(),
  };

  factory SocialFeedEntry.fromJson(Map<String, dynamic> json) {
    final id = json['id'];
    final sourceId = json['sourceId'];
    final title = json['title'];
    final link = json['link'];
    if (id is! String ||
        id.trim().isEmpty ||
        sourceId is! String ||
        sourceId.trim().isEmpty ||
        title is! String ||
        title.trim().isEmpty ||
        link is! String) {
      throw const FormatException('Invalid social feed entry');
    }
    final uri = Uri.tryParse(link.trim());
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      throw const FormatException('Invalid social feed entry link');
    }
    final rawSummary = json['summary'];
    final rawAuthor = json['author'];
    final rawPublished = json['publishedAt'];
    final summary = rawSummary is String && rawSummary.trim().isNotEmpty
        ? truncateSocialText(rawSummary.trim(), socialMaxSummaryLength)
        : null;
    final author = rawAuthor is String && rawAuthor.trim().isNotEmpty
        ? truncateSocialText(rawAuthor.trim(), socialMaxAuthorLength)
        : null;
    final publishedAt = rawPublished is String
        ? DateTime.tryParse(rawPublished)?.toUtc()
        : null;
    return SocialFeedEntry(
      id: id.trim(),
      sourceId: sourceId.trim(),
      title: truncateSocialText(title.trim(), socialMaxEntryTitleLength),
      link: uri.toString(),
      summary: summary,
      author: author,
      publishedAt: publishedAt,
    );
  }
}

List<SocialFeedEntry> sortAndLimitSocialFeedEntries(
  Iterable<SocialFeedEntry> entries, {
  int maxEntries = socialMaxCombinedEntries,
}) {
  final indexed = entries.indexed.toList();
  indexed.sort((a, b) {
    final aDate = a.$2.publishedAt;
    final bDate = b.$2.publishedAt;
    if (aDate != null && bDate != null) {
      final compared = bDate.compareTo(aDate);
      if (compared != 0) return compared;
    } else if (aDate != null) {
      return -1;
    } else if (bDate != null) {
      return 1;
    }
    return a.$1.compareTo(b.$1);
  });
  final seen = <String>{};
  final result = <SocialFeedEntry>[];
  for (final item in indexed) {
    if (!seen.add(item.$2.uniqueKey)) continue;
    result.add(item.$2);
    if (result.length >= maxEntries) break;
  }
  return result;
}

class SocialFeedState {
  final List<SocialFeedSource> sources;
  final List<SocialFeedEntry> entries;
  final DateTime? lastUpdated;

  const SocialFeedState({
    required this.sources,
    required this.entries,
    this.lastUpdated,
  });

  factory SocialFeedState.defaults() =>
      SocialFeedState(sources: defaultSocialFeedSources(), entries: const []);

  Map<String, Object?> toJson() => {
    'version': 1,
    'feeds': sources.map((source) => source.toJson()).toList(),
    'entries': entries.map((entry) => entry.toJson()).toList(),
    if (lastUpdated != null)
      'lastUpdated': lastUpdated!.toUtc().toIso8601String(),
  };

  factory SocialFeedState.fromJson(Map<String, dynamic> json) {
    final version = json['version'];
    if (version != null && version != 1) {
      throw const FormatException('Unsupported social feed file version');
    }
    final rawFeeds = json['feeds'];
    if (rawFeeds is! List) {
      throw const FormatException('Social feed feeds must be a list');
    }
    final sources = <SocialFeedSource>[];
    final sourceIds = <String>{};
    final sourceUrls = <String>{};
    for (final raw in rawFeeds) {
      if (raw is! Map) continue;
      SocialFeedSource source;
      try {
        source = SocialFeedSource.fromJson(Map<String, dynamic>.from(raw));
      } catch (_) {
        continue;
      }
      if (sources.length >= socialMaxFeeds) break;
      if (!sourceIds.add(source.id)) continue;
      if (!sourceUrls.add(source.url)) {
        sourceIds.remove(source.id);
        continue;
      }
      sources.add(source);
    }
    final rawEntries = json['entries'];
    final entries = <SocialFeedEntry>[];
    final entryKeys = <String>{};
    if (rawEntries is List) {
      for (final raw in rawEntries) {
        if (raw is! Map) continue;
        SocialFeedEntry entry;
        try {
          entry = SocialFeedEntry.fromJson(Map<String, dynamic>.from(raw));
        } catch (_) {
          continue;
        }
        if (!sourceIds.contains(entry.sourceId)) continue;
        if (!entryKeys.add(entry.uniqueKey)) continue;
        entries.add(entry);
        if (entries.length >= socialMaxCombinedEntries) break;
      }
    }
    final rawLastUpdated = json['lastUpdated'];
    final lastUpdated = rawLastUpdated is String
        ? DateTime.tryParse(rawLastUpdated)?.toUtc()
        : null;
    return SocialFeedState(
      sources: List.unmodifiable(sources),
      entries: List.unmodifiable(sortAndLimitSocialFeedEntries(entries)),
      lastUpdated: lastUpdated,
    );
  }
}

class ParsedSocialFeed {
  final String? feedTitle;
  final List<SocialFeedEntry> entries;

  const ParsedSocialFeed({this.feedTitle, required this.entries});
}

class SocialFeedFetchResult {
  final SocialFeedSource source;
  final String? feedTitle;
  final List<SocialFeedEntry> entries;
  final SocialFeedException? error;
  final DateTime fetchedAt;

  const SocialFeedFetchResult({
    required this.source,
    required this.fetchedAt,
    this.feedTitle,
    this.entries = const [],
    this.error,
  });

  bool get ok => error == null;
}

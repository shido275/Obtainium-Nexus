import 'dart:io';

import 'package:html/parser.dart' as html_parser;
import 'package:obtainium/nexus/social/social_feed_models.dart';
import 'package:xml/xml.dart';

const Map<String, int> _rfc822Months = {
  'jan': 1,
  'feb': 2,
  'mar': 3,
  'apr': 4,
  'may': 5,
  'jun': 6,
  'jul': 7,
  'aug': 8,
  'sep': 9,
  'oct': 10,
  'nov': 11,
  'dec': 12,
};

const Map<String, int> _rfc822Zones = {
  'ut': 0,
  'utc': 0,
  'gmt': 0,
  'z': 0,
  'est': -5,
  'edt': -4,
  'cst': -6,
  'cdt': -5,
  'mst': -7,
  'mdt': -6,
  'pst': -8,
  'pdt': -7,
};

final RegExp _rfc822Pattern = RegExp(
  r'^(?:[A-Za-z]{3,9},?\s+)?(\d{1,2})\s+([A-Za-z]{3,9})\s+(\d{2,4})\s+'
  r'(\d{1,2}):(\d{2})(?::(\d{2}))?\s*([+-]\d{2}:?\d{2}|[A-Za-z]{1,5})$',
);

class SocialFeedParser {
  static const int maxSummaryChars = socialMaxSummaryLength;

  static ParsedSocialFeed parse(
    String xml, {
    required Uri feedUrl,
    required String sourceId,
    int maxEntries = socialMaxEntriesPerFeed,
    int maxSummary = maxSummaryChars,
  }) {
    var input = xml;
    if (input.startsWith('\uFEFF')) input = input.substring(1);
    final trimmed = input.trim();
    if (trimmed.isEmpty) {
      throw const SocialFeedException(
        SocialFeedErrorKind.empty,
        'The feed is empty',
      );
    }
    final XmlDocument document;
    try {
      document = XmlDocument.parse(trimmed);
    } catch (e) {
      throw SocialFeedException(
        SocialFeedErrorKind.invalidFormat,
        'The address is not valid XML: $e',
      );
    }
    final roots = document.children.whereType<XmlElement>().toList();
    if (roots.length != 1) {
      throw const SocialFeedException(
        SocialFeedErrorKind.invalidFormat,
        'The feed has no single root element',
      );
    }
    final root = roots.first;
    final rootName = root.name.local.toLowerCase();
    if (rootName == 'feed') {
      return _parseAtom(
        root,
        feedUrl: feedUrl,
        sourceId: sourceId,
        maxEntries: maxEntries,
        maxSummary: maxSummary,
      );
    }
    if (rootName == 'rss') {
      final channel = _firstElement(root, 'channel');
      if (channel == null) {
        throw const SocialFeedException(
          SocialFeedErrorKind.invalidFormat,
          'RSS feed has no channel',
        );
      }
      return _parseRss(
        root,
        channel,
        feedUrl: feedUrl,
        sourceId: sourceId,
        maxEntries: maxEntries,
        maxSummary: maxSummary,
      );
    }
    if (rootName == 'rdf') {
      return _parseRdf(
        root,
        feedUrl: feedUrl,
        sourceId: sourceId,
        maxEntries: maxEntries,
        maxSummary: maxSummary,
      );
    }
    throw SocialFeedException(
      SocialFeedErrorKind.invalidFormat,
      'Unsupported feed format: <${root.name.local}>',
    );
  }

  static ParsedSocialFeed _parseAtom(
    XmlElement root, {
    required Uri feedUrl,
    required String sourceId,
    required int maxEntries,
    required int maxSummary,
  }) {
    final titleElement = _firstElement(root, 'title');
    final feedTitle = _cleanText(
      titleElement?.innerText,
      socialMaxFeedTitleLength,
    );
    final entries = <SocialFeedEntry>[];
    final seenIds = <String>{};
    for (final entry in _elements(root, 'entry')) {
      if (entries.length >= maxEntries) break;
      final link = _atomLink(entry, feedUrl);
      if (link == null) continue;
      final rawTitle = _firstElement(entry, 'title');
      var title = _cleanText(rawTitle?.innerText, socialMaxEntryTitleLength);
      if (title.isEmpty) title = link;
      final rawId = _firstText(entry, const ['id']);
      final id = rawId == null || rawId.isEmpty ? link : rawId;
      final summaryRaw = _firstText(entry, const ['summary']);
      final contentRaw = summaryRaw == null || summaryRaw.trim().isEmpty
          ? _firstText(entry, const ['content'])
          : summaryRaw;
      final summary = _cleanText(summaryRaw, maxSummary);
      final content = _cleanText(contentRaw, maxSummary);
      final authorElement = _firstElement(entry, 'author');
      final authorName = authorElement == null
          ? null
          : _firstElement(authorElement, 'name');
      final author = _cleanText(
        authorName?.innerText ?? authorElement?.innerText,
        socialMaxAuthorLength,
      );
      final date = _firstDate(entry, const ['published', 'updated', 'date']);
      _addEntry(
        entries,
        seenIds,
        sourceId: sourceId,
        rawId: id,
        title: title,
        link: link,
        summary: summary.isNotEmpty ? summary : content,
        author: author,
        publishedAt: date,
      );
    }
    return ParsedSocialFeed(
      feedTitle: feedTitle.isEmpty ? null : feedTitle,
      entries: List.unmodifiable(entries),
    );
  }

  static ParsedSocialFeed _parseRss(
    XmlElement root,
    XmlElement channel, {
    required Uri feedUrl,
    required String sourceId,
    required int maxEntries,
    required int maxSummary,
  }) {
    final titleElement = _firstElement(channel, 'title');
    final feedTitle = _cleanText(
      titleElement?.innerText,
      socialMaxFeedTitleLength,
    );
    final entries = <SocialFeedEntry>[];
    final seenIds = <String>{};
    for (final item in _elements(channel, 'item')) {
      if (entries.length >= maxEntries) break;
      final link = _rssLink(item, feedUrl);
      if (link == null) continue;
      final titleText = _firstText(item, const ['title']);
      var title = _cleanText(titleText, socialMaxEntryTitleLength);
      if (title.isEmpty) title = link;
      final guid = _firstText(item, const ['guid']);
      final id = guid == null || guid.isEmpty ? link : guid;
      final description = _firstText(item, const ['description']);
      final encoded = _firstText(item, const ['encoded']);
      final summaryRaw = description == null || description.trim().isEmpty
          ? encoded
          : description;
      final summary = _cleanText(summaryRaw, maxSummary);
      final creator = _firstText(item, const ['creator']);
      final authorRaw = creator == null || creator.trim().isEmpty
          ? _firstText(item, const ['author'])
          : creator;
      final author = _cleanText(authorRaw, socialMaxAuthorLength);
      final date = _firstDate(item, const [
        'pubdate',
        'date',
        'published',
        'updated',
        'issued',
        'modified',
      ]);
      _addEntry(
        entries,
        seenIds,
        sourceId: sourceId,
        rawId: id,
        title: title,
        link: link,
        summary: summary,
        author: author,
        publishedAt: date,
      );
    }
    return ParsedSocialFeed(
      feedTitle: feedTitle.isEmpty ? null : feedTitle,
      entries: List.unmodifiable(entries),
    );
  }

  static ParsedSocialFeed _parseRdf(
    XmlElement root, {
    required Uri feedUrl,
    required String sourceId,
    required int maxEntries,
    required int maxSummary,
  }) {
    String? feedTitle;
    final channel = _firstElement(root, 'channel');
    if (channel != null) {
      final titleElement = _firstElement(channel, 'title');
      final value = _cleanText(
        titleElement?.innerText,
        socialMaxFeedTitleLength,
      );
      if (value.isNotEmpty) feedTitle = value;
    }
    final entries = <SocialFeedEntry>[];
    final seenIds = <String>{};
    for (final item in _elements(root, 'item')) {
      if (entries.length >= maxEntries) break;
      final link = _rssLink(item, feedUrl);
      if (link == null) continue;
      var title = _cleanText(
        _firstText(item, const ['title']),
        socialMaxEntryTitleLength,
      );
      if (title.isEmpty) title = link;
      final idRaw = _firstText(item, const ['guid']);
      final id = idRaw == null || idRaw.isEmpty ? link : idRaw;
      final summary = _cleanText(
        _firstText(item, const ['description']),
        maxSummary,
      );
      final author = _cleanText(
        _firstText(item, const ['creator']) ??
            _firstText(item, const ['author']),
        socialMaxAuthorLength,
      );
      final date = _firstDate(item, const ['date', 'pubdate', 'published']);
      _addEntry(
        entries,
        seenIds,
        sourceId: sourceId,
        rawId: id,
        title: title,
        link: link,
        summary: summary,
        author: author,
        publishedAt: date,
      );
    }
    return ParsedSocialFeed(
      feedTitle: feedTitle,
      entries: List.unmodifiable(entries),
    );
  }

  static void _addEntry(
    List<SocialFeedEntry> entries,
    Set<String> seenIds, {
    required String sourceId,
    required String rawId,
    required String title,
    required String link,
    required String summary,
    required String author,
    required DateTime? publishedAt,
  }) {
    final baseId = truncateSocialText(rawId.trim(), 500);
    final id = baseId.isEmpty ? link : baseId;
    var unique = id;
    var suffix = 2;
    while (!seenIds.add(unique)) {
      unique = '$id-$suffix';
      suffix++;
    }
    entries.add(
      SocialFeedEntry(
        id: unique,
        sourceId: sourceId,
        title: truncateSocialText(title, socialMaxEntryTitleLength),
        link: link,
        summary: summary.isEmpty
            ? null
            : truncateSocialText(summary, socialMaxSummaryLength),
        author: author.isEmpty
            ? null
            : truncateSocialText(author, socialMaxAuthorLength),
        publishedAt: publishedAt,
      ),
    );
  }

  static String? _atomLink(XmlElement entry, Uri base) {
    XmlElement? alternate;
    XmlElement? fallback;
    for (final link in _elements(entry, 'link')) {
      final href = link.getAttribute('href')?.trim();
      if (href == null || href.isEmpty) continue;
      final rel = link.getAttribute('rel')?.trim().toLowerCase() ?? '';
      if (rel == 'alternate') {
        alternate = link;
        break;
      }
      if (fallback == null) {
        if (rel.isEmpty || (rel != 'self' && rel != 'enclosure')) {
          fallback = link;
        }
      }
    }
    final chosen = alternate ?? fallback;
    if (chosen != null) {
      return _resolveHttpLink(chosen.getAttribute('href'), base);
    }
    for (final link in _elements(entry, 'link')) {
      final resolved = _resolveHttpLink(link.innerText, base);
      if (resolved != null) return resolved;
    }
    return null;
  }

  static String? _rssLink(XmlElement item, Uri base) {
    for (final element in _elements(item, 'link')) {
      final resolved = _resolveHttpLink(element.innerText, base);
      if (resolved != null) return resolved;
    }
    for (final name in const ['origlink', 'feedburner:origlink']) {
      final resolved = _resolveHttpLink(_firstText(item, [name]), base);
      if (resolved != null) return resolved;
    }
    for (final guid in _elements(item, 'guid')) {
      if (guid.getAttribute('isPermaLink')?.trim().toLowerCase() == 'false') {
        continue;
      }
      final resolved = _resolveHttpLink(guid.innerText, base);
      if (resolved != null) return resolved;
    }
    return null;
  }

  static String? _resolveHttpLink(String? raw, Uri base) {
    final trimmed = raw?.trim() ?? '';
    if (trimmed.isEmpty) return null;
    if (trimmed.contains(RegExp(r'[\x00-\x1F\x7F]'))) return null;
    Uri resolved;
    try {
      resolved = base.resolve(trimmed);
    } catch (_) {
      return null;
    }
    if (resolved.host.isEmpty ||
        (resolved.scheme != 'http' && resolved.scheme != 'https')) {
      return null;
    }
    return resolved.toString();
  }

  static DateTime? _firstDate(XmlElement element, List<String> names) {
    for (final name in names) {
      final text = _firstText(element, [name]);
      final parsed = parseFeedDate(text);
      if (parsed != null) return parsed;
    }
    return null;
  }

  static String? _firstText(XmlElement parent, List<String> names) {
    for (final name in names) {
      final expected = name.toLowerCase();
      for (final element in parent.childElements) {
        if (element.name.local.toLowerCase() == expected) {
          return element.innerText;
        }
      }
    }
    return null;
  }

  static XmlElement? _firstElement(XmlElement parent, String name) {
    final expected = name.toLowerCase();
    for (final element in parent.childElements) {
      if (element.name.local.toLowerCase() == expected) return element;
    }
    return null;
  }

  static Iterable<XmlElement> _elements(XmlElement parent, String name) {
    final expected = name.toLowerCase();
    return parent.childElements.where(
      (element) => element.name.local.toLowerCase() == expected,
    );
  }

  static String _cleanText(String? input, int maxChars) {
    if (input == null) return '';
    var text = input;
    if (RegExp(r'<[/!a-zA-Z]').hasMatch(text)) {
      try {
        text = html_parser.parseFragment(text).text ?? text;
      } catch (_) {}
    } else if (text.contains('&')) {
      try {
        text = html_parser.parseFragment(text).text ?? text;
      } catch (_) {}
    }
    text = text.replaceAll(RegExp(r'\s+'), ' ').trim();
    if (text.isEmpty) return '';
    return truncateSocialText(text, maxChars);
  }
}

DateTime? parseFeedDate(String? raw) {
  final value = raw?.trim() ?? '';
  if (value.isEmpty) return null;
  final iso = DateTime.tryParse(value);
  if (iso != null) return iso.toUtc();
  try {
    return HttpDate.parse(value).toUtc();
  } catch (_) {}
  final match = _rfc822Pattern.firstMatch(value);
  if (match == null) return null;
  final day = int.tryParse(match.group(1)!);
  final monthName = match.group(2)!.toLowerCase();
  final month =
      _rfc822Months[monthName.substring(
        0,
        monthName.length < 3 ? monthName.length : 3,
      )];
  var year = int.tryParse(match.group(3)!);
  final hour = int.tryParse(match.group(4)!);
  final minute = int.tryParse(match.group(5)!);
  final second = int.tryParse(match.group(6) ?? '0');
  final zone = match.group(7)!;
  if (day == null ||
      month == null ||
      year == null ||
      hour == null ||
      minute == null ||
      second == null) {
    return null;
  }
  if (year < 100) year += year >= 50 ? 1900 : 2000;
  if (day < 1 || day > 31 || hour > 23 || minute > 59 || second > 59) {
    return null;
  }
  int? offsetMinutes;
  if (zone.startsWith('+') || zone.startsWith('-')) {
    final sign = zone.startsWith('-') ? -1 : 1;
    final digits = zone.substring(1).replaceAll(':', '');
    if (digits.length != 4) return null;
    final offsetHours = int.tryParse(digits.substring(0, 2));
    final offsetMins = int.tryParse(digits.substring(2));
    if (offsetHours == null ||
        offsetMins == null ||
        offsetHours > 23 ||
        offsetMins > 59) {
      return null;
    }
    offsetMinutes = sign * (offsetHours * 60 + offsetMins);
  } else {
    final zoneHours = _rfc822Zones[zone.toLowerCase()];
    if (zoneHours == null) return null;
    offsetMinutes = zoneHours * 60;
  }
  final local = DateTime.utc(year, month, day, hour, minute, second);
  if (local.year != year || local.month != month || local.day != day) {
    return null;
  }
  return local.subtract(Duration(minutes: offsetMinutes));
}

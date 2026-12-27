import 'package:flutter/foundation.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/social/social_feed_models.dart';
import 'package:obtainium/nexus/social/social_feed_service.dart';
import 'package:obtainium/nexus/social/social_feed_store.dart';

class SocialFeedController extends ChangeNotifier {
  SocialFeedController({
    required this.store,
    required this.service,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final SocialFeedStore store;
  final SocialFeedService service;
  final DateTime Function() _clock;

  List<SocialFeedSource> _sources = const [];
  List<SocialFeedEntry> _entries = const [];
  Map<String, SocialFeedException> _errors = const {};
  DateTime? _lastUpdated;
  bool _loading = false;
  bool _refreshing = false;
  bool _initialized = false;
  bool _disposed = false;
  int _idCounter = 0;

  List<SocialFeedSource> get sources => _sources;
  List<SocialFeedEntry> get entries => _entries;
  Map<String, SocialFeedException> get errors => _errors;
  DateTime? get lastUpdated => _lastUpdated;
  bool get loading => _loading;
  bool get refreshing => _refreshing;
  bool get initialized => _initialized;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  Future<void> initialize() async {
    if (_initialized || _loading) return;
    _loading = true;
    _notify();
    try {
      final state = await store.load();
      _sources = List.unmodifiable(state.sources);
      _entries = List.unmodifiable(
        sortAndLimitSocialFeedEntries(state.entries),
      );
      _lastUpdated = state.lastUpdated;
    } catch (e, stackTrace) {
      AppLogger.warn('Could not initialize social feeds: $e\n$stackTrace');
      _sources = List.unmodifiable(defaultSocialFeedSources());
      _entries = const [];
      _lastUpdated = null;
    }
    _initialized = true;
    _loading = false;
    _notify();
    if (_sources.isNotEmpty) await refresh();
  }

  Future<void> refresh() async {
    if (_refreshing) return;
    final snapshot = List<SocialFeedSource>.from(_sources);
    if (snapshot.isEmpty) {
      if (_errors.isNotEmpty) {
        _errors = const {};
        _notify();
      }
      return;
    }
    _refreshing = true;
    _errors = const {};
    _notify();
    try {
      final results = await service.fetchAll(snapshot);
      final snapshotIds = snapshot.map((source) => source.id).toSet();
      final activeSourceIds = _sources.map((source) => source.id).toSet();
      final fetchedEntries = <String, List<SocialFeedEntry>>{};
      final errors = <String, SocialFeedException>{};
      var anySuccess = false;
      for (final result in results) {
        final sourceId = result.source.id;
        if (!activeSourceIds.contains(sourceId)) continue;
        if (result.error == null) {
          anySuccess = true;
          fetchedEntries[sourceId] = result.entries;
        } else {
          errors[sourceId] = result.error!;
        }
      }
      final merged = <SocialFeedEntry>[];
      for (final source in _sources) {
        if (!snapshotIds.contains(source.id)) {
          merged.addAll(_entries.where((entry) => entry.sourceId == source.id));
        } else if (fetchedEntries.containsKey(source.id)) {
          merged.addAll(fetchedEntries[source.id]!);
        } else {
          merged.addAll(_entries.where((entry) => entry.sourceId == source.id));
        }
      }
      final nextEntries = sortAndLimitSocialFeedEntries(merged);
      final nextLastUpdated = anySuccess ? _clock().toUtc() : _lastUpdated;
      final nextErrors = Map<String, SocialFeedException>.unmodifiable({
        for (final entry in errors.entries)
          if (activeSourceIds.contains(entry.key)) entry.key: entry.value,
      });
      final state = SocialFeedState(
        sources: _sources,
        entries: nextEntries,
        lastUpdated: nextLastUpdated,
      );
      _entries = List.unmodifiable(nextEntries);
      _lastUpdated = nextLastUpdated;
      _errors = nextErrors;
      try {
        await store.save(state);
      } catch (e, stackTrace) {
        AppLogger.warn('Could not save social feed cache: $e\n$stackTrace');
      }
    } finally {
      _refreshing = false;
      _notify();
    }
  }

  Future<SocialFeedSource> addFeed({required String url, String? title}) async {
    final normalizedUrl = normalizeSocialFeedUrl(url);
    if (_hasFeedUrl(normalizedUrl)) {
      throw const SocialFeedException(
        SocialFeedErrorKind.duplicate,
        'This feed is already in the list',
      );
    }
    if (_sources.length >= socialMaxFeeds) {
      throw const SocialFeedException(
        SocialFeedErrorKind.tooManyFeeds,
        'Too many feeds',
      );
    }
    final requestedTitle = truncateSocialText(
      title?.trim() ?? '',
      socialMaxFeedTitleLength,
    );
    final host = Uri.parse(normalizedUrl).host;
    final tempId = _newFeedId();
    final tempSource = SocialFeedSource(
      id: tempId,
      title: requestedTitle.isEmpty ? host : requestedTitle,
      url: normalizedUrl,
      kind: socialFeedKindForUrl(normalizedUrl),
    );
    final result = await service.fetchSource(tempSource);
    if (result.error != null) throw result.error!;
    if (_hasFeedUrl(normalizedUrl)) {
      throw const SocialFeedException(
        SocialFeedErrorKind.duplicate,
        'This feed is already in the list',
      );
    }
    if (_sources.length >= socialMaxFeeds) {
      throw const SocialFeedException(
        SocialFeedErrorKind.tooManyFeeds,
        'Too many feeds',
      );
    }
    final parsedTitle = result.feedTitle?.trim() ?? '';
    final resolvedTitle = requestedTitle.isNotEmpty
        ? requestedTitle
        : parsedTitle.isNotEmpty
        ? truncateSocialText(parsedTitle, socialMaxFeedTitleLength)
        : host;
    final source = SocialFeedSource(
      id: tempId,
      title: resolvedTitle,
      url: normalizedUrl,
      kind: tempSource.kind,
    );
    final nextSources = [..._sources, source];
    final nextEntries = sortAndLimitSocialFeedEntries([
      ..._entries.where((entry) => entry.sourceId != source.id),
      ...result.entries,
    ]);
    final updatedAt = _clock().toUtc();
    await _saveOrThrow(
      SocialFeedState(
        sources: nextSources,
        entries: nextEntries,
        lastUpdated: updatedAt,
      ),
    );
    _sources = List.unmodifiable(nextSources);
    _entries = List.unmodifiable(nextEntries);
    _errors = Map<String, SocialFeedException>.unmodifiable({
      for (final entry in _errors.entries)
        if (entry.key != source.id) entry.key: entry.value,
    });
    _lastUpdated = updatedAt;
    _notify();
    return source;
  }

  Future<void> removeFeed(String id) async {
    SocialFeedSource? existing;
    for (final source in _sources) {
      if (source.id == id) {
        existing = source;
        break;
      }
    }
    if (existing == null) return;
    final nextSources = _sources
        .where((source) => source.id != id)
        .toList(growable: false);
    final nextEntries = _entries
        .where((entry) => entry.sourceId != id)
        .toList(growable: false);
    await _saveOrThrow(
      SocialFeedState(
        sources: nextSources,
        entries: nextEntries,
        lastUpdated: _lastUpdated,
      ),
    );
    _sources = List.unmodifiable(nextSources);
    _entries = List.unmodifiable(nextEntries);
    _errors = Map<String, SocialFeedException>.unmodifiable({
      for (final entry in _errors.entries)
        if (entry.key != id) entry.key: entry.value,
    });
    _notify();
  }

  Future<int> restoreDefaultFeeds() async {
    final existingIds = _sources.map((source) => source.id).toSet();
    final existingUrls = _sources.map((source) => source.url).toSet();
    final missing = defaultSocialFeedSources()
        .where(
          (source) =>
              !existingIds.contains(source.id) &&
              !existingUrls.contains(source.url),
        )
        .toList(growable: false);
    if (missing.isEmpty) return 0;
    if (_sources.length + missing.length > socialMaxFeeds) {
      throw const SocialFeedException(
        SocialFeedErrorKind.tooManyFeeds,
        'Too many feeds',
      );
    }
    final nextSources = [..._sources, ...missing];
    await _saveOrThrow(
      SocialFeedState(
        sources: nextSources,
        entries: _entries,
        lastUpdated: _lastUpdated,
      ),
    );
    _sources = List.unmodifiable(nextSources);
    _notify();
    await refresh();
    return missing.length;
  }

  bool _hasFeedUrl(String normalizedUrl) {
    for (final source in _sources) {
      if (source.url == normalizedUrl) return true;
      try {
        if (normalizeSocialFeedUrl(source.url) == normalizedUrl) return true;
      } on SocialFeedException {
        continue;
      }
    }
    return false;
  }

  String _newFeedId() {
    String id;
    do {
      id = 'custom-${_clock().toUtc().microsecondsSinceEpoch}-${_idCounter++}';
    } while (_sources.any((source) => source.id == id));
    return id;
  }

  Future<void> _saveOrThrow(SocialFeedState state) async {
    try {
      await store.save(state);
    } catch (e, stackTrace) {
      AppLogger.warn('Could not save social feeds: $e\n$stackTrace');
      throw SocialFeedException(
        SocialFeedErrorKind.unexpected,
        'Could not save feeds: $e',
      );
    }
  }
}

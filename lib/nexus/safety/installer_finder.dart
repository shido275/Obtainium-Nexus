import 'dart:async';
import 'dart:collection';

import 'package:easy_localization/easy_localization.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:obtainium/nexus/safety/installer_classifier.dart';
import 'package:obtainium/nexus/safety/page_fetcher.dart';
import 'package:obtainium/nexus/safety/page_signs.dart';
import 'package:obtainium/nexus/safety/robots.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/site_scanner.dart';

final RegExp _absoluteUrlPattern = RegExp(
  r'''https?://[^\s"'<>()`\\]+''',
  caseSensitive: false,
);

const Set<String> _nonCrawlableExtensions = {
  'zip',
  'tar',
  'gz',
  'xz',
  'bz2',
  '7z',
  'rar',
  'iso',
  'img',
  'dmg',
  'pkg',
  'exe',
  'msi',
  'deb',
  'rpm',
  'apk',
  'ipa',
  'appimage',
  'flatpak',
  'flatpakref',
  'jpg',
  'jpeg',
  'png',
  'gif',
  'webp',
  'svg',
  'ico',
  'css',
  'woff',
  'woff2',
  'ttf',
  'eot',
  'pdf',
  'mp4',
  'mp3',
  'avi',
  'mov',
  'doc',
  'docx',
  'xls',
  'xlsx',
};

class InstallerSearchLimits {
  final int maxDepth;
  final int maxPages;
  final int maxTotalBytes;
  final Duration timeBudget;
  final int maxCandidates;

  const InstallerSearchLimits({
    this.maxDepth = 2,
    this.maxPages = 8,
    this.maxTotalBytes = 8 * 1024 * 1024,
    this.timeBudget = const Duration(seconds: 20),
    this.maxCandidates = 50,
  });
}

class InstallerSearchResult {
  final Uri? startUrl;
  final TargetOs targetOs;
  final List<InstallerCandidate> candidates;
  final List<InstallerCandidate> otherOsCandidates;
  final List<Uri> pagesScanned;
  final List<SafetyReason> issues;
  final List<String> errors;
  final bool scriptOnly;
  final bool botChallenge;
  final bool truncated;
  final bool timedOut;
  final bool robotsBlocked;

  const InstallerSearchResult({
    required this.startUrl,
    required this.targetOs,
    required this.candidates,
    required this.otherOsCandidates,
    required this.pagesScanned,
    required this.issues,
    required this.errors,
    required this.scriptOnly,
    required this.botChallenge,
    required this.truncated,
    required this.timedOut,
    required this.robotsBlocked,
  });
}

class _QueueItem {
  final Uri url;
  final int depth;
  final bool script;

  const _QueueItem({
    required this.url,
    required this.depth,
    required this.script,
  });
}

class InstallerFinder {
  InstallerFinder({
    required this.scanner,
    this.limits = const InstallerSearchLimits(),
  });

  final SiteScanner scanner;
  final InstallerSearchLimits limits;

  Future<InstallerSearchResult> findInstallers(
    String urlString, {
    TargetOs? targetOs,
    SiteTrustReport? report,
  }) async {
    final target = targetOs ?? TargetOs.current();
    final startUri = Uri.tryParse(urlString.trim());
    if (startUri == null ||
        (startUri.scheme != 'http' && startUri.scheme != 'https') ||
        startUri.host.isEmpty) {
      return InstallerSearchResult(
        startUrl: startUri,
        targetOs: target,
        candidates: const [],
        otherOsCandidates: const [],
        pagesScanned: const [],
        issues: const [],
        errors: [tr('safetyErrorInvalidUrl')],
        scriptOnly: false,
        botChallenge: false,
        truncated: false,
        timedOut: false,
        robotsBlocked: false,
      );
    }
    final stopwatch = Stopwatch()..start();
    final queue = Queue<_QueueItem>()
      ..add(_QueueItem(url: startUri, depth: 0, script: false));
    final visited = <String>{};
    final candidatesByUrl = <String, InstallerCandidate>{};
    final pagesScanned = <Uri>[];
    final issues = <SafetyReason>{};
    final errors = <String>[];
    var fetchedCount = 0;
    var totalBytes = 0;
    var truncated = false;
    var timedOut = false;
    var robotsBlocked = false;
    var scriptOnly = false;
    var botChallenge = false;
    var candidateLimitReached = false;

    bool addCandidate(
      Uri resolved, {
      required Uri sourcePageUrl,
      required bool fromScript,
    }) {
      final classified = classifyInstallerUrl(
        resolved.toString(),
        sourcePageUrl: sourcePageUrl,
        fromScript: fromScript,
      );
      if (classified == null) return false;
      if (candidatesByUrl.containsKey(classified.url.toString())) return true;
      if (candidatesByUrl.length >= limits.maxCandidates) {
        candidateLimitReached = true;
        return true;
      }
      candidatesByUrl[classified.url.toString()] = classified;
      return true;
    }

    while (queue.isNotEmpty) {
      if (stopwatch.elapsed > limits.timeBudget) {
        timedOut = true;
        break;
      }
      if (fetchedCount >= limits.maxPages) {
        truncated = true;
        break;
      }
      final item = queue.removeFirst();
      final key = item.url.removeFragment().toString();
      if (!visited.add(key)) continue;
      final rules = await scanner.robotsFor(item.url);
      if (!rules.isAllowed(pathAndQueryOf(item.url))) {
        robotsBlocked = true;
        issues.add(SafetyReason.siteRobotsDisallowed);
        continue;
      }
      final FetchedPage page;
      final inspection = report?.inspection;
      final initialPageMatches =
          item.depth == 0 &&
          inspection != null &&
          (inspection.page.requestedUrl.removeFragment() ==
                  item.url.removeFragment() ||
              inspection.page.finalUrl.removeFragment() ==
                  item.url.removeFragment());
      if (initialPageMatches) {
        page = inspection.page;
      } else {
        try {
          page = await scanner.fetcher.fetch(item.url);
        } on PageFetchException catch (e) {
          errors.add('${item.url}: ${e.message}');
          continue;
        }
      }
      fetchedCount++;
      totalBytes += page.bytes.length;
      if (totalBytes > limits.maxTotalBytes) {
        truncated = true;
        break;
      }
      if (!page.isSuccessful) {
        errors.add(
          '${item.url}: ${tr('safetyErrorHttpStatus', args: ['${page.statusCode}'])}',
        );
        continue;
      }
      pagesScanned.add(page.finalUrl);
      final isHtml = page.isHtml && !item.script;
      final pageUrl = page.finalUrl;
      if (isHtml) {
        final signs = detectPageSigns(page);
        if (item.depth == 0) {
          scriptOnly = scriptOnly || signs.scriptOnly;
          botChallenge = botChallenge || signs.botChallenge;
        }
        if (signs.scriptOnly) issues.add(SafetyReason.siteScriptOnly);
        if (signs.botChallenge) issues.add(SafetyReason.siteBotChallenge);
        final document = html_parser.parse(page.body);
        for (final anchor in document.querySelectorAll('a[href]')) {
          final href = anchor.attributes['href']?.trim() ?? '';
          if (href.isEmpty ||
              href.startsWith('#') ||
              href.startsWith('javascript:') ||
              href.startsWith('mailto:') ||
              href.startsWith('tel:')) {
            continue;
          }
          final Uri resolved;
          try {
            resolved = pageUrl.resolve(href);
          } catch (_) {
            continue;
          }
          if (resolved.scheme != 'http' && resolved.scheme != 'https') {
            continue;
          }
          if (sameSiteHosts(pageUrl.host, resolved.host) &&
              !rules.isAllowed(pathAndQueryOf(resolved))) {
            issues.add(SafetyReason.siteRobotsDisallowed);
            continue;
          }
          final classified = classifyInstallerUrl(
            resolved.toString(),
            sourcePageUrl: pageUrl,
            fromScript: false,
          );
          if (classified != null) {
            addCandidate(resolved, sourcePageUrl: pageUrl, fromScript: false);
            continue;
          }
          if (!sameSiteHosts(pageUrl.host, resolved.host)) continue;
          if (item.depth >= limits.maxDepth) continue;
          if (!_isCrawlablePage(resolved)) continue;
          queue.add(
            _QueueItem(
              url: resolved.removeFragment(),
              depth: item.depth + 1,
              script: false,
            ),
          );
        }
        for (final script in document.querySelectorAll('script[src]')) {
          final src = script.attributes['src']?.trim() ?? '';
          if (src.isEmpty) continue;
          final Uri resolved;
          try {
            resolved = pageUrl.resolve(src);
          } catch (_) {
            continue;
          }
          if (resolved.scheme != 'http' && resolved.scheme != 'https') {
            continue;
          }
          if (!sameSiteHosts(pageUrl.host, resolved.host)) continue;
          if (item.depth >= limits.maxDepth) continue;
          queue.add(
            _QueueItem(
              url: resolved.removeFragment(),
              depth: item.depth + 1,
              script: true,
            ),
          );
        }
      }
      for (final match in _absoluteUrlPattern.allMatches(page.body)) {
        final raw = _trimUrl(match.group(0) ?? '');
        if (raw.isEmpty) continue;
        final parsed = Uri.tryParse(raw);
        if (parsed == null || parsed.host.isEmpty) continue;
        if (sameSiteHosts(pageUrl.host, parsed.host) &&
            !rules.isAllowed(pathAndQueryOf(parsed))) {
          issues.add(SafetyReason.siteRobotsDisallowed);
          continue;
        }
        addCandidate(parsed, sourcePageUrl: pageUrl, fromScript: true);
      }
    }

    final all = candidatesByUrl.values.toList();
    final matching = all.where((c) => c.targetOs == target).toList();
    final other = all.where((c) => c.targetOs != target).toList();
    matching.sort((a, b) {
      if (a.crossSite != b.crossSite) return a.crossSite ? 1 : -1;
      if (a.fromScript != b.fromScript) return a.fromScript ? 1 : -1;
      return a.url.toString().compareTo(b.url.toString());
    });
    return InstallerSearchResult(
      startUrl: startUri,
      targetOs: target,
      candidates: matching,
      otherOsCandidates: other,
      pagesScanned: pagesScanned,
      issues: issues.toList(),
      errors: errors,
      scriptOnly: scriptOnly,
      botChallenge: botChallenge,
      truncated: truncated || candidateLimitReached,
      timedOut: timedOut,
      robotsBlocked: robotsBlocked,
    );
  }

  static String _trimUrl(String raw) {
    var value = raw.trim();
    while (value.isNotEmpty &&
        const {
          '.',
          ',',
          ';',
          ')',
          ']',
          '}',
          '"',
          "'",
          '>',
        }.contains(value[value.length - 1])) {
      value = value.substring(0, value.length - 1);
    }
    return value;
  }

  static bool _isCrawlablePage(Uri uri) {
    final segments = uri.pathSegments.where((segment) => segment.isNotEmpty);
    if (segments.isEmpty) return false;
    final last = Uri.decodeComponent(segments.last).toLowerCase();
    final dot = last.lastIndexOf('.');
    if (dot < 0) return true;
    final extension = last.substring(dot + 1);
    return !_nonCrawlableExtensions.contains(extension);
  }
}

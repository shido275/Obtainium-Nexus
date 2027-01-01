import 'dart:convert';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html_parser;
import 'package:obtainium/nexus/safety/installer_classifier.dart';
import 'package:obtainium/nexus/safety/page_fetcher.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';

final RegExp _popupPattern = RegExp(r'window\.open\s*\(', caseSensitive: false);
final RegExp _locationPattern = RegExp(
  r'''(?:window\.|document\.)?location(?:\.href)?\s*=\s*["']([^"']+)["']|location\.replace\s*\(\s*["']([^"']+)["']''',
  caseSensitive: false,
);
final RegExp _metaRefreshUrlPattern = RegExp(
  r'''url\s*=\s*['"]?([^'";\s]+)''',
  caseSensitive: false,
);
final RegExp _metaRefreshDelayPattern = RegExp(r'^\s*(\d+)');
final RegExp _fakeWarningPattern = RegExp(
  r'your (?:computer|system|device|pc) (?:is|may be|might be) (?:infected|at risk|in danger)|virus detected|infected with|critical (?:system )?(?:alert|warning)|security alert|your browser is out of date|update (?:adobe )?flash(?: player)?|click here to (?:clean|repair|remove|fix)|download now to (?:fix|clean|remove)|call (?:microsoft|apple|google) support',
  caseSensitive: false,
);
final RegExp _enableJsPattern = RegExp(
  r'enable javascript|javascript is required|turn on javascript|please enable js',
  caseSensitive: false,
);
final RegExp _autoClickPattern = RegExp(
  r'''createElement\s*\(\s*["']a["']\s*\)|\.click\s*\(\s*\)''',
  caseSensitive: false,
);
final RegExp _suspiciousJsLocationPattern = RegExp(
  r'''(?:window\.|document\.)?location(?:\.href)?\s*=|location\.replace''',
  caseSensitive: false,
);
const List<String> _challengePhrases = [
  'checking your browser',
  'verify you are human',
  'just a moment',
  'attention required',
  'cf-mitigated',
  'enable javascript and cookies to continue',
  'ddos-guard',
];

PageSigns detectPageSigns(FetchedPage page) {
  if (!page.isHtml) {
    return PageSigns(
      scriptCount: 0,
      anchorCount: 0,
      visibleTextLength: page.body.trim().length,
    );
  }
  final document = html_parser.parse(page.body);
  final pageHost = page.finalUrl.host;
  final scriptTexts = <String>[];
  final scripts = document.querySelectorAll('script');
  for (final script in scripts) {
    if (script.text.trim().isNotEmpty) scriptTexts.add(script.text);
  }
  var eventHandlerText = '';
  for (final element in document.querySelectorAll('*')) {
    final attributes = element.attributes;
    for (final entry in attributes.entries) {
      final key = entry.key is AttributeName
          ? (entry.key as AttributeName).name
          : entry.key.toString();
      if (key.toLowerCase().startsWith('on')) {
        eventHandlerText += ' ${entry.value}';
      }
    }
  }
  final allScript = '${scriptTexts.join('\n')} $eventHandlerText';
  final popupCount = _popupPattern.allMatches(allScript).length;

  final anchors = document.querySelectorAll('a[href]');
  var anchorCount = 0;
  var installerAnchorCount = 0;
  final crossDomainLinks = <Uri>{};
  for (final anchor in anchors) {
    final href = anchor.attributes['href']?.trim() ?? '';
    if (href.isEmpty ||
        href.startsWith('#') ||
        href.startsWith('javascript:') ||
        href.startsWith('mailto:') ||
        href.startsWith('tel:')) {
      continue;
    }
    final resolved = Uri.tryParse(href) != null
        ? page.finalUrl.resolveUri(Uri.parse(href))
        : null;
    if (resolved == null ||
        (resolved.scheme != 'http' && resolved.scheme != 'https')) {
      continue;
    }
    anchorCount++;
    if (isInstallerUrl(resolved.toString())) {
      installerAnchorCount++;
      if (!sameSiteHosts(pageHost, resolved.host)) {
        crossDomainLinks.add(resolved.removeFragment());
      }
    }
  }

  var redirectAd = false;
  Uri? redirectAdTarget;
  var autoDownload = false;

  bool isRapidRefresh(String content) {
    final match = _metaRefreshDelayPattern.firstMatch(content);
    if (match == null) return true;
    return int.tryParse(match.group(1) ?? '') == 0;
  }

  void inspectTarget(String target, {required bool rapid}) {
    final resolved = Uri.tryParse(target) != null
        ? page.finalUrl.resolveUri(Uri.parse(target))
        : null;
    if (resolved == null ||
        (resolved.scheme != 'http' && resolved.scheme != 'https')) {
      return;
    }
    if (isInstallerUrl(resolved.toString()) && rapid) autoDownload = true;
    if (rapid && !sameSiteHosts(pageHost, resolved.host)) {
      redirectAd = true;
      redirectAdTarget ??= resolved;
    }
  }

  for (final meta in document.querySelectorAll('meta')) {
    final equiv = meta.attributes['http-equiv']?.toLowerCase().trim();
    if (equiv != 'refresh') continue;
    final content = meta.attributes['content'] ?? '';
    final match = _metaRefreshUrlPattern.firstMatch(content);
    if (match == null) continue;
    inspectTarget(match.group(1)!, rapid: isRapidRefresh(content));
  }

  for (final match in _locationPattern.allMatches(allScript)) {
    final target = match.group(1) ?? match.group(2);
    if (target == null || target.isEmpty) continue;
    inspectTarget(target, rapid: true);
  }

  if (_suspiciousJsLocationPattern.hasMatch(allScript) &&
      _autoClickPattern.hasMatch(allScript)) {
    if (isInstallerUrl(page.body) || _locationPattern.hasMatch(allScript)) {
      autoDownload = true;
    }
  }
  if (_autoClickPattern.hasMatch(allScript) &&
      RegExp(
        r'''download\s*=|\.(exe|msi|dmg|pkg|deb|rpm|apk|ipa|appimage)''',
        caseSensitive: false,
      ).hasMatch(allScript)) {
    autoDownload = true;
  }
  for (final tag in ['object[data]', 'embed[src]']) {
    for (final element in document.querySelectorAll(tag)) {
      final src = element.attributes['data'] ?? element.attributes['src'];
      if (src != null &&
          isInstallerUrl(page.finalUrl.resolve(src).toString())) {
        autoDownload = true;
      }
    }
  }

  var hiddenFrameCount = 0;
  var hiddenCrossDomainFrameCount = 0;
  for (final frame in document.querySelectorAll('iframe')) {
    final style = (frame.attributes['style'] ?? '').toLowerCase().replaceAll(
      ' ',
      '',
    );
    final width = (frame.attributes['width'] ?? '').trim().toLowerCase();
    final height = (frame.attributes['height'] ?? '').trim().toLowerCase();
    final hidden =
        frame.attributes.containsKey('hidden') ||
        const {'0', '0px', '1', '1px'}.contains(width) ||
        const {'0', '0px', '1', '1px'}.contains(height) ||
        style.contains('display:none') ||
        style.contains('visibility:hidden') ||
        style.contains('opacity:0');
    if (!hidden) continue;
    hiddenFrameCount++;
    final src = frame.attributes['src'];
    if (src != null && src.trim().isNotEmpty) {
      final resolved = page.finalUrl.resolve(src.trim());
      if (resolved.host.isNotEmpty && !sameSiteHosts(pageHost, resolved.host)) {
        hiddenCrossDomainFrameCount++;
      }
    }
  }

  final visibleDocument = html_parser.parse(page.body);
  for (final element in visibleDocument.querySelectorAll(
    'script,style,noscript,template',
  )) {
    element.remove();
  }
  final visibleText = (visibleDocument.body?.text ?? '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  final visibleLower = visibleText.toLowerCase();
  final fakeWarnings = <String>{};
  for (final match in _fakeWarningPattern.allMatches(visibleText)) {
    fakeWarnings.add(match.group(0)!.toLowerCase());
  }
  final title = (visibleDocument.querySelector('title')?.text ?? '')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim()
      .toLowerCase();
  final challengeText = '$title $visibleLower';
  final botChallenge =
      anchorCount <= 2 &&
      _challengePhrases.any((phrase) => challengeText.contains(phrase));
  final enableJsMessage =
      _enableJsPattern.hasMatch(visibleLower) ||
      _enableJsPattern.hasMatch(
        utf8.decode(page.bytes, allowMalformed: true).toLowerCase(),
      );
  final scriptOnly =
      installerAnchorCount == 0 &&
      ((scripts.isNotEmpty && visibleText.length < 250) ||
          (enableJsMessage && anchorCount == 0));

  return PageSigns(
    popupCount: popupCount,
    hiddenFrameCount: hiddenFrameCount,
    hiddenCrossDomainFrameCount: hiddenCrossDomainFrameCount,
    crossDomainDownloadLinks: crossDomainLinks.toList(),
    fakeWarnings: fakeWarnings.toList(),
    redirectAd: redirectAd,
    redirectAdTarget: redirectAdTarget,
    autoDownload: autoDownload,
    scriptOnly: scriptOnly,
    botChallenge: botChallenge,
    scriptCount: scripts.length,
    anchorCount: anchorCount,
    visibleTextLength: visibleText.length,
  );
}

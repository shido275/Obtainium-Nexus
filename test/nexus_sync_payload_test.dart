import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/models/app.dart';
import 'package:obtainium/nexus/sync/sync_payload.dart';

App _app({
  String id = 'com.example.app',
  String url = 'https://example.com/app',
  String? installedVersion = '1.0.0',
  String latestVersion = '2.0.0',
  bool pinned = false,
  bool disabled = false,
  List<String> categories = const ['tools'],
  String? skippedVersion,
  int preferredApkIndex = 1,
  String? overrideSource,
  bool allowIdChange = true,
  Map<String, dynamic> additionalSettings = const {
    'trackOnly': true,
    'github-creds': 'ghp_secret',
    'apiKey': 'vt_secret',
    'skipAuth': true,
    'versionDetection': true,
  },
}) => App(
  id: id,
  url: url,
  author: 'Author',
  name: 'Example',
  installedVersion: installedVersion,
  latestVersion: latestVersion,
  apkUrls: const [MapEntry('app.apk', 'https://example.com/app.apk')],
  otherAssetUrls: const [],
  preferredApkIndex: preferredApkIndex,
  additionalSettings: additionalSettings,
  lastUpdateCheck: DateTime.utc(2025, 12, 1),
  pinned: pinned,
  disabled: disabled,
  categories: categories,
  releaseDate: DateTime.utc(2025, 11, 1),
  changeLog: 'Changes',
  releaseUrl: 'https://example.com/releases/2.0.0',
  overrideSource: overrideSource,
  allowIdChange: allowIdChange,
  apkSizeBytes: 12345,
  latestVersionChangedAt: DateTime.utc(2025, 11, 2),
  consecutiveFailedChecks: 3,
  isArchived: false,
  newerReleasesFilteredOut: 1,
  updateHealthDismissedVersion: '1.9.0',
  skippedVersion: skippedVersion,
);

void main() {
  test('extracts only shared fields and strips secrets and device state', () {
    final app = _app(pinned: true, skippedVersion: '1.5.0');
    final shared = extractSharedAppJson(app);
    expect(shared.keys.toSet(), sharedAppKeys.toSet());
    expect(shared['id'], 'com.example.app');
    expect(shared['url'], 'https://example.com/app');
    expect(shared['pinned'], isTrue);
    expect(shared['skippedVersion'], '1.5.0');
    expect(shared['preferredApkIndex'], 1);
    expect(shared['categories'], ['tools']);
    final settings =
        jsonDecode(shared['additionalSettings'] as String)
            as Map<String, dynamic>;
    expect(settings['trackOnly'], isTrue);
    expect(settings.containsKey('github-creds'), isFalse);
    expect(settings.containsKey('apiKey'), isFalse);
    expect(settings.containsKey('skipAuth'), isFalse);
    for (final deviceField in [
      'installedVersion',
      'latestVersion',
      'apkUrls',
      'otherAssetUrls',
      'lastUpdateCheck',
      'releaseDate',
      'changeLog',
      'releaseUrl',
      'apkSizeBytes',
      'latestVersionChangedAt',
      'consecutiveFailedChecks',
      'isArchived',
      'newerReleasesFilteredOut',
      'updateHealthDismissedVersion',
      'allowIdChange',
      'author',
      'name',
      'packageFormat',
    ]) {
      expect(shared.containsKey(deviceField), isFalse, reason: deviceField);
    }
  });

  test(
    'applies shared fields while keeping device-local fields and secrets',
    () {
      final existing = _app(installedVersion: '3.0.0', latestVersion: '3.0.0');
      final shared = extractSharedAppJson(
        _app(
          pinned: true,
          disabled: true,
          categories: const ['game', 'media'],
          skippedVersion: '2.5.0',
          preferredApkIndex: 0,
          overrideSource: 'GitHub',
          url: 'https://example.com/other-app',
          additionalSettings: const {
            'trackOnly': false,
            'customSetting': 'remote',
            'github-creds': 'remote-leak',
          },
        ),
      );
      final merged = applySharedAppToExisting(existing, shared);
      expect(merged.id, existing.id);
      expect(merged.url, 'https://example.com/other-app');
      expect(merged.pinned, isTrue);
      expect(merged.disabled, isTrue);
      expect(merged.categories, ['game', 'media']);
      expect(merged.skippedVersion, '2.5.0');
      expect(merged.preferredApkIndex, 0);
      expect(merged.overrideSource, 'GitHub');
      expect(merged.additionalSettings['trackOnly'], false);
      expect(merged.additionalSettings['customSetting'], 'remote');
      expect(merged.additionalSettings['github-creds'], 'ghp_secret');
      expect(merged.additionalSettings['apiKey'], 'vt_secret');
      expect(merged.additionalSettings['skipAuth'], true);
      expect(merged.installedVersion, '3.0.0');
      expect(merged.latestVersion, '3.0.0');
      expect(merged.apkUrls.length, 1);
      expect(merged.apkUrls.single.key, 'app.apk');
      expect(merged.apkUrls.single.value, 'https://example.com/app.apk');
      expect(merged.lastUpdateCheck!.toUtc(), DateTime.utc(2025, 12, 1));
      expect(merged.allowIdChange, isTrue);
      expect(merged.updateHealthEnabled, isTrue);
      expect(merged.apkSizeBytes, 12345);
      expect(merged.updateHealthDismissedVersion, '1.9.0');
    },
  );

  test('creates a usable local app from shared fields only', () {
    final shared = extractSharedAppJson(
      _app(
        pinned: true,
        categories: const ['tools', 'media'],
        skippedVersion: '2.5.0',
        additionalSettings: const {'trackOnly': true, 'versionDetection': true},
      ),
    );
    final created = appFromSharedJson(shared);
    expect(created.id, 'com.example.app');
    expect(created.url, 'https://example.com/app');
    expect(created.author, isEmpty);
    expect(created.name, 'com.example.app');
    expect(created.installedVersion, isNull);
    expect(created.latestVersion, isEmpty);
    expect(created.pinned, isTrue);
    expect(created.categories, ['tools', 'media']);
    expect(created.skippedVersion, '2.5.0');
    expect(created.additionalSettings['trackOnly'], true);
    expect(created.additionalSettings['versionDetection'], true);
    final roundTripped = App.fromJson(created.toJson());
    expect(roundTripped.id, created.id);
    expect(roundTripped.pinned, isTrue);
    expect(roundTripped.categories, ['tools', 'media']);
  });

  test('upstream export JSON converts to shared data and back', () {
    final upstream = _app(pinned: true);
    final exportJson = <String, dynamic>{
      'schemaVersion': 2,
      'exportedAt': '2026-01-01T00:00:00.000Z',
      'appVersion': '1.0.0',
      'apps': [upstream.toJson()],
      'settings': {'themeColor': 1, 'github-creds': 'secret'},
    };
    final exportedAppJson = Map<String, dynamic>.from(
      (exportJson['apps'] as List).first as Map,
    );
    final decoded = App.fromJson(exportedAppJson);
    final shared = extractSharedAppJson(decoded);
    final target = _app(
      installedVersion: null,
      latestVersion: '0.1.0',
      additionalSettings: const {
        'github-creds': 'local-token',
        'versionDetection': true,
      },
    );
    final merged = applySharedAppToExisting(target, shared);
    final mergedJson = merged.toJson();
    expect(mergedJson['pinned'], upstream.pinned);
    expect(mergedJson['categories'], upstream.categories);
    expect(mergedJson['url'], upstream.url);
    expect(mergedJson['installedVersion'], isNull);
    expect(mergedJson['latestVersion'], '0.1.0');
    expect(merged.installedVersion, isNull);
    expect(merged.latestVersion, '0.1.0');
    expect(merged.additionalSettings['github-creds'], 'local-token');
    expect(
      jsonDecode(mergedJson['additionalSettings'] as String),
      containsPair('github-creds', 'local-token'),
    );
    final sharedSettings =
        jsonDecode(shared['additionalSettings'] as String)
            as Map<String, dynamic>;
    expect(sharedSettings, isNot(contains('github-creds')));
    expect(sharedSettings, isNot(contains('apiKey')));
    final reparsed = App.fromJson(jsonDecode(jsonEncode(mergedJson)));
    expect(reparsed.toJson(), mergedJson);
  });

  test('rejects malformed shared payloads', () {
    expect(
      () => normalizeSharedAppJson({'id': '../escape', 'url': 'https://x'}),
      throwsFormatException,
    );
    expect(
      () => normalizeSharedAppJson({'id': 'com.example.app', 'url': ''}),
      throwsFormatException,
    );
    expect(
      () => normalizeSharedAppJson({
        'id': 'com.example.app',
        'url': 'https://x',
        'pinned': 'yes',
      }),
      throwsFormatException,
    );
    expect(
      () => normalizeSharedAppJson({
        'id': 'com.example.app',
        'url': 'https://x',
        'categories': ['ok', 3],
      }),
      throwsFormatException,
    );
    expect(
      () => normalizeSharedAppJson({
        'id': 'com.example.app',
        'url': 'https://x',
        'additionalSettings': '{bad json',
      }),
      throwsFormatException,
    );
  });

  test('portable settings whitelist excludes secrets and device settings', () {
    for (final key in portableSettingKeys) {
      expect(key.endsWith('-creds'), isFalse, reason: key);
      expect(key.toLowerCase().contains('secret'), isFalse, reason: key);
      expect(key.toLowerCase().contains('token'), isFalse, reason: key);
      expect(key.toLowerCase().contains('password'), isFalse, reason: key);
    }
    for (final excluded in [
      'exportDir',
      'installMethod',
      'useShizuku',
      'shizukuInstallerMode',
      'minimizeToTray',
      'enableBackgroundUpdates',
      'syncFolderPath',
      'syncWebdavUrl',
      'github-creds',
      'googleVerificationWarningShown',
      'welcomeShown',
      'firstRun',
    ]) {
      expect(isPortableSettingKey(excluded), isFalse, reason: excluded);
    }
    for (final included in [
      'theme',
      'themeColor',
      'categories',
      'checkOnStart',
      'groupBy',
      'forcedLocale',
      'verifySigningCertHashes',
    ]) {
      expect(isPortableSettingKey(included), isTrue, reason: included);
    }
  });

  test('normalizes supported portable setting value types only', () {
    expect(normalizePortableSettingValue(true), true);
    expect(normalizePortableSettingValue(5), 5);
    expect(normalizePortableSettingValue(1.5), 1.5);
    expect(normalizePortableSettingValue('text'), 'text');
    expect(normalizePortableSettingValue(['a', 'b']), ['a', 'b']);
    expect(normalizePortableSettingValue(['a', 2]), isNull);
    expect(normalizePortableSettingValue({'a': 1}), isNull);
    expect(normalizePortableSettingValue(null), isNull);
  });
}

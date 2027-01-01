import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:obtainium/nexus/safety/blocklist.dart';
import 'package:obtainium/nexus/safety/installer_finder.dart';
import 'package:obtainium/nexus/safety/quarantine.dart';
import 'package:obtainium/nexus/safety/rdap_client.dart';
import 'package:obtainium/nexus/safety/remote_blocklist.dart';
import 'package:obtainium/nexus/safety/safe_browsing_feed.dart';
import 'package:obtainium/nexus/safety/safety_models.dart';
import 'package:obtainium/nexus/safety/safety_scan_service.dart';
import 'package:obtainium/nexus/safety/site_scanner.dart';
import 'package:obtainium/nexus/safety/virus_total_client.dart';
import 'package:obtainium/providers/apps_provider.dart';

class LinkFinderScanRequest {
  final String url;
  final SafetyScanOptions options;
  final String? virusTotalApiKey;
  final String? safeBrowsingApiKey;
  final bool virusTotalUrlLookupConsent;

  const LinkFinderScanRequest({
    required this.url,
    required this.options,
    this.virusTotalApiKey,
    this.safeBrowsingApiKey,
    this.virusTotalUrlLookupConsent = false,
  });
}

typedef LinkFinderScanExecutor =
    Future<SafetyScanResult> Function(LinkFinderScanRequest request);

typedef LinkFinderStorageDirectory = Future<Directory> Function();

typedef LinkFinderQuarantineFactory =
    QuarantineService Function(Directory directory);

typedef LinkFinderRemoteBlocklistFetcher =
    Future<List<RemoteBlocklistEntry>> Function(String url);

Future<List<RemoteBlocklistEntry>> _defaultRemoteBlocklistFetcher(
  String url,
) async {
  final client = RemoteBlocklistClient();
  try {
    return await client.fetch(url);
  } finally {
    client.close();
  }
}

class LinkFinderDependencies {
  const LinkFinderDependencies({
    this.controller,
    this.storageDirectory,
    this.scanExecutor,
    this.quarantineFactory,
    this.remoteBlocklistFetcher,
    this.releaseDirectoryName = 'nexus_releases',
  });

  final LinkFinderController? controller;
  final LinkFinderStorageDirectory? storageDirectory;
  final LinkFinderScanExecutor? scanExecutor;
  final LinkFinderQuarantineFactory? quarantineFactory;
  final LinkFinderRemoteBlocklistFetcher? remoteBlocklistFetcher;
  final String releaseDirectoryName;
}

class LinkFinderController extends ChangeNotifier {
  LinkFinderController({
    required this.blocklist,
    required this.quarantine,
    required this.releaseDirectory,
    required this.scanExecutor,
    LinkFinderRemoteBlocklistFetcher? remoteBlocklistFetcher,
  }) : remoteBlocklistFetcher =
           remoteBlocklistFetcher ?? _defaultRemoteBlocklistFetcher;

  final BlocklistStore blocklist;
  final QuarantineService quarantine;
  final Directory releaseDirectory;
  final LinkFinderScanExecutor scanExecutor;
  final LinkFinderRemoteBlocklistFetcher remoteBlocklistFetcher;

  bool _scanning = false;
  SafetyScanResult? _result;
  String? _scannedUrl;
  String? _error;
  String? _statusKey;
  bool _overrideApplied = false;
  String? _releasedPath;
  bool _quarantineDeleted = false;
  List<BlockedSite> _blockedSites = const [];
  bool _blocklistLoaded = false;

  bool get scanning => _scanning;
  SafetyScanResult? get result => _result;
  String? get scannedUrl => _scannedUrl;
  String? get error => _error;
  String? get statusKey => _statusKey;
  bool get overrideApplied => _overrideApplied;
  String? get releasedPath => _releasedPath ?? _result?.releasedPath;
  bool get quarantineDeleted => _quarantineDeleted;
  List<BlockedSite> get blockedSites => _blockedSites;
  bool get blocklistLoaded => _blocklistLoaded;

  bool get hasQuarantinedFile =>
      _result?.quarantinedFile != null &&
      !_quarantineDeleted &&
      releasedPath == null;

  bool get canReleaseCurrent {
    final res = _result;
    if (res == null || !hasQuarantinedFile) return false;
    if (_overrideApplied) return true;
    return res.decision.canRelease;
  }

  bool get overrideAvailableForRelease {
    final res = _result;
    if (res == null || !hasQuarantinedFile) return false;
    return !res.decision.canRelease && res.decision.overridable;
  }

  Future<void> initialize() async {
    await refreshBlocklist();
  }

  Future<void> refreshBlocklist() async {
    try {
      await blocklist.load(force: true);
      _blockedSites = List.unmodifiable(blocklist.entries);
    } catch (_) {
      _blockedSites = const [];
    }
    _blocklistLoaded = true;
    notifyListeners();
  }

  Future<void> runScan(LinkFinderScanRequest request) async {
    if (_scanning) return;
    _scanning = true;
    _result = null;
    _error = null;
    _statusKey = null;
    _overrideApplied = false;
    _releasedPath = null;
    _quarantineDeleted = false;
    _scannedUrl = request.url.trim();
    notifyListeners();
    try {
      _result = await scanExecutor(request);
    } catch (error) {
      _error = error.toString();
    } finally {
      _scanning = false;
      notifyListeners();
    }
  }

  Future<bool> releaseCurrent({bool override = false}) async {
    final res = _result;
    final file = res?.quarantinedFile;
    if (res == null || file == null || !hasQuarantinedFile) return false;
    if (override) {
      if (!res.decision.overridable ||
          res.decision.verdict == SafetyVerdict.pass) {
        return false;
      }
    } else if (!res.decision.canRelease) {
      return false;
    }
    try {
      final released = await quarantine.release(file, releaseDirectory);
      _releasedPath = released.path;
      if (override) _overrideApplied = true;
      _statusKey = 'safetyReleased';
      _error = null;
      notifyListeners();
      return true;
    } on QuarantineException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  void keepInQuarantine() {
    if (!hasQuarantinedFile) return;
    _statusKey = 'safetyKeptInQuarantine';
    notifyListeners();
  }

  Future<bool> deleteQuarantined() async {
    final file = _result?.quarantinedFile;
    if (file == null) return false;
    try {
      await quarantine.delete(file);
      _quarantineDeleted = true;
      _statusKey = 'safetyQuarantineDeleted';
      notifyListeners();
      return true;
    } on QuarantineException catch (e) {
      _error = e.message;
      notifyListeners();
      return false;
    } catch (e) {
      _error = e.toString();
      notifyListeners();
      return false;
    }
  }

  Future<void> addBlockedSite(String url, {String? reason}) async {
    await blocklist.add(url, reason: reason);
    _blockedSites = List.unmodifiable(blocklist.entries);
    _statusKey = 'safetyBlocklistAdded';
    notifyListeners();
  }

  Future<void> removeBlockedSite(String url) async {
    await blocklist.remove(url);
    _blockedSites = List.unmodifiable(blocklist.entries);
    _statusKey = 'safetyBlocklistRemoved';
    notifyListeners();
  }

  Future<void> clearBlocklist() async {
    await blocklist.clear();
    _blockedSites = const [];
    _statusKey = 'safetyBlocklistCleared';
    notifyListeners();
  }

  Future<int> updateBlocklistFromUrl(String url) async {
    final trimmed = url.trim();
    final uri = Uri.tryParse(trimmed);
    if (uri == null || uri.scheme != 'https' || uri.host.isEmpty) {
      throw const RemoteBlocklistException('Blocklist URL must use HTTPS');
    }
    final entries = await remoteBlocklistFetcher(trimmed);
    final added = await blocklist.addAll(entries, remoteUrl: trimmed);
    _blockedSites = List.unmodifiable(blocklist.entries);
    notifyListeners();
    return added;
  }
}

Future<LinkFinderController> createLinkFinderController(
  LinkFinderDependencies dependencies,
) async {
  if (dependencies.controller != null) return dependencies.controller!;
  final appDirectory =
      await (dependencies.storageDirectory ?? getAppStorageDir)();
  final separator = Platform.pathSeparator;
  final baseDirectory = Directory(
    '${appDirectory.path}${separator}nexus_safety',
  );
  final quarantineDirectory = Directory(
    '${baseDirectory.path}${separator}quarantine',
  );
  final blocklistDirectory = Directory(
    '${baseDirectory.path}${separator}blocklist',
  );
  final releaseDirectory = Directory(
    '${appDirectory.path}$separator${dependencies.releaseDirectoryName}',
  );
  final blocklist = BlocklistStore(blocklistDirectory);
  final quarantine =
      (dependencies.quarantineFactory ??
      (directory) =>
          QuarantineService(directory: directory))(quarantineDirectory);
  final scanExecutor =
      dependencies.scanExecutor ??
      (request) => _runDefaultScan(
        request,
        blocklist: blocklist,
        quarantine: quarantine,
        releaseDirectory: releaseDirectory,
      );
  return LinkFinderController(
    blocklist: blocklist,
    quarantine: quarantine,
    releaseDirectory: releaseDirectory,
    scanExecutor: scanExecutor,
    remoteBlocklistFetcher: dependencies.remoteBlocklistFetcher,
  );
}

Future<SafetyScanResult> _runDefaultScan(
  LinkFinderScanRequest request, {
  required BlocklistStore blocklist,
  required QuarantineService quarantine,
  required Directory releaseDirectory,
}) async {
  final apiKey = request.virusTotalApiKey?.trim() ?? '';
  final virusTotal = apiKey.isEmpty ? null : VirusTotalClient(apiKey: apiKey);
  final safeBrowsingKey = request.safeBrowsingApiKey?.trim() ?? '';
  final safeBrowsing = safeBrowsingKey.isEmpty
      ? null
      : GoogleSafeBrowsingFeed(apiKey: safeBrowsingKey);
  final scanner = SiteScanner(
    virusTotal: virusTotal,
    consentToVtUrlLookup: request.virusTotalUrlLookupConsent,
    safeBrowsing: safeBrowsing,
    rdap: RdapClient(),
  );
  final finder = InstallerFinder(scanner: scanner);
  final service = SafetyScanService(
    scanner: scanner,
    finder: finder,
    quarantine: quarantine,
    virusTotal: virusTotal,
    blocklist: blocklist,
    releaseDirectory: releaseDirectory,
  );
  try {
    return await service.scanLink(request.url, options: request.options);
  } finally {
    virusTotal?.close();
    safeBrowsing?.close();
  }
}

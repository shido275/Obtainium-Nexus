import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/nexus/sync/sync_coordinator.dart';
import 'package:obtainium/nexus/sync/sync_crypto.dart';
import 'package:obtainium/nexus/sync/sync_engine.dart';
import 'package:obtainium/nexus/sync/sync_local_adapter.dart';
import 'package:obtainium/nexus/sync/sync_payload.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';
import 'package:obtainium/nexus/sync/sync_transport.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

class SyncConfigurationException implements Exception {
  const SyncConfigurationException(this.messageKey);

  final String messageKey;

  @override
  String toString() => 'SyncConfigurationException($messageKey)';
}

enum SyncAppStatus { synced, pending, conflict, localOnly }

class SyncProvider extends ChangeNotifier {
  SyncProvider({
    required this.settingsProvider,
    required this.appsProvider,
    SyncLocalAdapter? localAdapter,
    SyncStateStore? syncStateStore,
    SyncCrypto syncCrypto = const SyncCrypto(),
  }) : _adapter = localAdapter,
       _stateStore = syncStateStore,
       _crypto = syncCrypto;

  static const String keyEnabled = 'syncEnabled';
  static const String keyTransport = 'syncTransport';
  static const String keyFolderPath = 'syncFolderPath';
  static const String keyWebdavUrl = 'syncWebdavUrl';
  static const String keyWebdavUsername = 'syncWebdavUsername';

  final SettingsProvider settingsProvider;
  final AppsProvider appsProvider;
  final SyncCrypto _crypto;
  SyncLocalAdapter? _adapter;
  SyncStateStore? _stateStore;
  SyncState? _state;
  SyncRunResult? _lastRunResult;
  String? _sessionPassphrase;
  String? _sessionWebdavPassword;
  bool _syncing = false;
  Future<void>? _initializeFuture;

  SharedPreferences? get _prefs => settingsProvider.prefs;

  bool get enabled => _prefs?.getBool(keyEnabled) ?? false;

  String get transportMode {
    if (NexusPlatform.isAndroid) return 'webdav';
    final stored = _prefs?.getString(keyTransport);
    if (stored == 'folder' || stored == 'webdav') return stored!;
    return 'folder';
  }

  String get folderPath => _prefs?.getString(keyFolderPath) ?? '';

  String get webdavUrl => _prefs?.getString(keyWebdavUrl) ?? '';

  String get webdavUsername => _prefs?.getString(keyWebdavUsername) ?? '';

  bool get hasSessionPassphrase => _sessionPassphrase?.isNotEmpty == true;

  bool get hasSessionWebdavPassword =>
      _sessionWebdavPassword?.isNotEmpty == true;

  bool get syncing => _syncing;

  SyncRunResult? get lastRunResult => _lastRunResult;

  List<SyncConflict> get conflicts =>
      List<SyncConflict>.unmodifiable(_state?.conflicts ?? const []);

  String? get lastSyncedAt => _state?.lastSyncedAt;

  String? get lastRemoteRevision => _state?.lastRemoteRevision;

  SyncLocalAdapter get _effectiveAdapter =>
      _adapter ??= ObtainiumSyncLocalAdapter(
        appsProvider: appsProvider,
        settingsProvider: settingsProvider,
      );

  Future<void> initialize() => _initializeFuture ??= _loadState();

  Future<void> _loadState() async {
    try {
      final store = await _store();
      _state = await store.load();
    } catch (error) {
      AppLogger.warn('Could not load local sync state: $error');
      _state ??= SyncState();
    }
    notifyListeners();
  }

  Future<SyncStateStore> _store() async {
    if (_stateStore != null) return _stateStore!;
    final dir = await getAppStorageDir();
    final store = SyncFileStateStore(
      File('${dir.path}${Platform.pathSeparator}nexus_sync_state.json'),
    );
    _stateStore = store;
    return store;
  }

  Future<String?> pickFolder() async {
    final current = folderPath;
    final result = await FilePicker.getDirectoryPath(
      dialogTitle: tr('syncChooseFolder'),
      initialDirectory: current.isNotEmpty && Directory(current).existsSync()
          ? current
          : null,
    );
    if (result != null && result.isNotEmpty) {
      setFolderPath(result);
    }
    return result;
  }

  void setEnabled(bool value) {
    unawaited(_prefs?.setBool(keyEnabled, value) ?? Future.value());
    if (!value) {
      clearSessionSecrets(notify: false);
    }
    notifyListeners();
  }

  void setTransportMode(String mode) {
    if (mode != 'folder' && mode != 'webdav') return;
    unawaited(_prefs?.setString(keyTransport, mode) ?? Future.value());
    notifyListeners();
  }

  void setFolderPath(String path) {
    unawaited(_prefs?.setString(keyFolderPath, path) ?? Future.value());
    notifyListeners();
  }

  void setWebdavUrl(String url) {
    unawaited(_prefs?.setString(keyWebdavUrl, url) ?? Future.value());
    notifyListeners();
  }

  void setWebdavUsername(String username) {
    unawaited(_prefs?.setString(keyWebdavUsername, username) ?? Future.value());
    notifyListeners();
  }

  void clearSessionSecrets({bool notify = true}) {
    _sessionPassphrase = null;
    _sessionWebdavPassword = null;
    if (notify) notifyListeners();
  }

  Future<SyncRunResult> syncNow({
    String? passphrase,
    String? webdavPassword,
  }) async {
    if (_syncing) {
      throw const SyncConfigurationException('syncInProgress');
    }
    if (!enabled) {
      throw const SyncConfigurationException('syncErrorDisabled');
    }
    final effectivePassphrase = (passphrase != null && passphrase.isNotEmpty)
        ? passphrase
        : _sessionPassphrase ?? '';
    if (effectivePassphrase.isEmpty) {
      throw const SyncConfigurationException('syncErrorPassphrase');
    }
    if (effectivePassphrase.length < 8) {
      throw const SyncConfigurationException('syncErrorPassphraseLength');
    }
    final effectivePassword =
        (webdavPassword != null && webdavPassword.isNotEmpty)
        ? webdavPassword
        : _sessionWebdavPassword ?? '';
    final mode = transportMode;
    final SyncTransport transport;
    if (mode == 'webdav') {
      final urlText = webdavUrl.trim();
      if (urlText.isEmpty) {
        throw const SyncConfigurationException('syncErrorNoServer');
      }
      final uri = Uri.tryParse(urlText);
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        throw const SyncConfigurationException('syncErrorInvalidUrl');
      }
      transport = WebDavSyncTransport(
        uri,
        username: webdavUsername.trim(),
        password: effectivePassword,
      );
    } else if (mode == 'folder') {
      final path = folderPath.trim();
      if (path.isEmpty) {
        throw const SyncConfigurationException('syncErrorNoFolder');
      }
      transport = FolderSyncTransport(path);
    } else {
      throw const SyncConfigurationException('syncErrorPeer');
    }
    _syncing = true;
    _lastRunResult = null;
    notifyListeners();
    try {
      final coordinator = SyncCoordinator(
        adapter: _effectiveAdapter,
        stateStore: await _store(),
        crypto: _crypto,
      );
      final result = await coordinator.sync(
        transport: transport,
        passphrase: effectivePassphrase,
      );
      _sessionPassphrase = effectivePassphrase;
      if (mode == 'webdav') {
        _sessionWebdavPassword = effectivePassword.isEmpty
            ? null
            : effectivePassword;
      }
      _state = result.state;
      _lastRunResult = result;
      return result;
    } finally {
      _syncing = false;
      await transport.close();
      notifyListeners();
    }
  }

  Future<void> resolveConflict(
    SyncConflict conflict, {
    required bool keepLocal,
  }) async {
    if (_syncing) {
      throw const SyncConfigurationException('syncInProgress');
    }
    _syncing = true;
    notifyListeners();
    try {
      final coordinator = SyncCoordinator(
        adapter: _effectiveAdapter,
        stateStore: await _store(),
        crypto: _crypto,
      );
      _state = await coordinator.resolveConflict(
        conflict: conflict,
        keepLocal: keepLocal,
      );
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  SyncAppStatus appSyncStatus(String appId) {
    final state = _state ?? SyncState();
    if (state.conflicts.any(
      (conflict) => conflict.kind == SyncRecordKind.app && conflict.id == appId,
    )) {
      return SyncAppStatus.conflict;
    }
    final local = _effectiveAdapter.readApps()[appId];
    final base = state.apps[appId];
    if (base == null) {
      return local == null ? SyncAppStatus.synced : SyncAppStatus.localOnly;
    }
    if (base.present) {
      if (local == null) return SyncAppStatus.pending;
      try {
        final normalized = normalizeSharedAppJson(local);
        return syncDeepEquals(base.payload, normalized)
            ? SyncAppStatus.synced
            : SyncAppStatus.pending;
      } on FormatException {
        return SyncAppStatus.pending;
      }
    }
    return local == null ? SyncAppStatus.synced : SyncAppStatus.pending;
  }

  int get pendingAppCount {
    final state = _state ?? SyncState();
    final ids = <String>{
      ..._effectiveAdapter.readApps().keys,
      ...state.apps.keys,
    };
    return ids.where((id) {
      final status = appSyncStatus(id);
      return status == SyncAppStatus.pending ||
          status == SyncAppStatus.localOnly;
    }).length;
  }
}

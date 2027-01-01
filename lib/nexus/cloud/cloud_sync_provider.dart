import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/cloud/cloud_account_service.dart';
import 'package:obtainium/nexus/cloud/cloud_account_ui_helpers.dart';
import 'package:obtainium/nexus/cloud/cloud_models.dart';
import 'package:obtainium/nexus/cloud/cloud_session_store.dart';
import 'package:obtainium/nexus/cloud/cloud_sync_coordinator.dart';
import 'package:obtainium/nexus/cloud/supabase_auth_client.dart';
import 'package:obtainium/nexus/cloud/supabase_config.dart';
import 'package:obtainium/nexus/sync/sync_engine.dart';
import 'package:obtainium/nexus/sync/sync_local_adapter.dart';
import 'package:obtainium/nexus/sync/sync_models.dart';
import 'package:obtainium/nexus/sync/sync_payload.dart';
import 'package:obtainium/nexus/sync/sync_provider.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';

enum CloudSyncStatus { signedOut, syncing, synced, error, offline }

class CloudSyncProvider extends ChangeNotifier {
  CloudSyncProvider({
    required this.settingsProvider,
    required this.appsProvider,
    this.initialConfig,
    this.accountService,
    CloudConfigStore? configStore,
    SyncStateStore? stateStore,
    SyncLocalAdapter? localAdapter,
    http.Client? httpClient,
    this.engine = const SyncEngine(),
    this.autoSync = true,
    this.pollInterval = const Duration(seconds: 45),
    this.pushDebounce = const Duration(milliseconds: 1400),
    DateTime Function()? clock,
  }) : _configStoreInput = configStore,
       _stateStoreInput = stateStore,
       _localAdapterInput = localAdapter,
       _httpClientInput = httpClient,
       _clock = clock ?? DateTime.now;

  final SettingsProvider settingsProvider;
  final AppsProvider appsProvider;
  final SupabaseConfig? initialConfig;
  final CloudAccountService? accountService;
  final SyncEngine engine;
  final bool autoSync;
  final Duration pollInterval;
  final Duration pushDebounce;
  final DateTime Function() _clock;

  final CloudConfigStore? _configStoreInput;
  final SyncStateStore? _stateStoreInput;
  final SyncLocalAdapter? _localAdapterInput;
  final http.Client? _httpClientInput;

  CloudConfigStore? _configStore;
  SyncStateStore? _stateStore;
  SyncLocalAdapter? _localAdapter;
  http.Client? _ownedClient;
  bool _ownsClient = false;
  CloudAccountService? _service;
  SupabaseConfig? _config;
  SyncState? _state;
  bool _initialized = false;
  bool _initializing = false;
  Future<void>? _initFuture;
  bool _disposed = false;
  CloudSyncStatus _status = CloudSyncStatus.signedOut;
  bool _otherAccount = false;
  String? _lastError;
  bool _syncing = false;
  bool _again = false;
  bool _applyingLocal = false;
  Timer? _pollTimer;
  Timer? _debounceTimer;
  bool _watchingLocal = false;

  bool get initialized => _initialized;

  bool get loading => _initializing;

  SupabaseConfig? get config => _config;

  CloudAccountService? get service => _service;

  CloudSession? get session => _service?.session;

  bool get isSignedIn => _service?.isSignedIn ?? false;

  CloudSyncStatus get status =>
      isSignedIn ? _status : CloudSyncStatus.signedOut;

  bool get otherAccount => _otherAccount;

  bool get syncing => _syncing;

  String? get lastError => _lastError;

  DateTime? get lastSyncedAt {
    final raw = _state?.lastSyncedAt;
    if (raw == null) return null;
    return DateTime.tryParse(raw)?.toLocal();
  }

  List<SyncConflict> get conflicts =>
      List<SyncConflict>.unmodifiable(_state?.conflicts ?? const []);

  SyncLocalAdapter get _effectiveAdapter => _localAdapter ??=
      _localAdapterInput ??
      ObtainiumSyncLocalAdapter(
        appsProvider: appsProvider,
        settingsProvider: settingsProvider,
      );

  Future<CloudConfigStore> _resolveConfigStore() async {
    final existing = _configStore ?? _configStoreInput;
    if (existing != null) return existing;
    final dir = await getAppStorageDir();
    final store = FileCloudConfigStore.inDirectory(dir);
    _configStore = store;
    return store;
  }

  Future<SyncStateStore> _resolveStateStore() async {
    final existing = _stateStore;
    if (existing != null) return existing;
    final dir = await getAppStorageDir();
    final store = SyncFileStateStore(
      File('${dir.path}${Platform.pathSeparator}nexus_cloud_sync_state.json'),
    );
    _stateStore = store;
    return store;
  }

  Future<void> _loadState() async {
    try {
      final store = await _resolveStateStore();
      _state = await store.load();
    } catch (error) {
      AppLogger.warn('Could not load local cloud sync state: $error');
      _state ??= SyncState();
    }
  }

  Future<void> initialize() {
    if (_initialized) return Future.value();
    return _initFuture ??= _doInitialize();
  }

  Future<void> _doInitialize() async {
    if (_disposed) return;
    _initializing = true;
    _notify();
    try {
      _localAdapter = _localAdapterInput;
      _stateStore = _stateStoreInput;
      if (accountService != null) {
        _service = accountService;
        _config = accountService!.config;
      } else {
        SupabaseConfig? config = initialConfig;
        if (config == null) {
          final store = await _resolveConfigStore();
          final stored = await store.load();
          if (stored != null) {
            try {
              config = SupabaseConfig.parse(
                projectUrl: stored.projectUrl,
                anonKey: stored.anonKey,
              );
            } on CloudConfigException {
              config = null;
            }
          }
          if (config == null) {
            try {
              config = SupabaseConfig.tryFromBuildTime();
            } on CloudConfigException {
              config = null;
            }
          }
        }
        _config = config;
        if (config != null) await _attachService(config);
      }
      final restored = await _restoreSessionSafely();
      await _loadState();
      _initialized = true;
      await _handleSession(
        triggerSync: autoSync && restored,
        preserveError: !restored,
      );
    } catch (error) {
      AppLogger.warn('Cloud sync initialization failed: $error');
      _lastError = _errorText(error);
      _initialized = true;
    } finally {
      _initializing = false;
      _notify();
    }
  }

  Future<bool> _restoreSessionSafely() async {
    final service = _service;
    if (service == null) return true;
    try {
      await service.restoreSession();
      return true;
    } catch (error) {
      AppLogger.warn('Cloud session restore failed: $error');
      _lastError = _errorText(error);
      _status = _isOfflineError(error)
          ? CloudSyncStatus.offline
          : CloudSyncStatus.error;
      return false;
    }
  }

  Future<void> _attachService(SupabaseConfig config) async {
    if (accountService != null) {
      _config = config;
      return;
    }
    final dir = await getAppStorageDir();
    if (_ownedClient == null) {
      if (_httpClientInput != null) {
        _ownedClient = _httpClientInput;
        _ownsClient = false;
      } else {
        _ownedClient = http.Client();
        _ownsClient = true;
      }
    }
    _service = CloudAccountService(
      config: config,
      client: _ownedClient!,
      sessionStore: FileCloudSessionStore.inDirectory(dir),
      clock: _clock,
    );
    _config = config;
  }

  Future<void> saveConfig(SupabaseConfig config) async {
    if (accountService != null) {
      _config = config;
      _notify();
      return;
    }
    _stopAutoSync();
    final store = await _resolveConfigStore();
    await store.save(
      CloudAccountConfig(
        projectUrl: config.projectUrl,
        anonKey: config.anonKey,
      ),
    );
    await _attachService(config);
    final restored = await _restoreSessionSafely();
    _initialized = true;
    await _handleSession(
      triggerSync: autoSync && restored,
      preserveError: !restored,
    );
    _notify();
  }

  Future<void> _handleSession({
    required bool triggerSync,
    bool preserveError = false,
  }) async {
    final service = _service;
    final session = service?.session;
    if (service == null || session == null) {
      _otherAccount = false;
      _stopAutoSync();
      _status = CloudSyncStatus.signedOut;
      _lastError = null;
      _notify();
      return;
    }
    await _loadState();
    final state = _state ?? SyncState();
    if (state.ownerUserId != null && state.ownerUserId != session.userId) {
      _otherAccount = true;
      _stopAutoSync();
      _notify();
      return;
    }
    if (state.ownerUserId == null) {
      state.ownerUserId = session.userId;
      _state = state;
      try {
        final store = await _resolveStateStore();
        await store.save(state);
      } catch (error) {
        AppLogger.warn('Could not save cloud sync owner: $error');
      }
    }
    _otherAccount = false;
    if (!preserveError) {
      _status = CloudSyncStatus.synced;
      _lastError = null;
    }
    _notify();
    _startAutoSync();
    if (triggerSync) unawaited(syncNow());
  }

  Future<void> requestEmailCode(String email, {String? redirectTo}) async {
    final service = _service;
    if (service == null) {
      throw const CloudApiException('Cloud sync is not configured.');
    }
    await service.requestEmailCode(email, redirectTo: redirectTo);
  }

  Future<CloudSession> verifyEmailCode({
    required String email,
    required String token,
  }) async {
    final service = _service;
    if (service == null) {
      throw const CloudApiException('Cloud sync is not configured.');
    }
    final session = await service.verifyEmailCode(email: email, token: token);
    await _handleSession(triggerSync: autoSync);
    return session;
  }

  Future<CloudSession> completeAuthCallback(
    AuthCallback callback, {
    String? codeVerifier,
  }) async {
    final service = _service;
    if (service == null) {
      throw const CloudApiException('Cloud sync is not configured.');
    }
    final session = await service.completeAuthCallback(
      callback,
      codeVerifier: codeVerifier,
    );
    await _handleSession(triggerSync: autoSync);
    return session;
  }

  Future<void> signOutAllDevices() async {
    final service = _service;
    if (service == null) return;
    try {
      await service.signOutAllDevices();
    } finally {
      _stopAutoSync();
      _otherAccount = false;
      _status = CloudSyncStatus.signedOut;
      _lastError = null;
      _notify();
    }
  }

  Future<void> deleteAccount() async {
    final service = _service;
    if (service == null) return;
    await service.deleteAccount();
    await _resetCloudState();
    _stopAutoSync();
    _otherAccount = false;
    _status = CloudSyncStatus.signedOut;
    _lastError = null;
    _notify();
  }

  Future<void> eraseCloudCopy() async {
    final service = _service;
    if (service == null) {
      throw const CloudAuthException('Not signed in.', statusCode: 401);
    }
    await service.eraseCloudData();
    await _resetCloudState();
    try {
      await service.signOutAllDevices();
    } catch (error) {
      AppLogger.warn('Cloud sign-out after erase failed: $error');
    }
    _stopAutoSync();
    _otherAccount = false;
    _status = CloudSyncStatus.signedOut;
    _lastError = null;
    _notify();
  }

  Future<void> _resetCloudState() async {
    final fresh = SyncState();
    _state = fresh;
    try {
      final store = await _resolveStateStore();
      await store.save(fresh);
    } catch (error) {
      AppLogger.warn('Could not reset cloud sync state: $error');
    }
  }

  Future<bool> _prepareLocalProviders() async {
    if (_localAdapterInput != null) return true;
    try {
      await appsProvider.ready;
      await appsProvider.waitForAppsToLoad();
      if (settingsProvider.prefs == null) {
        await settingsProvider.initializeSettings();
      }
      return true;
    } catch (error) {
      AppLogger.warn('Cloud sync could not wait for local data: $error');
      _lastError = _errorText(error);
      return false;
    }
  }

  Future<void> syncNow() async {
    final service = _service;
    if (service == null || !service.isSignedIn || _otherAccount) return;
    if (_syncing) {
      _again = true;
      return;
    }
    _syncing = true;
    _status = CloudSyncStatus.syncing;
    _lastError = null;
    _notify();
    try {
      final ready = await _prepareLocalProviders();
      if (!ready) {
        _status = CloudSyncStatus.error;
        _notify();
        return;
      }
      if (_disposed) return;
      final session = await service.ensureFreshSession();
      final store = await _resolveStateStore();
      final state = await store.load();
      if (state.ownerUserId != null && state.ownerUserId != session.userId) {
        _otherAccount = true;
        _stopAutoSync();
        _status = CloudSyncStatus.synced;
        _notify();
        return;
      }
      if (state.ownerUserId == null) {
        state.ownerUserId = session.userId;
        await store.save(state);
      }
      final coordinator = CloudSyncCoordinator(
        adapter: _effectiveAdapter,
        stateStore: store,
        client: service.syncClient,
        engine: engine,
        clock: _clock,
      );
      _applyingLocal = true;
      final result = await coordinator.sync(session: session);
      _state = result.state;
      _status = CloudSyncStatus.synced;
      _lastError = null;
    } catch (error) {
      AppLogger.warn('Cloud sync failed: $error');
      _lastError = _errorText(error);
      _status = _isOfflineError(error)
          ? CloudSyncStatus.offline
          : CloudSyncStatus.error;
    } finally {
      _applyingLocal = false;
      _syncing = false;
      _notify();
    }
    if (_again) {
      _again = false;
      if (!_disposed && isSignedIn && !_otherAccount) {
        unawaited(syncNow());
      }
    }
  }

  Future<void> resolveConflict(
    SyncConflict conflict, {
    required bool keepLocal,
  }) async {
    final service = _service;
    if (service == null || _otherAccount || _syncing) return;
    try {
      await service.ensureFreshSession();
      final store = await _resolveStateStore();
      final coordinator = CloudSyncCoordinator(
        adapter: _effectiveAdapter,
        stateStore: store,
        client: service.syncClient,
        engine: engine,
        clock: _clock,
      );
      _applyingLocal = true;
      _state = await coordinator.resolveConflict(
        conflict: conflict,
        keepLocal: keepLocal,
      );
      _applyingLocal = false;
      _notify();
      await syncNow();
    } catch (error) {
      _applyingLocal = false;
      AppLogger.warn('Could not resolve cloud sync conflict: $error');
      _lastError = _errorText(error);
      _status = _isOfflineError(error)
          ? CloudSyncStatus.offline
          : CloudSyncStatus.error;
      _notify();
    }
  }

  Future<void> resolveOtherAccount({required bool keepLocal}) async {
    final service = _service;
    final session = service?.session;
    if (service == null || session == null) return;
    final store = await _resolveStateStore();
    if (!keepLocal) {
      final adapter = _effectiveAdapter;
      await adapter.applyApps(
        upserts: const {},
        deletes: adapter.readApps().keys.toList(),
      );
      await adapter.applySettings(
        upserts: const {},
        deletes: adapter.readSettings().keys.toList(),
      );
    }
    final fresh = SyncState(ownerUserId: session.userId);
    await store.save(fresh);
    _state = fresh;
    _otherAccount = false;
    _status = CloudSyncStatus.synced;
    _lastError = null;
    _notify();
    _startAutoSync();
    await syncNow();
  }

  void _startAutoSync() {
    if (!autoSync || _disposed) return;
    _stopAutoSync();
    if (_service?.session == null || _otherAccount) return;
    _pollTimer = Timer.periodic(pollInterval, (_) {
      if (!_disposed && isSignedIn && !_otherAccount) {
        unawaited(syncNow());
      }
    });
    if (!_watchingLocal) {
      settingsProvider.addListener(_onLocalChanged);
      appsProvider.addListener(_onLocalChanged);
      _watchingLocal = true;
    }
  }

  void _stopAutoSync() {
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    if (_watchingLocal) {
      settingsProvider.removeListener(_onLocalChanged);
      appsProvider.removeListener(_onLocalChanged);
      _watchingLocal = false;
    }
  }

  void _onLocalChanged() {
    if (_disposed || _applyingLocal || !autoSync) return;
    if (_service == null || !_service!.isSignedIn || _otherAccount) return;
    if (_localAdapterInput == null && appsProvider.loadingApps) return;
    if (_syncing) {
      _again = true;
      return;
    }
    _debounceTimer?.cancel();
    _debounceTimer = Timer(pushDebounce, () {
      _debounceTimer = null;
      if (!_disposed && isSignedIn && !_otherAccount) {
        unawaited(syncNow());
      }
    });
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

  String _errorText(Object error) {
    if (error is CloudApiException) {
      final message = error.message.trim();
      if (message.isNotEmpty) return message;
    }
    if (error is SyncFormatException) return error.message;
    final text = error.toString().trim();
    return text.isEmpty ? error.runtimeType.toString() : text;
  }

  bool _isOfflineError(Object error) {
    if (error is TimeoutException || error is SocketException) return true;
    if (error is CloudApiException) {
      final lower = error.message.toLowerCase();
      return lower.contains('network') ||
          lower.contains('timed out') ||
          lower.contains('offline') ||
          lower.contains('socket');
    }
    return false;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _stopAutoSync();
    if (_ownsClient) {
      _ownedClient?.close();
    }
    _ownedClient = null;
    super.dispose();
  }
}

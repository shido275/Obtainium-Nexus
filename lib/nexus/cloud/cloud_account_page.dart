import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart' show Clipboard, ClipboardData;
import 'package:http/http.dart' as http;
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/cloud/cloud.dart';
import 'package:obtainium/nexus/cloud/cloud_account_ui_helpers.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';
import 'package:obtainium/providers/apps_provider.dart' show getAppStorageDir;
import 'package:obtainium/theme.dart';

typedef CloudCatalogLoader =
    Future<List<CommunityConfig>> Function({String? accessToken});

typedef CloudCatalogReporter =
    Future<CommunityReport> Function({
      required String accessToken,
      required String userId,
      required String configId,
      required String reason,
      required String details,
    });

class CloudAccountPage extends StatefulWidget {
  const CloudAccountPage({
    super.key,
    this.accountService,
    this.catalogLoader,
    this.catalogReporter,
    this.configStore,
    this.initialConfig,
    this.redirectTo,
    this.cloudSync,
  });

  final CloudAccountService? accountService;
  final CloudCatalogLoader? catalogLoader;
  final CloudCatalogReporter? catalogReporter;
  final CloudConfigStore? configStore;
  final SupabaseConfig? initialConfig;
  final String? redirectTo;
  final CloudSyncProvider? cloudSync;

  @override
  State<CloudAccountPage> createState() => _CloudAccountPageState();
}

class _ReportDraft {
  const _ReportDraft(this.reason, this.details);

  final String reason;
  final String details;
}

class _CloudAccountPageState extends State<CloudAccountPage> {
  final TextEditingController _projectUrlController = TextEditingController();
  final TextEditingController _anonKeyController = TextEditingController();
  final TextEditingController _emailController = TextEditingController();
  final TextEditingController _codeController = TextEditingController();
  final TextEditingController _callbackController = TextEditingController();
  final TextEditingController _searchController = TextEditingController();

  CloudConfigStore? _configStore;
  CloudAccountService? _service;
  http.Client? _ownedClient;
  SupabaseConfig? _config;
  List<CommunityConfig> _catalog = const [];
  bool _loading = true;
  bool _savingConfig = false;
  bool _busy = false;
  bool _catalogLoading = false;
  String? _statusMessage;
  String? _errorMessage;
  String? _urlError;
  String? _keyError;
  String? _catalogError;
  bool _eraseArmed = false;
  bool _useAccountArmed = false;
  bool _resolvingAccount = false;
  bool _controllerSignedIn = false;

  @override
  void initState() {
    super.initState();
    if (widget.cloudSync != null) {
      widget.cloudSync!.addListener(_onCloudSyncChanged);
      unawaited(_initializeController());
    } else {
      _configStore = widget.configStore;
      unawaited(_initialize());
    }
  }

  @override
  void dispose() {
    widget.cloudSync?.removeListener(_onCloudSyncChanged);
    _projectUrlController.dispose();
    _anonKeyController.dispose();
    _emailController.dispose();
    _codeController.dispose();
    _callbackController.dispose();
    _searchController.dispose();
    _ownedClient?.close();
    super.dispose();
  }

  void _onCloudSyncChanged() {
    if (!mounted) return;
    final cloud = widget.cloudSync!;
    final signedIn = cloud.isSignedIn;
    final changed = signedIn != _controllerSignedIn;
    _controllerSignedIn = signedIn;
    setState(() {
      _config = cloud.config;
      _service = cloud.service;
    });
    if (changed) unawaited(_loadCatalog());
  }

  Future<void> _initializeController() async {
    final cloud = widget.cloudSync!;
    try {
      await cloud.initialize();
    } catch (error, stack) {
      AppLogger.error(
        error,
        stackTrace: stack,
        message: 'Failed to initialize cloud sync',
      );
    }
    if (!mounted) return;
    final config = cloud.config;
    _controllerSignedIn = cloud.isSignedIn;
    setState(() {
      _loading = false;
      _config = config;
      _service = cloud.service;
      if (config != null) {
        _projectUrlController.text = config.projectUrl;
        _anonKeyController.text = config.anonKey;
      }
      if (cloud.lastError != null) {
        _errorMessage = tr('cloudSyncErrorDetail', args: [cloud.lastError!]);
      }
    });
    await _loadCatalog();
  }

  Future<CloudConfigStore> _resolveConfigStore() async {
    final existing = _configStore ?? widget.configStore;
    if (existing != null) {
      _configStore = existing;
      return existing;
    }
    final dir = await getAppStorageDir();
    final store = FileCloudConfigStore.inDirectory(dir);
    _configStore = store;
    return store;
  }

  Future<void> _initialize() async {
    try {
      SupabaseConfig? config =
          widget.initialConfig ?? widget.accountService?.config;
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
      if (!mounted) return;
      setState(() {
        _loading = false;
        _config = config;
        if (config != null) {
          _projectUrlController.text = config.projectUrl;
          _anonKeyController.text = config.anonKey;
        }
      });
      if (config != null) await _attachService(config);
    } catch (error, stack) {
      AppLogger.error(
        error,
        stackTrace: stack,
        message: 'Failed to load cloud account settings',
      );
      if (!mounted) return;
      setState(() {
        _loading = false;
        _errorMessage = _describeError(error);
      });
    }
  }

  Future<void> _attachService(SupabaseConfig config) async {
    CloudAccountService service;
    try {
      final injected = widget.accountService;
      if (injected != null) {
        service = injected;
      } else {
        final dir = await getAppStorageDir();
        _ownedClient ??= http.Client();
        service = CloudAccountService(
          config: config,
          client: _ownedClient!,
          sessionStore: FileCloudSessionStore.inDirectory(dir),
        );
      }
    } catch (error, stack) {
      AppLogger.error(
        error,
        stackTrace: stack,
        message: 'Failed to initialize cloud account service',
      );
      if (!mounted) return;
      setState(() {
        _errorMessage = _describeError(error);
      });
      return;
    }
    _service = service;
    try {
      await service.restoreSession();
    } catch (error) {
      AppLogger.warn('Could not restore cloud session: $error');
      if (mounted) {
        setState(() {
          _errorMessage = _describeError(error);
        });
      }
    }
    if (!mounted) return;
    setState(() {});
    await _loadCatalog();
  }

  String _describeError(Object error, {String fallbackKey = 'cloudSyncError'}) {
    if (error is CloudConfigException) {
      if (error.message == SupabaseConfig.anonKeyOnlyWarning) {
        return tr('cloudAnonKeyServiceRole');
      }
      return tr('cloudConfigInvalid');
    }
    if (error is CloudApiException) {
      final message = error.message.trim();
      if (message.isNotEmpty) {
        return tr('cloudRequestFailed', args: [message]);
      }
      return tr(fallbackKey);
    }
    if (error is FormatException) return tr('cloudCallbackInvalid');
    return tr(fallbackKey);
  }

  Future<void> _saveConfig() async {
    FocusScope.of(context).unfocus();
    setState(() {
      _urlError = null;
      _keyError = null;
      _statusMessage = null;
      _errorMessage = null;
    });
    final SupabaseConfig config;
    try {
      config = SupabaseConfig.parse(
        projectUrl: _projectUrlController.text,
        anonKey: _anonKeyController.text,
      );
    } on CloudConfigException catch (error) {
      final isServiceRole = error.message == SupabaseConfig.anonKeyOnlyWarning;
      final isUrlError = error.message.contains('project URL');
      final message = isServiceRole
          ? tr('cloudAnonKeyServiceRole')
          : tr('cloudConfigInvalid');
      setState(() {
        if (isUrlError) {
          _urlError = message;
        } else {
          _keyError = message;
        }
        _errorMessage = message;
      });
      return;
    }
    final cloud = widget.cloudSync;
    if (cloud != null) {
      setState(() {
        _savingConfig = true;
      });
      try {
        await cloud.saveConfig(config);
        if (!mounted) return;
        _controllerSignedIn = cloud.isSignedIn;
        setState(() {
          _config = cloud.config;
          _service = cloud.service;
          _projectUrlController.text = config.projectUrl;
          _anonKeyController.text = config.anonKey;
          _savingConfig = false;
          _statusMessage = tr('cloudConfigSaved');
        });
        await _loadCatalog();
      } catch (error, stack) {
        AppLogger.error(
          error,
          stackTrace: stack,
          message: 'Failed to save cloud connection settings',
        );
        if (!mounted) return;
        setState(() {
          _savingConfig = false;
          _errorMessage = _describeError(error);
        });
      }
      return;
    }
    setState(() {
      _savingConfig = true;
    });
    try {
      final store = await _resolveConfigStore();
      await store.save(
        CloudAccountConfig(
          projectUrl: config.projectUrl,
          anonKey: config.anonKey,
        ),
      );
      if (!mounted) return;
      setState(() {
        _config = config;
        _projectUrlController.text = config.projectUrl;
        _anonKeyController.text = config.anonKey;
        _savingConfig = false;
        _statusMessage = tr('cloudConfigSaved');
      });
      await _attachService(config);
    } catch (error, stack) {
      AppLogger.error(
        error,
        stackTrace: stack,
        message: 'Failed to save cloud connection settings',
      );
      if (!mounted) return;
      setState(() {
        _savingConfig = false;
        _errorMessage = _describeError(error);
      });
    }
  }

  Future<void> _loadCatalog() async {
    if (!mounted) return;
    setState(() {
      _catalogLoading = true;
      _catalogError = null;
    });
    try {
      final loader = widget.catalogLoader;
      List<CommunityConfig> configs;
      if (loader != null) {
        configs = await loader(accessToken: _service?.session?.accessToken);
      } else {
        final service = _service;
        if (service == null) {
          if (!mounted) return;
          setState(() {
            _catalog = const [];
            _catalogLoading = false;
          });
          return;
        }
        configs = await service.syncClient.listCommunityConfigs(
          accessToken: service.session?.accessToken,
        );
      }
      if (!mounted) return;
      setState(() {
        _catalog = configs;
        _catalogLoading = false;
      });
    } catch (error) {
      AppLogger.warn('Failed to load community configs: $error');
      if (!mounted) return;
      setState(() {
        _catalogLoading = false;
        _catalogError = _describeError(
          error,
          fallbackKey: 'cloudCommunityLoadFailed',
        );
      });
    }
  }

  Future<void> _copyText(String text) async {
    try {
      await Clipboard.setData(ClipboardData(text: text));
      if (!mounted) return;
      setState(() {
        _errorMessage = null;
        _statusMessage = tr('cloudCopied');
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _statusMessage = null;
        _errorMessage = tr('cloudCopyFailed', args: [error.toString()]);
      });
    }
  }

  Future<void> _sendCode() async {
    final cloud = widget.cloudSync;
    final service = cloud?.service ?? _service;
    if (service == null) return;
    final email = _emailController.text.trim();
    if (email.isEmpty ||
        !email.contains('@') ||
        email.startsWith('@') ||
        email.endsWith('@') ||
        email.contains(' ')) {
      setState(() {
        _statusMessage = null;
        _errorMessage = tr('cloudSignInEmailInvalid');
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _errorMessage = null;
      _statusMessage = null;
    });
    try {
      if (cloud != null) {
        await cloud.requestEmailCode(email, redirectTo: widget.redirectTo);
      } else {
        await service.requestEmailCode(email, redirectTo: widget.redirectTo);
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = tr('cloudCodeSent');
      });
    } catch (error) {
      AppLogger.warn('Cloud sign-in code request failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMessage = _describeError(error, fallbackKey: 'cloudSignInFailed');
      });
    }
  }

  Future<void> _verifyCode() async {
    final cloud = widget.cloudSync;
    final service = cloud?.service ?? _service;
    if (service == null) return;
    final email = _emailController.text.trim();
    final token = _codeController.text.trim();
    if (token.isEmpty) {
      setState(() {
        _statusMessage = null;
        _errorMessage = tr('cloudCodeRequired');
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _errorMessage = null;
      _statusMessage = null;
    });
    try {
      if (cloud != null) {
        await cloud.verifyEmailCode(email: email, token: token);
      } else {
        await service.verifyEmailCode(email: email, token: token);
      }
      if (!mounted) return;
      _codeController.clear();
      setState(() {
        _busy = false;
        _statusMessage = tr('cloudSignedIn');
      });
      await _loadCatalog();
    } catch (error) {
      AppLogger.warn('Cloud sign-in verification failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMessage = _describeError(error, fallbackKey: 'cloudSignInFailed');
      });
    }
  }

  Future<void> _completeCallback() async {
    final cloud = widget.cloudSync;
    final service = cloud?.service ?? _service;
    if (service == null) return;
    final raw = _callbackController.text.trim();
    AuthCallback? callback;
    try {
      final uri = Uri.tryParse(raw);
      callback = uri == null ? null : parseAuthCallback(uri);
    } on FormatException {
      callback = null;
    }
    if (callback == null) {
      setState(() {
        _statusMessage = null;
        _errorMessage = tr('cloudCallbackInvalid');
      });
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() {
      _busy = true;
      _errorMessage = null;
      _statusMessage = null;
    });
    try {
      if (cloud != null) {
        await cloud.completeAuthCallback(callback);
      } else {
        await service.completeAuthCallback(callback);
      }
      if (!mounted) return;
      _callbackController.clear();
      setState(() {
        _busy = false;
        _statusMessage = tr('cloudSignedIn');
      });
      await _loadCatalog();
    } catch (error) {
      AppLogger.warn('Cloud sign-in callback failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMessage = _describeError(error, fallbackKey: 'cloudSignInFailed');
      });
    }
  }

  Future<bool> _confirm({
    required String title,
    required String body,
    required String confirmLabel,
    bool destructive = false,
  }) async {
    final result = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(title),
        content: SingleChildScrollView(child: Text(body)),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(ctx).pop(false),
            child: Text(tr('cloudCancel')),
          ),
          FilledButton(
            style: destructive
                ? FilledButton.styleFrom(
                    backgroundColor: Theme.of(ctx).colorScheme.error,
                    foregroundColor: Theme.of(ctx).colorScheme.onError,
                  )
                : null,
            onPressed: () => Navigator.of(ctx).pop(true),
            child: Text(confirmLabel),
          ),
        ],
      ),
    );
    return result == true;
  }

  Future<void> _signOutAll() async {
    final service = _service;
    if (service == null || _busy) return;
    final confirmed = await _confirm(
      title: tr('cloudSignOutAll'),
      body: tr('cloudSignOutAllConfirm'),
      confirmLabel: tr('cloudSignOutAll'),
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _busy = true;
      _errorMessage = null;
      _statusMessage = null;
    });
    try {
      await service.signOutAllDevices();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = tr('cloudSignedOut');
      });
      await _loadCatalog();
    } catch (error) {
      AppLogger.warn('Cloud sign-out failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMessage = _describeError(error);
      });
    }
  }

  Future<void> _signOut() async {
    final cloud = widget.cloudSync;
    if (cloud == null || _busy) return;
    setState(() {
      _busy = true;
      _errorMessage = null;
      _statusMessage = null;
      _eraseArmed = false;
      _useAccountArmed = false;
    });
    try {
      await cloud.signOutAllDevices();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = tr('cloudSignedOut');
      });
      await _loadCatalog();
    } catch (error) {
      AppLogger.warn('Cloud sign-out failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMessage = _describeError(error);
      });
    }
  }

  Future<void> _eraseCloudCopy() async {
    final cloud = widget.cloudSync;
    if (cloud == null || _busy) return;
    if (!_eraseArmed) {
      setState(() {
        _eraseArmed = true;
        _errorMessage = null;
        _statusMessage = null;
      });
      return;
    }
    setState(() {
      _busy = true;
      _errorMessage = null;
      _statusMessage = null;
    });
    try {
      await cloud.eraseCloudCopy();
      if (!mounted) return;
      setState(() {
        _busy = false;
        _eraseArmed = false;
        _statusMessage = tr('cloudSyncCloudCopyErased');
      });
      await _loadCatalog();
    } catch (error) {
      AppLogger.warn('Cloud copy erase failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _eraseArmed = false;
        _errorMessage = tr('cloudSyncEraseFailed');
      });
    }
  }

  Future<void> _resolveOtherAccount({required bool keepLocal}) async {
    final cloud = widget.cloudSync;
    if (cloud == null || _resolvingAccount) return;
    setState(() {
      _resolvingAccount = true;
      _errorMessage = null;
      _statusMessage = null;
    });
    try {
      await cloud.resolveOtherAccount(keepLocal: keepLocal);
      if (!mounted) return;
      setState(() {
        _resolvingAccount = false;
        _useAccountArmed = false;
      });
    } catch (error) {
      AppLogger.warn('Cloud account merge choice failed: $error');
      if (!mounted) return;
      setState(() {
        _resolvingAccount = false;
        _useAccountArmed = false;
        _errorMessage = _describeError(error);
      });
    }
  }

  Future<void> _deleteAccount() async {
    final cloud = widget.cloudSync;
    final service = cloud?.service ?? _service;
    if (service == null || _busy) return;
    final confirmed = await _confirm(
      title: tr('cloudDeleteAccount'),
      body: tr('cloudDeleteAccountWarning'),
      confirmLabel: tr('cloudDeleteAccountConfirm'),
      destructive: true,
    );
    if (!confirmed || !mounted) return;
    setState(() {
      _busy = true;
      _errorMessage = null;
      _statusMessage = null;
    });
    try {
      if (cloud != null) {
        await cloud.deleteAccount();
      } else {
        await service.deleteAccount();
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = tr('cloudAccountDeleted');
      });
      await _loadCatalog();
    } catch (error) {
      AppLogger.warn('Cloud account deletion failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMessage = _describeError(error);
      });
    }
  }

  Future<_ReportDraft?> _showReportDialog(CommunityConfig config) {
    return showDialog<_ReportDraft>(
      context: context,
      builder: (_) => _ReportDialog(config: config),
    );
  }

  Future<void> _reportConfig(CommunityConfig config) async {
    final service = _service;
    if (service == null || !service.isSignedIn) {
      setState(() {
        _statusMessage = null;
        _errorMessage = tr('cloudCommunitySignInToReport');
      });
      return;
    }
    final draft = await _showReportDialog(config);
    if (draft == null || !mounted) return;
    final session = service.session;
    if (session == null) {
      setState(() {
        _statusMessage = null;
        _errorMessage = tr('cloudCommunitySignInToReport');
      });
      return;
    }
    setState(() {
      _busy = true;
      _errorMessage = null;
      _statusMessage = null;
    });
    try {
      final reporter = widget.catalogReporter;
      if (reporter != null) {
        await reporter(
          accessToken: session.accessToken,
          userId: session.userId,
          configId: config.id,
          reason: draft.reason,
          details: draft.details,
        );
      } else {
        await service.syncClient.submitCommunityReport(
          accessToken: session.accessToken,
          userId: session.userId,
          configId: config.id,
          reason: draft.reason,
          details: draft.details,
        );
      }
      if (!mounted) return;
      setState(() {
        _busy = false;
        _statusMessage = tr('cloudCommunityReportSent');
      });
    } catch (error) {
      AppLogger.warn('Community config report failed: $error');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _errorMessage = _describeError(
          error,
          fallbackKey: 'cloudCommunityReportFailed',
        );
      });
    }
  }

  List<CommunityConfig> get _filteredCatalog {
    final query = _searchController.text.trim().toLowerCase();
    if (query.isEmpty) return _catalog;
    return _catalog.where((config) {
      final haystack = <String>[
        config.name,
        config.description,
        config.platform,
        ...config.tags,
        ...communityConfigCategories(config),
        communityConfigAppUrl(config) ?? '',
        communityConfigSourceLabel(config) ?? '',
        communityConfigAuthor(config) ?? '',
      ].join(' ').toLowerCase();
      return haystack.contains(query);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      body: CustomScrollView(
        slivers: <Widget>[
          CustomAppBar(title: tr('cloudSyncTitle')),
          SliverPadding(
            padding: AppPaddings.page,
            sliver: SliverToBoxAdapter(child: _buildBody(context)),
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: MediaQuery.of(context).padding.bottom),
          ),
        ],
      ),
    );
  }

  Widget _buildBody(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacings.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sectionGap,
        children: [
          _buildIntroCard(context),
          if (_errorMessage != null)
            _banner(context, _errorMessage!, isError: true),
          if (_statusMessage != null)
            _banner(context, _statusMessage!, isError: false),
          _buildConnectionSection(context),
          _buildAccountSection(context),
          if (widget.cloudSync != null &&
              widget.cloudSync!.conflicts.isNotEmpty)
            _buildCloudConflictsSection(context, widget.cloudSync!),
          _buildCatalogSection(context),
        ],
      ),
    );
  }

  Widget _banner(BuildContext context, String text, {required bool isError}) {
    final cs = Theme.of(context).colorScheme;
    return ConnectedCard(
      color: isError ? cs.errorContainer : cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Text(
        text,
        style: Theme.of(context).textTheme.bodyMedium?.copyWith(
          color: isError ? cs.onErrorContainer : null,
        ),
      ),
    );
  }

  Widget _buildIntroCard(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: AppSpacings.md,
        children: [
          Icon(Icons.cloud_outlined, color: cs.primary),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppSpacings.xs,
              children: [
                Text(tr('cloudOptionalAccount'), style: textTheme.titleSmall),
                Text(
                  tr('cloudAccountFreeSyncNote'),
                  style: textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildConnectionSection(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.sm,
      children: [
        SectionHeader(tr('cloudConnection'), padding: EdgeInsets.zero),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              TextField(
                controller: _projectUrlController,
                enabled: !_savingConfig,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: tr('cloudProjectUrl'),
                  errorText: _urlError,
                ),
              ),
              TextField(
                controller: _anonKeyController,
                enabled: !_savingConfig,
                maxLines: 2,
                minLines: 1,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: tr('cloudAnonKey'),
                  helperText: tr('cloudAnonKeyHelp'),
                  helperMaxLines: 3,
                  errorText: _keyError,
                ),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.icon(
                  onPressed: _savingConfig
                      ? null
                      : () => unawaited(_saveConfig()),
                  icon: _savingConfig
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.cloud_done_outlined),
                  label: Text(tr('cloudSaveConfig')),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildAccountSection(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final service = _service;
    final session = service?.session;
    final notConfigured = _config == null || service == null;
    final cloud = widget.cloudSync;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.sm,
      children: [
        SectionHeader(
          cloud != null
              ? (cloud.isSignedIn
                    ? tr('cloudSyncSignedInTitle')
                    : tr('cloudSyncSignInTitle'))
              : tr('cloudAccount'),
          padding: EdgeInsets.zero,
        ),
        if (notConfigured)
          ConnectedCard(
            color: cs.surfaceContainerHighest,
            padding: AppPaddings.cardInner,
            child: Text(tr('cloudNotConfigured')),
          )
        else if (cloud != null) ...[
          if (!cloud.isSignedIn || cloud.session == null)
            _buildSignInCard(context, service)
          else if (cloud.otherAccount)
            _buildOtherAccountCard(context, cloud, cloud.session!)
          else
            _buildCloudSyncSignedInCard(context, cloud, cloud.session!),
        ] else if (service.isSignedIn && session != null)
          _buildSignedInCard(context, session)
        else
          _buildSignInCard(context, service),
      ],
    );
  }

  String _formatRelative(DateTime time) {
    final diff = DateTime.now().difference(time);
    if (diff.inSeconds < 60) return tr('cloudSyncSyncedJustNow');
    if (diff.inMinutes < 60) {
      return tr('cloudSyncSyncedMinutes', args: [diff.inMinutes.toString()]);
    }
    if (diff.inHours < 24) {
      return tr('cloudSyncSyncedHours', args: [diff.inHours.toString()]);
    }
    return tr('cloudSyncSyncedDays', args: [diff.inDays.toString()]);
  }

  String _cloudStatusText(CloudSyncProvider cloud) {
    switch (cloud.status) {
      case CloudSyncStatus.syncing:
        return tr('cloudSyncStatusSyncing');
      case CloudSyncStatus.error:
        return tr('cloudSyncStatusError');
      case CloudSyncStatus.offline:
        return tr('cloudSyncStatusOffline');
      case CloudSyncStatus.signedOut:
        return tr('cloudSyncStatusReady');
      case CloudSyncStatus.synced:
        final last = cloud.lastSyncedAt;
        if (last == null) return tr('cloudSyncStatusReady');
        return tr('cloudSyncStatusSynced', args: [_formatRelative(last)]);
    }
  }

  Widget _buildCloudSyncSignedInCard(
    BuildContext context,
    CloudSyncProvider cloud,
    CloudSession session,
  ) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final identity = session.email ?? session.userId;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacings.sm,
            children: [
              Icon(Icons.verified_user_outlined, color: cs.primary),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacings.xs,
                  children: [
                    Text(
                      tr('cloudSignedInAs', args: [identity]),
                      style: textTheme.bodyMedium,
                    ),
                    Text(
                      _cloudStatusText(cloud),
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (cloud.lastError != null &&
              (cloud.status == CloudSyncStatus.error ||
                  cloud.status == CloudSyncStatus.offline))
            Text(
              tr('cloudSyncErrorDetail', args: [cloud.lastError!]),
              style: textTheme.bodySmall?.copyWith(color: cs.error),
            ),
          Wrap(
            spacing: AppSpacings.sm,
            runSpacing: AppSpacings.sm,
            children: [
              OutlinedButton.icon(
                onPressed: cloud.syncing || _busy
                    ? null
                    : () => unawaited(cloud.syncNow()),
                icon: cloud.syncing
                    ? const SizedBox(
                        width: 18,
                        height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.refresh),
                label: Text(
                  cloud.syncing ? tr('syncInProgress') : tr('syncNow'),
                ),
              ),
              OutlinedButton.icon(
                onPressed: cloud.syncing || _busy
                    ? null
                    : () => unawaited(_signOut()),
                icon: const Icon(Icons.logout),
                label: Text(tr('cloudSyncSignOut')),
              ),
            ],
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: cs.error),
              onPressed: cloud.syncing || _busy
                  ? null
                  : () => unawaited(_eraseCloudCopy()),
              icon: const Icon(Icons.delete_outline),
              label: Text(
                _eraseArmed
                    ? tr('cloudSyncEraseCloudCopyConfirm')
                    : tr('cloudSyncEraseCloudCopy'),
              ),
            ),
          ),
          Text(
            tr('cloudSyncEraseHelp'),
            style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              style: TextButton.styleFrom(foregroundColor: cs.error),
              onPressed: cloud.syncing || _busy
                  ? null
                  : () => unawaited(_deleteAccount()),
              icon: const Icon(Icons.delete_forever_outlined),
              label: Text(tr('cloudDeleteAccount')),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildOtherAccountCard(
    BuildContext context,
    CloudSyncProvider cloud,
    CloudSession session,
  ) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final identity = session.email ?? session.userId;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacings.sm,
            children: [
              Icon(Icons.verified_user_outlined, color: cs.primary),
              Expanded(
                child: Text(
                  tr('cloudSignedInAs', args: [identity]),
                  style: textTheme.bodyMedium,
                ),
              ),
            ],
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacings.sm,
            children: [
              Icon(Icons.shield_outlined, color: cs.error, size: 20),
              Expanded(
                child: Text(
                  tr('cloudSyncOtherAccount'),
                  style: textTheme.bodySmall?.copyWith(color: cs.error),
                ),
              ),
            ],
          ),
          Wrap(
            spacing: AppSpacings.sm,
            runSpacing: AppSpacings.sm,
            children: [
              FilledButton(
                onPressed: _resolvingAccount
                    ? null
                    : () => unawaited(_resolveOtherAccount(keepLocal: true)),
                child: Text(tr('cloudSyncKeepDevice')),
              ),
              OutlinedButton(
                style: _useAccountArmed
                    ? OutlinedButton.styleFrom(foregroundColor: cs.error)
                    : null,
                onPressed: _resolvingAccount
                    ? null
                    : () {
                        if (!_useAccountArmed) {
                          setState(() {
                            _useAccountArmed = true;
                          });
                        } else {
                          unawaited(_resolveOtherAccount(keepLocal: false));
                        }
                      },
                child: Text(
                  _useAccountArmed
                      ? tr('cloudSyncUseAccountConfirm')
                      : tr('cloudSyncUseAccountLibrary'),
                ),
              ),
            ],
          ),
          Text(
            tr('cloudSyncOtherAccountHelp'),
            style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  Widget _buildSignedInCard(BuildContext context, CloudSession session) {
    final cs = Theme.of(context).colorScheme;
    final identity = session.email ?? session.userId;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacings.sm,
            children: [
              Icon(Icons.verified_user_outlined, color: cs.primary),
              Expanded(
                child: Text(
                  tr('cloudSignedInAs', args: [identity]),
                  style: Theme.of(context).textTheme.bodyMedium,
                ),
              ),
            ],
          ),
          Wrap(
            spacing: AppSpacings.sm,
            runSpacing: AppSpacings.sm,
            children: [
              OutlinedButton.icon(
                onPressed: _busy ? null : () => unawaited(_signOutAll()),
                icon: const Icon(Icons.logout),
                label: Text(tr('cloudSignOutAll')),
              ),
              TextButton.icon(
                style: TextButton.styleFrom(foregroundColor: cs.error),
                onPressed: _busy ? null : () => unawaited(_deleteAccount()),
                icon: const Icon(Icons.delete_forever_outlined),
                label: Text(tr('cloudDeleteAccount')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildSignInCard(BuildContext context, CloudAccountService service) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Text(
            tr('cloudSignInDescription'),
            style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          TextField(
            controller: _emailController,
            enabled: !_busy,
            keyboardType: TextInputType.emailAddress,
            autocorrect: false,
            decoration: InputDecoration(labelText: tr('cloudEmail')),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.icon(
              onPressed: _busy ? null : () => unawaited(_sendCode()),
              icon: const Icon(Icons.mail_outline),
              label: Text(tr('cloudSendCode')),
            ),
          ),
          TextField(
            controller: _codeController,
            enabled: !_busy,
            keyboardType: TextInputType.number,
            autocorrect: false,
            decoration: InputDecoration(labelText: tr('cloudCode')),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton.tonalIcon(
              onPressed: _busy ? null : () => unawaited(_verifyCode()),
              icon: const Icon(Icons.login),
              label: Text(tr('cloudVerifyCode')),
            ),
          ),
          const SizedBox(height: AppSpacings.xs),
          Text(
            tr('cloudSignInLinkHint'),
            style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          TextField(
            controller: _callbackController,
            enabled: !_busy,
            autocorrect: false,
            decoration: InputDecoration(labelText: tr('cloudSignInLink')),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              onPressed: _busy ? null : () => unawaited(_completeCallback()),
              icon: const Icon(Icons.link),
              label: Text(tr('cloudCompleteSignIn')),
            ),
          ),
          const SizedBox(height: AppSpacings.xs),
          Text(
            tr('cloudSyncSignInOnlyAddsCopy'),
            style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
        ],
      ),
    );
  }

  String _payloadPreview(bool present, Object? payload) {
    if (!present) return tr('syncDeleted');
    if (payload is Map) {
      final url = payload['url'];
      if (url is String && url.trim().isNotEmpty) return url.trim();
      final name = payload['name'];
      if (name is String && name.trim().isNotEmpty) return name.trim();
    }
    final text = payload is String ? payload : jsonEncode(payload);
    return text.length > 160 ? '${text.substring(0, 160)}…' : text;
  }

  Widget _buildCloudConflictsSection(
    BuildContext context,
    CloudSyncProvider cloud,
  ) {
    final cs = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.sm,
      children: [
        SectionHeader(tr('syncConflicts'), padding: EdgeInsets.zero),
        Text(
          tr('cloudSyncConflictsHelp'),
          style: Theme.of(
            context,
          ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
        ),
        for (final conflict in cloud.conflicts)
          _buildCloudConflictCard(context, cloud, conflict),
      ],
    );
  }

  Widget _buildCloudConflictCard(
    BuildContext context,
    CloudSyncProvider cloud,
    SyncConflict conflict,
  ) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final title = conflict.kind == SyncRecordKind.app
        ? tr('syncConflictApp', args: [conflict.id])
        : tr('syncConflictSetting', args: [conflict.id]);
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Text(title, style: textTheme.titleSmall),
          Text(
            '${tr('syncLocalCopy')}: ${_payloadPreview(conflict.localPresent, conflict.localPayload)}',
            style: textTheme.bodySmall,
          ),
          Text(
            '${tr('cloudSyncCloudCopy')}: ${_payloadPreview(conflict.cloudPresent, conflict.cloudPayload)}',
            style: textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacings.xs),
          Wrap(
            spacing: AppSpacings.sm,
            runSpacing: AppSpacings.sm,
            children: [
              FilledButton.tonal(
                onPressed: cloud.syncing
                    ? null
                    : () => unawaited(
                        cloud.resolveConflict(conflict, keepLocal: true),
                      ),
                child: Text(tr('cloudKeepLocal')),
              ),
              OutlinedButton(
                onPressed: cloud.syncing
                    ? null
                    : () => unawaited(
                        cloud.resolveConflict(conflict, keepLocal: false),
                      ),
                child: Text(tr('cloudKeepCloud')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildCatalogSection(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final showCatalog = _service != null || widget.catalogLoader != null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.sm,
      children: [
        SectionHeader(tr('cloudCommunityCatalog'), padding: EdgeInsets.zero),
        if (!showCatalog)
          Text(
            tr('cloudCatalogRequiresConfig'),
            style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          )
        else ...[
          Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            spacing: AppSpacings.sm,
            children: [
              Expanded(
                child: TextField(
                  controller: _searchController,
                  onChanged: (_) => setState(() {}),
                  decoration: InputDecoration(
                    labelText: tr('cloudCatalogSearchHint'),
                    prefixIcon: const Icon(Icons.search),
                    isDense: true,
                  ),
                ),
              ),
              IconButton(
                tooltip: tr('cloudCatalogRefresh'),
                onPressed: _catalogLoading
                    ? null
                    : () => unawaited(_loadCatalog()),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          if (_catalogLoading)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 24),
              child: Center(child: CircularProgressIndicator()),
            )
          else if (_catalogError != null)
            ConnectedCard(
              color: cs.errorContainer,
              padding: AppPaddings.cardInner,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                spacing: AppSpacings.sm,
                children: [
                  Text(
                    _catalogError!,
                    style: TextStyle(color: cs.onErrorContainer),
                  ),
                  Align(
                    alignment: Alignment.centerLeft,
                    child: FilledButton.tonalIcon(
                      onPressed: () => unawaited(_loadCatalog()),
                      icon: const Icon(Icons.refresh),
                      label: Text(tr('retry')),
                    ),
                  ),
                ],
              ),
            )
          else if (_catalog.isEmpty)
            Text(tr('cloudCommunityEmpty'), style: textTheme.bodyMedium)
          else if (_filteredCatalog.isEmpty)
            Text(tr('noResults'), style: textTheme.bodyMedium)
          else
            for (final config in _filteredCatalog)
              _buildConfigCard(context, config),
        ],
      ],
    );
  }

  Widget _buildConfigCard(BuildContext context, CommunityConfig config) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final url = communityConfigAppUrl(config);
    final link = buildCommunityConfigLink(config);
    final author = communityConfigAuthor(config);
    final sourceLabel = communityConfigSourceLabel(config);
    final categories = communityConfigCategories(config);
    final notes = communityConfigNotes(config);
    final metaParts = <String>[
      if (author != null) '${tr('author')}: $author',
      ?sourceLabel,
      if (config.platform.trim().isNotEmpty) config.platform.trim(),
    ];
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Text(config.name, style: textTheme.titleMedium),
          if (notes != null) Text(notes, style: textTheme.bodyMedium),
          if (metaParts.isNotEmpty)
            Text(
              metaParts.join(' · '),
              style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          if (categories.isNotEmpty)
            Wrap(
              spacing: AppSpacings.xs,
              runSpacing: AppSpacings.xs,
              children: [
                for (final category in categories)
                  Chip(
                    label: Text(category),
                    visualDensity: VisualDensity.compact,
                    materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
              ],
            ),
          if (url != null) SelectableText(url, style: textTheme.bodySmall),
          Wrap(
            spacing: AppSpacings.sm,
            runSpacing: AppSpacings.sm,
            children: [
              if (url != null)
                OutlinedButton.icon(
                  onPressed: () => unawaited(_copyText(url)),
                  icon: const Icon(Icons.copy, size: 18),
                  label: Text(tr('cloudCopyUrl')),
                ),
              if (link != null)
                OutlinedButton.icon(
                  onPressed: () => unawaited(_copyText(link)),
                  icon: const Icon(Icons.link, size: 18),
                  label: Text(tr('cloudCopyConfigLink')),
                ),
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () => unawaited(_reportConfig(config)),
                icon: const Icon(Icons.flag_outlined, size: 18),
                label: Text(tr('cloudCommunityReport')),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _ReportDialog extends StatefulWidget {
  const _ReportDialog({required this.config});

  final CommunityConfig config;

  @override
  State<_ReportDialog> createState() => _ReportDialogState();
}

class _ReportDialogState extends State<_ReportDialog> {
  final TextEditingController _reasonController = TextEditingController();
  final TextEditingController _detailsController = TextEditingController();
  String? _errorText;

  @override
  void dispose() {
    _reasonController.dispose();
    _detailsController.dispose();
    super.dispose();
  }

  void _submit() {
    final reason = _reasonController.text.trim();
    if (reason.isEmpty) {
      setState(() {
        _errorText = tr('cloudReportReasonRequired');
      });
      return;
    }
    Navigator.of(
      context,
    ).pop(_ReportDraft(reason, _detailsController.text.trim()));
  }

  @override
  Widget build(BuildContext context) {
    final textTheme = Theme.of(context).textTheme;
    return AlertDialog(
      title: Text(tr('cloudCommunityReport')),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              Text(widget.config.name, style: textTheme.titleSmall),
              TextField(
                controller: _reasonController,
                autofocus: true,
                maxLength: 200,
                onChanged: (_) {
                  if (_errorText != null) {
                    setState(() {
                      _errorText = null;
                    });
                  }
                },
                decoration: InputDecoration(
                  labelText: tr('cloudCommunityReportReason'),
                  errorText: _errorText,
                ),
              ),
              TextField(
                controller: _detailsController,
                maxLines: 3,
                decoration: InputDecoration(
                  labelText: tr('cloudCommunityReportDetails'),
                ),
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('cloudCancel')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(tr('cloudCommunityReport')),
        ),
      ],
    );
  }
}

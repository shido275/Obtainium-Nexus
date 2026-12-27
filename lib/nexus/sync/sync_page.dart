import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/nexus/sync/sync_coordinator.dart';
import 'package:obtainium/nexus/sync/sync_crypto.dart';
import 'package:obtainium/nexus/sync/sync_models.dart';
import 'package:obtainium/nexus/sync/sync_provider.dart';
import 'package:obtainium/nexus/sync/sync_state.dart';
import 'package:obtainium/nexus/sync/sync_transport.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/theme.dart';
import 'package:provider/provider.dart';

class SyncSection extends StatefulWidget {
  const SyncSection({super.key});

  @override
  State<SyncSection> createState() => _SyncSectionState();
}

class _SyncSectionState extends State<SyncSection> {
  final TextEditingController _passphraseController = TextEditingController();
  final TextEditingController _webdavPasswordController =
      TextEditingController();
  final TextEditingController _webdavUrlController = TextEditingController();
  final TextEditingController _webdavUsernameController =
      TextEditingController();
  String? _errorText;
  String? _messageText;

  @override
  void initState() {
    super.initState();
    final sync = context.read<SyncProvider>();
    _webdavUrlController.text = sync.webdavUrl;
    _webdavUsernameController.text = sync.webdavUsername;
    unawaited(sync.initialize());
  }

  @override
  void dispose() {
    _passphraseController.dispose();
    _webdavPasswordController.dispose();
    _webdavUrlController.dispose();
    _webdavUsernameController.dispose();
    super.dispose();
  }

  String _localizedError(Object error) {
    if (error is SyncConfigurationException) return tr(error.messageKey);
    if (error is SyncCryptoException) {
      return switch (error.code) {
        SyncCryptoError.notSyncFile => tr('syncErrorCryptoNotSyncFile'),
        SyncCryptoError.unsupportedVersion => tr('syncErrorCryptoUnsupported'),
        SyncCryptoError.damaged => tr('syncErrorCryptoDamaged'),
        SyncCryptoError.wrongPassphraseOrDamaged => tr(
          'syncErrorCryptoWrongPassphrase',
        ),
      };
    }
    if (error is SyncTransportException) {
      return switch (error.kind) {
        SyncTransportErrorKind.notFound => tr('syncErrorFolderMissing'),
        SyncTransportErrorKind.auth => tr('syncErrorAuth'),
        SyncTransportErrorKind.network => tr('syncErrorNetwork'),
        SyncTransportErrorKind.io => tr('syncErrorIo'),
        SyncTransportErrorKind.http => tr('syncErrorTransport'),
      };
    }
    if (error is SyncFormatException) return tr('syncErrorInvalidRemote');
    if (error is SyncConflictRetryException) return tr('syncErrorRetry');
    return tr('syncErrorUnexpected', args: [error.toString()]);
  }

  Future<void> _runSync() async {
    final sync = context.read<SyncProvider>();
    final settings = context.read<SettingsProvider>();
    settings.selectionClick();
    FocusScope.of(context).unfocus();
    setState(() {
      _errorText = null;
      _messageText = null;
    });
    try {
      final result = await sync.syncNow(
        passphrase: _passphraseController.text,
        webdavPassword: _webdavPasswordController.text,
      );
      if (!mounted) return;
      _passphraseController.clear();
      _webdavPasswordController.clear();
      setState(() {
        _messageText = tr(
          'syncResult',
          args: [
            result.pushedCount.toString(),
            result.appliedCount.toString(),
            result.conflictCount.toString(),
          ],
        );
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorText = _localizedError(error);
      });
    }
  }

  Future<void> _resolve(SyncConflict conflict, bool keepLocal) async {
    final sync = context.read<SyncProvider>();
    final settings = context.read<SettingsProvider>();
    settings.selectionClick();
    setState(() {
      _errorText = null;
      _messageText = null;
    });
    try {
      await sync.resolveConflict(conflict, keepLocal: keepLocal);
      if (!mounted) return;
      setState(() {
        _messageText = tr('syncConflictResolved');
      });
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _errorText = _localizedError(error);
      });
    }
  }

  String _formatLastSynced(String? syncedAt) {
    if (syncedAt == null) return tr('syncNeverSynced');
    final parsed = DateTime.tryParse(syncedAt)?.toLocal();
    if (parsed == null) return syncedAt;
    final text = parsed.toString();
    final dot = text.indexOf('.');
    return dot == -1 ? text : text.substring(0, dot);
  }

  String _payloadPreview(bool present, Object? payload) {
    if (!present) return tr('syncDeleted');
    if (payload is Map) {
      final url = payload['url'];
      if (url != null) return url.toString();
    }
    final text = payload is String ? payload : jsonEncode(payload);
    return text.length > 160 ? '${text.substring(0, 160)}…' : text;
  }

  String _statusLabel(SyncAppStatus status) {
    return switch (status) {
      SyncAppStatus.synced => tr('syncStateSynced'),
      SyncAppStatus.pending => tr('syncStatePending'),
      SyncAppStatus.conflict => tr('syncStateConflict'),
      SyncAppStatus.localOnly => tr('syncStateLocalOnly'),
    };
  }

  Widget _textField({
    required TextEditingController controller,
    required String label,
    String? helperText,
    bool obscureText = false,
    ValueChanged<String>? onChanged,
    TextInputType? keyboardType,
  }) {
    return TextFormField(
      controller: controller,
      obscureText: obscureText,
      keyboardType: keyboardType,
      onChanged: onChanged,
      decoration: InputDecoration(
        labelText: label,
        helperText: helperText,
        helperMaxLines: 3,
      ),
    );
  }

  List<Widget> _webdavFields(SyncProvider sync) => [
    _textField(
      controller: _webdavUrlController,
      label: tr('syncWebdavUrl'),
      helperText: tr('syncWebdavUrlHelp'),
      keyboardType: TextInputType.url,
      onChanged: sync.setWebdavUrl,
    ),
    const SizedBox(height: AppSpacings.md),
    _textField(
      controller: _webdavUsernameController,
      label: tr('syncWebdavUsername'),
      onChanged: sync.setWebdavUsername,
    ),
    const SizedBox(height: AppSpacings.md),
    _textField(
      controller: _webdavPasswordController,
      label: tr('syncWebdavPassword'),
      helperText: tr('syncWebdavPasswordHelp'),
      obscureText: true,
    ),
  ];

  List<Widget> _folderFields(SyncProvider sync, SettingsProvider settings) => [
    Text(
      sync.folderPath.isEmpty ? tr('syncNoFolderSelected') : sync.folderPath,
      style: Theme.of(context).textTheme.bodyMedium,
    ),
    const SizedBox(height: AppSpacings.sm),
    Text(
      tr('syncFolderHint'),
      style: Theme.of(context).textTheme.bodySmall?.copyWith(
        color: Theme.of(context).colorScheme.onSurfaceVariant,
      ),
    ),
    const SizedBox(height: AppSpacings.md),
    OutlinedButton.icon(
      onPressed: sync.syncing
          ? null
          : () async {
              settings.selectionClick();
              await sync.pickFolder();
            },
      icon: const Icon(Icons.folder_open),
      label: Text(tr('syncChooseFolder')),
    ),
  ];

  Widget _conflictCard(SyncConflict conflict, SyncProvider sync) {
    final cs = Theme.of(context).colorScheme;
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
          Text(title, style: Theme.of(context).textTheme.titleSmall),
          Text(
            '${tr('syncLocalCopy')}: ${_payloadPreview(conflict.localPresent, conflict.localPayload)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          Text(
            '${tr('syncCloudCopy')}: ${_payloadPreview(conflict.cloudPresent, conflict.cloudPayload)}',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: AppSpacings.xs),
          Wrap(
            spacing: AppSpacings.sm,
            runSpacing: AppSpacings.sm,
            children: [
              FilledButton.tonal(
                onPressed: sync.syncing ? null : () => _resolve(conflict, true),
                child: Text(tr('syncKeepLocal')),
              ),
              OutlinedButton(
                onPressed: sync.syncing
                    ? null
                    : () => _resolve(conflict, false),
                child: Text(tr('syncKeepCloud')),
              ),
            ],
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<SyncProvider>();
    final settings = context.watch<SettingsProvider>();
    final appsProvider = context.watch<AppsProvider>();
    final cs = Theme.of(context).colorScheme;
    final isAndroid = NexusPlatform.isAndroid;
    final mode = sync.transportMode;
    final apps = appsProvider.apps.values.map((entry) => entry.app).toList()
      ..sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.sectionGap,
      children: [
        Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacings.sm,
          children: [
            ConnectedCard(
              color: cs.surfaceContainerHighest,
              child: ToggleTile(
                label: tr('syncEnable'),
                value: sync.enabled,
                subtitle: Text(tr('syncEnableHelp')),
                onChanged: (value) {
                  settings.selectionClick();
                  sync.setEnabled(value);
                  if (value) unawaited(sync.initialize());
                },
              ),
            ),
            Text(
              tr('syncInfoNoAccount'),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
        ),
        if (sync.enabled) ...[
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              Text(
                tr('syncStorage'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              ConnectedCard(
                color: cs.surfaceContainerHighest,
                padding: AppPaddings.cardInner,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacings.sm,
                  children: [
                    if (!isAndroid) ...[
                      SegmentedButton<String>(
                        showSelectedIcon: false,
                        segments: [
                          ButtonSegment(
                            value: 'folder',
                            icon: const Icon(Icons.folder_outlined),
                            label: Text(tr('syncStorageFolder')),
                          ),
                          ButtonSegment(
                            value: 'webdav',
                            icon: const Icon(Icons.cloud_outlined),
                            label: Text(tr('syncStorageWebdav')),
                          ),
                        ],
                        selected: {mode},
                        onSelectionChanged: (selection) {
                          settings.selectionClick();
                          sync.setTransportMode(selection.first);
                        },
                      ),
                      const SizedBox(height: AppSpacings.sm),
                    ],
                    if (mode == 'folder')
                      ..._folderFields(sync, settings)
                    else ...[
                      Text(
                        tr('syncWebdavHelp'),
                        style: Theme.of(context).textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                      ..._webdavFields(sync),
                    ],
                  ],
                ),
              ),
            ],
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              Text(
                tr('syncPassphrase'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              ConnectedCard(
                color: cs.surfaceContainerHighest,
                padding: AppPaddings.cardInner,
                child: _textField(
                  controller: _passphraseController,
                  label: tr('syncPassphrase'),
                  helperText: sync.hasSessionPassphrase
                      ? tr('syncPassphraseSessionHelp')
                      : tr('syncPassphraseHelp'),
                  obscureText: true,
                ),
              ),
            ],
          ),
          FilledButton.icon(
            onPressed: sync.syncing ? null : _runSync,
            icon: sync.syncing
                ? const SizedBox(
                    width: 18,
                    height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Icon(Icons.sync),
            label: Text(sync.syncing ? tr('syncInProgress') : tr('syncNow')),
          ),
          if (_errorText != null)
            ConnectedCard(
              color: cs.errorContainer,
              padding: AppPaddings.cardInner,
              child: Text(
                _errorText!,
                style: Theme.of(
                  context,
                ).textTheme.bodyMedium?.copyWith(color: cs.onErrorContainer),
              ),
            ),
          if (_messageText != null)
            ConnectedCard(
              color: cs.surfaceContainerHighest,
              padding: AppPaddings.cardInner,
              child: Text(_messageText!),
            ),
          ConnectedCard(
            color: cs.surfaceContainerHighest,
            padding: AppPaddings.cardInner,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppSpacings.xs,
              children: [
                Text(
                  '${tr('syncLastSynced')}: ${_formatLastSynced(sync.lastSyncedAt)}',
                ),
                Text(
                  tr(
                    'syncPendingCount',
                    args: [sync.pendingAppCount.toString()],
                  ),
                ),
                Text(
                  tr(
                    'syncConflictCount',
                    args: [sync.conflicts.length.toString()],
                  ),
                ),
                if (sync.lastRunResult != null)
                  Text(
                    tr(
                      'syncLastResult',
                      args: [
                        sync.lastRunResult!.pushedCount.toString(),
                        sync.lastRunResult!.appliedCount.toString(),
                        sync.lastRunResult!.conflictCount.toString(),
                      ],
                    ),
                  ),
              ],
            ),
          ),
          if (sync.conflicts.isNotEmpty)
            Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppSpacings.sm,
              children: [
                Text(
                  tr('syncConflicts'),
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                Text(
                  tr('syncConflictsHelp'),
                  style: Theme.of(
                    context,
                  ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
                ),
                for (final conflict in sync.conflicts)
                  _conflictCard(conflict, sync),
              ],
            ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              Text(
                tr('syncAppStates'),
                style: Theme.of(context).textTheme.titleMedium,
              ),
              if (apps.isEmpty)
                Text(tr('syncNoApps'))
              else
                ConnectedCard(
                  color: cs.surfaceContainerHighest,
                  child: Column(
                    children: [
                      for (var i = 0; i < apps.length; i++)
                        ListTile(
                          title: Text(apps[i].name),
                          subtitle: Text(
                            _statusLabel(sync.appSyncStatus(apps[i].id)),
                          ),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ],
      ],
    );
  }
}

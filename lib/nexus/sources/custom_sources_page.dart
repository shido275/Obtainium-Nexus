import 'dart:async';
import 'dart:convert';

import 'package:easy_localization/easy_localization.dart';
import 'package:file_picker/file_picker.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/sources/custom_source_definition.dart';
import 'package:obtainium/nexus/sources/custom_source_errors.dart';
import 'package:obtainium/nexus/sources/custom_source_json.dart';
import 'package:obtainium/nexus/sources/custom_source_registry.dart';
import 'package:obtainium/nexus/sources/custom_source_store.dart';
import 'package:obtainium/nexus/sources/custom_source_tester.dart';
import 'package:obtainium/providers/apps_provider.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:obtainium/theme.dart';
import 'package:obtainium/utils/nav_helper.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';

typedef CustomSourceTester =
    Future<CustomSourceTestResult> Function(
      CustomSourceDefinition definition,
      String sampleUrl,
    );

const String customSourceTemplateJson = r'''{
  "schemaVersion": 1,
  "id": "my-custom-source",
  "name": "My custom source",
  "author": "",
  "version": 1,
  "urlPatterns": [
    "^https://example\\.com/.+$"
  ],
  "hosts": [
    "example.com"
  ],
  "notes": "Describe what this source fetches.",
  "requestSteps": [
    {
      "method": "GET",
      "urlTemplate": "{url}",
      "extractors": [
        {
          "name": "appName",
          "type": "cssSelector",
          "expression": "title"
        },
        {
          "name": "version",
          "type": "regex",
          "expression": "Version ([0-9.]+)",
          "group": 1
        },
        {
          "name": "apk",
          "type": "regex",
          "expression": "https://example\\.com/[^\"']+\\.apk"
        }
      ]
    }
  ],
  "versionRule": {
    "from": "variable",
    "variable": "version"
  },
  "assetExtraction": {
    "variables": [
      "apk"
    ]
  },
  "assetFilters": [
    {
      "format": "apk"
    }
  ]
}''';

class CustomSourcesPage extends StatefulWidget {
  const CustomSourcesPage({super.key, this.store, this.tester});

  final CustomSourceStore? store;
  final CustomSourceTester? tester;

  @override
  State<CustomSourcesPage> createState() => _CustomSourcesPageState();
}

class _CustomSourcesPageState extends State<CustomSourcesPage> {
  CustomSourceStore? _store;
  List<StoredCustomSource> _sources = const [];
  bool _syncCustomSources = false;
  bool _loading = true;
  bool _busy = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    if (!mounted) return;
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final store =
          widget.store ??
          CustomSourceStore(directory: await getAppStorageDir());
      final sources = await store.list();
      if (!mounted) return;
      setState(() {
        _store = store;
        _sources = sources;
        _syncCustomSources = store.syncCustomSources;
        _loading = false;
      });
      _refreshRegistry(sources);
    } catch (e, s) {
      AppLogger.error(
        e,
        stackTrace: s,
        message: 'Failed to load custom sources',
      );
      if (!mounted) return;
      setState(() {
        _error = e.toString();
        _loading = false;
      });
    }
  }

  void _refreshRegistry(List<StoredCustomSource> sources) {
    CustomSourceRegistry.instance.replaceAll(
      sources
          .where((source) => source.enabled)
          .map((source) => source.definition),
    );
    CustomSourceRegistry.instance.setIncludeInExports(_syncCustomSources);
  }

  void _selectionClick() {
    if (!mounted) return;
    try {
      context.read<SettingsProvider>().selectionClick();
    } on ProviderNotFoundException {
      return;
    }
  }

  void _showSnack(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _showError(Object error) {
    if (!mounted) return;
    final message = error is FormatException && error.message.isNotEmpty
        ? error.message
        : error.toString();
    unawaited(
      showDialog<void>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(tr('error')),
          content: SingleChildScrollView(child: SelectableText(message)),
          actions: [
            FilledButton.tonal(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(tr('ok')),
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _mutate(
    Future<String?> Function(CustomSourceStore store) action,
    String logMessage,
  ) async {
    final store = _store;
    if (store == null || _busy) return;
    setState(() {
      _busy = true;
    });
    try {
      final message = await action(store);
      final sources = await store.list();
      if (!mounted) return;
      setState(() {
        _sources = sources;
        _syncCustomSources = store.syncCustomSources;
        _busy = false;
      });
      _refreshRegistry(sources);
      if (message != null) _showSnack(message);
    } catch (e, s) {
      AppLogger.error(e, stackTrace: s, message: logMessage);
      if (!mounted) return;
      setState(() {
        _busy = false;
      });
      _showError(e);
    }
  }

  Future<void> _setEnabled(StoredCustomSource source, bool enabled) async {
    _selectionClick();
    await _mutate((store) async {
      await store.setEnabled(source.definition.id, enabled);
      return null;
    }, 'Failed to update custom source');
  }

  Future<void> _clone(StoredCustomSource source) async {
    _selectionClick();
    await _mutate((store) async {
      final cloned = await store.clone(source.definition.id);
      return tr('customSourceCloned', args: [cloned.definition.name]);
    }, 'Failed to clone custom source');
  }

  Future<void> _delete(StoredCustomSource source) async {
    _selectionClick();
    final confirmed = await showConfirmDialog(
      context,
      title: tr('customSourceDeleteTitle'),
      content: Text(
        tr('customSourceDeleteConfirm', args: [source.definition.name]),
      ),
      confirmText: tr('delete'),
      cancelText: tr('cancel'),
    );
    if (!confirmed || !mounted) return;
    await _mutate((store) async {
      await store.delete(source.definition.id);
      return tr('customSourceDeleted', args: [source.definition.name]);
    }, 'Failed to delete custom source');
  }

  Future<void> _openEditor({StoredCustomSource? existing}) async {
    final store = _store;
    if (store == null || _busy) return;
    _selectionClick();
    final savedName = await Navigator.of(context).push<String>(
      MaterialPageRoute(
        traversalEdgeBehavior: traversalEdgeBehaviorFor(context),
        builder: (_) =>
            _CustomSourceEditorPage(store: store, existing: existing),
      ),
    );
    if (savedName == null || !mounted) return;
    final sources = await store.list();
    if (!mounted) return;
    setState(() {
      _sources = sources;
      _syncCustomSources = store.syncCustomSources;
    });
    _refreshRegistry(sources);
    _showSnack(tr('customSourceSaved', args: [savedName]));
  }

  void _openTest(CustomSourceDefinition definition) {
    _selectionClick();
    final CustomSourceTester tester =
        widget.tester ??
        (CustomSourceDefinition d, String url) =>
            testCustomSourceDefinition(d, url);
    unawaited(
      showDialog<void>(
        context: context,
        builder: (_) =>
            _CustomSourceTestDialog(definition: definition, tester: tester),
      ),
    );
  }

  Future<void> _setSync(bool value) async {
    _selectionClick();
    await _mutate((store) async {
      final applied = await store.setSyncCustomSources(value);
      return applied == value ? null : tr('customSourceSyncFailed');
    }, 'Failed to update custom source sync setting');
  }

  Future<void> _shareOrCopy(String text, String subject) async {
    try {
      await SharePlus.instance.share(ShareParams(text: text, subject: subject));
    } catch (e, s) {
      AppLogger.error(
        e,
        stackTrace: s,
        message: 'Failed to share custom source JSON',
      );
      if (mounted) await copyToClipboard(context, text);
    }
  }

  Future<void> _exportAll() async {
    final store = _store;
    if (store == null || _busy) return;
    _selectionClick();
    try {
      final json = await store.exportJson();
      if (!mounted) return;
      await _shareOrCopy(json, tr('customSources'));
    } catch (e, s) {
      AppLogger.error(
        e,
        stackTrace: s,
        message: 'Failed to export custom sources',
      );
      if (mounted) _showError(e);
    }
  }

  Future<void> _shareOne(StoredCustomSource source) async {
    final store = _store;
    if (store == null || _busy) return;
    _selectionClick();
    try {
      final json = await store.exportJson(id: source.definition.id);
      if (!mounted) return;
      await _shareOrCopy(json, source.definition.name);
    } catch (e, s) {
      AppLogger.error(
        e,
        stackTrace: s,
        message: 'Failed to export custom source',
      );
      if (mounted) _showError(e);
    }
  }

  Future<void> _copyJson(StoredCustomSource source) async {
    final store = _store;
    if (store == null) return;
    _selectionClick();
    try {
      final json = await store.exportJson(id: source.definition.id);
      if (!mounted) return;
      await copyToClipboard(context, json);
    } catch (e, s) {
      AppLogger.error(
        e,
        stackTrace: s,
        message: 'Failed to copy custom source JSON',
      );
      if (mounted) _showError(e);
    }
  }

  Future<void> _importFile() async {
    final store = _store;
    if (store == null || _busy) return;
    _selectionClick();
    List<PlatformFile> files;
    try {
      files = await FilePicker.pickFiles(
        dialogTitle: tr('customSourceImportFileTitle'),
        type: FileType.custom,
        allowedExtensions: const ['json'],
      );
    } catch (e, s) {
      AppLogger.error(
        e,
        stackTrace: s,
        message: 'Failed to pick custom source file',
      );
      if (mounted) _showError(e);
      return;
    }
    if (files.isEmpty || !mounted) return;
    String text;
    try {
      final bytes = await files.first.readAsBytes();
      text = utf8.decode(bytes, allowMalformed: true);
    } catch (e, s) {
      AppLogger.error(
        e,
        stackTrace: s,
        message: 'Failed to read custom source file',
      );
      if (mounted) _showError(e);
      return;
    }
    await _mutate((store) async {
      final imported = await store.importJson(text);
      return tr('customSourceImported', args: [imported.length.toString()]);
    }, 'Failed to import custom source file');
  }

  Future<void> _importUrl() async {
    final store = _store;
    if (store == null || _busy) return;
    _selectionClick();
    final url = await showDialog<String>(
      context: context,
      builder: (_) => _TextPromptDialog(
        title: tr('customSourceImportUrlTitle'),
        label: tr('customSourceUrlLabel'),
        helperText: tr('customSourceUrlHelp'),
        keyboardType: TextInputType.url,
      ),
    );
    if (url == null || !mounted) return;
    await _mutate((store) async {
      final imported = await store.importFromUrl(url);
      return tr('customSourceImported', args: [imported.length.toString()]);
    }, 'Failed to import custom source from URL');
  }

  Future<void> _importLink() async {
    final store = _store;
    if (store == null || _busy) return;
    _selectionClick();
    final link = await showDialog<String>(
      context: context,
      builder: (_) => _TextPromptDialog(
        title: tr('customSourceImportLinkTitle'),
        label: tr('customSourceLinkLabel'),
        helperText: tr('customSourceLinkHelp'),
        keyboardType: TextInputType.url,
      ),
    );
    if (link == null || !mounted) return;
    await _mutate((store) async {
      final imported = await store.importFromDeepLink(link);
      return tr('customSourceImported', args: [imported.length.toString()]);
    }, 'Failed to import custom source from link');
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Scaffold(
      backgroundColor: cs.surface,
      body: CustomScrollView(
        slivers: <Widget>[
          CustomAppBar(
            title: tr('customSources'),
            actions: [
              IconButton(
                tooltip: tr('refresh'),
                onPressed: _loading ? null : () => unawaited(_initialize()),
                icon: const Icon(Icons.refresh),
              ),
            ],
          ),
          SliverPadding(
            padding: AppPaddings.page,
            sliver: SliverToBoxAdapter(child: _buildContent(context)),
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: MediaQuery.of(context).padding.bottom),
          ),
        ],
      ),
    );
  }

  Widget _buildContent(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.symmetric(vertical: 48),
        child: Center(child: CircularProgressIndicator()),
      );
    }
    if (_error != null && _store == null) {
      return Padding(
        padding: const EdgeInsets.only(top: AppSpacings.md),
        child: ConnectedCard(
          color: cs.errorContainer,
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.md,
            children: [
              Text(
                tr('customSourceLoadFailed', args: [_error!]),
                style: TextStyle(color: cs.onErrorContainer),
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: FilledButton.tonal(
                  onPressed: () => unawaited(_initialize()),
                  child: Text(tr('customSourceReload')),
                ),
              ),
            ],
          ),
        ),
      );
    }
    final canModify = _store != null && !_busy;
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacings.sm),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sectionGap,
        children: [
          ConnectedCard(
            color: cs.surfaceContainerHighest,
            padding: AppPaddings.cardInner,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: AppSpacings.sm,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Icon(Icons.warning_amber_rounded, color: cs.error),
                    const SizedBox(width: AppSpacings.sm),
                    Expanded(
                      child: Text(
                        tr('customSourceWarning'),
                        style: textTheme.bodyMedium,
                      ),
                    ),
                  ],
                ),
                Text(
                  tr('customSourceSafetyNote'),
                  style: textTheme.bodySmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ],
            ),
          ),
          Wrap(
            spacing: AppSpacings.sm,
            runSpacing: AppSpacings.sm,
            children: [
              FilledButton.icon(
                onPressed: canModify ? () => unawaited(_openEditor()) : null,
                icon: const Icon(Icons.add),
                label: Text(tr('customSourceAdd')),
              ),
              OutlinedButton.icon(
                onPressed: canModify ? () => unawaited(_importFile()) : null,
                icon: const Icon(Icons.file_open_outlined),
                label: Text(tr('customSourceImportFile')),
              ),
              OutlinedButton.icon(
                onPressed: canModify ? () => unawaited(_importUrl()) : null,
                icon: const Icon(Icons.link),
                label: Text(tr('customSourceImportUrl')),
              ),
              OutlinedButton.icon(
                onPressed: canModify ? () => unawaited(_importLink()) : null,
                icon: const Icon(Icons.link_outlined),
                label: Text(tr('customSourceImportLink')),
              ),
              OutlinedButton.icon(
                onPressed: canModify ? () => unawaited(_exportAll()) : null,
                icon: const Icon(Icons.ios_share),
                label: Text(tr('customSourceExportAll')),
              ),
            ],
          ),
          if (_busy) const LinearProgressIndicator(),
          ConnectedCard(
            color: cs.surfaceContainerHighest,
            child: ToggleTile(
              label: tr('customSourceSync'),
              subtitle: Text(tr('customSourceSyncHelp')),
              value: _syncCustomSources,
              onChanged: canModify
                  ? (value) => unawaited(_setSync(value))
                  : null,
            ),
          ),
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              SectionHeader(
                tr(
                  'customSourcesInstalled',
                  args: [_sources.length.toString()],
                ),
                padding: EdgeInsets.zero,
              ),
              if (_sources.isEmpty)
                Padding(
                  padding: const EdgeInsets.symmetric(vertical: AppSpacings.md),
                  child: Text(tr('customSourcesEmpty')),
                )
              else
                for (final source in _sources) _sourceCard(context, source),
            ],
          ),
        ],
      ),
    );
  }

  Widget _sourceCard(BuildContext context, StoredCustomSource source) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final definition = source.definition;
    final meta = <String>[definition.id, 'v${definition.version}'];
    if (definition.author.isNotEmpty) meta.add(definition.author);
    return ConnectedCard(
      key: ValueKey('custom-source-${definition.id}'),
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: AppSpacings.xxs,
                  children: [
                    Text(definition.name, style: textTheme.titleMedium),
                    Text(
                      meta.join(' · '),
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              Switch(
                value: source.enabled,
                onChanged: _busy
                    ? null
                    : (value) => unawaited(_setEnabled(source, value)),
              ),
            ],
          ),
          Text(
            '${tr('customSourceHostsLabel')}: ${definition.hosts.join(', ')}',
            style: textTheme.bodySmall,
          ),
          Text(
            '${tr('customSourcePatternsLabel')}: ${definition.urlPatterns.join('  |  ')}',
            style: textTheme.bodySmall,
          ),
          if (definition.notes != null)
            Text(definition.notes!, style: textTheme.bodySmall),
          if (definition.allowPrivateHosts)
            Text(
              tr('customSourcePrivateHostWarning'),
              style: textTheme.bodySmall?.copyWith(color: cs.error),
            ),
          Wrap(
            spacing: AppSpacings.sm,
            runSpacing: AppSpacings.xs,
            children: [
              TextButton.icon(
                onPressed: () => _openTest(definition),
                icon: const Icon(Icons.play_arrow),
                label: Text(tr('customSourceTest')),
              ),
              TextButton.icon(
                onPressed: _busy
                    ? null
                    : () => unawaited(_openEditor(existing: source)),
                icon: const Icon(Icons.edit_outlined),
                label: Text(tr('customSourceEditAction')),
              ),
              TextButton.icon(
                onPressed: _busy ? null : () => unawaited(_clone(source)),
                icon: const Icon(Icons.copy_all_outlined),
                label: Text(tr('customSourceClone')),
              ),
              TextButton.icon(
                onPressed: () => unawaited(
                  copyToClipboard(
                    context,
                    CustomSourceImportLink.linkForDefinition(definition),
                  ),
                ),
                icon: const Icon(Icons.link),
                label: Text(tr('customSourceCopyLink')),
              ),
              TextButton.icon(
                onPressed: _busy ? null : () => unawaited(_copyJson(source)),
                icon: const Icon(Icons.data_object),
                label: Text(tr('customSourceCopyJson')),
              ),
              TextButton.icon(
                onPressed: _busy ? null : () => unawaited(_shareOne(source)),
                icon: const Icon(Icons.ios_share),
                label: Text(tr('customSourceShareJson')),
              ),
              TextButton.icon(
                onPressed: _busy ? null : () => unawaited(_delete(source)),
                icon: Icon(Icons.delete_outline, color: cs.error),
                label: Text(tr('delete'), style: TextStyle(color: cs.error)),
              ),
            ],
          ),
        ],
      ),
    );
  }
}

class _CustomSourceEditorPage extends StatefulWidget {
  const _CustomSourceEditorPage({required this.store, this.existing});

  final CustomSourceStore store;
  final StoredCustomSource? existing;

  @override
  State<_CustomSourceEditorPage> createState() =>
      _CustomSourceEditorPageState();
}

class _CustomSourceEditorPageState extends State<_CustomSourceEditorPage> {
  late final TextEditingController _controller;
  bool _saving = false;
  bool _validated = false;
  bool _allowPrivateHosts = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    final existing = widget.existing;
    _controller = TextEditingController(
      text: existing != null
          ? const JsonEncoder.withIndent(
              '  ',
            ).convert(existing.definition.toJson())
          : customSourceTemplateJson,
    );
    _allowPrivateHosts = existing?.definition.allowPrivateHosts ?? false;
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  CustomSourceDefinition _parse() {
    if (JsonReader.looksLikeHtml(_controller.text)) {
      throw CustomSourceDefinitionException(tr('customSourceErrorImportHtml'));
    }
    Object? decoded;
    try {
      decoded = jsonDecode(JsonReader.normalizeText(_controller.text));
    } on FormatException catch (e) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorInvalidJson', args: [e.message]),
      );
    }
    if (decoded is! Map) {
      throw CustomSourceDefinitionException(
        tr('customSourceErrorMustBeObject'),
      );
    }
    final map = <String, dynamic>{};
    for (final entry in decoded.entries) {
      if (entry.key is! String) {
        throw CustomSourceDefinitionException(
          tr('customSourceErrorStringKeys'),
        );
      }
      map[entry.key as String] = entry.value;
    }
    return CustomSourceDefinition.fromJson(map);
  }

  String _describeError(Object error) {
    if (error is CustomSourceDefinitionException) {
      return tr('customSourceErrorInvalidDefinition', args: [error.message]);
    }
    if (error is FormatException) {
      return error.message.isEmpty ? error.toString() : error.message;
    }
    return error.toString();
  }

  void _validate() {
    setState(() {
      _validated = false;
      try {
        final definition = _parse();
        _allowPrivateHosts = definition.allowPrivateHosts;
        _error = null;
        _validated = true;
      } catch (e) {
        _error = _describeError(e);
      }
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    CustomSourceDefinition definition;
    try {
      definition = _parse();
    } catch (e) {
      setState(() {
        _validated = false;
        _error = _describeError(e);
      });
      return;
    }
    final existing = widget.existing;
    if (existing != null && definition.id != existing.definition.id) {
      setState(() {
        _validated = false;
        _allowPrivateHosts = definition.allowPrivateHosts;
        _error = tr('customSourceIdChangeNotAllowed');
      });
      return;
    }
    setState(() {
      _saving = true;
      _validated = false;
      _allowPrivateHosts = definition.allowPrivateHosts;
      _error = null;
    });
    try {
      if (existing != null) {
        await widget.store.update(definition);
      } else {
        await widget.store.add(definition);
      }
      if (!mounted) return;
      Navigator.of(context).pop(definition.name);
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _error = _describeError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final existing = widget.existing;
    return Scaffold(
      backgroundColor: cs.surface,
      body: CustomScrollView(
        slivers: <Widget>[
          CustomAppBar(
            title: tr(
              existing == null ? 'customSourceAdd' : 'customSourceEdit',
            ),
          ),
          SliverPadding(
            padding: AppPaddings.page,
            sliver: SliverToBoxAdapter(
              child: Padding(
                padding: const EdgeInsets.only(top: AppSpacings.sm),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacings.md,
                  children: [
                    Text(
                      tr('customSourceEditorHelp'),
                      style: textTheme.bodyMedium,
                    ),
                    if (existing == null)
                      Text(
                        tr('customSourceEditorTemplateNote'),
                        style: textTheme.bodySmall?.copyWith(
                          color: cs.onSurfaceVariant,
                        ),
                      ),
                    if (_allowPrivateHosts)
                      Text(
                        tr('customSourcePrivateHostWarning'),
                        style: textTheme.bodySmall?.copyWith(color: cs.error),
                      ),
                    TextField(
                      controller: _controller,
                      enabled: !_saving,
                      minLines: 16,
                      maxLines: null,
                      keyboardType: TextInputType.multiline,
                      autocorrect: false,
                      enableSuggestions: false,
                      style: const TextStyle(fontFamily: 'monospace'),
                      decoration: InputDecoration(
                        labelText: tr('customSourceDefinitionJson'),
                        alignLabelWithHint: true,
                        border: const OutlineInputBorder(),
                      ),
                      onChanged: (_) {
                        if (_error != null || _validated) {
                          setState(() {
                            _error = null;
                            _validated = false;
                          });
                        }
                      },
                    ),
                    if (_error != null)
                      ConnectedCard(
                        color: cs.errorContainer,
                        padding: AppPaddings.cardInner,
                        child: SelectableText(
                          _error!,
                          style: TextStyle(color: cs.onErrorContainer),
                        ),
                      ),
                    if (_validated)
                      ConnectedCard(
                        color: cs.secondaryContainer,
                        padding: AppPaddings.cardInner,
                        child: Text(
                          tr('customSourceValid'),
                          style: TextStyle(color: cs.onSecondaryContainer),
                        ),
                      ),
                    Wrap(
                      spacing: AppSpacings.sm,
                      runSpacing: AppSpacings.sm,
                      children: [
                        FilledButton.icon(
                          onPressed: _saving ? null : () => unawaited(_save()),
                          icon: _saving
                              ? const SizedBox(
                                  width: 18,
                                  height: 18,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                )
                              : const Icon(Icons.save_outlined),
                          label: Text(tr('save')),
                        ),
                        OutlinedButton.icon(
                          onPressed: _saving ? null : _validate,
                          icon: const Icon(Icons.fact_check_outlined),
                          label: Text(tr('customSourceValidate')),
                        ),
                        TextButton(
                          onPressed: _saving
                              ? null
                              : () => Navigator.of(context).pop(),
                          child: Text(tr('cancel')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
          SliverToBoxAdapter(
            child: SizedBox(height: MediaQuery.of(context).padding.bottom),
          ),
        ],
      ),
    );
  }
}

class _CustomSourceTestDialog extends StatefulWidget {
  const _CustomSourceTestDialog({
    required this.definition,
    required this.tester,
  });

  final CustomSourceDefinition definition;
  final CustomSourceTester tester;

  @override
  State<_CustomSourceTestDialog> createState() =>
      _CustomSourceTestDialogState();
}

class _CustomSourceTestDialogState extends State<_CustomSourceTestDialog> {
  final TextEditingController _urlController = TextEditingController();
  CustomSourceTestResult? _result;
  String? _error;
  bool _running = false;

  @override
  void dispose() {
    _urlController.dispose();
    super.dispose();
  }

  Future<void> _run() async {
    final url = _urlController.text.trim();
    if (url.isEmpty) {
      setState(() {
        _result = null;
        _error = tr('customSourceSampleUrlRequired');
      });
      return;
    }
    setState(() {
      _running = true;
      _result = null;
      _error = null;
    });
    CustomSourceTestResult result;
    try {
      result = await widget.tester(widget.definition, url);
    } catch (e, s) {
      AppLogger.error(
        e,
        stackTrace: s,
        message: 'Custom source test failed unexpectedly',
      );
      if (!mounted) return;
      setState(() {
        _running = false;
        _error = e.toString();
      });
      return;
    }
    if (!mounted) return;
    setState(() {
      _running = false;
      _result = result;
    });
  }

  String _formatDate(DateTime? date) {
    if (date == null) return '';
    final local = date.toLocal();
    final year = local.year.toString().padLeft(4, '0');
    final month = local.month.toString().padLeft(2, '0');
    final day = local.day.toString().padLeft(2, '0');
    return '$year-$month-$day';
  }

  Widget _resultRow(BuildContext context, String label, String value) {
    return SelectableText(
      '$label: $value',
      style: Theme.of(context).textTheme.bodySmall,
    );
  }

  String? _testErrorMessage(CustomSourceTestResult result) {
    final key = switch (result.errorCode) {
      'INVALID_URL' || 'UNSUPPORTED_URL' => 'customSourceErrorUrlMismatch',
      'NO_APK' => 'customSourceErrorNoAsset',
      'NO_VERSION' => 'customSourceErrorNoVersion',
      'NO_RELEASE_DATE' => 'customSourceErrorNoReleaseDate',
      _ => null,
    };
    if (key != null) return tr(key);
    return result.errorMessage;
  }

  Widget _buildResult(BuildContext context, CustomSourceTestResult result) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final errorMessage = _testErrorMessage(result);
    const padding = EdgeInsets.all(AppSpacings.md);
    if (!result.ok) {
      return ConnectedCard(
        color: cs.errorContainer,
        padding: padding,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          spacing: AppSpacings.xs,
          children: [
            Text(
              tr('customSourceTestFailed'),
              style: textTheme.titleSmall?.copyWith(color: cs.onErrorContainer),
            ),
            if (result.errorCode != null)
              SelectableText(
                '${tr('customSourceResultErrorCode')}: ${result.errorCode}',
                style: TextStyle(color: cs.onErrorContainer),
              ),
            if (errorMessage != null)
              SelectableText(
                errorMessage,
                style: TextStyle(color: cs.onErrorContainer),
              ),
          ],
        ),
      );
    }
    final assets = result.assets;
    return ConnectedCard(
      color: cs.secondaryContainer,
      padding: padding,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.xs,
        children: [
          Text(
            tr('customSourceTestSuccess'),
            style: textTheme.titleSmall?.copyWith(
              color: cs.onSecondaryContainer,
            ),
          ),
          if (result.version != null)
            _resultRow(
              context,
              tr('customSourceResultVersion'),
              result.version!,
            ),
          if (result.appName != null)
            _resultRow(context, tr('customSourceResultName'), result.appName!),
          if (result.author != null && result.author!.isNotEmpty)
            _resultRow(context, tr('customSourceResultAuthor'), result.author!),
          if (result.releaseDate != null)
            _resultRow(
              context,
              tr('customSourceResultReleaseDate'),
              _formatDate(result.releaseDate),
            ),
          if (result.releaseUrl != null && result.releaseUrl!.isNotEmpty)
            _resultRow(
              context,
              tr('customSourceResultReleaseUrl'),
              result.releaseUrl!,
            ),
          Text(
            tr('customSourceResultAssets', args: [assets.length.toString()]),
            style: textTheme.bodySmall,
          ),
          if (assets.isEmpty)
            Text(tr('customSourceResultNoAssets'), style: textTheme.bodySmall),
          for (final asset in assets.take(10))
            SelectableText(
              '${asset.name}\n${asset.url}',
              style: textTheme.bodySmall,
            ),
          if (assets.length > 10)
            Text(
              tr(
                'customSourceResultMoreAssets',
                args: [(assets.length - 10).toString()],
              ),
              style: textTheme.bodySmall,
            ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return AlertDialog(
      title: Text(tr('customSourceTestTitle')),
      content: SizedBox(
        width: double.maxFinite,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              Text(
                tr('customSourceTestIntro', args: [widget.definition.name]),
                style: textTheme.bodyMedium,
              ),
              Text(
                tr('customSourceTestWarning'),
                style: textTheme.bodySmall?.copyWith(color: cs.error),
              ),
              if (widget.definition.allowPrivateHosts)
                Text(
                  tr('customSourcePrivateHostWarning'),
                  style: textTheme.bodySmall?.copyWith(color: cs.error),
                ),
              TextField(
                controller: _urlController,
                enabled: !_running,
                keyboardType: TextInputType.url,
                autocorrect: false,
                decoration: InputDecoration(
                  labelText: tr('customSourceSampleUrl'),
                  hintText: tr('customSourceSampleUrlHint'),
                ),
                onSubmitted: (_) {
                  if (!_running) unawaited(_run());
                },
              ),
              Text(
                tr('customSourcePrivateHostHint'),
                style: textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
              if (_running)
                const Padding(
                  padding: EdgeInsets.symmetric(vertical: AppSpacings.md),
                  child: Center(child: CircularProgressIndicator()),
                ),
              if (_error != null)
                ConnectedCard(
                  color: cs.errorContainer,
                  padding: const EdgeInsets.all(AppSpacings.md),
                  child: SelectableText(
                    _error!,
                    style: TextStyle(color: cs.onErrorContainer),
                  ),
                ),
              if (_result != null) _buildResult(context, _result!),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _running ? null : () => Navigator.of(context).pop(),
          child: Text(tr('close')),
        ),
        FilledButton.icon(
          onPressed: _running ? null : () => unawaited(_run()),
          icon: const Icon(Icons.play_arrow),
          label: Text(tr('customSourceRunTest')),
        ),
      ],
    );
  }
}

class _TextPromptDialog extends StatefulWidget {
  const _TextPromptDialog({
    required this.title,
    required this.label,
    this.helperText,
    this.keyboardType,
  });

  final String title;
  final String label;
  final String? helperText;
  final TextInputType? keyboardType;

  @override
  State<_TextPromptDialog> createState() => _TextPromptDialogState();
}

class _TextPromptDialogState extends State<_TextPromptDialog> {
  final TextEditingController _controller = TextEditingController();
  String? _error;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _submit() {
    final text = _controller.text.trim();
    if (text.isEmpty) {
      setState(() {
        _error = tr('customSourceFieldRequired');
      });
      return;
    }
    Navigator.of(context).pop(text);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: double.maxFinite,
        child: TextField(
          controller: _controller,
          autofocus: true,
          keyboardType: widget.keyboardType,
          autocorrect: false,
          decoration: InputDecoration(
            labelText: widget.label,
            helperText: widget.helperText,
            helperMaxLines: 3,
            errorText: _error,
          ),
          onChanged: (_) {
            if (_error != null) {
              setState(() {
                _error = null;
              });
            }
          },
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('cancel')),
        ),
        FilledButton(onPressed: _submit, child: Text(tr('import'))),
      ],
    );
  }
}

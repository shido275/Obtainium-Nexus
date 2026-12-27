import 'dart:async';
import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/social/social_feed_controller.dart';
import 'package:obtainium/nexus/social/social_feed_models.dart';
import 'package:obtainium/nexus/social/social_feed_service.dart';
import 'package:obtainium/nexus/social/social_feed_store.dart';
import 'package:obtainium/providers/apps_provider.dart' show getAppStorageDir;
import 'package:obtainium/theme.dart';
import 'package:url_launcher/url_launcher_string.dart';

typedef SocialOpenUrl = Future<bool> Function(Uri url);
typedef SocialStorageDirectoryProvider = Future<Directory> Function();

class SocialFeedPage extends StatefulWidget {
  const SocialFeedPage({
    super.key,
    this.store,
    this.service,
    this.openUrl,
    this.storageDirectoryProvider,
    this.clock,
  });

  final SocialFeedStore? store;
  final SocialFeedService? service;
  final SocialOpenUrl? openUrl;
  final SocialStorageDirectoryProvider? storageDirectoryProvider;
  final DateTime Function()? clock;

  @override
  State<SocialFeedPage> createState() => SocialFeedPageState();
}

class SocialFeedPageState extends State<SocialFeedPage> {
  SocialFeedController? _controller;
  SocialFeedService? _ownedService;
  bool _initializing = true;
  String? _initError;

  @override
  void initState() {
    super.initState();
    unawaited(_initialize());
  }

  Future<void> _initialize() async {
    SocialFeedService? ownedService;
    try {
      final store =
          widget.store ??
          SocialFeedStore(
            await (widget.storageDirectoryProvider ?? getAppStorageDir)(),
          );
      final service =
          widget.service ??
          (ownedService = SocialFeedService(clock: widget.clock));
      final controller = SocialFeedController(
        store: store,
        service: service,
        clock: widget.clock,
      );
      if (!mounted) {
        controller.dispose();
        ownedService?.close();
        return;
      }
      _ownedService = ownedService;
      setState(() {
        _controller = controller;
        _initializing = false;
        _initError = null;
      });
      await controller.initialize();
    } catch (e, stackTrace) {
      AppLogger.warn('Could not initialize social feed page: $e\n$stackTrace');
      ownedService?.close();
      if (!mounted) return;
      setState(() {
        _initializing = false;
        _initError = '$e';
      });
    }
  }

  Future<void> _retryInitialize() async {
    final oldController = _controller;
    _controller = null;
    oldController?.dispose();
    _ownedService?.close();
    _ownedService = null;
    setState(() {
      _initializing = true;
      _initError = null;
    });
    await _initialize();
  }

  @override
  void dispose() {
    _controller?.dispose();
    _ownedService?.close();
    super.dispose();
  }

  void _showSnack(String text) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  }

  Future<void> _handleRefresh(SocialFeedController controller) async {
    try {
      await controller.refresh();
    } catch (e) {
      AppLogger.warn('Social feed refresh failed: $e');
      _showSnack(tr('socialFeedRefreshFailed', args: ['$e']));
    }
  }

  Future<void> refresh() async {
    final controller = _controller;
    if (controller == null) return;
    await _handleRefresh(controller);
  }

  Future<void> _openPost(SocialFeedEntry entry) async {
    final uri = Uri.tryParse(entry.link);
    if (uri == null ||
        uri.host.isEmpty ||
        (uri.scheme != 'http' && uri.scheme != 'https')) {
      _showSnack(tr('socialOpenFailed'));
      return;
    }
    var opened = false;
    try {
      final opener = widget.openUrl ?? _defaultOpenUrl;
      opened = await opener(uri);
    } catch (e) {
      AppLogger.warn('Could not open social feed post: $e');
      opened = false;
    }
    if (!mounted) return;
    if (!opened) _showSnack(tr('socialOpenFailed'));
  }

  static Future<bool> _defaultOpenUrl(Uri url) =>
      launchUrlString(url.toString(), mode: LaunchMode.externalApplication);

  Future<void> _copyLink(SocialFeedEntry entry) async {
    try {
      await Clipboard.setData(ClipboardData(text: entry.link));
      if (!mounted) return;
      _showSnack(tr('socialLinkCopied'));
    } catch (e) {
      AppLogger.warn('Could not copy social feed link: $e');
      if (!mounted) return;
      _showSnack(tr('socialCopyFailed'));
    }
  }

  Future<void> _showAddFeedDialog(SocialFeedController controller) async {
    final added = await showDialog<SocialFeedSource>(
      context: context,
      builder: (_) => _AddSocialFeedDialog(
        onSubmit: (url, title) => controller.addFeed(url: url, title: title),
      ),
    );
    if (added == null || !mounted) return;
    _showSnack(tr('socialFeedAdded', args: [_sourceTitle(added)]));
  }

  Future<void> _confirmRemoveFeed(
    SocialFeedController controller,
    SocialFeedSource source,
  ) async {
    final title = _sourceTitle(source);
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        scrollable: true,
        title: Text(tr('socialRemoveFeedTitle')),
        content: Text(tr('socialRemoveFeedConfirm', args: [title])),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(tr('cancel')),
          ),
          FilledButton(
            key: const ValueKey('socialRemoveFeedConfirm'),
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(tr('delete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    try {
      await controller.removeFeed(source.id);
      if (!mounted) return;
      _showSnack(tr('socialFeedRemoved'));
    } on SocialFeedException catch (e) {
      _showSnack(tr('socialFeedSaveFailed', args: [e.message]));
    } catch (e) {
      _showSnack(tr('socialFeedSaveFailed', args: ['$e']));
    }
  }

  Future<void> _restoreDefaults(SocialFeedController controller) async {
    try {
      final restored = await controller.restoreDefaultFeeds();
      if (!mounted || restored == 0) return;
      _showSnack(tr('socialRestoredDefaults'));
    } on SocialFeedException catch (e) {
      _showSnack(_socialErrorMessage(e));
    } catch (e) {
      _showSnack(tr('socialFeedSaveFailed', args: ['$e']));
    }
  }

  String _sourceTitle(SocialFeedSource source) {
    if (source.isDefault) {
      if (source.id == socialDefaultGitHubFeedId) {
        return tr('socialDefaultGitHubFeed');
      }
      if (source.id == socialDefaultGitLabFeedId) {
        return tr('socialDefaultGitLabFeed');
      }
    }
    final title = source.title.trim();
    if (title.isNotEmpty) return title;
    return Uri.tryParse(source.url)?.host ?? source.url;
  }

  SocialFeedSource? _sourceFor(
    SocialFeedController controller,
    String sourceId,
  ) {
    for (final source in controller.sources) {
      if (source.id == sourceId) return source;
    }
    return null;
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    if (_initializing) {
      return Scaffold(
        backgroundColor: cs.surface,
        body: CustomScrollView(
          slivers: [
            CustomAppBar(title: tr('socialTitle')),
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            ),
          ],
        ),
      );
    }
    if (_initError != null) {
      return Scaffold(
        backgroundColor: cs.surface,
        body: CustomScrollView(
          slivers: [
            CustomAppBar(title: tr('socialTitle')),
            SliverPadding(
              padding: AppPaddings.page,
              sliver: SliverToBoxAdapter(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacings.md,
                  children: [
                    ConnectedCard(
                      color: cs.errorContainer,
                      padding: AppPaddings.cardInner,
                      child: SelectableText(
                        tr('socialFeedLoadFailed', args: [_initError!]),
                        style: TextStyle(color: cs.onErrorContainer),
                      ),
                    ),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: FilledButton(
                        key: const ValueKey('socialRetryButton'),
                        onPressed: _retryInitialize,
                        child: Text(tr('retry')),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      );
    }
    final controller = _controller;
    if (controller == null) {
      return Scaffold(
        backgroundColor: cs.surface,
        body: CustomScrollView(
          slivers: [
            CustomAppBar(title: tr('socialTitle')),
            const SliverFillRemaining(
              hasScrollBody: false,
              child: Center(child: CircularProgressIndicator()),
            ),
          ],
        ),
      );
    }
    return AnimatedBuilder(
      animation: controller,
      builder: (context, _) => Scaffold(
        backgroundColor: cs.surface,
        body: RefreshIndicator(
          onRefresh: () => _handleRefresh(controller),
          child: CustomScrollView(
            physics: const AlwaysScrollableScrollPhysics(),
            slivers: [
              CustomAppBar(
                title: tr('socialTitle'),
                actions: [_buildRefreshAction(controller)],
              ),
              SliverPadding(
                padding: AppPaddings.page,
                sliver: SliverToBoxAdapter(
                  child: _buildHeaderSection(context, controller),
                ),
              ),
              if (controller.entries.isNotEmpty)
                SliverPadding(
                  padding: EdgeInsets.only(
                    left: AppPaddings.page.left,
                    right: AppPaddings.page.right,
                  ),
                  sliver: SliverList.builder(
                    itemCount: controller.entries.length,
                    itemBuilder: (context, index) {
                      final entry = controller.entries[index];
                      return Padding(
                        padding: const EdgeInsets.only(bottom: AppSpacings.sm),
                        child: _buildEntryCard(context, controller, entry),
                      );
                    },
                  ),
                ),
              SliverPadding(
                padding: AppPaddings.page,
                sliver: SliverToBoxAdapter(
                  child: _buildFeedsSection(context, controller),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(
                  height:
                      MediaQuery.of(context).padding.bottom + AppSpacings.xl,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildRefreshAction(SocialFeedController controller) {
    final busy = controller.refreshing;
    return IconButton(
      key: const ValueKey('socialRefreshButton'),
      tooltip: tr('refresh'),
      onPressed: busy ? null : () => unawaited(_handleRefresh(controller)),
      icon: busy
          ? const SizedBox(
              width: AppIconSizes.medium,
              height: AppIconSizes.medium,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : const Icon(Icons.refresh),
    );
  }

  Widget _buildHeaderSection(
    BuildContext context,
    SocialFeedController controller,
  ) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final showPosts =
        controller.sources.isNotEmpty ||
        controller.entries.isNotEmpty ||
        controller.loading;
    final loadingFirst =
        (controller.loading || controller.refreshing) &&
        controller.entries.isEmpty;
    final lastUpdated = controller.lastUpdated;
    return Column(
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
              Text(tr('socialIntro'), style: textTheme.bodyMedium),
              Text(
                lastUpdated == null
                    ? tr('socialNeverUpdated')
                    : tr(
                        'socialLastUpdated',
                        args: [_formatFeedDate(lastUpdated)],
                      ),
                style: textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        if (controller.errors.isNotEmpty) _buildErrorCard(context, controller),
        if (showPosts)
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              Row(
                children: [
                  Expanded(
                    child: Text(
                      tr('socialLatestPosts'),
                      style: sectionHeaderTextStyle(context),
                    ),
                  ),
                  if (controller.refreshing)
                    const SizedBox(
                      width: AppIconSizes.small,
                      height: AppIconSizes.small,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    ),
                ],
              ),
              if (loadingFirst)
                ConnectedCard(
                  color: cs.surfaceContainerHighest,
                  padding: AppPaddings.cardInner,
                  child: Row(
                    spacing: AppSpacings.md,
                    children: [
                      const SizedBox(
                        width: AppIconSizes.medium,
                        height: AppIconSizes.medium,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      Expanded(
                        child: Text(
                          tr('socialLoading'),
                          style: textTheme.bodyMedium,
                        ),
                      ),
                    ],
                  ),
                )
              else if (controller.entries.isEmpty)
                ConnectedCard(
                  color: cs.surfaceContainerHighest,
                  padding: AppPaddings.cardInner,
                  child: Text(
                    tr('socialNoEntries'),
                    style: textTheme.bodyMedium?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
            ],
          ),
      ],
    );
  }

  Widget _buildErrorCard(
    BuildContext context,
    SocialFeedController controller,
  ) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final lines = <Widget>[];
    for (final source in controller.sources) {
      final error = controller.errors[source.id];
      if (error == null) continue;
      lines.add(
        Text(
          tr(
            'socialFeedErrorLine',
            args: [_sourceTitle(source), _socialErrorMessage(error)],
          ),
          style: textTheme.bodySmall?.copyWith(color: cs.onErrorContainer),
        ),
      );
    }
    return ConnectedCard(
      key: const ValueKey('socialErrorBanner'),
      color: cs.errorContainer,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.xs,
        children: [
          Row(
            spacing: AppSpacings.sm,
            children: [
              Icon(
                Icons.warning_amber_rounded,
                size: AppIconSizes.medium,
                color: cs.onErrorContainer,
              ),
              Expanded(
                child: Text(
                  tr('socialFeedErrorsTitle'),
                  style: textTheme.titleSmall?.copyWith(
                    color: cs.onErrorContainer,
                  ),
                ),
              ),
            ],
          ),
          ...lines,
        ],
      ),
    );
  }

  Widget _buildEntryCard(
    BuildContext context,
    SocialFeedController controller,
    SocialFeedEntry entry,
  ) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final source = _sourceFor(controller, entry.sourceId);
    final kind = source?.kind ?? SocialFeedKind.custom;
    final sourceTitle = source == null
        ? (Uri.tryParse(entry.link)?.host ?? tr('socialTitle'))
        : _sourceTitle(source);
    final entryKey = '${entry.sourceId}-${entry.id}';
    return ConnectedCard(
      key: ValueKey('socialEntry-$entryKey'),
      color: cs.surfaceContainerHighest,
      padding: EdgeInsets.zero,
      child: InkWell(
        borderRadius: BorderRadius.circular(AppRadii.small),
        onTap: () => unawaited(_openPost(entry)),
        child: Padding(
          padding: AppPaddings.cardInner,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.xs,
            children: [
              Row(
                children: [
                  Icon(
                    _kindIcon(kind),
                    size: AppIconSizes.small,
                    color: cs.primary,
                  ),
                  const SizedBox(width: AppSpacings.xs),
                  Expanded(
                    child: Text(
                      sourceTitle,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: textTheme.labelMedium?.copyWith(color: cs.primary),
                    ),
                  ),
                  if (entry.publishedAt != null) ...[
                    const SizedBox(width: AppSpacings.sm),
                    Text(
                      _formatFeedDate(entry.publishedAt!),
                      style: textTheme.bodySmall?.copyWith(
                        color: cs.onSurfaceVariant,
                      ),
                    ),
                  ],
                ],
              ),
              const SizedBox(height: AppSpacings.xs),
              Text(
                entry.title,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: textTheme.titleMedium,
              ),
              if (entry.summary != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacings.xs),
                  child: Text(
                    entry.summary!,
                    maxLines: 4,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              if (entry.author != null)
                Padding(
                  padding: const EdgeInsets.only(top: AppSpacings.xs),
                  child: Text(
                    entry.author!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ),
              Row(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Tooltip(
                    message: tr('socialOpenPost'),
                    child: TextButton.icon(
                      key: ValueKey('socialOpen-$entryKey'),
                      onPressed: () => unawaited(_openPost(entry)),
                      icon: const Icon(Icons.open_in_new, size: 16),
                      label: Text(tr('open')),
                    ),
                  ),
                  IconButton(
                    key: ValueKey('socialCopy-$entryKey'),
                    tooltip: tr('socialCopyLink'),
                    onPressed: () => unawaited(_copyLink(entry)),
                    icon: const Icon(Icons.copy_rounded, size: 18),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildFeedsSection(
    BuildContext context,
    SocialFeedController controller,
  ) {
    if (controller.loading) return const SizedBox.shrink();
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    final busy = controller.refreshing;
    final hasMissingDefaults = defaultSocialFeedSources().any(
      (defaultSource) => !controller.sources.any(
        (source) =>
            source.id == defaultSource.id || source.url == defaultSource.url,
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.sm,
      children: [
        Text(tr('socialFeeds'), style: sectionHeaderTextStyle(context)),
        if (controller.sources.isEmpty)
          ConnectedCard(
            color: cs.surfaceContainerHighest,
            padding: AppPaddings.cardInner,
            child: Text(
              tr('socialNoFeeds'),
              style: textTheme.bodyMedium?.copyWith(color: cs.onSurfaceVariant),
            ),
          ),
        for (final source in controller.sources)
          _buildFeedCard(context, controller, source, busy),
        const SizedBox(height: AppSpacings.xs),
        Wrap(
          spacing: AppSpacings.sm,
          runSpacing: AppSpacings.sm,
          children: [
            FilledButton.icon(
              key: const ValueKey('socialAddFeedButton'),
              onPressed: busy ? null : () => _showAddFeedDialog(controller),
              icon: const Icon(Icons.add),
              label: Text(tr('socialAddFeed')),
            ),
            if (hasMissingDefaults)
              OutlinedButton.icon(
                key: const ValueKey('socialRestoreDefaultsButton'),
                onPressed: busy ? null : () => _restoreDefaults(controller),
                icon: const Icon(Icons.restore),
                label: Text(tr('socialRestoreDefaults')),
              ),
          ],
        ),
      ],
    );
  }

  Widget _buildFeedCard(
    BuildContext context,
    SocialFeedController controller,
    SocialFeedSource source,
    bool busy,
  ) {
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;
    return ConnectedCard(
      key: ValueKey('socialFeed-${source.id}'),
      color: cs.surfaceContainerHighest,
      padding: EdgeInsets.zero,
      child: Row(
        children: [
          const SizedBox(width: AppSpacings.lg),
          Icon(_kindIcon(source.kind), color: cs.primary, size: 20),
          const SizedBox(width: AppSpacings.md),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: AppSpacings.md),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacings.xxs,
                children: [
                  Text(
                    _sourceTitle(source),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.titleSmall,
                  ),
                  Text(
                    source.url,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: textTheme.bodySmall?.copyWith(
                      color: cs.onSurfaceVariant,
                    ),
                  ),
                ],
              ),
            ),
          ),
          IconButton(
            key: ValueKey('socialRemoveFeed-${source.id}'),
            tooltip: tr('socialRemoveFeed'),
            onPressed: busy
                ? null
                : () => _confirmRemoveFeed(controller, source),
            icon: const Icon(Icons.delete_outline),
          ),
          const SizedBox(width: AppSpacings.xs),
        ],
      ),
    );
  }
}

class _AddSocialFeedDialog extends StatefulWidget {
  const _AddSocialFeedDialog({required this.onSubmit});

  final Future<SocialFeedSource> Function(String url, String title) onSubmit;

  @override
  State<_AddSocialFeedDialog> createState() => _AddSocialFeedDialogState();
}

class _AddSocialFeedDialogState extends State<_AddSocialFeedDialog> {
  final TextEditingController _urlController = TextEditingController();
  final TextEditingController _nameController = TextEditingController();
  bool _busy = false;
  String? _error;

  @override
  void dispose() {
    _urlController.dispose();
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_busy) return;
    final url = _urlController.text.trim();
    try {
      normalizeSocialFeedUrl(url);
    } on SocialFeedException catch (e) {
      setState(() {
        _error = _socialErrorMessage(e);
      });
      return;
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final source = await widget.onSubmit(url, _nameController.text.trim());
      if (!mounted) return;
      Navigator.of(context).pop(source);
    } on SocialFeedException catch (e) {
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = _socialErrorMessage(e);
      });
    } catch (e) {
      AppLogger.warn('Could not add social feed: $e');
      if (!mounted) return;
      setState(() {
        _busy = false;
        _error = tr('socialFeedErrorUnexpected', args: ['$e']);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: !_busy,
      child: AlertDialog(
        scrollable: true,
        title: Text(tr('socialAddFeedTitle')),
        content: SizedBox(
          width: double.maxFinite,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.sm,
            children: [
              TextField(
                key: const ValueKey('socialFeedUrlField'),
                controller: _urlController,
                enabled: !_busy,
                autofocus: true,
                keyboardType: TextInputType.url,
                autocorrect: false,
                textInputAction: TextInputAction.next,
                onChanged: (_) {
                  if (_error != null) {
                    setState(() {
                      _error = null;
                    });
                  }
                },
                decoration: InputDecoration(
                  labelText: tr('socialFeedUrlLabel'),
                  hintText: tr('socialFeedUrlHint'),
                  helperText: tr('socialFeedUrlHelp'),
                  helperMaxLines: 3,
                  errorText: _error,
                  errorMaxLines: 4,
                ),
              ),
              TextField(
                key: const ValueKey('socialFeedNameField'),
                controller: _nameController,
                enabled: !_busy,
                textInputAction: TextInputAction.done,
                onSubmitted: (_) => unawaited(_submit()),
                decoration: InputDecoration(
                  labelText: tr('socialFeedNameLabel'),
                  hintText: tr('socialFeedNameHint'),
                ),
              ),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: _busy ? null : () => Navigator.of(context).pop(),
            child: Text(tr('cancel')),
          ),
          FilledButton(
            key: const ValueKey('socialAddFeedSubmit'),
            onPressed: _busy ? null : () => unawaited(_submit()),
            child: _busy
                ? Row(
                    mainAxisSize: MainAxisSize.min,
                    spacing: AppSpacings.sm,
                    children: [
                      const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ),
                      Text(tr('socialFeedAdding')),
                    ],
                  )
                : Text(tr('add')),
          ),
        ],
      ),
    );
  }
}

String _socialErrorMessage(SocialFeedException error) {
  switch (error.kind) {
    case SocialFeedErrorKind.invalidUrl:
      return tr('socialFeedInvalidUrl');
    case SocialFeedErrorKind.duplicate:
      return tr('socialFeedDuplicate');
    case SocialFeedErrorKind.tooManyFeeds:
      return tr('socialFeedTooMany');
    case SocialFeedErrorKind.timeout:
      return tr('socialFeedErrorTimeout');
    case SocialFeedErrorKind.network:
      return tr('socialFeedErrorNetwork');
    case SocialFeedErrorKind.httpStatus:
      return tr('socialFeedErrorHttp', args: ['${error.statusCode ?? '?'}']);
    case SocialFeedErrorKind.tooLarge:
      return tr('socialFeedErrorTooLarge');
    case SocialFeedErrorKind.invalidFormat:
      return tr('socialFeedErrorInvalid');
    case SocialFeedErrorKind.empty:
      return tr('socialFeedErrorEmpty');
    case SocialFeedErrorKind.unexpected:
      return tr('socialFeedErrorUnexpected', args: [error.message]);
  }
}

IconData _kindIcon(SocialFeedKind kind) {
  switch (kind) {
    case SocialFeedKind.github:
      return Icons.code;
    case SocialFeedKind.gitlab:
      return Icons.call_split;
    case SocialFeedKind.custom:
      return Icons.rss_feed;
  }
}

String _formatFeedDate(DateTime date) {
  final local = date.toLocal();
  String two(int value) => value.toString().padLeft(2, '0');
  return '${local.year.toString().padLeft(4, '0')}-${two(local.month)}-${two(local.day)} ${two(local.hour)}:${two(local.minute)}';
}

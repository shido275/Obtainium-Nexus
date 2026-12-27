import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/nexus/downloads/download_engine.dart';
import 'package:obtainium/nexus/downloads/download_models.dart';
import 'package:obtainium/nexus/downloads/downloads_ui_controller.dart';
import 'package:obtainium/nexus/downloads/downloads_ui_settings.dart';
import 'package:obtainium/theme.dart';

enum _TaskFilter { active, all, done }

class DownloadsPage extends StatefulWidget {
  const DownloadsPage({super.key, this.controller});

  final DownloadsController? controller;

  @override
  State<DownloadsPage> createState() => _DownloadsPageState();
}

class _DownloadsPageState extends State<DownloadsPage> {
  late final DownloadsController _controller;
  _TaskFilter _filter = _TaskFilter.active;
  String? _errorText;
  String? _noticeText;

  @override
  void initState() {
    super.initState();
    _controller = widget.controller ?? DownloadsController.instance;
    unawaited(_controller.initialize());
  }

  void _clearBanner() {
    if (_errorText == null && _noticeText == null) return;
    setState(() {
      _errorText = null;
      _noticeText = null;
    });
  }

  void _setNotice(String message) {
    if (!mounted) return;
    setState(() {
      _errorText = null;
      _noticeText = message;
    });
  }

  void _setError(String message) {
    if (!mounted) return;
    setState(() {
      _noticeText = null;
      _errorText = message;
    });
  }

  String _friendlyError(Object error) {
    if (error is FormatException) {
      final message = error.message.toLowerCase();
      if (message.contains('scheme')) {
        return tr('downloadsErrorUnsupportedScheme');
      }
      if (message.contains('checksum') || message.contains('proxy')) {
        return tr('downloadsErrorInvalidInput');
      }
      return tr('downloadsErrorInvalidUrl');
    }
    if (error is ArgumentError) return tr('downloadsErrorInvalidInput');
    return tr('downloadsErrorWithDetail', args: [error.toString()]);
  }

  String _batchErrorText(DownloadBatchError error) {
    return switch (error.kind) {
      DownloadBatchErrorKind.invalidUrl => tr('downloadsErrorInvalidUrl'),
      DownloadBatchErrorKind.unsupportedScheme => tr(
        'downloadsErrorUnsupportedScheme',
      ),
      DownloadBatchErrorKind.invalidDeepLink => tr(
        'downloadsErrorInvalidDeepLink',
      ),
    };
  }

  Future<void> _run(Future<void> Function() action) async {
    _clearBanner();
    if (!_controller.isInitialized) return;
    try {
      await action();
    } catch (error) {
      _setError(_friendlyError(error));
    }
  }

  Future<void> _openFolder(DownloadTask? task) async {
    _clearBanner();
    try {
      final opened = await _controller.openContainingFolder(task);
      if (!mounted) return;
      if (!opened) _setError(tr('downloadsFolderOpenFailed'));
    } catch (error) {
      _setError(_friendlyError(error));
    }
  }

  Future<void> _addFromClipboard() async {
    _clearBanner();
    try {
      final added = await _controller.addFromClipboard();
      if (!mounted) return;
      if (added.isEmpty) {
        _setError(tr('downloadsNoLinksFound'));
      } else {
        _setNotice(tr('downloadsAddedCount', args: ['${added.length}']));
      }
    } catch (error) {
      if (!mounted) return;
      if (error is MissingPluginException || error is PlatformException) {
        _setError(tr('downloadsClipboardError'));
      } else if (error is FormatException) {
        _setError(tr('downloadsNoLinksFound'));
      } else {
        _setError(_friendlyError(error));
      }
    }
  }

  Future<void> _showAddDialog() async {
    _clearBanner();
    final urlController = TextEditingController();
    final nameController = TextEditingController();
    final shaController = TextEditingController();
    var priority = DownloadPriority.normal;
    String? dialogError;
    var submitting = false;
    try {
      final added = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            Future<void> submit() async {
              if (submitting) return;
              setDialogState(() {
                submitting = true;
                dialogError = null;
              });
              try {
                await _controller.addLink(
                  urlController.text,
                  fileName: nameController.text,
                  priority: priority,
                  sha256: shaController.text,
                );
                if (dialogContext.mounted) {
                  Navigator.of(dialogContext).pop(true);
                }
              } catch (error) {
                if (!dialogContext.mounted) return;
                setDialogState(() {
                  submitting = false;
                  dialogError = _friendlyError(error);
                });
              }
            }

            return AlertDialog(
              title: Text(tr('downloadsAddDownload')),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacings.sm,
                  children: [
                    TextField(
                      controller: urlController,
                      autofocus: true,
                      keyboardType: TextInputType.url,
                      decoration: InputDecoration(
                        labelText: tr('downloadsUrl'),
                      ),
                    ),
                    TextField(
                      controller: nameController,
                      decoration: InputDecoration(
                        labelText: tr('downloadsFileName'),
                        helperText: tr('downloadsFileNameHelp'),
                        helperMaxLines: 2,
                      ),
                    ),
                    TextField(
                      controller: shaController,
                      decoration: InputDecoration(
                        labelText: tr('downloadsSha256'),
                        helperText: tr('downloadsSha256Help'),
                        helperMaxLines: 2,
                      ),
                    ),
                    Text(
                      tr('downloadsPriority'),
                      style: Theme.of(dialogContext).textTheme.labelLarge,
                    ),
                    SegmentedButton<DownloadPriority>(
                      showSelectedIcon: false,
                      segments: [
                        ButtonSegment(
                          value: DownloadPriority.low,
                          label: Text(tr('downloadsPriorityLow')),
                        ),
                        ButtonSegment(
                          value: DownloadPriority.normal,
                          label: Text(tr('downloadsPriorityNormal')),
                        ),
                        ButtonSegment(
                          value: DownloadPriority.high,
                          label: Text(tr('downloadsPriorityHigh')),
                        ),
                      ],
                      selected: {priority},
                      onSelectionChanged: (selection) {
                        setDialogState(() => priority = selection.first);
                      },
                    ),
                    if (dialogError != null)
                      Text(
                        dialogError!,
                        style: TextStyle(
                          color: Theme.of(dialogContext).colorScheme.error,
                        ),
                      ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: submitting
                      ? null
                      : () => Navigator.of(dialogContext).pop(false),
                  child: Text(tr('cancel')),
                ),
                FilledButton(
                  onPressed: submitting ? null : submit,
                  child: submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(tr('add')),
                ),
              ],
            );
          },
        ),
      );
      if (added == true && mounted) {
        _setNotice(tr('downloadsAddedCount', args: ['1']));
      }
    } finally {
      _disposeControllersSoon([urlController, nameController, shaController]);
    }
  }

  void _disposeControllersSoon(List<TextEditingController> controllers) {
    Future<void>.delayed(const Duration(milliseconds: 500), () {
      for (final controller in controllers) {
        controller.dispose();
      }
    });
  }

  Future<void> _showBatchDialog() async {
    _clearBanner();
    final textController = TextEditingController();
    var errors = <DownloadBatchError>[];
    var addedCount = 0;
    var dialogErrorText = '';
    String? submittingError;
    var submitting = false;
    try {
      final addedAny = await showDialog<bool>(
        context: context,
        builder: (dialogContext) => StatefulBuilder(
          builder: (dialogContext, setDialogState) {
            Future<void> submit() async {
              if (submitting) return;
              final text = textController.text;
              if (text.trim().isEmpty) {
                setDialogState(
                  () => dialogErrorText = tr('downloadsBatchEmpty'),
                );
                return;
              }
              setDialogState(() {
                submitting = true;
                dialogErrorText = '';
                submittingError = null;
              });
              try {
                final result = await _controller.addBatchList(text);
                if (!dialogContext.mounted) return;
                if (result.errors.isEmpty) {
                  Navigator.of(dialogContext).pop(result.added.isNotEmpty);
                  return;
                }
                setDialogState(() {
                  submitting = false;
                  errors = result.errors;
                  addedCount += result.added.length;
                });
              } catch (error) {
                if (!dialogContext.mounted) return;
                setDialogState(() {
                  submitting = false;
                  submittingError = _friendlyError(error);
                });
              }
            }

            return AlertDialog(
              title: Text(tr('downloadsAddUrlList')),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  spacing: AppSpacings.sm,
                  children: [
                    TextField(
                      controller: textController,
                      autofocus: true,
                      minLines: 5,
                      maxLines: 8,
                      keyboardType: TextInputType.multiline,
                      decoration: InputDecoration(
                        labelText: tr('downloadsUrlList'),
                        helperText: tr('downloadsBatchHelp'),
                        helperMaxLines: 3,
                      ),
                    ),
                    if (dialogErrorText.isNotEmpty)
                      Text(
                        dialogErrorText,
                        style: TextStyle(
                          color: Theme.of(dialogContext).colorScheme.error,
                        ),
                      ),
                    if (submittingError != null)
                      Text(
                        submittingError!,
                        style: TextStyle(
                          color: Theme.of(dialogContext).colorScheme.error,
                        ),
                      ),
                    if (addedCount > 0)
                      Text(
                        tr('downloadsAddedCount', args: ['$addedCount']),
                        style: Theme.of(dialogContext).textTheme.bodyMedium,
                      ),
                    if (errors.isNotEmpty) ...[
                      Text(
                        tr('downloadsBatchFailed', args: ['${errors.length}']),
                        style: Theme.of(dialogContext).textTheme.bodyMedium
                            ?.copyWith(
                              color: Theme.of(dialogContext).colorScheme.error,
                            ),
                      ),
                      for (final error in errors)
                        Text(
                          tr(
                            'downloadsBatchLine',
                            args: [
                              '${error.lineNumber}',
                              _batchErrorText(error),
                            ],
                          ),
                          style: Theme.of(dialogContext).textTheme.bodySmall,
                        ),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: submitting
                      ? null
                      : () => Navigator.of(dialogContext).pop(addedCount > 0),
                  child: Text(tr('close')),
                ),
                FilledButton(
                  onPressed: submitting ? null : submit,
                  child: submitting
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : Text(tr('add')),
                ),
              ],
            );
          },
        ),
      );
      if (addedAny == true && mounted) {
        _setNotice(tr('downloadsAddedCount', args: ['$addedCount']));
      }
    } finally {
      _disposeControllersSoon([textController]);
    }
  }

  String _taskName(DownloadTask task) {
    final path = task.destinationPath;
    if (path != null && path.isNotEmpty) return baseName(path);
    final name = task.request.fileName;
    if (name != null && name.trim().isNotEmpty) return name.trim();
    return fileNameFromUrl(task.request.url);
  }

  String _statusLabel(DownloadStatus status) {
    return switch (status) {
      DownloadStatus.scheduled => tr('downloadsStatusScheduled'),
      DownloadStatus.queued => tr('downloadsStatusQueued'),
      DownloadStatus.running => tr('downloadsStatusDownloading'),
      DownloadStatus.paused => tr('downloadsStatusPaused'),
      DownloadStatus.completed => tr('downloadsStatusCompleted'),
      DownloadStatus.failed => tr('downloadsStatusFailed'),
      DownloadStatus.canceled => tr('downloadsStatusCanceled'),
    };
  }

  String _formatBytes(int bytes) {
    if (bytes < 1024) return '$bytes B';
    const units = ['KB', 'MB', 'GB', 'TB'];
    var value = bytes.toDouble();
    var unit = -1;
    do {
      value /= 1024;
      unit++;
    } while (value >= 1024 && unit < units.length - 1);
    final digits = value >= 100
        ? 0
        : value >= 10
        ? 1
        : 2;
    return '${value.toStringAsFixed(digits)} ${units[unit]}';
  }

  String _two(int value) => value.toString().padLeft(2, '0');

  String _formatDateTime(DateTime dateTime) {
    final local = dateTime.toLocal();
    return '${local.year}-${_two(local.month)}-${_two(local.day)} '
        '${_two(local.hour)}:${_two(local.minute)}';
  }

  List<DownloadTask> _filteredTasks() {
    final all = List<DownloadTask>.from(_controller.tasks)
      ..sort((a, b) => b.sequence.compareTo(a.sequence));
    return switch (_filter) {
      _TaskFilter.active => all.where((task) => !task.isTerminal).toList(),
      _TaskFilter.all => all,
      _TaskFilter.done => all.where((task) => task.isTerminal).toList(),
    };
  }

  String _emptyTextForFilter() {
    return switch (_filter) {
      _TaskFilter.active => tr('downloadsEmptyActive'),
      _TaskFilter.all => tr('downloadsEmpty'),
      _TaskFilter.done => tr('downloadsEmptyDone'),
    };
  }

  Widget _bannerCard(ThemeData theme) {
    final cs = theme.colorScheme;
    if (_errorText != null) {
      return ConnectedCard(
        color: cs.errorContainer,
        padding: AppPaddings.cardInner,
        child: Text(
          _errorText!,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: cs.onErrorContainer,
          ),
        ),
      );
    }
    if (_noticeText != null) {
      return ConnectedCard(
        color: cs.surfaceContainerHighest,
        padding: AppPaddings.cardInner,
        child: Text(_noticeText!, style: theme.textTheme.bodyMedium),
      );
    }
    return const SizedBox.shrink();
  }

  Widget _taskActions(DownloadTask task) {
    final id = task.id;
    final buttons = <Widget>[];
    switch (task.status) {
      case DownloadStatus.running:
        buttons.add(
          OutlinedButton(
            onPressed: () => _run(() => _controller.pause(id)),
            child: Text(tr('downloadsPause')),
          ),
        );
        buttons.add(
          TextButton(
            onPressed: () => _run(() => _controller.cancel(id)),
            child: Text(tr('cancel')),
          ),
        );
        break;
      case DownloadStatus.queued:
        buttons.add(
          TextButton(
            onPressed: () => _run(() => _controller.cancel(id)),
            child: Text(tr('cancel')),
          ),
        );
        break;
      case DownloadStatus.scheduled:
        buttons.add(
          OutlinedButton(
            onPressed: () => _run(() => _controller.resume(id)),
            child: Text(tr('downloadsResume')),
          ),
        );
        buttons.add(
          TextButton(
            onPressed: () => _run(() => _controller.cancel(id)),
            child: Text(tr('cancel')),
          ),
        );
        break;
      case DownloadStatus.paused:
        buttons.add(
          FilledButton.tonal(
            onPressed: () => _run(() => _controller.resume(id)),
            child: Text(tr('downloadsResume')),
          ),
        );
        buttons.add(
          TextButton(
            onPressed: () => _run(() => _controller.cancel(id)),
            child: Text(tr('cancel')),
          ),
        );
        buttons.add(
          TextButton(
            onPressed: () => _run(() => _controller.remove(id)),
            child: Text(tr('remove')),
          ),
        );
        break;
      case DownloadStatus.failed:
      case DownloadStatus.canceled:
        buttons.add(
          FilledButton.tonal(
            onPressed: () => _run(() => _controller.retry(id)),
            child: Text(tr('retry')),
          ),
        );
        buttons.add(
          TextButton(
            onPressed: () => _run(() => _controller.remove(id)),
            child: Text(tr('remove')),
          ),
        );
        break;
      case DownloadStatus.completed:
        if (task.destinationPath != null) {
          buttons.add(
            OutlinedButton(
              onPressed: () => _openFolder(task),
              child: Text(tr('openContainingFolder')),
            ),
          );
        }
        buttons.add(
          TextButton(
            onPressed: () => _run(() => _controller.remove(id)),
            child: Text(tr('remove')),
          ),
        );
        break;
    }
    if (buttons.isEmpty) return const SizedBox.shrink();
    return Wrap(
      spacing: AppSpacings.sm,
      runSpacing: AppSpacings.xs,
      children: buttons,
    );
  }

  Widget _statusBadge(ThemeData theme, DownloadStatus status) {
    final cs = theme.colorScheme;
    final Color background;
    final Color foreground;
    if (status == DownloadStatus.failed) {
      background = cs.errorContainer;
      foreground = cs.onErrorContainer;
    } else if (status == DownloadStatus.completed ||
        status == DownloadStatus.running) {
      background = cs.primaryContainer;
      foreground = cs.onPrimaryContainer;
    } else {
      background = cs.secondaryContainer;
      foreground = cs.onSecondaryContainer;
    }
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      decoration: BoxDecoration(
        color: background,
        borderRadius: BorderRadius.circular(AppRadii.inline),
      ),
      child: Text(
        _statusLabel(status),
        style: theme.textTheme.labelSmall?.copyWith(color: foreground),
      ),
    );
  }

  Widget _taskCard(ThemeData theme, DownloadTask task) {
    final cs = theme.colorScheme;
    final textTheme = theme.textTheme;
    final name = _taskName(task);
    final progress = task.progressFraction;
    final total = task.totalBytes;
    final received = task.receivedBytes;
    final speed = task.speedBytesPerSecond;
    final progressText = total != null
        ? tr(
            'downloadsProgress',
            args: [_formatBytes(received), _formatBytes(total)],
          )
        : received > 0
        ? tr('downloadsProgressUnknown', args: [_formatBytes(received)])
        : null;
    final showProgressBar =
        task.status == DownloadStatus.running ||
        task.status == DownloadStatus.queued ||
        task.status == DownloadStatus.paused;
    final error = task.error;
    return ConnectedCard(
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
                child: Text(
                  name,
                  style: textTheme.titleSmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              const SizedBox(width: AppSpacings.sm),
              _statusBadge(theme, task.status),
            ],
          ),
          Text(
            task.request.url,
            style: textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
          if (showProgressBar)
            LinearProgressIndicator(
              value: task.status == DownloadStatus.running && progress == null
                  ? null
                  : progress,
            ),
          if (progressText != null ||
              (task.status == DownloadStatus.running &&
                  speed != null &&
                  speed > 0) ||
              task.checksumVerified)
            Wrap(
              spacing: AppSpacings.md,
              runSpacing: AppSpacings.xs,
              children: [
                if (progressText != null)
                  Text(progressText, style: textTheme.bodySmall),
                if (task.status == DownloadStatus.running &&
                    speed != null &&
                    speed > 0)
                  Text(
                    tr('downloadsSpeed', args: [_formatBytes(speed.round())]),
                    style: textTheme.bodySmall,
                  ),
                if (task.checksumVerified)
                  Text(
                    tr('downloadsChecksumVerified'),
                    style: textTheme.bodySmall?.copyWith(color: cs.primary),
                  ),
              ],
            ),
          if (error != null &&
              error.trim().isNotEmpty &&
              task.status == DownloadStatus.failed)
            Text(
              tr('downloadsTaskError', args: [error]),
              style: textTheme.bodySmall?.copyWith(color: cs.error),
            ),
          _taskActions(task),
        ],
      ),
    );
  }

  Widget _tasksSection(ThemeData theme) {
    final cs = theme.colorScheme;
    final tasks = _filteredTasks();
    final hasFinished = _controller.tasks.any((task) => task.isTerminal);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.sm,
      children: [
        Wrap(
          spacing: AppSpacings.sm,
          runSpacing: AppSpacings.sm,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SegmentedButton<_TaskFilter>(
              showSelectedIcon: false,
              segments: [
                ButtonSegment(
                  value: _TaskFilter.active,
                  icon: const Icon(Icons.downloading),
                  label: Text(tr('downloadsFilterActive')),
                ),
                ButtonSegment(
                  value: _TaskFilter.all,
                  icon: const Icon(Icons.list),
                  label: Text(tr('downloadsFilterAll')),
                ),
                ButtonSegment(
                  value: _TaskFilter.done,
                  icon: const Icon(Icons.check_circle_outline),
                  label: Text(tr('downloadsFilterDone')),
                ),
              ],
              selected: {_filter},
              onSelectionChanged: (selection) {
                setState(() => _filter = selection.first);
              },
            ),
            if (hasFinished)
              TextButton.icon(
                onPressed: () => _run(() => _controller.clearFinished()),
                icon: const Icon(Icons.cleaning_services_outlined),
                label: Text(tr('downloadsClearFinished')),
              ),
          ],
        ),
        if (tasks.isEmpty)
          ConnectedCard(
            color: cs.surfaceContainerHighest,
            padding: AppPaddings.cardInner,
            child: Text(
              _emptyTextForFilter(),
              style: theme.textTheme.bodyMedium?.copyWith(
                color: cs.onSurfaceVariant,
              ),
            ),
          )
        else
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            spacing: AppSpacings.connectedGap,
            children: [for (final task in tasks) _taskCard(theme, task)],
          ),
      ],
    );
  }

  Widget _historySection(ThemeData theme) {
    final cs = theme.colorScheme;
    final history = List<DownloadHistoryEntry>.from(
      _controller.history,
    ).reversed.toList();
    if (history.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      spacing: AppSpacings.sm,
      children: [
        Row(
          children: [
            Expanded(
              child: SectionHeader(
                tr('downloadsHistory'),
                padding: const EdgeInsets.only(top: AppSpacings.sm),
              ),
            ),
            TextButton.icon(
              onPressed: () => _run(() => _controller.clearHistory()),
              icon: const Icon(Icons.delete_sweep_outlined),
              label: Text(tr('downloadsClearHistory')),
            ),
          ],
        ),
        ConnectedCard(
          color: cs.surfaceContainerHighest,
          padding: const EdgeInsets.symmetric(horizontal: AppSpacings.sm),
          child: Column(
            children: [
              for (final entry in history)
                ListTile(
                  dense: true,
                  contentPadding: AppPaddings.rowHorizontal,
                  leading: Icon(
                    entry.status == DownloadStatus.completed
                        ? Icons.check_circle_outline
                        : Icons.error_outline,
                    color: entry.status == DownloadStatus.completed
                        ? cs.primary
                        : cs.error,
                  ),
                  title: Text(
                    entry.fileName.isEmpty ? entry.url : entry.fileName,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  subtitle: Text(
                    '${_statusLabel(entry.status)} · '
                    '${_formatDateTime(entry.completedAt)}'
                    '${entry.totalBytes != null ? ' · ${_formatBytes(entry.totalBytes!)}' : ''}',
                  ),
                ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _initialError(ThemeData theme) {
    final cs = theme.colorScheme;
    return ConnectedCard(
      color: cs.errorContainer,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Text(
            tr('downloadsInitError', args: [_controller.initError ?? '']),
            style: theme.textTheme.bodyMedium?.copyWith(
              color: cs.onErrorContainer,
            ),
          ),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.tonal(
              onPressed: () => unawaited(_controller.retryInitialize()),
              child: Text(tr('downloadsRetryInit')),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      body: ListenableBuilder(
        listenable: _controller,
        builder: (context, _) {
          final theme = Theme.of(context);
          final cs = theme.colorScheme;
          final initialized = _controller.isInitialized;
          final tasks = _controller.tasks;
          final activeCount = tasks.where((task) => !task.isTerminal).length;
          return CustomScrollView(
            slivers: [
              CustomAppBar(
                title: tr('downloadsTitle'),
                actions: [
                  IconButton(
                    tooltip: tr('downloadsOpenFolder'),
                    icon: const Icon(Icons.folder_open),
                    onPressed: initialized ? () => _openFolder(null) : null,
                  ),
                ],
              ),
              SliverPadding(
                padding: AppPaddings.page,
                sliver: SliverToBoxAdapter(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    spacing: AppSpacings.sectionGap,
                    children: [
                      Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        spacing: AppSpacings.sm,
                        children: [
                          Text(
                            tr('downloadsDescription'),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                          Wrap(
                            spacing: AppSpacings.sm,
                            runSpacing: AppSpacings.sm,
                            children: [
                              FilledButton.icon(
                                onPressed: initialized ? _showAddDialog : null,
                                icon: const Icon(Icons.add),
                                label: Text(tr('downloadsAddDownload')),
                              ),
                              OutlinedButton.icon(
                                onPressed: initialized
                                    ? _addFromClipboard
                                    : null,
                                icon: const Icon(Icons.content_paste),
                                label: Text(tr('downloadsAddFromClipboard')),
                              ),
                              OutlinedButton.icon(
                                onPressed: initialized
                                    ? _showBatchDialog
                                    : null,
                                icon: const Icon(Icons.playlist_add),
                                label: Text(tr('downloadsAddUrlList')),
                              ),
                              OutlinedButton.icon(
                                onPressed: initialized
                                    ? () => _openFolder(null)
                                    : null,
                                icon: const Icon(Icons.folder_open),
                                label: Text(tr('downloadsOpenFolder')),
                              ),
                            ],
                          ),
                          if (_controller.isReconfiguring)
                            Row(
                              spacing: AppSpacings.sm,
                              children: [
                                const SizedBox(
                                  width: 16,
                                  height: 16,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 2,
                                  ),
                                ),
                                Text(
                                  tr('downloadsReconfiguring'),
                                  style: theme.textTheme.bodySmall,
                                ),
                              ],
                            ),
                          if (_errorText != null || _noticeText != null)
                            _bannerCard(theme),
                        ],
                      ),
                      if (_controller.initError != null && !initialized)
                        _initialError(theme)
                      else if (!initialized)
                        const Padding(
                          padding: EdgeInsets.symmetric(vertical: 48),
                          child: Center(child: CircularProgressIndicator()),
                        )
                      else ...[
                        if (activeCount > 0 && _filter != _TaskFilter.active)
                          Text(
                            tr(
                              'downloadsActiveSummary',
                              args: ['$activeCount'],
                            ),
                            style: theme.textTheme.bodySmall?.copyWith(
                              color: cs.onSurfaceVariant,
                            ),
                          ),
                        _tasksSection(theme),
                        _historySection(theme),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          spacing: AppSpacings.sm,
                          children: [
                            SectionHeader(
                              tr('downloadsSettings'),
                              padding: const EdgeInsets.only(
                                top: AppSpacings.sm,
                              ),
                            ),
                            DownloadsSettingsCard(controller: _controller),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ),
              SliverToBoxAdapter(
                child: SizedBox(height: MediaQuery.of(context).padding.bottom),
              ),
            ],
          );
        },
      ),
    );
  }
}

import 'dart:async';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/components/ui_widgets.dart';
import 'package:obtainium/nexus/downloads/download_schedule.dart';
import 'package:obtainium/nexus/downloads/downloads_ui_controller.dart';
import 'package:obtainium/nexus/platform/desktop_auto_start.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/theme.dart';

class DownloadsSettingsCard extends StatefulWidget {
  const DownloadsSettingsCard({
    super.key,
    required this.controller,
    this.autoStartSync,
  });

  final DownloadsController controller;
  final Future<void> Function(bool enabled)? autoStartSync;

  @override
  State<DownloadsSettingsCard> createState() => _DownloadsSettingsCardState();
}

class _DownloadsSettingsCardState extends State<DownloadsSettingsCard> {
  late final TextEditingController _speedController;
  late final TextEditingController _proxyController;
  late final TextEditingController _concurrencyController;
  late final TextEditingController _segmentsController;
  late final TextEditingController _windowStartController;
  late final TextEditingController _windowEndController;
  late final TextEditingController _startAtController;
  late bool _scheduleEnabled;
  late bool _useWindow;
  late bool _autoStartOnBoot;
  bool _saving = false;
  String? _errorText;
  String? _savedText;

  @override
  void initState() {
    super.initState();
    final controller = widget.controller;
    final settings = controller.settings;
    final limit = controller.speedLimitBytesPerSecond;
    _speedController = TextEditingController(
      text: limit == null ? '' : (limit ~/ 1024).toString(),
    );
    _proxyController = TextEditingController(text: controller.proxy);
    _concurrencyController = TextEditingController(
      text: settings.maxConcurrent.toString(),
    );
    _segmentsController = TextEditingController(
      text: settings.defaultSegments.toString(),
    );
    _autoStartOnBoot = settings.autoStartOnBoot;
    final schedule = settings.schedule;
    _scheduleEnabled = schedule.enabled;
    _useWindow = schedule.window != null || schedule.startAt == null;
    _windowStartController = TextEditingController(
      text: schedule.window?.start.format() ?? '22:00',
    );
    _windowEndController = TextEditingController(
      text: schedule.window?.end.format() ?? '06:00',
    );
    _startAtController = TextEditingController(
      text: schedule.startAt?.format() ?? '01:00',
    );
  }

  @override
  void dispose() {
    _speedController.dispose();
    _proxyController.dispose();
    _concurrencyController.dispose();
    _segmentsController.dispose();
    _windowStartController.dispose();
    _windowEndController.dispose();
    _startAtController.dispose();
    super.dispose();
  }

  void _setError(String message) {
    if (!mounted) return;
    setState(() {
      _errorText = message;
      _savedText = null;
    });
  }

  Future<void> _save() async {
    if (_saving) return;
    FocusScope.of(context).unfocus();
    setState(() {
      _saving = true;
      _errorText = null;
      _savedText = null;
    });
    int? limit;
    final speedText = _speedController.text.trim();
    if (speedText.isNotEmpty) {
      final kb = int.tryParse(speedText);
      if (kb == null || kb <= 0) {
        setState(() => _saving = false);
        _setError(tr('downloadsInvalidSpeed'));
        return;
      }
      limit = kb * 1024;
    }
    final concurrency = int.tryParse(_concurrencyController.text.trim());
    if (concurrency == null || concurrency < 1 || concurrency > 8) {
      setState(() => _saving = false);
      _setError(tr('downloadsInvalidConcurrency'));
      return;
    }
    final segments = int.tryParse(_segmentsController.text.trim());
    if (segments == null || segments < 1 || segments > 16) {
      setState(() => _saving = false);
      _setError(tr('downloadsInvalidSegments'));
      return;
    }
    var schedule = DownloadSchedule.disabled;
    if (_scheduleEnabled) {
      if (_useWindow) {
        final start = ClockTime.tryParse(_windowStartController.text);
        final end = ClockTime.tryParse(_windowEndController.text);
        if (start == null || end == null) {
          setState(() => _saving = false);
          _setError(tr('downloadsInvalidTime'));
          return;
        }
        schedule = DownloadSchedule(
          enabled: true,
          window: TimeWindow(start, end),
        );
      } else {
        final start = ClockTime.tryParse(_startAtController.text);
        if (start == null) {
          setState(() => _saving = false);
          _setError(tr('downloadsInvalidTime'));
          return;
        }
        schedule = DownloadSchedule(enabled: true, startAt: start);
      }
    }
    try {
      try {
        await widget.controller.updateProxy(_proxyController.text);
      } on FormatException {
        setState(() => _saving = false);
        _setError(tr('downloadsInvalidProxy'));
        return;
      }
      await widget.controller.updateSpeedLimit(limit);
      await widget.controller.updateSettings(
        DownloadSettings(
          autoStartOnBoot: _autoStartOnBoot,
          silentMode: widget.controller.settings.silentMode,
          maxConcurrent: concurrency,
          defaultSegments: segments,
          schedule: schedule,
        ),
      );
      if (NexusPlatform.isDesktop) {
        final sync =
            widget.autoStartSync ??
            (enabled) => DesktopAutoStart().sync(enabled: enabled);
        try {
          await sync(_autoStartOnBoot);
        } catch (e) {
          if (!mounted) return;
          setState(() {
            _saving = false;
            _savedText = null;
            _errorText = tr('downloadsAutoStartFailed', args: [e.toString()]);
          });
          return;
        }
      }
      if (!mounted) return;
      setState(() {
        _saving = false;
        _savedText = tr('downloadsSettingsSaved');
      });
    } catch (e) {
      if (!mounted) return;
      setState(() => _saving = false);
      _setError(tr('downloadsSettingsSaveFailed', args: [e.toString()]));
    }
  }

  Widget _field({
    required TextEditingController controller,
    required String label,
    String? helperText,
    String? hintText,
    TextInputType? keyboardType,
  }) {
    return TextFormField(
      controller: controller,
      keyboardType: keyboardType,
      decoration: InputDecoration(
        labelText: label,
        helperText: helperText,
        hintText: hintText,
        helperMaxLines: 3,
      ),
    );
  }

  Widget _scheduleModeSelector() {
    return SegmentedButton<bool>(
      showSelectedIcon: false,
      segments: [
        ButtonSegment(
          value: true,
          icon: const Icon(Icons.nightlight_outlined),
          label: Text(tr('downloadsScheduleModeWindow')),
        ),
        ButtonSegment(
          value: false,
          icon: const Icon(Icons.schedule),
          label: Text(tr('downloadsScheduleModeStart')),
        ),
      ],
      selected: {_useWindow},
      onSelectionChanged: (selection) {
        setState(() {
          _useWindow = selection.first;
          _savedText = null;
        });
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final directory = widget.controller.downloadDirectory ?? '';
    return ConnectedCard(
      color: cs.surfaceContainerHighest,
      padding: AppPaddings.cardInner,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        spacing: AppSpacings.sm,
        children: [
          Text(
            tr('downloadsFolder'),
            style: Theme.of(context).textTheme.titleSmall,
          ),
          SelectableText(
            directory,
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: AppSpacings.sm),
          _field(
            controller: _speedController,
            label: tr('downloadsSpeedLimit'),
            helperText: tr('downloadsSpeedLimitHelp'),
            keyboardType: TextInputType.number,
          ),
          _field(
            controller: _proxyController,
            label: tr('downloadsProxy'),
            helperText: tr('downloadsProxyHelp'),
          ),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            spacing: AppSpacings.sm,
            children: [
              Expanded(
                child: _field(
                  controller: _concurrencyController,
                  label: tr('downloadsConcurrency'),
                  keyboardType: TextInputType.number,
                ),
              ),
              Expanded(
                child: _field(
                  controller: _segmentsController,
                  label: tr('downloadsDefaultConnections'),
                  keyboardType: TextInputType.number,
                ),
              ),
            ],
          ),
          const SizedBox(height: AppSpacings.xs),
          ToggleTile(
            label: tr('downloadsScheduleEnable'),
            value: _scheduleEnabled,
            noPadding: true,
            onChanged: (value) {
              setState(() {
                _scheduleEnabled = value;
                _savedText = null;
              });
            },
          ),
          Text(
            tr('downloadsScheduleHelp'),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
          ),
          if (_scheduleEnabled) ...[
            const SizedBox(height: AppSpacings.xs),
            _scheduleModeSelector(),
            if (_useWindow)
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                spacing: AppSpacings.sm,
                children: [
                  Expanded(
                    child: _field(
                      controller: _windowStartController,
                      label: tr('downloadsWindowStart'),
                      hintText: '22:00',
                      keyboardType: TextInputType.datetime,
                    ),
                  ),
                  Expanded(
                    child: _field(
                      controller: _windowEndController,
                      label: tr('downloadsWindowEnd'),
                      hintText: '06:00',
                      keyboardType: TextInputType.datetime,
                    ),
                  ),
                ],
              )
            else
              _field(
                controller: _startAtController,
                label: tr('downloadsStartTime'),
                hintText: '01:00',
                keyboardType: TextInputType.datetime,
              ),
            Text(
              tr('downloadsTimeHelp'),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
          if (NexusPlatform.isDesktop) ...[
            const SizedBox(height: AppSpacings.xs),
            ToggleTile(
              label: tr('downloadsAutoStartOnBoot'),
              value: _autoStartOnBoot,
              noPadding: true,
              onChanged: _saving
                  ? null
                  : (value) {
                      setState(() {
                        _autoStartOnBoot = value;
                        _savedText = null;
                      });
                    },
            ),
            Text(
              tr('downloadsAutoStartHelp'),
              style: Theme.of(
                context,
              ).textTheme.bodySmall?.copyWith(color: cs.onSurfaceVariant),
            ),
          ],
          const SizedBox(height: AppSpacings.sm),
          if (_errorText != null)
            Text(
              _errorText!,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: cs.error),
            ),
          if (_savedText != null)
            Text(
              _savedText!,
              style: Theme.of(
                context,
              ).textTheme.bodyMedium?.copyWith(color: cs.primary),
            ),
          Align(
            alignment: Alignment.centerRight,
            child: FilledButton.icon(
              onPressed: _saving ? null : _save,
              icon: _saving
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.save_outlined),
              label: Text(tr('save')),
            ),
          ),
        ],
      ),
    );
  }
}

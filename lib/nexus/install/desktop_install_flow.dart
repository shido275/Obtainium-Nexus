import 'dart:io';

import 'package:easy_localization/easy_localization.dart';
import 'package:material_ui/material_ui.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/custom_errors.dart';
import 'package:obtainium/main.dart' show appNavigatorKey;
import 'package:obtainium/nexus/install/adb_installer.dart';
import 'package:obtainium/nexus/install/desktop_install_handoff.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';

Future<bool> installDownloadedFileOnDesktop({
  required File file,
  BuildContext? context,
}) async {
  if (!NexusPlatform.usesDesktopNativeInstallHandoff) {
    throw ObtainiumError(tr('desktopInstallNotSupported'));
  }
  final ctx = _resolveContext(context);
  if (file.path.toLowerCase().endsWith('.apk')) {
    return _installApkViaAdb(ctx, file);
  }
  if (ctx == null) {
    throw ObtainiumError(tr('desktopInstallNeedsUi'));
  }
  if (!ctx.mounted) return false;
  final handoff = DesktopInstallHandoff();
  final plan = handoff.planForFile(file.path);
  final confirmed = await showDialog<bool>(
    context: ctx,
    builder: (dialogContext) => AlertDialog(
      title: Text(tr('desktopInstallConfirmTitle')),
      content: Text(plan.description),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(false),
          child: Text(tr('cancel')),
        ),
        FilledButton(
          onPressed: () => Navigator.of(dialogContext).pop(true),
          child: Text(tr('continue')),
        ),
      ],
    ),
  );
  if (confirmed != true) return false;
  if (!ctx.mounted) return false;
  try {
    final result = await handoff.executePlan(plan, confirmed: true);
    return result.succeeded;
  } on DesktopHandoffException catch (e) {
    throw ObtainiumError(tr('desktopHandoffFailed', args: [e.message]));
  }
}

BuildContext? _resolveContext(BuildContext? context) {
  if (context != null && context.mounted) return context;
  final navigatorContext = appNavigatorKey.currentContext;
  if (navigatorContext != null && navigatorContext.mounted) {
    return navigatorContext;
  }
  return null;
}

Future<bool> _installApkViaAdb(BuildContext? context, File file) async {
  if (context == null) {
    throw ObtainiumError(tr('desktopInstallNeedsUi'));
  }
  final adb = AdbInstaller();
  List<AdbDevice> readyDevices = [];
  try {
    readyDevices = (await adb.listDevices()).where((d) => d.isReady).toList();
  } catch (e) {
    AppLogger.info('ADB is unavailable for desktop install: $e');
  }
  if (!context.mounted) {
    throw ObtainiumError(tr('desktopInstallNeedsUi'));
  }
  final selection = await showDialog<String>(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(tr('installViaAdbTitle')),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(tr('installViaAdbBody')),
            const SizedBox(height: 12),
            if (readyDevices.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(tr('noAdbDevices')),
              )
            else
              for (final device in readyDevices)
                ListTile(
                  leading: const Icon(Icons.phone_android),
                  title: Text(device.model ?? device.serial),
                  subtitle: Text(device.serial),
                  onTap: () => Navigator.of(dialogContext).pop(device.serial),
                ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop('reveal'),
          child: Text(tr('openContainingFolder')),
        ),
        TextButton(
          onPressed: () => Navigator.of(dialogContext).pop(),
          child: Text(tr('cancel')),
        ),
      ],
    ),
  );
  if (selection == null) return false;
  if (selection == 'reveal') {
    try {
      await DesktopInstallHandoff().revealInFolder(file.path, confirmed: true);
    } on DesktopHandoffException catch (e) {
      throw ObtainiumError(tr('desktopHandoffFailed', args: [e.message]));
    }
    return false;
  }
  final result = await adb.installApk(file.path, serial: selection);
  if (!result.success) {
    final detail = result.error.isNotEmpty ? result.error : result.output;
    throw ObtainiumError(tr('adbInstallFailed', args: [detail]));
  }
  return true;
}

import 'package:flutter/services.dart';
import 'package:obtainium/core/logging/app_logger.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';

const String desktopTrayChannelName =
    'io.github.shido275.obtainiumnexus/desktop_tray';

const String defaultTrayShowLabel = 'Show Obtainium Nexus';
const String defaultTrayQuitLabel = 'Quit Obtainium Nexus';

class DesktopTray {
  DesktopTray({MethodChannel? channel})
    : _channel = channel ?? const MethodChannel(desktopTrayChannelName);

  static final DesktopTray instance = DesktopTray();

  final MethodChannel _channel;
  bool _available = false;
  bool _warnedUnavailable = false;

  bool get isSupported => NexusPlatform.isDesktop;
  bool get isAvailable => _available;

  Future<bool> setEnabled(
    bool enabled, {
    String? showLabel,
    String? quitLabel,
  }) async {
    if (!isSupported) {
      _available = false;
      return false;
    }
    if (!enabled) {
      _available = false;
      try {
        await _channel.invokeMethod<bool>('setEnabled', {
          'enabled': false,
          'showLabel': showLabel ?? defaultTrayShowLabel,
          'quitLabel': quitLabel ?? defaultTrayQuitLabel,
        });
      } catch (e) {
        AppLogger.debug('Could not disable the desktop tray: $e');
      }
      return true;
    }
    bool available = false;
    try {
      final result = await _channel.invokeMethod<bool>('setEnabled', {
        'enabled': true,
        'showLabel': showLabel ?? defaultTrayShowLabel,
        'quitLabel': quitLabel ?? defaultTrayQuitLabel,
      });
      available = result == true;
      if (!available) _warnUnavailable('the native tray returned false');
    } on MissingPluginException catch (e) {
      _warnUnavailable(e);
    } on PlatformException catch (e) {
      _warnUnavailable(e);
    } catch (e) {
      _warnUnavailable(e);
    }
    _available = available;
    if (available) _warnedUnavailable = false;
    return available;
  }

  Future<bool> showWindow() async {
    if (!isSupported) return false;
    try {
      final result = await _channel.invokeMethod<bool>('showWindow');
      return result == true;
    } on MissingPluginException catch (e) {
      AppLogger.debug('Could not show the desktop window: $e');
      return false;
    } on PlatformException catch (e) {
      AppLogger.debug('Could not show the desktop window: $e');
      return false;
    } catch (e) {
      AppLogger.debug('Could not show the desktop window: $e');
      return false;
    }
  }

  void _warnUnavailable(Object error) {
    if (_warnedUnavailable) return;
    _warnedUnavailable = true;
    AppLogger.warn('Desktop tray is unavailable: $error');
  }
}

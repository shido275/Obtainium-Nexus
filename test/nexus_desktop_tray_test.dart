import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:obtainium/nexus/platform/desktop_tray.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';
import 'package:obtainium/providers/settings_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  const channel = MethodChannel(desktopTrayChannelName);
  late List<MethodCall> calls;
  late TestDefaultBinaryMessenger messenger;

  Map<Object?, Object?> argumentsOf(MethodCall call) =>
      call.arguments as Map<Object?, Object?>;

  setUp(() {
    calls = [];
    messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    NexusPlatform.debugOsOverride = NexusOs.linux;
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      if (call.method == 'setEnabled') {
        return argumentsOf(call)['enabled'] == true;
      }
      return true;
    });
  });

  tearDown(() {
    NexusPlatform.debugOsOverride = null;
    messenger.setMockMethodCallHandler(channel, null);
  });

  group('DesktopTray', () {
    test('is guarded off on Android and iOS without native calls', () async {
      for (final os in [NexusOs.android, NexusOs.ios]) {
        NexusPlatform.debugOsOverride = os;
        final tray = DesktopTray();
        expect(tray.isSupported, isFalse);
        expect(
          await tray.setEnabled(
            true,
            showLabel: 'Show Obtainium Nexus',
            quitLabel: 'Quit Obtainium Nexus',
          ),
          isFalse,
        );
        expect(tray.isAvailable, isFalse);
        expect(await tray.showWindow(), isFalse);
      }
      expect(calls, isEmpty);
    });

    test('enables the tray with labels on desktop', () async {
      final tray = DesktopTray();
      expect(tray.isSupported, isTrue);
      expect(
        await tray.setEnabled(
          true,
          showLabel: 'Mostrar Obtainium Nexus',
          quitLabel: 'Salir de Obtainium Nexus',
        ),
        isTrue,
      );
      expect(tray.isAvailable, isTrue);
      expect(calls, hasLength(1));
      expect(calls.single.method, 'setEnabled');
      expect(argumentsOf(calls.single), {
        'enabled': true,
        'showLabel': 'Mostrar Obtainium Nexus',
        'quitLabel': 'Salir de Obtainium Nexus',
      });
      expect(await tray.showWindow(), isTrue);
      expect(calls.last.method, 'showWindow');
    });

    test('disables the tray and clears its state', () async {
      final tray = DesktopTray();
      expect(await tray.setEnabled(true), isTrue);
      expect(await tray.setEnabled(false), isTrue);
      expect(tray.isAvailable, isFalse);
      expect(calls.last.method, 'setEnabled');
      expect(argumentsOf(calls.last)['enabled'], isFalse);
    });

    test('falls back safely when the native tray returns false', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return false;
      });
      final tray = DesktopTray();
      expect(await tray.setEnabled(true), isFalse);
      expect(tray.isAvailable, isFalse);
    });

    test('falls back safely on a platform exception', () async {
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        throw PlatformException(code: 'tray_failed', message: 'no tray');
      });
      final tray = DesktopTray();
      expect(await tray.setEnabled(true), isFalse);
      expect(tray.isAvailable, isFalse);
      expect(await tray.showWindow(), isFalse);
    });

    test('falls back safely when the plugin is missing', () async {
      messenger.setMockMethodCallHandler(channel, null);
      final tray = DesktopTray();
      expect(await tray.setEnabled(true), isFalse);
      expect(tray.isAvailable, isFalse);
      expect(await tray.showWindow(), isFalse);
      expect(await tray.setEnabled(false), isTrue);
    });
  });

  group('minimizeToTray setting', () {
    test('defaults to off and persists', () async {
      SharedPreferences.setMockInitialValues({});
      final provider = SettingsProvider();
      provider.prefs = await SharedPreferences.getInstance();
      expect(provider.minimizeToTray, isFalse);

      provider.minimizeToTray = true;

      final reloaded = SettingsProvider();
      reloaded.prefs = await SharedPreferences.getInstance();
      expect(reloaded.minimizeToTray, isTrue);
    });
  });
}

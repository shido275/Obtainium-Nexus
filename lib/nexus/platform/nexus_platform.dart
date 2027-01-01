import 'dart:io' show Platform;

enum NexusOs { android, ios, windows, macos, linux }

class NexusPlatform {
  static NexusOs? _debugOverride;

  static NexusOs get os {
    final override = _debugOverride;
    if (override != null) return override;
    if (Platform.isAndroid) return NexusOs.android;
    if (Platform.isIOS) return NexusOs.ios;
    if (Platform.isWindows) return NexusOs.windows;
    if (Platform.isMacOS) return NexusOs.macos;
    return NexusOs.linux;
  }

  static set debugOsOverride(NexusOs? value) => _debugOverride = value;

  static bool get isAndroid => os == NexusOs.android;
  static bool get isIOS => os == NexusOs.ios;
  static bool get isMacOS => os == NexusOs.macos;
  static bool get isWindows => os == NexusOs.windows;
  static bool get isLinux => os == NexusOs.linux;
  static bool get isDesktop =>
      os == NexusOs.windows || os == NexusOs.macos || os == NexusOs.linux;
  static bool get isApple => os == NexusOs.ios || os == NexusOs.macos;

  static bool get usesAndroidPackageInventory => isAndroid;
  static bool get supportsPlayStoreInstall => isAndroid;
  static bool get supportsAndroidBackgroundWork => isAndroid || isIOS;
  static bool get usesDesktopNativeInstallHandoff => isDesktop;
  static bool get supportsInAppWebView => isAndroid || isIOS || isMacOS;
  static bool get isTelevision => isAndroid;
}

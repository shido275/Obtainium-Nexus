import 'package:device_info_plus/device_info_plus.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';

/// Returns Android device info, or `null` on non-Android platforms.
///
/// `DeviceInfoPlugin.androidInfo` decodes the current platform's device map
/// with Android-specific keys. On desktop and iOS the missing keys throw
/// `type 'Null' is not a subtype of type 'String'`, so callers must use this
/// helper instead of calling `androidInfo` directly.
Future<AndroidDeviceInfo?> androidDeviceInfo() async {
  if (!NexusPlatform.isAndroid) return null;
  return DeviceInfoPlugin().androidInfo;
}

/// Returns the device's supported Android ABIs, or an empty list when Android
/// device info is unavailable.
Future<List<String>> androidSupportedAbis() async =>
    (await androidDeviceInfo())?.supportedAbis ?? const <String>[];

/// Returns the device's Android SDK level, or `null` when Android device info
/// is unavailable.
Future<int?> androidSdkInt() async =>
    (await androidDeviceInfo())?.version.sdkInt;

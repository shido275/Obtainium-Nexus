import 'dart:io';
import 'dart:isolate';

import 'package:obtainium/nexus/aab/aab_converter.dart';
import 'package:obtainium/nexus/aab/aab_models.dart';
import 'package:obtainium/nexus/aab/aab_signing.dart';
import 'package:obtainium/nexus/platform/android_device_info.dart';

class AabProbedDevice {
  final AabDeviceProfile profile;
  final List<String> features;

  const AabProbedDevice({required this.profile, required this.features});
}

class AabPreparedConversion {
  final AabConversionResult result;
  final bool identityRegenerated;

  const AabPreparedConversion({
    required this.result,
    required this.identityRegenerated,
  });
}

class AabInstallService {
  const AabInstallService({this.keyBits = 2048});

  final int keyBits;

  Future<AabInspection> inspect(String path) =>
      Isolate.run(() => inspectAabBundle(path));

  Future<AabProbedDevice> probeDevice() async {
    final info = await androidDeviceInfo();
    final features = info == null
        ? const <String>[]
        : List<String>.unmodifiable(info.systemFeatures);
    return AabProbedDevice(
      profile: AabDeviceProfile(
        sdk: info?.version.sdkInt ?? 0,
        abis: info == null
            ? const <String>[]
            : List<String>.unmodifiable(info.supportedAbis),
        hasFeature: (name, version) => features.contains(name),
      ),
      features: features,
    );
  }

  Future<AabPreparedConversion> convert({
    required String inputPath,
    required String outputDir,
    required String identityPath,
    required AabDeviceProfile device,
    List<String> features = const [],
  }) {
    final sdk = device.sdk;
    final abis = List<String>.of(device.abis);
    final textures = List<String>.of(device.textureFormats);
    final featureList = List<String>.of(features);
    final bits = keyBits;
    return Isolate.run(() {
      final loaded = loadOrCreateAabIdentity(File(identityPath), bits: bits);
      final result = convertAabToApks(
        inputPath: inputPath,
        outputDir: outputDir,
        device: AabDeviceProfile(
          sdk: sdk,
          abis: abis,
          textureFormats: textures,
          hasFeature: (name, version) => featureList.contains(name),
        ),
        identity: loaded.identity,
      );
      return AabPreparedConversion(
        result: result,
        identityRegenerated: loaded.regenerated,
      );
    });
  }
}

import 'package:obtainium/nexus/convert/conversion_models.dart';
import 'package:obtainium/nexus/platform/nexus_platform.dart';

enum ConversionInstallTarget { androidInstaller, adbInstaller, saveAndShare }

class ConversionRoute {
  final ConversionInstallTarget target;
  final List<String> outputPaths;
  final bool requiresUserConfirmation;
  final bool shareable;

  const ConversionRoute({
    required this.target,
    required this.outputPaths,
    this.requiresUserConfirmation = true,
    this.shareable = true,
  });
}

class ConversionRoutePlanner {
  static ConversionRoute plan({required ConversionResult result, NexusOs? os}) {
    final platform = os ?? NexusPlatform.os;
    final outputPaths = result.outputs
        .map((output) => output.path)
        .toList(growable: false);
    if (result.direction == ConversionDirection.apkToAab) {
      return ConversionRoute(
        target: ConversionInstallTarget.saveAndShare,
        outputPaths: outputPaths,
      );
    }
    switch (platform) {
      case NexusOs.android:
        return ConversionRoute(
          target: ConversionInstallTarget.androidInstaller,
          outputPaths: outputPaths,
        );
      case NexusOs.windows:
      case NexusOs.macos:
      case NexusOs.linux:
        return ConversionRoute(
          target: ConversionInstallTarget.adbInstaller,
          outputPaths: outputPaths,
        );
      case NexusOs.ios:
        return ConversionRoute(
          target: ConversionInstallTarget.saveAndShare,
          outputPaths: outputPaths,
        );
    }
  }
}
